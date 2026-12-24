import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../platform/android_bridge.dart';
import '../platform/windows_controller.dart';
import 'network_engine.dart';
import 'protocol.dart';

class TransferTask {
  final String id;
  final String fileName;
  final String direction; // upload | download
  final String peerRole;
  final String peerName;
  final int totalBytes;
  int transferredBytes;
  double speedBps;
  String status; // active | completed | cancelled | failed
  String? savedPath;
  String? errorMessage;
  final DateTime startedAt;

  TransferTask({
    required this.id,
    required this.fileName,
    required this.direction,
    required this.peerRole,
    required this.peerName,
    required this.totalBytes,
    this.transferredBytes = 0,
    this.speedBps = 0,
    this.status = 'active',
    this.savedPath,
    this.errorMessage,
    DateTime? startedAt,
  }) : startedAt = startedAt ?? DateTime.now();

  double get progress => totalBytes <= 0 ? 1.0 : (transferredBytes / totalBytes).clamp(0.0, 1.0);
}

class _IncomingSink {
  final TransferTask task;
  RandomAccessFile? raf; // Windows
  String? windowsPath;
  int lastTickMs;
  int lastBytes;

  _IncomingSink({
    required this.task,
    this.raf,
    this.windowsPath,
  })  : lastTickMs = DateTime.now().millisecondsSinceEpoch,
        lastBytes = 0;
}

/// مدير نقل الملفات المتقدم بالتدفق الجزئي (256KB chunks، يدعم حتى 500MB بدون استهلاك رام)
class WaslFileTransferManager {
  static const int chunkSize = 256 * 1024;
  static const int maxFileBytes = 500 * 1024 * 1024;

  final WaslNetworkEngine engine;
  final WindowsController? windowsController;
  final void Function()? onReceivedCompleted;

  final List<TransferTask> _tasks = [];
  final Map<String, _IncomingSink> _incoming = {};
  final Set<String> _cancelledIds = {};
  final StreamController<List<TransferTask>> _ctrl = StreamController.broadcast();

  Stream<List<TransferTask>> get tasksStream => _ctrl.stream;
  List<TransferTask> get tasks => List.unmodifiable(_tasks);

  WaslFileTransferManager({
    required this.engine,
    this.windowsController,
    this.onReceivedCompleted,
  });

  void _emit() {
    if (!_ctrl.isClosed) _ctrl.add(List.unmodifiable(_tasks));
  }

  static String formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static String formatSpeed(double bps) {
    if (bps <= 0) return '';
    return '${formatSize(bps.round())}/ث';
  }

  static Uint8List packChunk(String transferId, int chunkIndex, Uint8List data) {
    final idBytes = utf8.encode(transferId);
    final out = Uint8List(1 + idBytes.length + 4 + data.length);
    out[0] = idBytes.length;
    out.setRange(1, 1 + idBytes.length, idBytes);
    final bd = ByteData.sublistView(out, 1 + idBytes.length, 5 + idBytes.length);
    bd.setUint32(0, chunkIndex, Endian.big);
    out.setRange(5 + idBytes.length, out.length, data);
    return out;
  }

  static ({String id, int index, Uint8List data})? unpackChunk(Uint8List packet) {
    if (packet.length < 6) return null;
    final idLen = packet[0];
    if (packet.length < 5 + idLen) return null;
    final id = utf8.decode(packet.sublist(1, 1 + idLen), allowMalformed: true);
    final bd = ByteData.sublistView(packet, 1 + idLen, 5 + idLen);
    final idx = bd.getUint32(0, Endian.big);
    return (id: id, index: idx, data: packet.sublist(5 + idLen));
  }

  void cancelTransfer(String transferId) {
    _cancelledIds.add(transferId);
    for (final t in _tasks) {
      if (t.id == transferId && t.status == 'active') {
        t.status = 'cancelled';
        engine.sendToRole(t.peerRole, WaslProtocol.cmdFileTransferCancel, {'id': transferId});
      }
    }
    _closeIncoming(transferId, deletePartial: true);
    _emit();
  }

