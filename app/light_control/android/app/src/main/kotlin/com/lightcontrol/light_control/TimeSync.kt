package com.lightcontrol.light_control

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.util.Calendar
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.TimeUnit

/**
 * Sets a light's clock from the phone while the app is closed.
 *
 * A light that has no date (after a power cut) or has not been set for a day
 * raises bit 1 of byte 3 of its manufacturer data (docs/protocol.md). Android
 * scans for that bit in the background, with a hardware filter, and wakes
 * [TimeSyncReceiver], which connects to the light (only bonded ones), writes
 * the time op and disconnects. No Flutter engine is started.
 *
 * Turning Bluetooth off cancels the scan, and the scan does not survive a
 * reboot or an app update. So it is registered again:
 * - by the app on every start (lib/ble/background_clock.dart),
 * - after a reboot and after an app update ([TimeSyncBootReceiver]),
 * - when Bluetooth is turned on while the app's process is alive (a receiver
 *   registered at run time: Android does not deliver that broadcast to
 *   receivers declared in the manifest),
 * - every 3 hours by a periodic WorkManager job ([TimeSyncWorker]), which
 *   covers Bluetooth turned back on while the process was not running, and a
 *   boot where Bluetooth came on after the boot broadcast.
 */
object TimeSync {
    private const val TAG = "LcTimeSync"
    const val ACTION = "com.lightcontrol.light_control.TIME_SYNC"
    private const val COMPANY_ID = 0xFFFF
    private const val NEEDS_TIME = 0x02 // byte 3 of the advert, 1 of the payload after the company ID
    private const val PERIODIC_WORK = "lc_timesync_periodic"
    private const val SOON_WORK = "lc_timesync_soon"
    private const val PERIOD_HOURS = 3L
    val SERVICE: UUID = UUID.fromString("4c430001-f8b6-4b18-8302-fd5fe540b5b4")
    val COMMAND: UUID = UUID.fromString("4c430003-f8b6-4b18-8302-fd5fe540b5b4")
    val STATE: UUID = UUID.fromString("4c430002-f8b6-4b18-8302-fd5fe540b5b4")

    private val lock = Any()
    private var watchingBluetooth = false

    fun allowed(ctx: Context): Boolean {
        fun has(p: String) = ctx.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return has(Manifest.permission.ACCESS_FINE_LOCATION)
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            // Android 10 and 11 deliver scan results to an app in the background
            // only when location is allowed "all the time"
            return has(Manifest.permission.ACCESS_FINE_LOCATION) &&
                has(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        }
        return has(Manifest.permission.BLUETOOTH_SCAN) && has(Manifest.permission.BLUETOOTH_CONNECT)
    }

    private fun pendingIntent(ctx: Context): PendingIntent {
        val i = Intent(ctx, TimeSyncReceiver::class.java).setAction(ACTION)
        // mutable: the system adds the scan results as extras
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        return PendingIntent.getBroadcast(ctx, 7, i, flags)
    }

    /**
     * Register the background scan; true when it is running. Also makes sure
     * the periodic job and the Bluetooth-on receiver are in place, so the scan
     * comes back after Bluetooth was off. Safe to call often, from any thread.
     */
    @SuppressLint("MissingPermission")
    fun start(ctx: Context): Boolean {
        if (!allowed(ctx)) return false
        schedule(ctx)
        watchBluetooth(ctx)
        val adapter = (ctx.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter ?: return false
        if (!adapter.isEnabled) return false
        val scanner = adapter.bluetoothLeScanner ?: return false
        val pi = pendingIntent(ctx)
        return try {
            scanner.stopScan(pi) // never two registrations
            val filter = ScanFilter.Builder()
                .setManufacturerData(COMPANY_ID, byteArrayOf(0, NEEDS_TIME.toByte()), byteArrayOf(0, NEEDS_TIME.toByte()))
                .build()
            // The default callback type (every match) is kept on purpose.
            // CALLBACK_TYPE_FIRST_MATCH would wake the receiver less often, but it
            // reports a light only once until the light stops asking: a light whose
            // write failed would then not be tried again while it keeps asking.
            // A report delay would batch the wake-ups but adds its delay to every
            // sync, and some phones only deliver batches when the buffer is full.
            // The wake-ups that come too soon cost little: the receiver returns at
            // once (see the retry limits in TimeSyncReceiver).
            val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_POWER).build()
            val err = scanner.startScan(listOf(filter), settings, pi)
            Log.i(TAG, "background scan ${if (err == 0) "on" else "failed: $err"}")
            err == 0
        } catch (e: Exception) {
            Log.w(TAG, "background scan failed: $e")
            false
        }
    }

