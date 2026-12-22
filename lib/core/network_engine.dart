import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'protocol.dart';

typedef JsonCommandHandler = Future<void> Function(
    Map<String, dynamic> msg, WaslSession session);
typedef BinaryFrameHandler = void Function(
    int frameKind, Uint8List payload, WaslSession session);

class WaslSession {
  final WebSocket socket;
  final String remoteIp;
  bool authenticated = false;
  String peerName = 'جهاز متصل';

  WaslSession(this.socket, this.remoteIp);

  void sendJson(String type, [Map<String, dynamic>? data]) {
    if (socket.readyState == WebSocket.open) {
      socket.add(WaslProtocol.encode(type, data));
    }
  }

  void sendFrame(int frameKind, Uint8List payload) {
    if (socket.readyState == WebSocket.open) {
      socket.add(WaslProtocol.packFrame(frameKind, payload));
    }
  }

  Future<void> close() async {
    try {
      await socket.close();
    } catch (_) {}
  }
}

/// محرك الشبكة المحلي v2.0: اكتشاف تلقائي UDP + نبض قياس زمن الاستجابة (ms) + حماية PIN
class WaslNetworkEngine {
  HttpServer? _server;
  RawDatagramSocket? _udpSocket;
  Timer? _beaconTimer;
  Timer? _pruneTimer;
  Timer? _pingTimer;

  WaslSession? _activeClientSession;
  WaslSession? _connectedServerSession;

  String pinCode = _generatePin();
  String deviceName;
  String deviceRole;
  int _lastPingSentMs = 0;

  final Map<String, DiscoveredDevice> _discovered = {};
  final StreamController<List<DiscoveredDevice>> _devicesCtrl =
      StreamController.broadcast();
  final StreamController<String> _logCtrl = StreamController.broadcast();
  final StreamController<bool> _connectionCtrl = StreamController.broadcast();
  final StreamController<int> _latencyCtrl = StreamController.broadcast();

  Stream<List<DiscoveredDevice>> get discoveredDevices => _devicesCtrl.stream;
  Stream<String> get logs => _logCtrl.stream;
  Stream<bool> get connectionState => _connectionCtrl.stream;
  Stream<int> get latencyMs => _latencyCtrl.stream;

  bool get isServerRunning => _server != null;
  bool get isConnectedAsClient =>
      _connectedServerSession != null &&
      _connectedServerSession!.socket.readyState == WebSocket.open;
  bool get hasConnectedPeer =>
      (_activeClientSession != null && _activeClientSession!.authenticated) ||
      isConnectedAsClient;

  WaslSession? get currentSession =>
      _connectedServerSession ?? _activeClientSession;

  String get peerName => currentSession?.peerName ?? '';

  JsonCommandHandler? onCommand;
  BinaryFrameHandler? onFrame;

  WaslNetworkEngine({
    required this.deviceName,
    required this.deviceRole,
  });

  static String _generatePin() {
    final rng = Random.secure();
    return (100000 + rng.nextInt(900000)).toString();
  }

  void regeneratePin() {
    pinCode = _generatePin();
  }

  void _log(String msg) {
    final now = DateTime.now();
    final t =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    if (!_logCtrl.isClosed) _logCtrl.add('[$t] $msg');
  }

