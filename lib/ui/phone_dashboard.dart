import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/config_store.dart';
import '../core/network_engine.dart';
import '../core/protocol.dart';
import '../platform/android_bridge.dart';
import 'theme.dart';

class PhoneDashboard extends StatefulWidget {
  final WaslConfigStore config;
  final VoidCallback onConfigChanged;

  const PhoneDashboard({
    super.key,
    required this.config,
    required this.onConfigChanged,
  });

  @override
  State<PhoneDashboard> createState() => _PhoneDashboardState();
}

class _PhoneDashboardState extends State<PhoneDashboard> {
  late final WaslNetworkEngine _net;

  int _tab = 0;
  bool _connected = false;
  Map<String, dynamic> _perms = {};
  List<String> _localIps = [];
  List<Map<String, dynamic>> _files = [];
  String _fileCat = 'all';
  String _fileSearch = '';
  Uint8List? _pcScreenPreview;
  String _incomingFileName = 'file.bin';

  // متغيرات التاتش باد السلس المقفل التمرير (60Hz Delta Batching)
  int _activePointers = 0;
  double _accumDx = 0;
  double _accumDy = 0;
  double _accumScrollY = 0;
  Timer? _touchFlushTimer;
  bool _draggingLeft = false;
  Offset? _touchGlowPos;

  // المؤقت النشط على الهاتف
  Timer? _usageTimer;
  final List<StreamSubscription<dynamic>> _subs = [];
  int _timerSec = 0;
  String _timerEndAction = 'lock_screen';
  String _timerLabel = '';

  final TextEditingController _pcTextCtrl = TextEditingController();
  final TextEditingController _pcNotifyCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _net = WaslNetworkEngine(config: widget.config, deviceRole: 'phone');
    _net.onCommand = _handlePcCommand;
    _net.onFrame = _handlePcFrame;
    _subs.add(_net.connectionState.listen((c) {
      if (mounted) setState(() => _connected = c);
    }));

    _subs.add(AndroidBridge.liveFrames.listen((bytes) {
      if (_net.hasConnectedPeer) _net.sendFrame(WaslProtocol.framePhoneLive, bytes);
    }));
    _subs.add(AndroidBridge.nativeEvents.listen((ev) {
      final t = ev['type']?.toString() ?? '';
      if (t == 'banner_ack') {
        _net.sendCommand(WaslProtocol.cmdPhoneBannerAck, ev);
      } else if (t == 'motion_alert') {
        _net.sendCommand(WaslProtocol.cmdPhoneMotionAlert, ev);
      }
    }));