    /** The periodic job that registers the scan again every few hours. Kept if already queued. */
    private fun schedule(ctx: Context) {
        try {
            val req = PeriodicWorkRequestBuilder<TimeSyncWorker>(PERIOD_HOURS, TimeUnit.HOURS)
                .setInitialDelay(PERIOD_HOURS, TimeUnit.HOURS)
                .build()
            WorkManager.getInstance(ctx.applicationContext)
                .enqueueUniquePeriodicWork(PERIODIC_WORK, ExistingPeriodicWorkPolicy.KEEP, req)
        } catch (e: Exception) {
            Log.w(TAG, "periodic job not scheduled: $e")
        }
    }

    /** Try to register the scan again in a few minutes (after a boot where Bluetooth was not on yet). */
    fun startSoon(ctx: Context) {
        try {
            val req = OneTimeWorkRequestBuilder<TimeSyncWorker>()
                .setInitialDelay(2, TimeUnit.MINUTES)
                .build()
            WorkManager.getInstance(ctx.applicationContext)
                .enqueueUniqueWork(SOON_WORK, ExistingWorkPolicy.REPLACE, req)
        } catch (e: Exception) {
            Log.w(TAG, "retry job not scheduled: $e")
        }
    }

    /**
     * While this process is alive, register the scan again as soon as Bluetooth
     * is turned on. Registered once per process, on the application context.
     */
    private fun watchBluetooth(ctx: Context) {
        synchronized(lock) {
            if (watchingBluetooth) return
            watchingBluetooth = true
        }
        val app = ctx.applicationContext
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                if (i.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1) == BluetoothAdapter.STATE_ON) {
                    Log.i(TAG, "Bluetooth on: registering the background scan again")
                    start(c.applicationContext)
                }
            }
        }
        val filter = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                // Only the system can send this broadcast, so exporting the
                // receiver opens nothing. It is sent by the Bluetooth stack,
                // which a not-exported receiver might not hear from.
                app.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
            } else {
                app.registerReceiver(receiver, filter)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Bluetooth state receiver not registered: $e")
            synchronized(lock) { watchingBluetooth = false }
        }
    }

    fun needsTime(r: ScanResult): Boolean {
        val d = r.scanRecord?.getManufacturerSpecificData(COMPANY_ID) ?: return false
        return d.size >= 2 && (d[1].toInt() and NEEDS_TIME) != 0
    }

    /** The time op, as the app sends it (lib/ble/protocol.dart). */
    fun timeOp(now: Long = System.currentTimeMillis()): String {
        val c = Calendar.getInstance().apply { timeInMillis = now }
        val s = c.get(Calendar.HOUR_OF_DAY) * 3600 + c.get(Calendar.MINUTE) * 60 + c.get(Calendar.SECOND)
        return "{\"op\":\"time\",\"s\":$s,\"utc\":${now / 1000},\"tz\":\"${posixTz()}\"}"
    }

    // ---------- POSIX time zone rule: a port of lib/core/time_zone.dart ----------

    fun posixTz(tz: TimeZone = TimeZone.getDefault(), year: Int? = null): String {
        fun off(ms: Long) = tz.getOffset(ms) / 60000 // minutes east of UTC
        val y = year ?: Calendar.getInstance(TimeZone.getTimeZone("UTC")).get(Calendar.YEAR)
        val start = utcMs(y)
        val end = utcMs(y + 1)
        val step = 6 * 3600_000L
        data class Change(val at: Long, val before: Int, val after: Int)
        val changes = mutableListOf<Change>()
        var t = start
        var prev = off(t)
        while (t < end) {
            val next = t + step
            val o = off(next)
            if (o != prev) {
                var lo = t
                var hi = next
                while ((hi - lo) / 60000 > 1) {
                    val mid = lo + (hi - lo) / 60000 / 2 * 60000
                    if (off(mid) == prev) lo = mid else hi = mid
                }
                changes.add(Change(hi, prev, o))
                prev = o
            }
            t = next
        }
        if (changes.size != 2) return name(prev) + offset(prev)
        val toDst = changes.firstOrNull { it.after > it.before } ?: changes[0]
        val toStd = changes.first { it !== toDst }
        val std = toDst.before
        val dst = toDst.after
        var rule = name(std) + offset(std) + name(dst)
        if (dst - std != 60) rule += offset(dst)
        return "$rule,${whenRule(toDst.at, toDst.before)},${whenRule(toStd.at, toStd.before)}"
    }

    private fun utcMs(year: Int): Long = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
        clear()
        set(year, Calendar.JANUARY, 1, 0, 0, 0)
    }.timeInMillis

    private fun pad(n: Int) = n.toString().padStart(2, '0')

    private fun name(o: Int): String {
        val m = Math.abs(o)
        val mm = pad(m % 60)
        return "<${if (o < 0) "-" else "+"}${pad(m / 60)}${if (mm == "00") "" else mm}>"
    }

    private fun offset(o: Int): String {
        val m = -o
        val a = Math.abs(m)
        return "${if (m < 0) "-" else ""}${a / 60}${if (a % 60 == 0) "" else ":" + pad(a % 60)}"
    }

    private fun whenRule(utc: Long, before: Int): String {
        val l = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply { timeInMillis = utc + before * 60000L }
        val day = l.get(Calendar.DAY_OF_MONTH)
        val dim = l.getActualMaximum(Calendar.DAY_OF_MONTH)
        val week = if (day + 7 > dim) 5 else (day - 1) / 7 + 1
        val h = l.get(Calendar.HOUR_OF_DAY)
        val min = l.get(Calendar.MINUTE)
        val time = if (h * 3600 + min * 60 == 7200) "" else "/$h${if (min == 0) "" else ":" + pad(min)}"
        return "M${l.get(Calendar.MONTH) + 1}.$week.${l.get(Calendar.DAY_OF_WEEK) - 1}$time"
    }
}

