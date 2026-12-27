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
  String peerRole = 'phone'; // pc | phone | tv
  String peerOs = 'unknown'; // windows | linux | macos | android | android_tv | ios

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

/// محرك الشبكة متعدد الأجهزة Home v6.0 — يربط 3 أجهزة معاً (PC + Phone + TV) بثبات دائم
class WaslNetworkEngine {
  final WaslConfigStore config;
  final String deviceRole; // pc | phone | tv

  HttpServer? _server;
  RawDatagramSocket? _udpSocket;
  Timer? _beaconTimer;
  Timer? _pruneTimer;
  Timer? _pingTimer;
  Timer? _reconnectTimer;

  // جلسات متعددة نشطة في نفس الوقت مفتاحها deviceId
  final Map<String, WaslSession> _peers = {};
  final Set<String> _connectingIps = {};
  bool _manualDisconnect = false;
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
  final StreamController<List<WaslSession>> _peersCtrl =
      StreamController.broadcast();
  final StreamController<int> _latencyCtrl = StreamController.broadcast();

  Stream<List<DiscoveredDevice>> get discoveredDevices => _devicesCtrl.stream;
  Stream<String> get logs => _logCtrl.stream;
  Stream<bool> get connectionState => _connectionCtrl.stream;
  Stream<List<WaslSession>> get connectedPeersStream => _peersCtrl.stream;
  Stream<int> get latencyMs => _latencyCtrl.stream;

  bool get isServerRunning => _server != null;
  List<WaslSession> get connectedPeers => _peers.values
      .where((s) => s.authenticated && s.socket.readyState == WebSocket.open)
      .toList();

  bool get hasConnectedPeer => connectedPeers.isNotEmpty;
  bool isRoleConnected(String role) => connectedPeers.any((s) => s.peerRole == role);

  WaslSession? sessionForRole(String role) {
    for (final s in connectedPeers) {
      if (s.peerRole == role) return s;
    }
    return null;
  }

  WaslSession? get currentSession => connectedPeers.isNotEmpty ? connectedPeers.first : null;
  String get peerName => currentSession?.peerName ?? config.trustedPeerName ?? '';

  JsonCommandHandler? onCommand;
  BinaryFrameHandler? onFrame;

  WaslNetworkEngine({required this.config, required this.deviceRole});

  void _emitPeers() {
    final active = connectedPeers;
    if (!_peersCtrl.isClosed) _peersCtrl.add(active);
    if (!_connectionCtrl.isClosed) _connectionCtrl.add(active.isNotEmpty);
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
    try {
      _server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        port,
        shared: true,
      );
      _log('الخادم نشط على المنفذ $port');
    } catch (e) {
      _log('تعذر فتح المنفذ $port: $e');
      return;
    }

