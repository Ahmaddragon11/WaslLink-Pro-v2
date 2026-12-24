import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/config_store.dart';
import '../core/network_engine.dart';
import '../core/protocol.dart';
import '../platform/android_bridge.dart';
import 'theme.dart';

class TvDashboard extends StatefulWidget {
  final WaslConfigStore config;
  final VoidCallback onConfigChanged;

  const TvDashboard({
    super.key,
    required this.config,
    required this.onConfigChanged,
  });

  @override
  State<TvDashboard> createState() => _TvDashboardState();
}

class _TvDashboardState extends State<TvDashboard> with WidgetsBindingObserver {
  late final WaslNetworkEngine _net;
  final List<StreamSubscription<dynamic>> _subs = [];

  List<String> _ips = [];
  List<WaslSession> _peers = [];
  Map<String, dynamic> _perms = {};
  String _lastBanner = '';
  String _incomingFile = 'file.bin';

  // استقبال البث المباشر بملء الشاشة من الهاتف أو الكمبيوتر
  Uint8List? _mirrorFrame;
  String _mirrorSource = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _net = WaslNetworkEngine(config: widget.config, deviceRole: 'tv');
    _net.onCommand = _handleCommand;
    _net.onFrame = _handleFrame;

    _subs.add(_net.connectedPeersStream.listen((p) {
      if (mounted) setState(() => _peers = p);
    }));
    _subs.add(AndroidBridge.liveFrames.listen((bytes) {
      if (_net.hasConnectedPeer) {
        _net.sendFrame(WaslProtocol.frameTvLive, bytes);
      }
    }));
    _subs.add(AndroidBridge.nativeEvents.listen((ev) {
      final t = ev['type']?.toString() ?? '';
      if (t == 'screen_capture_state') {
        _refreshPerms();
      } else if (t == 'banner_ack') {
        _net.broadcastCommand(WaslProtocol.cmdPhoneBannerAck, ev);
      }
    }));