  void clearCompleted() {
    _tasks.removeWhere((t) => t.status != 'active');
    _emit();
  }

  /// إرسال ملف من هذا الجهاز (Windows أو Android) إلى جهاز مستهدف بالتدفق الجزئي
  Future<bool> sendFile({
    required String targetRole,
    required String localPath,
    required String fileName,
    int? knownSize,
  }) async {
    final session = engine.sessionForRole(targetRole);
    if (session == null) return false;

    int totalBytes = knownSize ?? 0;
    if (Platform.isWindows) {
      final f = File(localPath);
      if (!await f.exists()) return false;
      totalBytes = await f.length();
    }
    if (totalBytes <= 0 || totalBytes > maxFileBytes) return false;

    final id = 'tx_${DateTime.now().millisecondsSinceEpoch}_${_tasks.length}';
    final task = TransferTask(
      id: id,
      fileName: fileName,
      direction: 'upload',
      peerRole: targetRole,
      peerName: session.peerName,
      totalBytes: totalBytes,
    );
    _tasks.insert(0, task);
    _emit();

    session.sendJson(WaslProtocol.cmdFileTransferStart, {
      'id': id,
      'name': fileName,
      'size': totalBytes,
    });
    await Future.delayed(const Duration(milliseconds: 35));

    int offset = 0;
    int idx = 0;
    int lastTick = DateTime.now().millisecondsSinceEpoch;
    int lastSent = 0;

    try {
      if (Platform.isWindows) {
        final raf = await File(localPath).open(mode: FileMode.read);
        try {
          while (offset < totalBytes) {
            if (_cancelledIds.contains(id)) {
              task.status = 'cancelled';
              _emit();
              return false;
            }
            final len = (totalBytes - offset) > chunkSize ? chunkSize : (totalBytes - offset);
            final chunk = await raf.read(len);
            if (chunk.isEmpty) break;
            session.sendFrame(WaslProtocol.frameFileChunk, packChunk(id, idx, chunk));
            offset += chunk.length;
            idx++;
            task.transferredBytes = offset;
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - lastTick >= 250) {
              task.speedBps = ((offset - lastSent) * 1000.0) / (now - lastTick);
              lastTick = now;
              lastSent = offset;
              _emit();
            }
            await Future.delayed(const Duration(milliseconds: 6));
          }
        } finally {
          await raf.close();
        }
      } else {
        // Android: قراءة مقطعية عبر Kotlin بدون تحميل الملف بالرام
        while (offset < totalBytes) {
          if (_cancelledIds.contains(id)) {
            task.status = 'cancelled';
            _emit();
            return false;
          }
          final len = (totalBytes - offset) > chunkSize ? chunkSize : (totalBytes - offset);
          final b64 = await AndroidBridge.readFileChunk(localPath, offset, len);
          if (b64 == null || b64.isEmpty) break;
          final chunk = base64Decode(b64);
          session.sendFrame(WaslProtocol.frameFileChunk, packChunk(id, idx, chunk));
          offset += chunk.length;
          idx++;
          task.transferredBytes = offset;
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - lastTick >= 250) {
            task.speedBps = ((offset - lastSent) * 1000.0) / (now - lastTick);
            lastTick = now;
            lastSent = offset;
            _emit();
          }
          await Future.delayed(const Duration(milliseconds: 8));
        }
      }