    _server!.listen((HttpRequest request) async {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response
          ..statusCode = HttpStatus.ok
          ..write('WaslLink Home v6.0 Node ($deviceRole)')
          ..close();
        return;
      }

      final remoteIp = request.connectionInfo?.remoteAddress.address ?? 'unknown';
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
                final peerId = msg['device_id']?.toString() ?? remoteIp;
                final peerName = msg['device_name']?.toString() ?? 'جهاز متصل';
                final peerRole = msg['role']?.toString() ?? 'phone';

                final lockExp = _lockedUntil[remoteIp];
                if (lockExp != null && DateTime.now().isBefore(lockExp)) {
                  session.sendJson(WaslProtocol.cmdAuthFail, {'reason': 'locked_rate_limit'});
                  await session.close();
                  return;
                }

                final knownToken = config.savedPeers[peerRole]?['token'] ?? config.trustedPeerToken;
                final validByPin = pin.isNotEmpty && _constTimeEquals(pin, config.fixedPin);
                final validByTrust = token.isNotEmpty &&
                    ((config.trustedPeerToken != null && _constTimeEquals(token, config.trustedPeerToken!)) ||
                        (knownToken != null && _constTimeEquals(token, knownToken)));

                if (validByPin || validByTrust) {
                  _failedAuthCount.remove(remoteIp);
                  _lockedUntil.remove(remoteIp);
                  session.authenticated = true;
                  session.peerId = peerId;
                  session.peerName = peerName;
                  session.peerRole = peerRole;

                  final old = _peers[peerId];
                  if (old != null && old != session) await old.close();
                  _peers[peerId] = session;

                  final issuedToken = config.ensureTrustedToken();
                  config.rememberPeer(
                    role: peerRole,
                    id: peerId,
                    name: peerName,
                    ip: remoteIp,
                    token: issuedToken,
                  );
                  await config.save();

                  session.sendJson(WaslProtocol.cmdAuthOk, {
                    'device_id': config.deviceId,
                    'device_name': config.deviceName,
                    'role': deviceRole,
        'os': deviceRole == 'tv' ? 'android_tv' : Platform.operatingSystem,
                    'trust_token': issuedToken,
                  });
                  _emitPeers();
                  _startPingLoop();
                  _log('متصل: $peerName ($peerRole)');
                } else {
                  final fails = (_failedAuthCount[remoteIp] ?? 0) + 1;
                  _failedAuthCount[remoteIp] = fails;
                  if (fails >= 5) {
                    _lockedUntil[remoteIp] = DateTime.now().add(const Duration(seconds: 60));
                  }
                  session.sendJson(WaslProtocol.cmdAuthFail, {'reason': 'رمز PIN غير صحيح'});
                  await session.close();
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
            final unpacked = WaslProtocol.unpackFrame(Uint8List.fromList(data));
            if (unpacked != null && onFrame != null) {
              onFrame!(unpacked.kind, unpacked.bytes, session);
            }
          }
        },
        onDone: () {
          if (_peers[session.peerId] == session) {
            _peers.remove(session.peerId);
            _emitPeers();
          }
        },
        onError: (_) {
          if (_peers[session.peerId] == session) {
            _peers.remove(session.peerId);
            _emitPeers();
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

              // إعادة ربط تلقائي لأي جهاز محفوظ (هاتف أو تلفاز أو كمبيوتر) بمجرد ظهوره
              if (config.autoReconnect && !_manualDisconnect && !isRoleConnected(role)) {
                final saved = config.savedPeers[role];
                if (saved != null && saved['id'] == devId && (saved['token'] ?? '').isNotEmpty) {
                  connectToPeer(ip: ip, pin: '', roleHint: role, silent: true);
                }
              }
            }
          }
        });
      } catch (_) {}
    }

    _pruneTimer ??= Timer.periodic(const Duration(seconds: 8), (_) => _emitDiscovered());

    if (advertiseSelf && _beaconTimer == null) {
      _beaconTimer = Timer.periodic(const Duration(seconds: 2), (_) => _sendBeacon());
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
    _discovered.removeWhere((_, d) => now.difference(d.lastSeen).inSeconds > 15);
    if (!_devicesCtrl.isClosed) _devicesCtrl.add(_discovered.values.toList());
  }

  void _startPingLoop() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      final first = currentSession;
      if (first != null) {
        _lastPingSentMs = DateTime.now().millisecondsSinceEpoch;
        first.sendJson(WaslProtocol.cmdPing);
      }
    });
  }

  void _scheduleAutoReconnect() {
    if (_manualDisconnect || !config.autoReconnect) return;
    _reconnectTimer ??= Timer.periodic(const Duration(seconds: 6), (_) {
      if (_manualDisconnect) return;
      for (final entry in config.savedPeers.entries) {
        final role = entry.key;
        final ip = entry.value['ip'] ?? '';
        final tok = entry.value['token'] ?? '';
        if (!isRoleConnected(role) && ip.isNotEmpty && tok.isNotEmpty) {
          connectToPeer(ip: ip, pin: '', roleHint: role, silent: true);
        }
      }
    });
  }

  Future<void> autoConnectSavedPeer() async {
    if (!config.autoReconnect) return;
    _manualDisconnect = false;
    for (final entry in config.savedPeers.entries) {
      final ip = entry.value['ip'] ?? '';
      final tok = entry.value['token'] ?? '';
      if (ip.isNotEmpty && tok.isNotEmpty) {
        unawaited(connectToPeer(ip: ip, pin: '', roleHint: entry.key, silent: true));
      }
    }
    _scheduleAutoReconnect();
  }

  Future<bool> connectToPeer({
    required String ip,
    required String pin,
    String? roleHint,
    int port = WaslProtocol.controlPort,
    bool silent = false,
  }) async {
    final cleanIp = ip.trim();
    if (cleanIp.isEmpty || _connectingIps.contains(cleanIp)) return false;
    _connectingIps.add(cleanIp);
    _manualDisconnect = false;
    final completer = Completer<bool>();

    try {
      final ws = await WebSocket.connect('ws://$cleanIp:$port')
          .timeout(const Duration(seconds: 5));
      ws.pingInterval = const Duration(seconds: 6);
      final session = WaslSession(ws, cleanIp);

      ws.listen(
        (dynamic data) async {
          if (data is String) {
            final msg = WaslProtocol.decode(data);
            if (msg == null) return;
            final type = msg['type'] as String? ?? '';

            if (type == WaslProtocol.cmdAuthOk) {
              session.authenticated = true;
              session.peerId = msg['device_id']?.toString() ?? cleanIp;
              session.peerName = msg['device_name']?.toString() ?? 'جهاز متصل';
              session.peerRole = msg['role']?.toString() ?? roleHint ?? 'phone';

              final old = _peers[session.peerId];
              if (old != null && old != session) await old.close();
              _peers[session.peerId] = session;

              final tok = msg['trust_token']?.toString() ?? config.trustedPeerToken ?? '';
              config.rememberPeer(
                role: session.peerRole,
                id: session.peerId,
                name: session.peerName,
                ip: cleanIp,
                token: tok,
              );
              await config.save();

              _emitPeers();
              _startPingLoop();
              if (!completer.isCompleted) completer.complete(true);
              return;
            }
            if (type == WaslProtocol.cmdAuthFail) {
              if (!completer.isCompleted) completer.complete(false);
              await session.close();
              return;
            }
            if (type == WaslProtocol.cmdPong) {
              if (_lastPingSentMs > 0 && !_latencyCtrl.isClosed) {
                final diff = DateTime.now().millisecondsSinceEpoch - _lastPingSentMs;
                _latencyCtrl.add(diff.clamp(1, 9999));
              }
              return;
            }
            if (onCommand != null) await onCommand!(msg, session);
          } else if (data is List<int>) {
            if (data.length > _maxBinaryFrameBytes) return;
            final unpacked = WaslProtocol.unpackFrame(Uint8List.fromList(data));
            if (unpacked != null && onFrame != null) {
              onFrame!(unpacked.kind, unpacked.bytes, session);
            }
          }
        },
        onDone: () {
          if (_peers[session.peerId] == session) {
            _peers.remove(session.peerId);
            _emitPeers();
            if (!_manualDisconnect) _scheduleAutoReconnect();
          }
          if (!completer.isCompleted) completer.complete(false);
        },
        onError: (_) {
          if (_peers[session.peerId] == session) {
            _peers.remove(session.peerId);
            _emitPeers();
            if (!_manualDisconnect) _scheduleAutoReconnect();
          }
          if (!completer.isCompleted) completer.complete(false);
        },
      );

      String trustToken = config.trustedPeerToken ?? '';
      if (roleHint != null) {
        final savedPeer = config.savedPeers[roleHint];
        trustToken = savedPeer?['token']?.toString() ?? trustToken;
      }

      session.sendJson(WaslProtocol.cmdAuth, {
        'pin': pin.trim(),
        'trust_token': trustToken,
        'device_id': config.deviceId,
        'device_name': config.deviceName,
        'role': deviceRole,
        'os': deviceRole == 'tv' ? 'android_tv' : Platform.operatingSystem,
      });

      final ok = await completer.future
          .timeout(const Duration(seconds: 5), onTimeout: () => false);
      _connectingIps.remove(cleanIp);
      return ok;
    } catch (_) {
      _connectingIps.remove(cleanIp);
      return false;
    }
  }

  /// إرسال أمر لجهاز محدد حسب دوره ('phone' | 'tv' | 'pc')، أو الأول المتاح إذا لم يُحدد
  bool sendToRole(String role, String type, [Map<String, dynamic>? data]) {
    final s = sessionForRole(role);
    if (s == null) return false;
    s.sendJson(type, data);
    return true;
  }

  void sendFrameToRole(String role, int frameKind, Uint8List payload) {
    sessionForRole(role)?.sendFrame(frameKind, payload);
  }

  void broadcastCommand(String type, [Map<String, dynamic>? data]) {
    for (final s in connectedPeers) {
      s.sendJson(type, data);
    }
  }

  void sendCommand(String type, [Map<String, dynamic>? data]) {
    final target = currentSession;
    target?.sendJson(type, data);
  }

  void sendFrame(int frameKind, Uint8List payload) {
    for (final s in connectedPeers) {
      s.sendFrame(frameKind, payload);
    }
  }

  Future<void> forgetPeer(String role) async {
    config.savedPeers.remove(role);
    await config.save();
    for (final s in connectedPeers.where((p) => p.peerRole == role).toList()) {
      _peers.remove(s.peerId);
      await s.close();
    }
    _emitPeers();
  }

  Future<void> disconnectAll({bool manual = true}) async {
    if (manual) {
      _manualDisconnect = true;
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
    }
    _pingTimer?.cancel();
    for (final s in _peers.values.toList()) {
      await s.close();
    }
    _peers.clear();
    _emitPeers();
  }

  Future<void> stopServer() async {
    _beaconTimer?.cancel();
    _beaconTimer = null;
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> dispose() async {
    _pruneTimer?.cancel();
    _reconnectTimer?.cancel();
    await disconnectAll(manual: true);
    await stopServer();
    _udpSocket?.close();
    _udpSocket = null;
    await _devicesCtrl.close();
    await _logCtrl.close();
    await _connectionCtrl.close();
    await _peersCtrl.close();
    await _latencyCtrl.close();
  }
}