    // تجميع حركة التاتش باد بسرعة 60 إطار/ثانية لنعومة فائقة بدون تقطيع
    _touchFlushTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_connected) return;
      if (_accumDx.abs() >= 1.0 || _accumDy.abs() >= 1.0) {
        final dx = _accumDx.round();
        final dy = _accumDy.round();
        _accumDx -= dx;
        _accumDy -= dy;
        _net.sendCommand(WaslProtocol.cmdPcMouseMove, {'dx': dx, 'dy': dy});
      }
      if (_accumScrollY.abs() >= 8.0) {
        final sc = (-_accumScrollY * 4.5).round();
        _accumScrollY = 0;
        _net.sendCommand(WaslProtocol.cmdPcMouseScroll, {'delta': sc});
      }
    });

    _boot();
  }

  Future<void> _boot() async {
    await AndroidBridge.setPersistentBackground(true);
    await _net.startServer();
    await _net.startDiscovery(advertiseSelf: true);
    final ips = await _net.getLocalIps();
    final perms = await AndroidBridge.checkPermissions();
    final files = await AndroidBridge.listPhoneFiles(category: _fileCat);
    if (mounted) {
      setState(() {
        _localIps = ips;
        _perms = perms;
        _files = files;
      });
    }
  }

  Future<void> _handlePcCommand(Map<String, dynamic> msg, WaslSession session) async {
    final type = msg['type']?.toString() ?? '';
    switch (type) {
      case WaslProtocol.cmdDeepDiagnostics:
      case WaslProtocol.cmdStatus:
        final diag = await AndroidBridge.getDeepDiagnostics();
        session.sendJson(WaslProtocol.cmdDeepDiagnosticsResponse, {'data': diag});
        break;
      case WaslProtocol.cmdPhoneTap:
        await AndroidBridge.performTap((msg['x'] as num).toDouble(), (msg['y'] as num).toDouble());
        break;
      case WaslProtocol.cmdPhoneLongPress:
        await AndroidBridge.performLongPress((msg['x'] as num).toDouble(), (msg['y'] as num).toDouble());
        break;
      case WaslProtocol.cmdPhoneSwipe:
        await AndroidBridge.performSwipe(
          (msg['x1'] as num).toDouble(),
          (msg['y1'] as num).toDouble(),
          (msg['x2'] as num).toDouble(),
          (msg['y2'] as num).toDouble(),
          durationMs: (msg['durationMs'] as num?)?.toInt() ?? 260,
        );
        break;
      case WaslProtocol.cmdPhoneSmoothPath:
        final pts = (msg['points'] as List<dynamic>? ?? [])
            .map((e) => {
                  'x': ((e as Map)['x'] as num).toDouble(),
                  'y': (e['y'] as num).toDouble(),
                })
            .toList();
        await AndroidBridge.performSmoothPath(pts, durationMs: (msg['durationMs'] as num?)?.toInt() ?? 220);
        break;
      case WaslProtocol.cmdPhoneWake:
        await AndroidBridge.wakeScreenOnly(swipeUp: msg['swipeUp'] == true);
        break;
      case WaslProtocol.cmdPhoneUnlockPin:
        await AndroidBridge.unlockPhoneWithPin(
          msg['pin']?.toString() ?? '',
          launchPkg: msg['launchPkg']?.toString(),
        );
        break;
      case WaslProtocol.cmdPhoneUnlockPattern:
        final nodes = (msg['pattern'] as List<dynamic>? ?? []).map((e) => (e as num).toInt()).toList();
        await AndroidBridge.unlockPhoneWithPattern(nodes, launchPkg: msg['launchPkg']?.toString());
        break;
      case WaslProtocol.cmdPhoneMotionAlarm:
        await AndroidBridge.setMotionAlarm(
          enabled: msg['enabled'] == true,
          siren: msg['siren'] != false,
          sensitivity: (msg['sensitivity'] as num?)?.toDouble() ?? 2.6,
        );
        break;
      case WaslProtocol.cmdPhoneBrightness:
        await AndroidBridge.setScreenBrightness((msg['percent'] as num?)?.toInt() ?? 60);
        break;
      case WaslProtocol.cmdPhoneGlobalAction:
        await AndroidBridge.performGlobalAction(msg['action']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneInputText:
        await AndroidBridge.inputText(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneClipboard:
        await AndroidBridge.setClipboard(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhonePullClipboard:
        final txt = await AndroidBridge.getClipboard();
        session.sendJson(WaslProtocol.cmdPhoneClipboardResponse, {'text': txt});
        break;
      case WaslProtocol.cmdPhoneScreenshot:
        final bytes = await AndroidBridge.captureSingleFrame(silent: msg['silent'] != false);
        if (bytes != null) session.sendFrame(WaslProtocol.framePhoneScreenshot, bytes);
        break;
      case WaslProtocol.cmdPhoneStreamStart:
        await AndroidBridge.startLiveStream(
          fps: (msg['fps'] as num?)?.toInt() ?? 6,
          quality: (msg['quality'] as num?)?.toInt() ?? 48,
          maxWidth: (msg['maxWidth'] as num?)?.toInt() ?? 540,
        );
        break;
      case WaslProtocol.cmdPhoneStreamStop:
        await AndroidBridge.stopLiveStream();
        break;
      case WaslProtocol.cmdPhoneNotify:
        await AndroidBridge.showNotification(
          title: msg['title']?.toString() ?? 'وصل لينك',
          body: msg['body']?.toString() ?? '',
          urgent: msg['urgent'] == true,
        );
        break;
      case WaslProtocol.cmdPhoneFullBanner:
        await AndroidBridge.showFullScreenBanner(
          title: msg['title']?.toString() ?? 'رسالة من الكمبيوتر',
          body: msg['body']?.toString() ?? '',
          withSound: msg['sound'] != false,
        );
        break;
      case WaslProtocol.cmdPhoneFloatingNote:
        await AndroidBridge.showFloatingNote(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneFakeCall:
        await AndroidBridge.triggerFakeCall(
          callerName: msg['caller']?.toString() ?? 'الكمبيوتر',
          subtitle: msg['subtitle']?.toString() ?? 'مكالمة واردة...',
        );
        break;
      case WaslProtocol.cmdPhoneSpeakTts:
        await AndroidBridge.speakText(msg['text']?.toString() ?? '', loud: msg['loud'] == true);
        break;
      case WaslProtocol.cmdPhoneRingAlert:
        await AndroidBridge.triggerSiren(msg['play'] == true);
        break;
      case WaslProtocol.cmdPhoneTorch:
        await AndroidBridge.toggleTorch(msg['on'] == true);
        break;
      case WaslProtocol.cmdPhoneTorchStrobe:
        await AndroidBridge.triggerTorchStrobe(cycles: (msg['cycles'] as num?)?.toInt() ?? 6);
        break;
      case WaslProtocol.cmdPhoneSetChannelVolume:
        await AndroidBridge.setVolumeChannel(
          msg['channel']?.toString() ?? 'music',
          (msg['percent'] as num?)?.toInt() ?? 50,
        );
        break;
      case WaslProtocol.cmdPhoneRingerMode:
        await AndroidBridge.setRingerMode(msg['mode']?.toString() ?? 'normal');
        break;
      case WaslProtocol.cmdPhoneVibrate:
        await AndroidBridge.vibratePattern(msg['pattern']?.toString() ?? 'gentle');
        break;
      case WaslProtocol.cmdPhoneKeepAwake:
        await AndroidBridge.setKeepScreenAwake(msg['enable'] == true);
        break;
      case WaslProtocol.cmdPhoneLockGuard:
        await AndroidBridge.setLockGuard(msg['enable'] == true);
        break;
      case WaslProtocol.cmdPhoneFocusGuard:
        await AndroidBridge.setFocusGuard(msg['package']?.toString());
        break;
      case WaslProtocol.cmdPhoneSetAlarm:
        await AndroidBridge.setSystemAlarm(
          hour: (msg['hour'] as num?)?.toInt() ?? 7,
          minute: (msg['minute'] as num?)?.toInt() ?? 0,
          label: msg['label']?.toString() ?? 'منبه وصل لينك',
        );
        break;
      case WaslProtocol.cmdPhoneSetTimer:
        _startUsageTimer(
          minutes: (msg['minutes'] as num?)?.toInt() ?? 10,
          action: msg['action']?.toString() ?? 'lock_screen',
          label: msg['label']?.toString() ?? 'مؤقت',
          session: session,
        );
        break;
      case WaslProtocol.cmdPhoneCancelTimer:
        _usageTimer?.cancel();
        _timerSec = 0;
        session.sendJson(WaslProtocol.cmdPhoneTimerTick, {'remaining': 0, 'label': ''});
        break;
      case WaslProtocol.cmdPhoneRunMacro:
        await _runPhoneMacro(msg['macro']?.toString() ?? '', session);
        break;
      case WaslProtocol.cmdPhoneListApps:
        final apps = await AndroidBridge.listInstalledApps();
        session.sendJson(WaslProtocol.cmdPhoneAppsResponse, {'apps': apps});
        break;
      case WaslProtocol.cmdPhoneLaunchApp:
        await AndroidBridge.launchApp(msg['package']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneOpenUrl:
        await AndroidBridge.openUrl(msg['url']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneListAudio:
        final tracks = await AndroidBridge.listAudioTracks();
        session.sendJson(WaslProtocol.cmdPhoneAudioResponse, {'tracks': tracks});
        break;
      case WaslProtocol.cmdPhoneAudioControl:
        final act = msg['action']?.toString() ?? 'play';
        if (act == 'play') {
          await AndroidBridge.playLocalTrack(msg['path']?.toString() ?? '', msg['title']?.toString() ?? '');
        } else if (act == 'pause') {
          await AndroidBridge.pauseLocalTrack();
        } else {
          await AndroidBridge.stopLocalTrack();
        }
        break;
      case WaslProtocol.cmdPhoneListFiles:
        final list = await AndroidBridge.listPhoneFiles(category: msg['category']?.toString() ?? 'all');
        session.sendJson(WaslProtocol.cmdPhoneFilesResponse, {'files': list});
        break;
      case WaslProtocol.cmdPhonePullFile:
        final b64 = await AndroidBridge.readFileBase64(msg['path']?.toString() ?? '');
        if (b64 != null) {
          session.sendJson(WaslProtocol.cmdFileMeta, {'name': msg['name'] ?? 'file.bin'});
          session.sendFrame(WaslProtocol.frameFileToPc, base64Decode(b64));
        }
        break;
      case WaslProtocol.cmdFileMeta:
        _incomingFileName = msg['name']?.toString() ?? 'file.bin';
        break;
    }
  }

  void _startUsageTimer({
    required int minutes,
    required String action,
    required String label,
    required WaslSession session,
  }) {
    _usageTimer?.cancel();
    _timerSec = minutes * 60;
    _timerEndAction = action;
    _timerLabel = label;
    _usageTimer = Timer.periodic(const Duration(seconds: 1), (t) async {
      _timerSec--;
      if (_timerSec <= 0) {
        t.cancel();
        session.sendJson(WaslProtocol.cmdPhoneTimerTick, {'remaining': 0, 'label': ''});
        if (_timerEndAction == 'lock_screen') {
          await AndroidBridge.performGlobalAction('lock_screen');
        } else if (_timerEndAction == 'home_notify') {
          await AndroidBridge.performGlobalAction('home');
          await AndroidBridge.showFullScreenBanner(title: 'انتهى الوقت', body: 'انتهت مدة المؤقت المحددة من الكمبيوتر', withSound: true);
        } else if (_timerEndAction == 'speak') {
          await AndroidBridge.speakText('انتهى الوقت المحدد على الهاتف', loud: true);
        } else if (_timerEndAction == 'ring') {
          await AndroidBridge.triggerSiren(true);
        }
      } else if (_timerSec % 5 == 0 || _timerSec <= 10) {
        session.sendJson(WaslProtocol.cmdPhoneTimerTick, {'remaining': _timerSec, 'label': _timerLabel});
      }
    });
  }

  Future<void> _runPhoneMacro(String macro, WaslSession session) async {
    switch (macro) {
      case 'sleep':
        await AndroidBridge.setScreenBrightness(15);
        await AndroidBridge.setRingerMode('silent');
        await AndroidBridge.stopLocalTrack();
        await AndroidBridge.performGlobalAction('lock_screen');
        break;
      case 'study':
        await AndroidBridge.setRingerMode('vibrate');
        await AndroidBridge.showNotification(title: 'وضع الدراسة', body: 'تم تفعيل مؤقت التركيز لمدة 45 دقيقة', urgent: false);
        _startUsageTimer(minutes: 45, action: 'home_notify', label: 'دراسة', session: session);
        break;
      case 'need_phone':
        await AndroidBridge.showFullScreenBanner(
          title: 'أحتاج الهاتف لدقيقة',
          body: 'يرجى تسليم الهاتف للكمبيوتر خلال 3 دقائق، شكراً لتفهمك',
          withSound: true,
        );
        _startUsageTimer(minutes: 3, action: 'home_notify', label: 'استعادة', session: session);
        break;
      case 'find_phone':
        await AndroidBridge.triggerSiren(true);
        await AndroidBridge.triggerTorchStrobe(cycles: 10);
        await AndroidBridge.vibratePattern('sos');
        break;
    }
  }

  Future<void> _handlePcFrame(int kind, Uint8List bytes, WaslSession session) async {
    if (kind == WaslProtocol.framePcScreenshot) {
      if (mounted) setState(() => _pcScreenPreview = bytes);
    } else if (kind == WaslProtocol.frameFileToPhone) {
      await AndroidBridge.saveReceivedFile(_incomingFileName, base64Encode(bytes));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم استلام الملف في التنزيلات: $_incomingFileName')),
        );
      }
    }
  }

  @override
  void dispose() {
    _touchFlushTimer?.cancel();
    _usageTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _pcTextCtrl.dispose();
    _pcNotifyCtrl.dispose();
    _net.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = WaslTheme.paletteOf(widget.config.accentKey);
    return Scaffold(
      body: InfinityAuroraBackdrop(
        palette: pal,
        liteMode: widget.config.liteMode,
        child: SafeArea(
          child: Column(
            children: [
              _buildHeader(pal),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: KeyedSubtree(
                    key: ValueKey(_tab),
                    child: _buildTab(pal),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        backgroundColor: WaslTheme.bgElevated.withOpacity(0.95),
        indicatorColor: pal.primary.withOpacity(0.22),
        onDestinationSelected: (i) {
          HapticFeedback.selectionClick();
          setState(() => _tab = i);
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.touch_app_rounded), label: 'التحكم السلس'),
          NavigationDestination(icon: Icon(Icons.auto_awesome_rounded), label: 'التلقائي'),
          NavigationDestination(icon: Icon(Icons.folder_rounded), label: 'الملفات'),
          NavigationDestination(icon: Icon(Icons.tune_rounded), label: 'الحالة والتصميم'),
        ],
      ),
    );
  }

  Widget _buildHeader(WaslPalette pal) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      child: Row(
        children: [
          WaslAppBadge(size: 38, glowColor: pal.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('وصل لينك إنفينيتي', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5)),
                Text(
                  _connected ? 'متصل دائم بالكمبيوتر ✓' : 'بانتظار الكمبيوتر (${_localIps.isNotEmpty ? _localIps.first : "..."})',
                  style: TextStyle(color: _connected ? WaslTheme.success : WaslTheme.textMuted, fontSize: 11.5),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: pal.primary.withOpacity(0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: pal.primary.withOpacity(0.35)),
            ),
            child: Text('PIN: ${widget.config.fixedPin}', style: TextStyle(color: pal.primary, fontWeight: FontWeight.bold, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildTab(WaslPalette pal) {
    switch (_tab) {
      case 0:
        return _buildScrollLockedTouchpadTab(pal);
      case 1:
        return _buildPcAutoPilotTab(pal);
      case 2:
        return _buildOrganizedFilesTab(pal);
      default:
        return _buildHealthAndDesignTab(pal);
    }
  }

  // =========================================================================
  // TAB 0: التاتش باد السلس المقفل التمرير (ZERO Page Scroll Conflict!)
  // =========================================================================
  Widget _buildScrollLockedTouchpadTab(WaslPalette pal) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
      child: Column(
        children: [
          // لوحة اللمس الرئيسية (ثابتة لا ترتفع الصفحة أبداً!)
          Expanded(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                _activePointers++;
                setState(() => _touchGlowPos = e.localPosition);
              },
              onPointerMove: (e) {
                setState(() => _touchGlowPos = e.localPosition);
                final sens = widget.config.touchSensitivity;
                if (_activePointers >= 2) {
                  // تمرير بإصبعين سلس للكمبيوتر
                  _accumScrollY += e.delta.dy;
                } else {
                  _accumDx += e.delta.dx * sens;
                  _accumDy += e.delta.dy * sens;
                }
              },
              onPointerUp: (_) {
                _activePointers = (_activePointers - 1).clamp(0, 10);
                if (_activePointers == 0) {
                  if (_draggingLeft) {
                    _draggingLeft = false;
                    _net.sendCommand(WaslProtocol.cmdPcMouseButton, {'button': 'left', 'down': false});
                  }
                  setState(() => _touchGlowPos = null);
                }
              },
              onPointerCancel: (_) {
                _activePointers = 0;
                setState(() => _touchGlowPos = null);
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.lightImpact();
                  _net.sendCommand(WaslProtocol.cmdPcMouseClick, {'button': 'left'});
                },
                onDoubleTap: () {
                  HapticFeedback.mediumImpact();
                  _net.sendCommand(WaslProtocol.cmdPcMouseClick, {'button': 'double'});
                },
                onLongPressStart: (_) {
                  HapticFeedback.heavyImpact();
                  _draggingLeft = true;
                  _net.sendCommand(WaslProtocol.cmdPcMouseButton, {'button': 'left', 'down': true});
                },
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    gradient: LinearGradient(
                      begin: Alignment.topRight,
                      end: Alignment.bottomLeft,
                      colors: [
                        pal.primary.withOpacity(0.11),
                        WaslTheme.bgElevated.withOpacity(0.85),
                      ],
                    ),
                    border: Border.all(color: pal.primary.withOpacity(0.35), width: 1.4),
                  ),
                  child: Stack(
                    children: [
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.mouse_rounded, size: 38, color: pal.primary.withOpacity(0.5)),
                            const SizedBox(height: 8),
                            const Text('لوحة لمس فائقة النعومة للكمبيوتر', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                            const SizedBox(height: 4),
                            const Text('إصبع واحد: تحريك ونقر • إصبعان: تمرير سلس • ضغط مطوّل: سحب',
                                style: TextStyle(color: WaslTheme.textMuted, fontSize: 11.5)),
                          ],
                        ),
                      ),
                      if (_touchGlowPos != null)
                        Positioned(
                          left: _touchGlowPos!.dx - 24,
                          top: _touchGlowPos!.dy - 24,
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: pal.primary.withOpacity(0.24),
                              border: Border.all(color: pal.primary, width: 1.5),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          // أزرار الفأرة والاختصارات الفورية المرتبة
          Row(
            children: [
              Expanded(
                child: InfinityTapButton(
                  icon: Icons.ads_click_rounded,
                  label: 'نقرة يسار',
                  color: pal.primary,
                  compact: true,
                  onTap: () => _net.sendCommand(WaslProtocol.cmdPcMouseClick, {'button': 'left'}),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: InfinityTapButton(
                  icon: Icons.touch_app_rounded,
                  label: 'نقرة يمين',
                  color: pal.secondary,
                  compact: true,
                  onTap: () => _net.sendCommand(WaslProtocol.cmdPcMouseClick, {'button': 'right'}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _pcTextCtrl,
                  decoration: const InputDecoration(hintText: 'اكتب للكمبيوتر مباشرة...'),
                  onSubmitted: (v) {
                    if (v.isNotEmpty) {
                      _net.sendCommand(WaslProtocol.cmdPcText, {'text': v});
                      _pcTextCtrl.clear();
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                icon: const Icon(Icons.send_rounded),
                onPressed: () {
                  if (_pcTextCtrl.text.isNotEmpty) {
                    _net.sendCommand(WaslProtocol.cmdPcText, {'text': _pcTextCtrl.text});
                    _pcTextCtrl.clear();
                  }
                },
              ),
              IconButton(
                icon: const Icon(Icons.keyboard_return_rounded),
                onPressed: () => _net.sendCommand(WaslProtocol.cmdPcKeyPress, {'key': 'enter'}),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(icon: const Icon(Icons.volume_down_rounded), onPressed: () => _net.sendCommand(WaslProtocol.cmdPcMedia, {'action': 'vol_down'})),
              IconButton(icon: const Icon(Icons.volume_off_rounded), onPressed: () => _net.sendCommand(WaslProtocol.cmdPcMedia, {'action': 'vol_mute'})),
              IconButton(icon: const Icon(Icons.play_arrow_rounded), onPressed: () => _net.sendCommand(WaslProtocol.cmdPcMedia, {'action': 'play_pause'})),
              IconButton(icon: const Icon(Icons.volume_up_rounded), onPressed: () => _net.sendCommand(WaslProtocol.cmdPcMedia, {'action': 'vol_up'})),
              IconButton(icon: const Icon(Icons.tab_rounded), onPressed: () => _net.sendCommand(WaslProtocol.cmdPcKeyPress, {'key': 'alt_tab'})),
            ],
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 1: الأوامر التلقائية واختصارات الكمبيوتر
  // =========================================================================
  Widget _buildPcAutoPilotTab(WaslPalette pal) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        GlassCard(
          glassIntensity: widget.config.glassIntensity,
          liteMode: widget.config.liteMode,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(icon: Icons.auto_awesome_rounded, title: 'أزرار التحكم التلقائي بالكمبيوتر', color: pal.primary),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  InfinityTapButton(icon: Icons.visibility_off_rounded, label: 'وضع الخصوصية', subtitle: 'إخفاء النوافذ + كتم', color: pal.primary, onTap: () => _net.sendCommand(WaslProtocol.cmdPcMacro, {'macro': 'privacy_mode'})),
                  InfinityTapButton(icon: Icons.coffee_rounded, label: 'وضع الاستراحة', subtitle: 'إيقاف + قفل الكمبيوتر', color: WaslTheme.warning, onTap: () => _net.sendCommand(WaslProtocol.cmdPcMacro, {'macro': 'break_mode'})),
                  InfinityTapButton(icon: Icons.fullscreen_rounded, label: 'وضع السينما', color: pal.secondary, compact: true, onTap: () => _net.sendCommand(WaslProtocol.cmdPcMacro, {'macro': 'cinema_mode'})),
                  InfinityTapButton(icon: Icons.screenshot_monitor_rounded, label: 'لقطة شاشة الكمبيوتر', color: WaslTheme.success, compact: true, onTap: () => _net.sendCommand(WaslProtocol.cmdPcScreenshot)),
                  InfinityTapButton(icon: Icons.undo_rounded, label: 'تراجع Ctrl+Z', color: pal.primary, compact: true, onTap: () => _net.sendCommand(WaslProtocol.cmdPcKeyPress, {'key': 'undo'})),
                  InfinityTapButton(icon: Icons.close_rounded, label: 'إغلاق نافذة', color: WaslTheme.danger, compact: true, onTap: () => _net.sendCommand(WaslProtocol.cmdPcKeyPress, {'key': 'alt_f4'})),
                  InfinityTapButton(icon: Icons.power_settings_new_rounded, label: 'إطفاء بعد 30 د', color: WaslTheme.danger, compact: true, onTap: () => _net.sendCommand(WaslProtocol.cmdPcPowerTimer, {'minutes': 30})),
                  InfinityTapButton(icon: Icons.cancel_rounded, label: 'إلغاء الإطفاء', color: WaslTheme.success, compact: true, onTap: () => _net.sendCommand(WaslProtocol.cmdPcPowerTimer, {'minutes': 0})),
                ],
              ),
              if (_pcScreenPreview != null) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.memory(_pcScreenPreview!, fit: BoxFit.contain),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        GlassCard(
          glassIntensity: widget.config.glassIntensity,
          liteMode: widget.config.liteMode,
          child: Row(
            children: [
              Expanded(child: TextField(controller: _pcNotifyCtrl, decoration: const InputDecoration(hintText: 'أرسل تنبيهاً للكمبيوتر...'))),
              const SizedBox(width: 8),
              InfinityTapButton(
                icon: Icons.send_rounded,
                label: 'إرسال',
                color: pal.primary,
                compact: true,
                onTap: () {
                  if (_pcNotifyCtrl.text.isNotEmpty) {
                    _net.sendCommand(WaslProtocol.cmdPcNotify, {'body': _pcNotifyCtrl.text});
                    _pcNotifyCtrl.clear();
                  }
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  // =========================================================================
  // TAB 2: قسم الملفات المرتب والمصنّف
  // =========================================================================
  Widget _buildOrganizedFilesTab(WaslPalette pal) {
    final visible = _files.where((f) => (f['name']?.toString() ?? '').toLowerCase().contains(_fileSearch.toLowerCase())).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
          child: Column(
            children: [
              TextField(
                decoration: const InputDecoration(hintText: 'ابحث في ملفاتك لإرسالها للكمبيوتر...', prefixIcon: Icon(Icons.search_rounded)),
                onChanged: (v) => setState(() => _fileSearch = v),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final c in [('all', 'الكل'), ('images', 'صور'), ('audio', 'صوتيات'), ('docs', 'مستندات')])
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: ChoiceChip(
                          label: Text(c.$2),
                          selected: _fileCat == c.$1,
                          onSelected: (_) async {
                            setState(() => _fileCat = c.$1);
                            final list = await AndroidBridge.listPhoneFiles(category: c.$1);
                            if (mounted) setState(() => _files = list);
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            itemCount: visible.length,
            itemBuilder: (_, i) {
              final f = visible[i];
              final kb = (((f['size'] as num?)?.toInt() ?? 0) / 1024).toStringAsFixed(0);
              return Card(
                color: Colors.white.withOpacity(0.05),
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                child: ListTile(
                  leading: Icon(Icons.insert_drive_file_rounded, color: pal.primary),
                  title: Text(f['name']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('$kb KB • ${f['category']}', style: const TextStyle(fontSize: 11.5, color: WaslTheme.textMuted)),
                  trailing: IconButton(
                    icon: Icon(Icons.send_rounded, color: WaslTheme.success),
                    onPressed: () async {
                      final b64 = await AndroidBridge.readFileBase64(f['path']?.toString() ?? '');
                      if (b64 != null) {
                        _net.sendCommand(WaslProtocol.cmdFileMeta, {'name': f['name']});
                        _net.sendFrame(WaslProtocol.frameFileToPc, base64Decode(b64));
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم إرسال ${f['name']} للكمبيوتر')));
                        }
                      }
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // =========================================================================
  // TAB 3: فاحص الصلاحيات (بما فيها فتح القفل وMIUI) + استوديو التصميم
  // =========================================================================
  Widget _buildHealthAndDesignTab(WaslPalette pal) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        GlassCard(
          glassIntensity: widget.config.glassIntensity,
          liteMode: widget.config.liteMode,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                icon: Icons.verified_user_rounded,
                title: 'فاحص الصلاحيات (للتحكم العميق وفتح شاشة القفل)',
                color: WaslTheme.success,
                trailing: IconButton(
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: () async {
                    final p = await AndroidBridge.checkPermissions();
                    if (mounted) setState(() => _perms = p);
                  },
                ),
              ),
              const SizedBox(height: 10),
              _permTile('خدمة إمكانية الوصول (اللمس وفك القفل)', _perms['accessibility'] == true, () => AndroidBridge.openAccessibilitySettings()),
              _permTile('استثناء البطارية (للاتصال الدائم 24/7)', _perms['ignoringBattery'] == true, () => AndroidBridge.requestIgnoreBatteryOptimizations()),
              _permTile('إذن البث الصامت للشاشة', _perms['screenCapture'] == true, () => AndroidBridge.requestScreenCapture()),
              _permTile('العرض فوق التطبيقات وشاشة القفل', _perms['overlay'] == true, () => AndroidBridge.openSystemSettings('overlay')),
              _permTile('تعديل سطوع الشاشة تلقائياً', _perms['writeSettings'] == true, () => AndroidBridge.openSystemSettings('write_settings')),
              const SizedBox(height: 6),
              InfinityTapButton(
                icon: Icons.rocket_launch_rounded,
                label: 'إعدادات التشغيل التلقائي لـ MIUI / Xiaomi',
                color: WaslTheme.warning,
                compact: true,
                onTap: () => AndroidBridge.openSystemSettings('miui_autostart'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GlassCard(
          glassIntensity: widget.config.glassIntensity,
          liteMode: widget.config.liteMode,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(icon: Icons.palette_rounded, title: 'استوديو التصميم وحساسية التاتش باد', color: pal.primary),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: WaslTheme.palettes.values.map((p) => ChoiceChip(
                  label: Text(p.label),
                  selected: widget.config.accentKey == p.key,
                  avatar: CircleAvatar(backgroundColor: p.primary, radius: 6),
                  onSelected: (_) async {
                    widget.config.accentKey = p.key;
                    await widget.config.save();
                    widget.onConfigChanged();
                  },
                )).toList(),
              ),
              const SizedBox(height: 12),
              Text('حساسية لوحة اللمس: ${widget.config.touchSensitivity.toStringAsFixed(2)}x'),
              Slider(
                value: widget.config.touchSensitivity,
                min: 0.8,
                max: 3.5,
                onChanged: (v) => setState(() => widget.config.touchSensitivity = v),
                onChangeEnd: (_) => widget.config.save(),
              ),
              SwitchListTile(
                value: widget.config.liteMode,
                title: const Text('وضع الأداء الخفيف (Lite Mode)'),
                subtitle: const Text('مُوصى به لهواتف 2GB RAM مثل Redmi 9AT لنعومة قصوى'),
                onChanged: (v) async {
                  widget.config.liteMode = v;
                  await widget.config.save();
                  widget.onConfigChanged();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _permTile(String title, bool ok, VoidCallback onTap) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(ok ? Icons.check_circle_rounded : Icons.warning_amber_rounded, color: ok ? WaslTheme.success : WaslTheme.warning),
      title: Text(title, style: const TextStyle(fontSize: 13)),
      trailing: TextButton(onPressed: onTap, child: Text(ok ? 'مُفعّل' : 'تفعيل')),
    );
  }
}