/** Woken by the background scan: sets the clock of each bonded light that asks. */
class TimeSyncReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "LcTimeSync"
        private const val RETRY_MS = 60_000L // after a success: the same light at most once a minute
        // After a failure, the wait before the next try grows: 20 s, then 1 min,
        // then 5 min. A light in reach that never accepts the write (for example
        // not bonded on its side) is then not retried every 20 s forever.
        private val FAIL_RETRY_MS = longArrayOf(20_000L, 60_000L, 300_000L)
        private const val GIVE_UP_MS = 45_000L // under the 60 s a background receiver may run
    }

    @SuppressLint("MissingPermission")
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action != TimeSync.ACTION || !TimeSync.allowed(ctx)) return
        val err = intent.getIntExtra(BluetoothLeScanner.EXTRA_ERROR_CODE, 0)
        if (err != 0) {
            Log.w(TAG, "scan error $err")
            return
        }
        @Suppress("DEPRECATION")
        val results: List<ScanResult> = (
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableArrayListExtra(BluetoothLeScanner.EXTRA_LIST_SCAN_RESULT, ScanResult::class.java)
            } else {
                intent.getParcelableArrayListExtra(BluetoothLeScanner.EXTRA_LIST_SCAN_RESULT)
            }
            ) ?: return
        val adapter = (ctx.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter ?: return
        // throws when the permission was just revoked or Bluetooth is going off
        val bonded = try {
            adapter.bondedDevices?.map { it.address }?.toSet() ?: emptySet()
        } catch (e: Exception) {
            Log.w(TAG, "bonded devices not readable: $e")
            return
        }
        val prefs = ctx.getSharedPreferences("lc_timesync", Context.MODE_PRIVATE)
        val now = System.currentTimeMillis()
        val due = results
            .filter { TimeSync.needsTime(it) && it.device.address in bonded }
            .map { it.device }
            .distinctBy { it.address }
            .filter { now - prefs.getLong(it.address, 0) > RETRY_MS }
        if (due.isEmpty()) return
        val ed = prefs.edit()
        due.forEach { ed.putLong(it.address, now) }
        ed.apply()

        val pending = goAsync()
        val main = Handler(Looper.getMainLooper())
        var finished = false
        var current: TimeWriter? = null
        fun finish() {
            if (finished) return
            finished = true
            // Stop the light still being set: once the broadcast is finished,
            // Android may freeze the process in the middle of the connection.
            current?.cancel()
            current = null
            main.removeCallbacksAndMessages(null)
            pending.finish()
        }
        main.postDelayed({ finish() }, GIVE_UP_MS)
        // one light at a time
        fun next(i: Int) {
            if (finished) return
            if (i >= due.size) return finish()
            val mac = due[i].address
            val writer = TimeWriter(ctx.applicationContext, due[i]) { ok ->
                Log.i(TAG, "$mac: ${if (ok) "clock set" else "failed"}")
                val e = prefs.edit()
                if (ok) {
                    e.remove("f_$mac")
                } else {
                    // a failure must not block the light for long: allow a new try
                    // soon, a bit later after each failure in a row
                    val fails = prefs.getInt("f_$mac", 0) + 1
                    val wait = FAIL_RETRY_MS[minOf(fails, FAIL_RETRY_MS.size) - 1]
                    e.putInt("f_$mac", fails)
                    e.putLong(mac, System.currentTimeMillis() - RETRY_MS + wait)
                }
                e.apply()
                main.post { next(i + 1) }
            }
            current = writer
            writer.start()
        }
        next(0)
    }
}

