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
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.util.Calendar
import java.util.TimeZone
import java.util.UUID

/**
 * Sets a light's clock from the phone while the app is closed.
 *
 * A light that has no date (after a power cut) or has not been set for a day
 * raises bit 1 of byte 3 of its manufacturer data (docs/protocol.md). Android
 * scans for that bit in the background, with a hardware filter, and wakes
 * [TimeSyncReceiver], which connects to the light (only bonded ones), writes
 * the time op and disconnects. No Flutter engine is started.
 *
 * The scan is registered again by the app on every start, after a reboot and
 * after an app update ([TimeSyncBootReceiver]).
 */
object TimeSync {
    private const val TAG = "LcTimeSync"
    const val ACTION = "com.lightcontrol.light_control.TIME_SYNC"
    private const val COMPANY_ID = 0xFFFF
    private const val NEEDS_TIME = 0x02 // byte 3 of the advert, 1 of the payload after the company ID
    val SERVICE: UUID = UUID.fromString("4c430001-f8b6-4b18-8302-fd5fe540b5b4")
    val COMMAND: UUID = UUID.fromString("4c430003-f8b6-4b18-8302-fd5fe540b5b4")
    val STATE: UUID = UUID.fromString("4c430002-f8b6-4b18-8302-fd5fe540b5b4")

    fun allowed(ctx: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            return ctx.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        }
        return ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED &&
            ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
    }

    private fun pendingIntent(ctx: Context): PendingIntent {
        val i = Intent(ctx, TimeSyncReceiver::class.java).setAction(ACTION)
        // mutable: the system adds the scan results as extras
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        return PendingIntent.getBroadcast(ctx, 7, i, flags)
    }

    /** Register the background scan; true when it is running. */
    @SuppressLint("MissingPermission")
    fun start(ctx: Context): Boolean {
        if (!allowed(ctx)) return false
        val adapter = (ctx.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter ?: return false
        if (!adapter.isEnabled) return false
        val scanner = adapter.bluetoothLeScanner ?: return false
        val pi = pendingIntent(ctx)
        return try {
            scanner.stopScan(pi) // never two registrations
            val filter = ScanFilter.Builder()
                .setManufacturerData(COMPANY_ID, byteArrayOf(0, NEEDS_TIME.toByte()), byteArrayOf(0, NEEDS_TIME.toByte()))
                .build()
            val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_POWER).build()
            val err = scanner.startScan(listOf(filter), settings, pi)
            Log.i(TAG, "background scan ${if (err == 0) "on" else "failed: $err"}")
            err == 0
        } catch (e: Exception) {
            Log.w(TAG, "background scan failed: $e")
            false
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
        private const val FAIL_RETRY_MS = 20_000L // after a failure: try again after 20 s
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
        val bonded = adapter.bondedDevices.map { it.address }.toSet()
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
        fun finish() {
            if (finished) return
            finished = true
            main.removeCallbacksAndMessages(null)
            pending.finish()
        }
        main.postDelayed({ finish() }, GIVE_UP_MS)
        // one light at a time
        fun next(i: Int) {
            if (i >= due.size) return finish()
            TimeWriter(ctx.applicationContext, due[i]) { ok ->
                Log.i(TAG, "${due[i].address}: ${if (ok) "clock set" else "failed"}")
                // a failure must not block the light for 5 minutes: allow a new try soon
                if (!ok) {
                    prefs.edit().putLong(due[i].address, System.currentTimeMillis() - RETRY_MS + FAIL_RETRY_MS).apply()
                }
                main.post { next(i + 1) }
            }.start()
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
 */
@SuppressLint("MissingPermission")
private class TimeWriter(
    private val ctx: Context,
    private val device: BluetoothDevice,
    private val done: (Boolean) -> Unit,
) : BluetoothGattCallback() {
    private companion object {
        const val ATTEMPTS = 3
        const val ATTEMPT_MS = 12_000L // one connect + write
        const val PAUSE_MS = 1_500L // between attempts, so the stack drops the old link
    }

    private var gatt: BluetoothGatt? = null
    private var over = false
    private var ok = false // the time was written
    private var attempt = 0
    // Steps done in this attempt. When another app (or this app's own UI) is on
    // the same link, Android delivers some callbacks twice: each step runs once.
    private var mtuDone = false
    private var writeSent = false
    private val main = Handler(Looper.getMainLooper())
    private val attemptTimeout = Runnable { retry() }

    fun start() = connect()

    private fun connect() {
        attempt++
        mtuDone = false
        writeSent = false
        main.postDelayed(attemptTimeout, ATTEMPT_MS)
        gatt = device.connectGatt(ctx, false, this, BluetoothDevice.TRANSPORT_LE)
        if (gatt == null) retry()
    }

    /** This attempt failed: close it and connect again, or give up. */
    private fun retry() {
        main.post {
            if (over) return@post
            if (ok) return@post end(true)
            main.removeCallbacks(attemptTimeout)
            gatt?.let {
                try {
                    it.disconnect()
                    it.close()
                } catch (_: Exception) {}
            }
            gatt = null
            if (attempt >= ATTEMPTS) return@post end(false)
            main.postDelayed({ if (!over) connect() }, PAUSE_MS)
        }
    }

    private fun end(ok: Boolean) {
        main.post {
            if (over) return@post
            over = true
            main.removeCallbacksAndMessages(null)
            gatt?.let {
                try {
                    it.disconnect()
                    it.close()
                } catch (_: Exception) {}
            }
            done(ok)
        }
    }

    override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
        if (status == BluetoothGatt.GATT_SUCCESS && newState == BluetoothProfile.STATE_CONNECTED) {
            if (g == gatt) g.requestMtu(185)
        } else if (g == gatt) {
            if (ok) end(true) else retry()
        }
    }

    override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) {
        if (g != gatt || mtuDone) return
        mtuDone = true
        if (!g.discoverServices()) retry()
    }

    override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
        if (g != gatt || writeSent) return
        val ch = g.getService(TimeSync.SERVICE)?.getCharacteristic(TimeSync.COMMAND)
        if (status != BluetoothGatt.GATT_SUCCESS || ch == null) return retry()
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

    override fun onCharacteristicWrite(g: BluetoothGatt, ch: BluetoothGattCharacteristic, status: Int) {
        if (g != gatt || ok) return
        if (status != BluetoothGatt.GATT_SUCCESS) return retry()
        ok = true
        // while connected anyway, read the state for the home-screen widgets
        val st = g.getService(TimeSync.SERVICE)?.getCharacteristic(TimeSync.STATE)
        if (st == null || !g.readCharacteristic(st)) end(true)
    }

    @Deprecated("Android 12 and older")
    override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, status: Int) {
        @Suppress("DEPRECATION")
        gotState(ch.value, status)
    }

    override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, value: ByteArray, status: Int) =
        gotState(value, status)

    private fun gotState(value: ByteArray?, status: Int) {
        if (status == BluetoothGatt.GATT_SUCCESS && value != null) {
            WidgetData.saveLight(ctx, device.address, String(value))
            WidgetData.updateAll(ctx)
        }
        end(true)
    }
}

/** The background scan does not survive a reboot or an app update: register it again. */
class TimeSyncBootReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
            BluetoothAdapter.ACTION_STATE_CHANGED -> TimeSync.start(ctx)
        }
    }
}