      if (offset >= totalBytes) {
        session.sendJson(WaslProtocol.cmdFileTransferComplete, {'id': id, 'name': fileName});
        task.status = 'completed';
        task.transferredBytes = totalBytes;
        _emit();
        return true;
      } else {
        task.status = 'failed';
        task.errorMessage = 'توقف النقل قبل اكتمال الملف';
        _emit();
        return false;
      }
    } catch (e) {
      task.status = 'failed';
      task.errorMessage = '$e';
      _emit();
      return false;
    }
  }

  /// استقبال رسائل التحكم بالنقل (Start / Complete / Cancel)
  Future<bool> handleJson(WaslSession session, Map<String, dynamic> msg) async {
    final type = msg['type']?.toString() ?? '';
    if (type == WaslProtocol.cmdFileTransferStart) {
      final id = msg['id']?.toString() ?? '';
      final name = msg['name']?.toString() ?? 'file.bin';
      final size = (msg['size'] as num?)?.toInt() ?? 0;
      if (id.isEmpty || size <= 0 || size > maxFileBytes) return true;

      final task = TransferTask(
        id: id,
        fileName: name,
        direction: 'download',
        peerRole: session.peerRole,
        peerName: session.peerName,
        totalBytes: size,
      );
      _tasks.insert(0, task);

      if (Platform.isWindows) {
        final target = await (windowsController ?? WindowsController()).prepareIncomingFilePath(name);
        if (target != null) {
          final raf = await File(target).open(mode: FileMode.write);
          _incoming[id] = _IncomingSink(task: task, raf: raf, windowsPath: target);
        }
      } else {
        final ok = await AndroidBridge.beginIncomingFile(id, name);
        if (ok) {
          _incoming[id] = _IncomingSink(task: task);
        }
      }
      _emit();
      return true;
    }

    if (type == WaslProtocol.cmdFileTransferComplete) {
      final id = msg['id']?.toString() ?? '';
      final sink = _incoming.remove(id);
      if (sink != null) {
        String? savedPath;
        if (Platform.isWindows) {
          await sink.raf?.flush();
          await sink.raf?.close();
          savedPath = sink.windowsPath;
        } else {
          savedPath = await AndroidBridge.finishIncomingFile(id);
        }
        sink.task.status = 'completed';
        sink.task.transferredBytes = sink.task.totalBytes;
        sink.task.savedPath = savedPath;
        session.sendJson(WaslProtocol.cmdFileSaved, {'name': sink.task.fileName, 'path': savedPath ?? ''});
        _emit();
        onReceivedCompleted?.call();
      }
      return true;
    }

    if (type == WaslProtocol.cmdFileTransferCancel) {
      final id = msg['id']?.toString() ?? '';
      _cancelledIds.add(id);
      await _closeIncoming(id, deletePartial: true);
      for (final t in _tasks) {
        if (t.id == id && t.status == 'active') t.status = 'cancelled';
      }
      _emit();
      return true;
    }

    return false;
  }

  /// استقبال جزء ثنائي (256KB) وكتابته مباشرة للقرص
  Future<bool> handleFrame(WaslSession session, int kind, Uint8List bytes) async {
    if (kind != WaslProtocol.frameFileChunk) return false;
    final unpacked = unpackChunk(bytes);
    if (unpacked == null) return true;
    final sink = _incoming[unpacked.id];
    if (sink == null) return true;

    if (Platform.isWindows) {
      await sink.raf?.writeFrom(unpacked.data);
    } else {
      await AndroidBridge.appendIncomingChunk(unpacked.id, base64Encode(unpacked.data));
    }
    sink.task.transferredBytes += unpacked.data.length;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - sink.lastTickMs >= 250) {
      sink.task.speedBps = ((sink.task.transferredBytes - sink.lastBytes) * 1000.0) / (now - sink.lastTickMs);
      sink.lastTickMs = now;
      sink.lastBytes = sink.task.transferredBytes;
      _emit();
    }
    return true;
  }

  Future<void> _closeIncoming(String id, {bool deletePartial = false}) async {
    final sink = _incoming.remove(id);
    if (sink == null) return;
    if (Platform.isWindows) {
      try {
        await sink.raf?.close();
        if (deletePartial && sink.windowsPath != null) {
          final f = File(sink.windowsPath!);
          if (await f.exists()) await f.delete();
        }
      } catch (_) {}
    } else {
      await AndroidBridge.cancelIncomingFile(id);
    }
  }

  Future<void> dispose() async {
    for (final id in _incoming.keys.toList()) {
      await _closeIncoming(id, deletePartial: true);
    }
    await _ctrl.close();
  }
}

