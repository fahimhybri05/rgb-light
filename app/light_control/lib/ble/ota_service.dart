import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'light_connection.dart';
import 'protocol.dart';

class OtaException implements Exception {
  final String message;
  OtaException(this.message);
  @override
  String toString() => message;
}

/// Firmware update over BLE (docs/protocol.md, "OTA").
class OtaService {
  final LightConnection conn;
  OtaService(this.conn);

  static const window = 16384; // bytes the app may send past the last ack

  bool _cancelled = false;
  void cancel() => _cancelled = true;

  /// Send [image]; [progress] gets 0..1. Throws [OtaException] on failure.
  /// When it returns, the light has accepted the image and is restarting.
  Future<void> run(Uint8List image, String version, void Function(double) progress) async {
    final link = conn.link;
    final events = StreamController<Map<String, dynamic>>.broadcast();
    final sub = (await link.subscribe(LcUuids.otaCtrl)).listen((b) {
      final m = Protocol.parseOta(b);
      if (m != null) events.add(m);
    });
    var acked = 0;
    final ackSub = events.stream.listen((m) {
      if (m['ota'] == 'ack') acked = (m['off'] as num).toInt();
    });

    // Created before the write that triggers the answer, so the answer is never
    // missed. ignore() keeps a future that is never awaited (the write failed)
    // from surfacing as an unhandled error.
    Future<Map<String, dynamic>> expect(bool Function(Map<String, dynamic>) ok, Duration t) {
      final f = events.stream.firstWhere((m) => ok(m) || m['ota'] == 'error').timeout(t).then((m) {
        if (m['ota'] == 'error') throw OtaException(_msg('${m['msg']}'));
        return m;
      });
      f.ignore();
      return f;
    }

    var finished = false;

    // Acks are counted as they arrive, so one that came early is never missed.
    String? failed;
    final errSub = events.stream.listen((m) {
      if (m['ota'] == 'error') failed = _msg('${m['msg']}');
    });
    Future<void> waitAck(int atLeast) async {
      final until = DateTime.now().add(const Duration(seconds: 15));
      while (acked < atLeast) {
        if (failed != null) throw OtaException(failed!);
        if (DateTime.now().isAfter(until)) throw TimeoutException('ack');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    try {
      final sha = sha256.convert(image).toString();
      final ready = expect((m) => m['ota'] == 'ready', const Duration(seconds: 20));
      await link.write(LcUuids.otaCtrl, Protocol.encode(Protocol.otaBegin(image.length, sha, version)));
      final chunk = ((await ready)['chunk'] as num).toInt().clamp(16, 508);

      var off = 0;
      while (off < image.length) {
        if (_cancelled) {
          await link.write(LcUuids.otaCtrl, Protocol.encode(Protocol.otaAbort()));
          throw OtaException('Update cancelled. The light keeps its current firmware.');
        }
        if (off - acked >= window) {
          await waitAck(off - window + 1); // flow control: let the device catch up
          continue;
        }
        final end = (off + chunk).clamp(0, image.length);
        await link.write(LcUuids.otaData, Protocol.otaPacket(off, image.sublist(off, end)), withoutResponse: true);
        off = end;
        progress(off / image.length);
      }
      await waitAck(image.length);
      final ok = expect((m) => m['ota'] == 'ok', const Duration(seconds: 30));
      await link.write(LcUuids.otaCtrl, Protocol.encode(Protocol.otaEnd()));
      await ok;
      finished = true;
    } on TimeoutException {
      throw OtaException('The light stopped answering. It keeps its current firmware. Try again closer to it.');
    } finally {
      if (!finished && failed == null) {
        // Free the light's OTA slot, so the next try is not refused as "busy"
        try {
          await link.write(LcUuids.otaCtrl, Protocol.encode(Protocol.otaAbort()));
        } catch (_) {}
      }
      await ackSub.cancel();
      await errSub.cancel();
      await sub.cancel();
      await events.close();
    }
  }

  static String _msg(String m) => switch (m) {
        'too big' => 'This file is too big for the light. Check it is the right .bin file.',
        'sha mismatch' => 'The file arrived damaged. Try again.',
        'busy' => 'Another update is already running on this light.',
        'bad offset' || 'write failed' => 'Writing the firmware failed. Try again.',
        _ => 'The light rejected the update ($m).',
      };
}