    _boot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshPerms();
  }

  Future<void> _boot() async {
    await AndroidBridge.setPersistentBackground(true);
    await _net.startServer();
    final ips = await _net.getLocalIps();
    await _refreshPerms();
    if (mounted) setState(() => _ips = ips);
  }

  Future<void> _refreshPerms() async {
    final p = await AndroidBridge.checkPermissions();
    if (mounted) setState(() => _perms = p);
  }

  Future<void> _handleCommand(Map<String, dynamic> msg, WaslSession session) async {
    final type = msg['type']?.toString() ?? '';
    switch (type) {
      case WaslProtocol.cmdDeepDiagnostics:
      case WaslProtocol.cmdStatus:
        session.sendJson(WaslProtocol.cmdDeepDiagnosticsResponse, {'data': await AndroidBridge.getDeepDiagnostics()});
        break;
      case WaslProtocol.cmdTvRemoteKey:
        await AndroidBridge.tvRemoteKey(msg['key']?.toString() ?? '');
        break;
      case WaslProtocol.cmdTvMirrorClose:
        if (mounted) setState(() { _mirrorFrame = null; _mirrorSource = ''; });
        break;
      case WaslProtocol.cmdTvOpenUrl:
      case WaslProtocol.cmdPhoneOpenUrl:
        await AndroidBridge.openUrl(msg['url']?.toString() ?? '');
        break;
      case WaslProtocol.cmdTvNotify:
      case WaslProtocol.cmdPhoneNotify:
        final body = msg['body']?.toString() ?? '';
        if (mounted) setState(() => _lastBanner = body);
        await AndroidBridge.showNotification(
          title: msg['title']?.toString() ?? 'وصل لينك',
          body: body,
          urgent: msg['urgent'] == true,
        );
        break;
      case WaslProtocol.cmdPhoneFullBanner:
        final body = msg['body']?.toString() ?? '';
        if (mounted) setState(() => _lastBanner = body);
        await AndroidBridge.showFullScreenBanner(
          title: msg['title']?.toString() ?? 'تنبيه على التلفاز',
          body: body,
          withSound: msg['sound'] != false,
        );
        break;
      case WaslProtocol.cmdPhoneClipboard:
      case WaslProtocol.cmdClipboardBroadcast:
        await AndroidBridge.setClipboard(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneInputText:
        await AndroidBridge.inputText(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdTvScreenshot:
      case WaslProtocol.cmdPhoneScreenshot:
        final bytes = await AndroidBridge.captureSingleFrame(silent: true);
        if (bytes != null) {
          session.sendFrame(WaslProtocol.frameTvScreenshot, bytes);
        } else {
          session.sendJson(WaslProtocol.cmdStreamError, {
            'role': 'tv',
            'reason': 'إذن بث الشاشة غير مفعّل على التلفاز بعد',
          });
        }
        break;
      case WaslProtocol.cmdTvStreamStart:
      case WaslProtocol.cmdPhoneStreamStart:
        final ok = await AndroidBridge.startLiveStream(
          fps: (msg['fps'] as num?)?.toInt() ?? 4,
          quality: (msg['quality'] as num?)?.toInt() ?? 44,
          maxWidth: (msg['maxWidth'] as num?)?.toInt() ?? 640,
        );
        if (ok) {
          session.sendJson(WaslProtocol.cmdStreamReady, {'role': 'tv'});
        } else {
          session.sendJson(WaslProtocol.cmdStreamError, {
            'role': 'tv',
            'reason': 'اضغط "تفعيل بث التلفاز" على شاشة التلفاز أولاً',
          });
        }
        break;
      case WaslProtocol.cmdTvStreamStop:
      case WaslProtocol.cmdPhoneStreamStop:
        await AndroidBridge.stopLiveStream();
        break;
      case WaslProtocol.cmdPhoneLaunchApp:
        await AndroidBridge.launchApp(msg['package']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneSpeakTts:
        await AndroidBridge.speakText(msg['text']?.toString() ?? '', loud: msg['loud'] == true);
        break;
      case WaslProtocol.cmdHomeScene:
        final scene = msg['scene']?.toString() ?? '';
        if (scene == 'sleep_all') {
          await AndroidBridge.tvRemoteKey('power_sleep');
        } else if (scene == 'cinema') {
          await AndroidBridge.tvRemoteKey('wake');
          await AndroidBridge.showNotification(title: 'وضع الفيلم', body: 'التلفاز جاهز للمشاهدة', urgent: false);
        }
        break;
      case WaslProtocol.cmdFileMeta:
        _incomingFile = msg['name']?.toString() ?? 'file.bin';
        break;
    }
  }

  Future<void> _handleFrame(int kind, Uint8List bytes, WaslSession session) async {
    if (kind == WaslProtocol.framePhoneLive || kind == WaslProtocol.framePhoneScreenshot) {
      if (mounted) {
        setState(() {
          _mirrorFrame = bytes;
          _mirrorSource = 'بث مباشر من الهاتف';
        });
      }
    } else if (kind == WaslProtocol.framePcScreenshot) {
      if (mounted) {
        setState(() {
          _mirrorFrame = bytes;
          _mirrorSource = 'بث مباشر من الكمبيوتر';
        });
      }
    } else if (kind == WaslProtocol.frameFileToPhone) {
      await AndroidBridge.saveReceivedFile(_incomingFile, base64Encode(bytes));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم حفظ الملف على التلفاز: $_incomingFile')));
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final s in _subs) {
      s.cancel();
    }
    _net.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = WaslTheme.paletteOf(widget.config.accentKey);

    // وضع عرض البث المباشر بملء الشاشة عند استقبال شاشة الهاتف أو الكمبيوتر
    if (_mirrorFrame != null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(_mirrorFrame!, fit: BoxFit.contain, gaplessPlayback: true),
            Positioned(
              top: 18,
              right: 20,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.65),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: pal.primary.withOpacity(0.6)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cast_connected_rounded, color: pal.primary, size: 18),
                    const SizedBox(width: 8),
                    Text(_mirrorSource, style: const TextStyle(color: Colors.white, fontSize: 13)),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 18,
              left: 20,
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.close_rounded),
                label: const Text('إغلاق البث'),
                onPressed: () => setState(() { _mirrorFrame = null; _mirrorSource = ''; }),
              ),
            ),
          ],
        ),
      );
    }

    final castOk = _perms['screenCapture'] == true;
    final accOk = _perms['accessibility'] == true;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const AppLogoBadge(size: 54),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('وصل لينك — وضع التلفاز', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                        Text('جاهز لاستقبال البث والريموت من الكمبيوتر والهاتف', style: TextStyle(color: WaslTheme.muted, fontSize: 13.5)),
                      ],
                    ),
                  ),
                  StatusDot(active: _peers.isNotEmpty, label: _peers.isNotEmpty ? 'متصل (${_peers.length})' : 'جاهز للربط'),
                ],
              ),
              const SizedBox(height: 22),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      flex: 5,
                      child: CleanCard(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.tv_rounded, size: 58, color: pal.primary),
                            const SizedBox(height: 12),
                            Text('عنوان التلفاز: ${_ips.isNotEmpty ? _ips.first : "جاري الفحص..."}',
                                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                              decoration: BoxDecoration(
                                color: pal.primary.withOpacity(0.14),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: pal.primary.withOpacity(0.5)),
                              ),
                              child: Text('PIN: ${widget.config.fixedPin}',
                                  style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: pal.primary, letterSpacing: 4)),
                            ),
                            if (_lastBanner.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              Text('آخر رسالة: $_lastBanner', style: const TextStyle(color: WaslTheme.warn, fontSize: 15)),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      flex: 4,
                      child: CleanCard(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const CleanSectionTitle(icon: Icons.verified_user_rounded, title: 'إعداد التلفاز السريع', color: WaslTheme.ok),
                            const SizedBox(height: 16),
                            ActionTileBtn(
                              icon: castOk ? Icons.check_circle_rounded : Icons.cast_rounded,
                              label: castOk ? 'بث شاشة التلفاز مُفعّل ✓' : 'تفعيل بث شاشة التلفاز',
                              color: castOk ? WaslTheme.ok : pal.primary,
                              active: castOk,
                              onTap: () async {
                                final ok = await AndroidBridge.requestScreenCapture();
                                await _refreshPerms();
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                    content: Text(ok ? 'تم تفعيل بث شاشة التلفاز بنجاح ✓' : 'لم يتم منح إذن البث'),
                                  ));
                                }
                              },
                            ),
                            const SizedBox(height: 12),
                            ActionTileBtn(
                              icon: accOk ? Icons.check_circle_rounded : Icons.settings_accessibility_rounded,
                              label: accOk ? 'التحكم بالريموت مُفعّل ✓' : 'تفعيل التحكم بالريموت',
                              color: accOk ? WaslTheme.ok : WaslTheme.warn,
                              active: accOk,
                              onTap: () => AndroidBridge.openAccessibilitySettings(),
                            ),
                            const SizedBox(height: 12),
                            ActionTileBtn(
                              icon: Icons.smartphone_rounded,
                              label: 'التبديل إلى واجهة الهاتف',
                              color: WaslTheme.muted,
                              onTap: () async {
                                widget.config.deviceMode = 'phone';
                                await widget.config.save();
                                widget.onConfigChanged();
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
