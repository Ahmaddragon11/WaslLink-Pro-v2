import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'config_store.dart';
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
  String peerId = '';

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

/// محرك الشبكة الدائم v4.0 — ربط مستمر لأيام وأسابيع مع تحديث تلقائي للـ IP عبر UDP
class WaslNetworkEngine {
  final WaslConfigStore config;
  final String deviceRole;

  HttpServer? _server;
  RawDatagramSocket? _udpSocket;
  Timer? _beaconTimer;
  Timer? _pruneTimer;
  Timer? _pingTimer;
  Timer? _reconnectTimer;

  WaslSession? _activeClientSession;
  WaslSession? _connectedServerSession;

  String? _targetIp;
  String? _targetPin;
  bool _manualDisconnect = false;
  bool _connectingNow = false;
  int _lastPingSentMs = 0;
  static const int _maxBinaryFrameBytes = 20 * 1024 * 1024;
  final Map<String, int> _failedAuthCount = {};
  final Map<String, DateTime> _lockedUntil = {};

  bool _constTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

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

  String get peerName =>
      currentSession?.peerName ?? config.trustedPeerName ?? '';

  JsonCommandHandler? onCommand;
  BinaryFrameHandler? onFrame;

  WaslNetworkEngine({required this.config, required this.deviceRole});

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
    _log('الخادم الدائم نشط على المنفذ $port (الرمز: ${config.fixedPin})');