/**
 * One short connection: request a larger MTU, write the time op, disconnect.
 * Right after a light loses power the phone may still hold the old, dead link:
 * the first connect then "succeeds" at once and the write is lost when the link
 * times out. So a connection that drops before the write is confirmed is closed
 * and made again, up to [ATTEMPTS] times.
 *
 * Everything here runs on the main thread: start() and cancel() are called
 * there, and the GATT callbacks are moved there (on Android 8 and newer by the
 * Handler given to connectGatt, on older versions by posting them). So no
 * field is touched by two threads, and a callback can never run before
 * connectGatt has returned and [gatt] is set.
 */
@SuppressLint("MissingPermission")
private class TimeWriter(
    private val ctx: Context,
    private val device: BluetoothDevice,
    private val done: (Boolean) -> Unit,
) : BluetoothGattCallback() {
    private companion object {
        const val TAG = "LcTimeSync"
        const val ATTEMPTS = 3
        const val ATTEMPT_MS = 12_000L // one connect + write
        const val PAUSE_MS = 1_500L // between attempts, so the stack drops the old link
        const val MTU = 185
        const val MTU_WAIT_MS = 2_000L // then discover services without waiting for the MTU any longer
    }

    private val main = Handler(Looper.getMainLooper())
    private var gatt: BluetoothGatt? = null
    private var over = false
    private var ok = false // the time was written
    private var attempt = 0
    // True from the moment an attempt is closed until the next one starts, so a
    // second failure report for the same attempt does not start two new ones.
    private var between = false
    // Steps done in this attempt. When another app (or this app's own UI) is on
    // the same link, Android delivers some callbacks twice: each step runs once.
    private var linkUp = false
    private var discovering = false
    private var writeSent = false
    private val attemptTimeout = Runnable { retry() }
    private val mtuTimeout = Runnable {
        val g = gatt
        if (g != null) step(g) { discover(g) }
    }

    fun start() = onMain { connect() }

    /** Stop now (called on the main thread): close the connection and report a failure. */
    fun cancel() {
        if (over) return
        Log.i(TAG, "${device.address}: stopped, out of time")
        close(false)
    }

    private fun onMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block() else main.post { block() }
    }

    /**
     * Run one callback's work on the main thread, only if it belongs to the
     * current connection. An exception (permission revoked, Bluetooth turned
     * off) fails the attempt instead of crashing the process.
     */
    private fun step(g: BluetoothGatt, block: () -> Unit) {
        onMain {
            if (!over && g === gatt) {
                try {
                    block()
                } catch (e: Exception) {
                    Log.w(TAG, "${device.address}: $e")
                    retry()
                }
            }
        }
    }

    private fun connect() {
        if (over) return
        attempt++
        between = false
        linkUp = false
        discovering = false
        writeSent = false
        main.postDelayed(attemptTimeout, ATTEMPT_MS)
        gatt = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                device.connectGatt(ctx, false, this, BluetoothDevice.TRANSPORT_LE, BluetoothDevice.PHY_LE_1M_MASK, main)
            } else {
                device.connectGatt(ctx, false, this, BluetoothDevice.TRANSPORT_LE)
            }
        } catch (e: Exception) {
            Log.w(TAG, "${device.address}: connect failed: $e")
            null
        }
        if (gatt == null) retry()
    }

    /** This attempt failed: close it and connect again, or give up. */
    private fun retry() {
        main.post {
            if (over || between) return@post
            if (ok) return@post end(true)
            between = true
            main.removeCallbacks(attemptTimeout)
            main.removeCallbacks(mtuTimeout)
            closeGatt()
            if (attempt >= ATTEMPTS) return@post end(false)
            main.postDelayed({ connect() }, PAUSE_MS)
        }
    }

    private fun end(ok: Boolean) {
        main.post {
            if (!over) close(ok)
        }
    }

    private fun close(ok: Boolean) {
        over = true
        main.removeCallbacksAndMessages(null)
        closeGatt()
        done(ok)
    }

    private fun closeGatt() {
        gatt?.let {
            try {
                it.disconnect()
                it.close()
            } catch (_: Exception) {}
        }
        gatt = null
    }

    private fun discover(g: BluetoothGatt) {
        if (discovering) return
        discovering = true
        main.removeCallbacks(mtuTimeout)
        if (!g.discoverServices()) retry()
    }

    override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) = step(g) {
        if (status == BluetoothGatt.GATT_SUCCESS && newState == BluetoothProfile.STATE_CONNECTED) {
            if (!linkUp) {
                linkUp = true
                // a larger MTU is nice to have, not needed: when it cannot be
                // asked for, or its answer does not come, discover anyway
                if (g.requestMtu(MTU)) main.postDelayed(mtuTimeout, MTU_WAIT_MS) else discover(g)
            }
        } else {
            if (ok) end(true) else retry()
        }
    }

    override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) = step(g) {
        discover(g)
    }

    override fun onServicesDiscovered(g: BluetoothGatt, status: Int) = step(g) {
        if (!writeSent) {
            val ch = g.getService(TimeSync.SERVICE)?.getCharacteristic(TimeSync.COMMAND)
            if (status != BluetoothGatt.GATT_SUCCESS || ch == null) {
                retry()
            } else {
                writeSent = true
                val bytes = TimeSync.timeOp().toByteArray()
                val started = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    g.writeCharacteristic(ch, bytes, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) == BluetoothGatt.GATT_SUCCESS
                } else {
                    @Suppress("DEPRECATION")
                    ch.value = bytes
                    ch.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
                    @Suppress("DEPRECATION")
                    g.writeCharacteristic(ch)
                }
                if (!started) retry()
            }
        }
    }

    override fun onCharacteristicWrite(g: BluetoothGatt, ch: BluetoothGattCharacteristic, status: Int) = step(g) {
        if (!ok) {
            if (status != BluetoothGatt.GATT_SUCCESS) {
                retry()
            } else {
                ok = true
                // while connected anyway, read the state for the home-screen widgets
                val st = g.getService(TimeSync.SERVICE)?.getCharacteristic(TimeSync.STATE)
                if (st == null || !g.readCharacteristic(st)) end(true)
            }
        }
    }

    @Deprecated("Android 12 and older")
    override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, status: Int) {
        // copy the value now: the characteristic object can change before the main thread runs
        @Suppress("DEPRECATION")
        val value = ch.value?.copyOf()
        step(g) { gotState(value, status) }
    }

    override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, value: ByteArray, status: Int) =
        step(g) { gotState(value, status) }

    private fun gotState(value: ByteArray?, status: Int) {
        if (status == BluetoothGatt.GATT_SUCCESS && value != null) {
            WidgetData.saveLight(ctx, device.address, String(value))
            WidgetData.updateAll(ctx)
        }
        end(true)
    }
}

/**
 * The background scan does not survive a reboot or an app update: register it
 * again. Bluetooth being turned on is not handled here: since Android 8 that
 * broadcast is not delivered to receivers declared in the manifest. TimeSync
 * registers a receiver for it at run time and has a periodic job instead.
 */
class TimeSyncBootReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> {
                // At boot Bluetooth may not be on yet: try again in a few minutes.
                // The periodic job would also do it, but only hours later.
                if (!TimeSync.start(ctx) && TimeSync.allowed(ctx)) TimeSync.startSoon(ctx)
            }
        }
    }
}

/** Registers the background scan again (see [TimeSync]); run by WorkManager. */
class TimeSyncWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {
    override fun doWork(): Result {
        TimeSync.start(applicationContext)
        return Result.success()
    }
}