  Future<List<String>> getLocalIps() async {
    final ips = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !addr.address.startsWith('169.254.')) {
            ips.add(addr.address);
          }
        }
      }
    } catch (_) {}
    return ips;
  }

  Future<void> startServer({int port = WaslProtocol.controlPort}) async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _log('تم تشغيل الخادم المحلي على المنفذ $port (الرمز: $pinCode)');

    _server!.listen((HttpRequest request) async {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response
          ..statusCode = HttpStatus.ok
          ..write('WaslLink Pro v2.0 Local Node')
          ..close();
        return;
      }

      final remoteIp =
          request.connectionInfo?.remoteAddress.address ?? 'unknown';
      final ws = await WebSocketTransformer.upgrade(request);
      final session = WaslSession(ws, remoteIp);
      _log('طلب اتصال وارد من $remoteIp');

      ws.listen(
        (dynamic data) async {
          if (data is String) {
            final msg = WaslProtocol.decode(data);
            if (msg == null) return;
            final type = msg['type'] as String? ?? '';

            if (!session.authenticated) {
              if (type == WaslProtocol.cmdAuth &&
                  msg['pin']?.toString() == pinCode) {
                session.authenticated = true;
                session.peerName =
                    msg['device_name']?.toString() ?? 'جهاز متصل';
                await _activeClientSession?.close();
                _activeClientSession = session;
                session.sendJson(WaslProtocol.cmdAuthOk, {
                  'device_name': deviceName,
                  'role': deviceRole,
                });
                _connectionCtrl.add(true);
                _log('تمت المصادقة مع ${session.peerName} ($remoteIp)');
              } else {
                session.sendJson(
                    WaslProtocol.cmdAuthFail, {'reason': 'رمز PIN غير صحيح'});
                await session.close();
                _log('تم رفض اتصال من $remoteIp بسبب خطأ في رمز PIN');
              }
              return;
            }

            if (type == WaslProtocol.cmdPing) {
              session.sendJson(WaslProtocol.cmdPong, {'echo': msg['ts']});
              return;
            }
            if (onCommand != null) {
              await onCommand!(msg, session);
            }
          } else if (data is List<int> && session.authenticated) {
            final unpacked =
                WaslProtocol.unpackFrame(Uint8List.fromList(data));
            if (unpacked != null && onFrame != null) {
              onFrame!(unpacked.kind, unpacked.bytes, session);
            }
          }
        },
        onDone: () {
          if (_activeClientSession == session) {
            _activeClientSession = null;
            _connectionCtrl.add(false);
            _log('انقطع الاتصال مع ${session.peerName}');
          }
        },
        onError: (_) {
          if (_activeClientSession == session) {
            _activeClientSession = null;
            _connectionCtrl.add(false);
          }
        },
      );
    });

    await startDiscovery(advertiseSelf: true);
  }

  Future<void> startDiscovery({bool advertiseSelf = false}) async {
    if (_udpSocket == null) {
      try {
        _udpSocket = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          WaslProtocol.discoveryPort,
          reuseAddress: true,
        );
        _udpSocket!.broadcastEnabled = true;
        _udpSocket!.listen((event) {
          if (event == RawSocketEvent.read) {
            final dg = _udpSocket!.receive();
            if (dg == null) return;
            final text = utf8.decode(dg.data, allowMalformed: true);
            final parts = text.split('|');
            if (parts.length >= 4 && parts[0] == WaslProtocol.discoveryMagic) {
              final name = parts[1];
              final role = parts[2];
              final port = int.tryParse(parts[3]) ?? WaslProtocol.controlPort;
              if (name == deviceName && role == deviceRole) return;
              final ip = dg.address.address;
              _discovered[ip] = DiscoveredDevice(
                name: name,
                role: role,
                ip: ip,
                port: port,
                lastSeen: DateTime.now(),
              );
              _emitDiscovered();
            }
          }
        });
      } catch (_) {
        _log('ملاحظة: تعذّر فتح منفذ الاكتشاف التلقائي، استخدم عنوان IP مباشرة.');
      }
    }

    _pruneTimer ??= Timer.periodic(const Duration(seconds: 6), (_) {
      _emitDiscovered();
    });

    if (advertiseSelf && _beaconTimer == null) {
      _beaconTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        _sendBeacon();
      });
      _sendBeacon();
    }
  }

  void _sendBeacon() {
    if (_udpSocket == null) return;
    final payload = utf8.encode(
        '${WaslProtocol.discoveryMagic}|$deviceName|$deviceRole|${WaslProtocol.controlPort}');
    try {
      _udpSocket!.send(
        payload,
        InternetAddress('255.255.255.255'),
        WaslProtocol.discoveryPort,
      );
    } catch (_) {}
  }

  void _emitDiscovered() {
    final now = DateTime.now();
    _discovered
        .removeWhere((_, d) => now.difference(d.lastSeen).inSeconds > 12);
    if (!_devicesCtrl.isClosed) {
      _devicesCtrl.add(_discovered.values.toList());
    }
  }

  void _startPingLoop() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (isConnectedAsClient) {
        _lastPingSentMs = DateTime.now().millisecondsSinceEpoch;
        _connectedServerSession?.sendJson(WaslProtocol.cmdPing);
      }
    });
  }

  Future<bool> connectToPeer({
    required String ip,
    required String pin,
    int port = WaslProtocol.controlPort,
  }) async {
    await disconnectClient();
    final completer = Completer<bool>();

    try {
      _log('جاري الاتصال بـ $ip:$port ...');
      final ws = await WebSocket.connect('ws://$ip:$port')
          .timeout(const Duration(seconds: 6));
      final session = WaslSession(ws, ip);

      ws.listen(
        (dynamic data) async {
          if (data is String) {
            final msg = WaslProtocol.decode(data);
            if (msg == null) return;
            final type = msg['type'] as String? ?? '';

            if (type == WaslProtocol.cmdAuthOk) {
              session.authenticated = true;
              session.peerName =
                  msg['device_name']?.toString() ?? 'جهاز متصل';
              _connectedServerSession = session;
              _connectionCtrl.add(true);
              _startPingLoop();
              _log('تم الاتصال بنجاح بـ ${session.peerName}');
              if (!completer.isCompleted) completer.complete(true);
              return;
            }
            if (type == WaslProtocol.cmdAuthFail) {
              _log('فشل الاتصال: ${msg['reason'] ?? 'رمز غير صحيح'}');
              if (!completer.isCompleted) completer.complete(false);
              await session.close();
              return;
            }
            if (type == WaslProtocol.cmdPong) {
              if (_lastPingSentMs > 0 && !_latencyCtrl.isClosed) {
                final diff =
                    DateTime.now().millisecondsSinceEpoch - _lastPingSentMs;
                _latencyCtrl.add(diff.clamp(1, 9999));
              }
              return;
            }
            if (onCommand != null) {
              await onCommand!(msg, session);
            }
          } else if (data is List<int>) {
            final unpacked =
                WaslProtocol.unpackFrame(Uint8List.fromList(data));
            if (unpacked != null && onFrame != null) {
              onFrame!(unpacked.kind, unpacked.bytes, session);
            }
          }
        },
        onDone: () {
          if (_connectedServerSession == session) {
            _pingTimer?.cancel();
            _connectedServerSession = null;
            _connectionCtrl.add(false);
            _log('انتهى الاتصال مع الجهاز الآخر');
          }
          if (!completer.isCompleted) completer.complete(false);
        },
        onError: (_) {
          if (_connectedServerSession == session) {
            _pingTimer?.cancel();
            _connectedServerSession = null;
            _connectionCtrl.add(false);
          }
          if (!completer.isCompleted) completer.complete(false);
        },
      );

      session.sendJson(WaslProtocol.cmdAuth, {
        'pin': pin.trim(),
        'device_name': deviceName,
        'role': deviceRole,
      });

      return await completer.future
          .timeout(const Duration(seconds: 6), onTimeout: () => false);
    } catch (_) {
      _log('تعذّر الوصول إلى $ip:$port — تأكد أن الجهازين على نفس الشبكة أو نقطة الاتصال.');
      return false;
    }
  }

  void sendCommand(String type, [Map<String, dynamic>? data]) {
    currentSession?.sendJson(type, data);
  }

  void sendFrame(int frameKind, Uint8List payload) {
    currentSession?.sendFrame(frameKind, payload);
  }

  Future<void> disconnectClient() async {
    _pingTimer?.cancel();
    await _connectedServerSession?.close();
    _connectedServerSession = null;
    _connectionCtrl.add(false);
  }

  Future<void> stopServer() async {
    _beaconTimer?.cancel();
    _beaconTimer = null;
    await _activeClientSession?.close();
    _activeClientSession = null;
    await _server?.close(force: true);
    _server = null;
    _connectionCtrl.add(false);
  }

  Future<void> dispose() async {
    _pruneTimer?.cancel();
    await disconnectClient();
    await stopServer();
    _udpSocket?.close();
    _udpSocket = null;
    await _devicesCtrl.close();
    await _logCtrl.close();
    await _connectionCtrl.close();
    await _latencyCtrl.close();
  }
}