    _server!.listen((HttpRequest request) async {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response
          ..statusCode = HttpStatus.ok
          ..write('WaslLink Apex v4.0 Persistent Node')
          ..close();
        return;
      }

      final remoteIp =
          request.connectionInfo?.remoteAddress.address ?? 'unknown';
      final ws = await WebSocketTransformer.upgrade(request);
      ws.pingInterval = const Duration(seconds: 6);
      final session = WaslSession(ws, remoteIp);

      ws.listen(
        (dynamic data) async {
          if (data is String) {
            final msg = WaslProtocol.decode(data);
            if (msg == null) return;
            final type = msg['type'] as String? ?? '';

            if (!session.authenticated) {
              if (type == WaslProtocol.cmdAuth) {
                final pin = msg['pin']?.toString() ?? '';
                final token = msg['trust_token']?.toString() ?? '';
                final peerId = msg['device_id']?.toString() ?? '';
                final peerName = msg['device_name']?.toString() ?? 'جهاز متصل';

                final lockExp = _lockedUntil[remoteIp];
                if (lockExp != null && DateTime.now().isBefore(lockExp)) {
                  session.sendJson(WaslProtocol.cmdAuthFail, {'reason': 'locked_rate_limit'});
                  await session.close();
                  return;
                }
                final validByPin = pin.isNotEmpty && _constTimeEquals(pin, config.fixedPin);
                final validByTrust = token.isNotEmpty &&
                    config.trustedPeerToken != null &&
                    _constTimeEquals(token, config.trustedPeerToken!);

                if (validByPin || validByTrust) {
                  _failedAuthCount.remove(remoteIp);
                  _lockedUntil.remove(remoteIp);
                  session.authenticated = true;
                  session.peerName = peerName;
                  session.peerId = peerId;
                  await _activeClientSession?.close();
                  _activeClientSession = session;

                  final issuedToken = config.ensureTrustedToken();
                  config.trustedPeerId = peerId;
                  config.trustedPeerName = peerName;
                  config.trustedPeerIp = remoteIp;
                  await config.save();

                  session.sendJson(WaslProtocol.cmdAuthOk, {
                    'device_id': config.deviceId,
                    'device_name': config.deviceName,
                    'role': deviceRole,
                    'trust_token': issuedToken,
                  });
                  _connectionCtrl.add(true);
                  _log(validByTrust
                      ? 'إعادة ربط تلقائي دائم مع $peerName ($remoteIp)'
                      : 'تم توثيق الربط الدائم مع $peerName ($remoteIp)');
                } else {
                  final fails = (_failedAuthCount[remoteIp] ?? 0) + 1;
                  _failedAuthCount[remoteIp] = fails;
                  if (fails >= 5) {
                    _lockedUntil[remoteIp] = DateTime.now().add(const Duration(seconds: 60));
                  }
                  session.sendJson(WaslProtocol.cmdAuthFail,
                      {'reason': 'رمز PIN أو مفتاح الثقة غير صحيح'});
                  await session.close();
                  _log('تم رفض اتصال غير مصرح به من $remoteIp');
                }
              }
              return;
            }

            if (type == WaslProtocol.cmdPing) {
              session.sendJson(WaslProtocol.cmdPong, {'echo': msg['ts']});
              return;
            }
            if (onCommand != null) await onCommand!(msg, session);
          } else if (data is List<int> && session.authenticated) {
            if (data.length > _maxBinaryFrameBytes) return;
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
            _log('انقطع الاتصال مؤقتاً مع ${session.peerName}');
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
            if (parts.length >= 5 && parts[0] == WaslProtocol.discoveryMagic) {
              final devId = parts[1];
              final name = parts[2];
              final role = parts[3];
              final port = int.tryParse(parts[4]) ?? WaslProtocol.controlPort;
              if (devId == config.deviceId) return;
              final ip = dg.address.address;
              _discovered[devId] = DiscoveredDevice(
                deviceId: devId,
                name: name,
                role: role,
                ip: ip,
                port: port,
                lastSeen: DateTime.now(),
              );
              _emitDiscovered();

              if (config.autoReconnect &&
                  !_manualDisconnect &&
                  !isServerRunning &&
                  !isConnectedAsClient &&
                  config.trustedPeerId != null &&
                  devId == config.trustedPeerId) {
                if (_targetIp != ip) {
                  _targetIp = ip;
                  config.trustedPeerIp = ip;
                  config.save();
                  _log('تم رصد الجهاز الموثّق ($name) على IP جديد: $ip');
                }
                _attemptSilentReconnect();
              }
            }
          }
        });
      } catch (_) {}
    }

    _pruneTimer ??= Timer.periodic(const Duration(seconds: 8), (_) {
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
        '${WaslProtocol.discoveryMagic}|${config.deviceId}|${config.deviceName}|$deviceRole|${WaslProtocol.controlPort}');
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
        .removeWhere((_, d) => now.difference(d.lastSeen).inSeconds > 15);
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

  void _scheduleAutoReconnect() {
    if (_manualDisconnect || !config.autoReconnect || isServerRunning) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (isConnectedAsClient || _manualDisconnect || isServerRunning) {
        _reconnectTimer?.cancel();
        return;
      }
      _attemptSilentReconnect();
    });
  }

  Future<void> _attemptSilentReconnect() async {
    if (_connectingNow || isConnectedAsClient || _manualDisconnect) return;
    final ip = _targetIp ?? config.trustedPeerIp;
    if (ip == null || ip.isEmpty) return;
    if ((_targetPin == null || _targetPin!.isEmpty) &&
        (config.trustedPeerToken == null || config.trustedPeerToken!.isEmpty)) {
      return;
    }
    await connectToPeer(ip: ip, pin: _targetPin ?? '', silent: true);
  }

  Future<void> autoConnectSavedPeer() async {
    if (!config.autoReconnect) return;
    if (config.trustedPeerIp != null && config.trustedPeerToken != null) {
      _manualDisconnect = false;
      _targetIp = config.trustedPeerIp;
      final ok = await connectToPeer(
        ip: config.trustedPeerIp!,
        pin: '',
        silent: true,
      );
      if (!ok) _scheduleAutoReconnect();
    }
  }

  Future<bool> connectToPeer({
    required String ip,
    required String pin,
    int port = WaslProtocol.controlPort,
    bool silent = false,
  }) async {
    if (_connectingNow) return false;
    _connectingNow = true;
    _manualDisconnect = false;
    _targetIp = ip;
    if (pin.trim().isNotEmpty) _targetPin = pin.trim();

    await _closeClientOnly();
    final completer = Completer<bool>();

    try {
      if (!silent) _log('جاري الربط الدائم مع $ip:$port ...');
      final ws = await WebSocket.connect('ws://$ip:$port')
          .timeout(const Duration(seconds: 5));
      ws.pingInterval = const Duration(seconds: 6);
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
              session.peerId = msg['device_id']?.toString() ?? '';
              _connectedServerSession = session;
              _reconnectTimer?.cancel();

              config.trustedPeerId = session.peerId;
              config.trustedPeerName = session.peerName;
              config.trustedPeerIp = ip;
              if (msg['trust_token'] != null) {
                config.trustedPeerToken = msg['trust_token'].toString();
              }
              await config.save();

              _connectionCtrl.add(true);
              _startPingLoop();
              _log('متصل بشكل دائم مع ${session.peerName} ($ip)');
              if (!completer.isCompleted) completer.complete(true);
              return;
            }
            if (type == WaslProtocol.cmdAuthFail) {
              if (!silent) _log('فشل التحقق: ${msg['reason'] ?? 'رمز خاطئ'}');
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
            if (onCommand != null) await onCommand!(msg, session);
          } else if (data is List<int>) {
            if (data.length > _maxBinaryFrameBytes) return;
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
            if (!_manualDisconnect) {
              _log('انقطع الاتصال — جاري إعادة الربط التلقائي...');
              _scheduleAutoReconnect();
            }
          }
          if (!completer.isCompleted) completer.complete(false);
        },
        onError: (_) {
          if (_connectedServerSession == session) {
            _pingTimer?.cancel();
            _connectedServerSession = null;
            _connectionCtrl.add(false);
            if (!_manualDisconnect) _scheduleAutoReconnect();
          }
          if (!completer.isCompleted) completer.complete(false);
        },
      );

      session.sendJson(WaslProtocol.cmdAuth, {
        'pin': pin.trim(),
        'trust_token': config.trustedPeerToken ?? '',
        'device_id': config.deviceId,
        'device_name': config.deviceName,
        'role': deviceRole,
      });

      final ok = await completer.future
          .timeout(const Duration(seconds: 5), onTimeout: () => false);
      _connectingNow = false;
      if (!ok && !_manualDisconnect) _scheduleAutoReconnect();
      return ok;
    } catch (_) {
      _connectingNow = false;
      if (!_manualDisconnect) _scheduleAutoReconnect();
      return false;
    }
  }

  void sendCommand(String type, [Map<String, dynamic>? data]) {
    currentSession?.sendJson(type, data);
  }

  void sendFrame(int frameKind, Uint8List payload) {
    currentSession?.sendFrame(frameKind, payload);
  }

  Future<void> _closeClientOnly() async {
    _pingTimer?.cancel();
    await _connectedServerSession?.close();
    _connectedServerSession = null;
  }

  Future<void> disconnectClient({bool manual = true}) async {
    if (manual) {
      _manualDisconnect = true;
      _reconnectTimer?.cancel();
    }
    await _closeClientOnly();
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
    _reconnectTimer?.cancel();
    await disconnectClient(manual: true);
    await stopServer();
    _udpSocket?.close();
    _udpSocket = null;
    await _devicesCtrl.close();
    await _logCtrl.close();
    await _connectionCtrl.close();
    await _latencyCtrl.close();
  }
}
