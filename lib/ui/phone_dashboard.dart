import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/auto_updater.dart';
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

class _PhoneDashboardState extends State<PhoneDashboard> with WidgetsBindingObserver {
  late final WaslNetworkEngine _net;
  final List<StreamSubscription<dynamic>> _subs = [];

  int _tab = 0; // 0: الرئيسية | 1: الكمبيوتر | 2: التلفاز | 3: الملفات والإعدادات
  List<WaslSession> _peers = [];
  List<DiscoveredDevice> _discovered = [];
  List<String> _ips = [];
  Map<String, dynamic> _perms = {};
  bool _requestingCast = false;
  bool _mirroringToTv = false;
  int _latency = 0;

  // ملفات
  List<Map<String, dynamic>> _files = [];
  String _fileCat = 'all';
  String _incomingFile = 'file.bin';

  // معاينة شاشة الكمبيوتر أو التلفاز
  Uint8List? _tvFrame;
  Uint8List? _pcFrame;

  // تاتش باد الكمبيوتر (مقفل التمرير تماماً 60Hz)
  int _activePointers = 0;
  double _dx = 0, _dy = 0, _scrollY = 0;
  bool _draggingLeft = false;
  Timer? _touchTimer;

  // مؤقت الهاتف
  Timer? _usageTimer;
  int _timerSec = 0;
  String _timerAction = 'lock_screen';

  final TextEditingController _pcTextCtrl = TextEditingController();
  final TextEditingController _tvTextCtrl = TextEditingController();
  final TextEditingController _tvIpCtrl = TextEditingController();
  final TextEditingController _tvPinCtrl = TextEditingController();
  final TextEditingController _speakCtrl = TextEditingController();
  bool _checkingUpdate = false;
  UpdateInfo? _updateInfo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tvIpCtrl.text = widget.config.savedPeers['tv']?['ip'] ?? '';

    _net = WaslNetworkEngine(config: widget.config, deviceRole: 'phone');
    _net.onCommand = _handleCommand;
    _net.onFrame = _handleFrame;

    _subs.add(_net.connectedPeersStream.listen((p) {
      if (mounted) setState(() => _peers = p);
    }));
    _subs.add(_net.discoveredDevices.listen((d) {
      if (mounted) setState(() => _discovered = d);
    }));
    _subs.add(_net.latencyMs.listen((ms) {
      if (mounted) setState(() => _latency = ms);
    }));

    // إرسال بث الشاشة المباشر للكمبيوتر أو التلفاز المتصل
    _subs.add(AndroidBridge.liveFrames.listen((bytes) {
      if (_net.hasConnectedPeer) {
        _net.sendFrame(WaslProtocol.framePhoneLive, bytes);
      }
    }));

    // التحديث الفوري لحالة إذن البث وأحداث النظام!
    _subs.add(AndroidBridge.nativeEvents.listen((ev) {
      final t = ev['type']?.toString() ?? '';
      if (t == 'screen_capture_state') {
        final active = ev['active'] == true;
        if (mounted) {
          setState(() {
            _perms = Map<String, dynamic>.from(_perms)..['screenCapture'] = active;
          });
        }
        if (active) {
          _net.broadcastCommand(WaslProtocol.cmdStreamReady, {'role': 'phone'});
        }
      } else if (t == 'banner_ack') {
        _net.broadcastCommand(WaslProtocol.cmdPhoneBannerAck, ev);
      } else if (t == 'motion_alert') {
        _net.broadcastCommand(WaslProtocol.cmdPhoneMotionAlert, ev);
      }
    }));

    _touchTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_net.isRoleConnected('pc')) return;
      if (_dx.abs() >= 1.0 || _dy.abs() >= 1.0) {
        final ix = _dx.round();
        final iy = _dy.round();
        _dx -= ix;
        _dy -= iy;
        _net.sendToRole('pc', WaslProtocol.cmdPcMouseMove, {'dx': ix, 'dy': iy});
      }
      if (_scrollY.abs() >= 8.0) {
        final sc = (-_scrollY * 4.5).round();
        _scrollY = 0;
        _net.sendToRole('pc', WaslProtocol.cmdPcMouseScroll, {'delta': sc});
      }
    });

    _boot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshPerms();
  }

  Future<void> _boot() async {
    await AndroidBridge.setPersistentBackground(true);
    await _net.startServer();
    await _net.autoConnectSavedPeer();
    final ips = await _net.getLocalIps();
    await _refreshPerms();
    final files = await AndroidBridge.listPhoneFiles(category: _fileCat);
    if (mounted) {
      setState(() {
        _ips = ips;
        _files = files;
      });
    }
  }

  Future<void> _refreshPerms() async {
    final p = await AndroidBridge.checkPermissions();
    if (mounted) setState(() => _perms = p);
  }

  Future<void> _requestCastPermission() async {
    if (_requestingCast) return;
    setState(() => _requestingCast = true);
    final ok = await AndroidBridge.requestScreenCapture();
    await Future.delayed(const Duration(milliseconds: 250));
    await _refreshPerms();
    if (!mounted) return;
    setState(() => _requestingCast = false);
    final nowActive = ok || _perms['screenCapture'] == true;
    _toast(nowActive
        ? 'تم تفعيل البث واللقطة بنجاح ✓'
        : 'لم يتم تفعيل البث — اضغط "بدء الآن" في نافذة أندرويد');
    if (nowActive) {
      _net.broadcastCommand(WaslProtocol.cmdStreamReady, {'role': 'phone'});
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _handleCommand(Map<String, dynamic> msg, WaslSession session) async {
    final type = msg['type']?.toString() ?? '';
    switch (type) {
      case WaslProtocol.cmdDeepDiagnostics:
      case WaslProtocol.cmdStatus:
        final d = await AndroidBridge.getDeepDiagnostics();
        session.sendJson(WaslProtocol.cmdDeepDiagnosticsResponse, {'data': d});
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
            .map((e) => {'x': ((e as Map)['x'] as num).toDouble(), 'y': (e['y'] as num).toDouble()})
            .toList();
        await AndroidBridge.performSmoothPath(pts, durationMs: (msg['durationMs'] as num?)?.toInt() ?? 220);
        break;
      case WaslProtocol.cmdPhoneWake:
        await AndroidBridge.wakeScreenOnly(swipeUp: msg['swipeUp'] == true);
        break;
      case WaslProtocol.cmdPhoneUnlockPin:
        await AndroidBridge.unlockPhoneWithPin(msg['pin']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneUnlockPattern:
        final nodes = (msg['pattern'] as List<dynamic>? ?? []).map((e) => (e as num).toInt()).toList();
        await AndroidBridge.unlockPhoneWithPattern(nodes);
        break;
      case WaslProtocol.cmdPhoneMotionAlarm:
        await AndroidBridge.setMotionAlarm(enabled: msg['enabled'] == true, siren: true);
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
      case WaslProtocol.cmdClipboardBroadcast:
      case WaslProtocol.cmdPhoneClipboard:
        await AndroidBridge.setClipboard(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhonePullClipboard:
        session.sendJson(WaslProtocol.cmdPhoneClipboardResponse, {'text': await AndroidBridge.getClipboard()});
        break;
      case WaslProtocol.cmdPhoneScreenshot:
        final bytes = await AndroidBridge.captureSingleFrame(silent: msg['silent'] != false);
        if (bytes != null) {
          session.sendFrame(WaslProtocol.framePhoneScreenshot, bytes);
        } else {
          session.sendJson(WaslProtocol.cmdStreamError, {
            'role': 'phone',
            'reason': 'إذن البث غير مفعّل — افتح الهاتف واضغط "تفعيل البث واللقطة" من الرئيسية',
          });
        }
        break;
      case WaslProtocol.cmdPhoneStreamStart:
        final started = await AndroidBridge.startLiveStream(
          fps: (msg['fps'] as num?)?.toInt() ?? 5,
          quality: (msg['quality'] as num?)?.toInt() ?? 46,
          maxWidth: (msg['maxWidth'] as num?)?.toInt() ?? 540,
        );
        if (started) {
          session.sendJson(WaslProtocol.cmdStreamReady, {'role': 'phone'});
        } else {
          session.sendJson(WaslProtocol.cmdStreamError, {
            'role': 'phone',
            'reason': 'افتح الهاتف واضغط زر "تفعيل البث واللقطة" أولاً ثم أعد الضغط على بث حي',
          });
        }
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
        await AndroidBridge.triggerFakeCall(callerName: msg['caller']?.toString() ?? 'الكمبيوتر');
        break;
      case WaslProtocol.cmdPhoneSpeakTts:
        await AndroidBridge.speakText(msg['text']?.toString() ?? '', loud: msg['loud'] == true);
        break;
      case WaslProtocol.cmdPhoneRingAlert:
        await AndroidBridge.triggerSiren(msg['play'] == true);
        break;
      case WaslProtocol.cmdPhoneTorchStrobe:
        await AndroidBridge.triggerTorchStrobe(cycles: (msg['cycles'] as num?)?.toInt() ?? 6);
        break;
      case WaslProtocol.cmdPhoneSetChannelVolume:
        await AndroidBridge.setVolumeChannel(msg['channel']?.toString() ?? 'music', (msg['percent'] as num?)?.toInt() ?? 50);
        break;
      case WaslProtocol.cmdSilenceAll:
        await AndroidBridge.setRingerMode('silent');
        await AndroidBridge.stopLocalTrack();
        break;
      case WaslProtocol.cmdPhoneRingerMode:
        await AndroidBridge.setRingerMode(msg['mode']?.toString() ?? 'normal');
        break;
      case WaslProtocol.cmdPhoneVibrate:
        await AndroidBridge.vibratePattern(msg['pattern']?.toString() ?? 'gentle');
        break;
      case WaslProtocol.cmdPhoneSetAlarm:
        await AndroidBridge.setSystemAlarm(
          hour: (msg['hour'] as num?)?.toInt() ?? 7,
          minute: (msg['minute'] as num?)?.toInt() ?? 0,
          label: msg['label']?.toString() ?? 'منبه وصل لينك',
        );
        break;
      case WaslProtocol.cmdPhoneSetTimer:
        _startTimer((msg['minutes'] as num?)?.toInt() ?? 10, msg['action']?.toString() ?? 'lock_screen', session);
        break;
      case WaslProtocol.cmdPhoneCancelTimer:
        _usageTimer?.cancel();
        _timerSec = 0;
        session.sendJson(WaslProtocol.cmdPhoneTimerTick, {'remaining': 0});
        break;
      case WaslProtocol.cmdHomeScene:
        final sc = msg['scene']?.toString() ?? '';
        if (sc == 'sleep_all') {
          await AndroidBridge.setRingerMode('silent');
          await AndroidBridge.performGlobalAction('lock_screen');
        } else if (sc == 'cinema') {
          await AndroidBridge.setRingerMode('vibrate');
          await AndroidBridge.setScreenBrightness(25);
        }
        break;
      case WaslProtocol.cmdPhoneRunMacro:
        final m = msg['macro']?.toString() ?? '';
        if (m == 'sleep') {
          await AndroidBridge.setScreenBrightness(15);
          await AndroidBridge.setRingerMode('silent');
          await AndroidBridge.stopLocalTrack();
          await AndroidBridge.performGlobalAction('lock_screen');
        } else if (m == 'find_phone') {
          await AndroidBridge.triggerSiren(true);
          await AndroidBridge.triggerTorchStrobe(cycles: 8);
          await AndroidBridge.vibratePattern('sos');
        } else if (m == 'study') {
          await AndroidBridge.setRingerMode('vibrate');
          _startTimer(45, 'home_notify', session);
        } else if (m == 'need_phone') {
          await AndroidBridge.showFullScreenBanner(title: 'أحتاج الهاتف', body: 'يرجى تسليم الهاتف للكمبيوتر قريباً', withSound: true);
          _startTimer(3, 'home_notify', session);
        }
        break;
      case WaslProtocol.cmdPhoneListApps:
        session.sendJson(WaslProtocol.cmdPhoneAppsResponse, {'apps': await AndroidBridge.listInstalledApps()});
        break;
      case WaslProtocol.cmdPhoneLaunchApp:
        await AndroidBridge.launchApp(msg['package']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneListAudio:
        session.sendJson(WaslProtocol.cmdPhoneAudioResponse, {'tracks': await AndroidBridge.listAudioTracks()});
        break;
      case WaslProtocol.cmdPhoneAudioControl:
        final a = msg['action']?.toString() ?? 'play';
        if (a == 'play') {
          await AndroidBridge.playLocalTrack(msg['path']?.toString() ?? '', msg['title']?.toString() ?? '');
        } else if (a == 'pause') {
          await AndroidBridge.pauseLocalTrack();
        } else {
          await AndroidBridge.stopLocalTrack();
        }
        break;
      case WaslProtocol.cmdPhoneListFiles:
        session.sendJson(WaslProtocol.cmdPhoneFilesResponse, {
          'files': await AndroidBridge.listPhoneFiles(category: msg['category']?.toString() ?? 'all'),
        });
        break;
      case WaslProtocol.cmdPhonePullFile:
        final b64 = await AndroidBridge.readFileBase64(msg['path']?.toString() ?? '');
        if (b64 != null) {
          session.sendJson(WaslProtocol.cmdFileMeta, {'name': msg['name'] ?? 'file.bin'});
          session.sendFrame(WaslProtocol.frameFileToPc, base64Decode(b64));
        }
        break;
      case WaslProtocol.cmdFileMeta:
        _incomingFile = msg['name']?.toString() ?? 'file.bin';
        break;
    }
  }

  void _startTimer(int minutes, String action, WaslSession session) {
    _usageTimer?.cancel();
    _timerSec = minutes * 60;
    _timerAction = action;
    _usageTimer = Timer.periodic(const Duration(seconds: 1), (t) async {
      _timerSec--;
      if (_timerSec <= 0) {
        t.cancel();
        session.sendJson(WaslProtocol.cmdPhoneTimerTick, {'remaining': 0});
        if (_timerAction == 'lock_screen') {
          await AndroidBridge.performGlobalAction('lock_screen');
        } else {
          await AndroidBridge.performGlobalAction('home');
          await AndroidBridge.showFullScreenBanner(title: 'انتهى الوقت', body: 'انتهت مدة المؤقت', withSound: true);
        }
      } else if (_timerSec % 5 == 0) {
        session.sendJson(WaslProtocol.cmdPhoneTimerTick, {'remaining': _timerSec});
      }
    });
  }

  Future<void> _handleFrame(int kind, Uint8List bytes, WaslSession session) async {
    if (kind == WaslProtocol.framePcScreenshot) {
      if (mounted) setState(() => _pcFrame = bytes);
    } else if (kind == WaslProtocol.frameTvScreenshot || kind == WaslProtocol.frameTvLive) {
      if (mounted) setState(() => _tvFrame = bytes);
    } else if (kind == WaslProtocol.frameFileToPhone) {
      await AndroidBridge.saveReceivedFile(_incomingFile, base64Encode(bytes));
      _toast('تم حفظ الملف: $_incomingFile');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _touchTimer?.cancel();
    _usageTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _pcTextCtrl.dispose();
    _tvTextCtrl.dispose();
    _tvIpCtrl.dispose();
    _tvPinCtrl.dispose();
    _speakCtrl.dispose();
    _net.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = WaslTheme.paletteOf(widget.config.accentKey);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // شريط علوي بسيط وواضح
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  const AppLogoBadge(size: 36),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('وصل لينك', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                  ),
                  StatusDot(active: _peers.isNotEmpty, label: _peers.isNotEmpty ? 'متصل (${_peers.length})${_latency > 0 ? ' • ${_latency}ms' : ''}' : 'غير متصل'),
                ],
              ),
            ),
            Expanded(
              child: switch (_tab) {
                0 => _buildHomeTab(pal),
                1 => _buildPcTab(pal),
                2 => _buildTvTab(pal),
                _ => _buildSettingsTab(pal),
              },
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        height: 64,
        backgroundColor: WaslTheme.card,
        indicatorColor: pal.primary.withOpacity(0.22),
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_rounded), label: 'الرئيسية'),
          NavigationDestination(icon: Icon(Icons.computer_rounded), label: 'الكمبيوتر'),
          NavigationDestination(icon: Icon(Icons.tv_rounded), label: 'التلفاز'),
          NavigationDestination(icon: Icon(Icons.settings_rounded), label: 'الإعدادات'),
        ],
      ),
    );
  }

  // ======================= TAB 0: الرئيسية (نظيفة جداً ومرتبة) =======================
  Widget _buildHomeTab(WaslPalette pal) {
    final pcOn = _net.isRoleConnected('pc');
    final tvOn = _net.isRoleConnected('tv');
    final castOk = _perms['screenCapture'] == true;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      children: [
        // بطاقة رمز الربط والعنوان
        CleanCard(
          glass: widget.config.glassEffects,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('بيانات ربط هذا الهاتف', style: TextStyle(color: WaslTheme.muted, fontSize: 12)),
                    const SizedBox(height: 4),
                    Text('PIN: ${widget.config.fixedPin}',
                        style: TextStyle(color: pal.primary, fontSize: 22, fontWeight: FontWeight.bold)),
                    Text('IP: ${_ips.isNotEmpty ? _ips.first : "..."}',
                        style: const TextStyle(color: WaslTheme.muted, fontSize: 12.5)),
                  ],
                ),
              ),
              IconButton.filledTonal(
                icon: const Icon(Icons.copy_rounded),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: widget.config.fixedPin));
                  _toast('تم نسخ رمز PIN');
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // حالة الأجهزة الـ 3
        Row(
          children: [
            Expanded(
              child: CleanCard(
                glass: widget.config.glassEffects,
                borderColor: pcOn ? WaslTheme.ok.withOpacity(0.5) : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.computer_rounded, color: pcOn ? WaslTheme.ok : WaslTheme.muted, size: 26),
                    const SizedBox(height: 8),
                    const Text('الكمبيوتر', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 2),
                    Text(pcOn ? 'متصل الآن ✓' : 'غير متصل', style: TextStyle(color: pcOn ? WaslTheme.ok : WaslTheme.muted, fontSize: 12)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: CleanCard(
                glass: widget.config.glassEffects,
                borderColor: tvOn ? WaslTheme.ok.withOpacity(0.5) : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.tv_rounded, color: tvOn ? WaslTheme.ok : WaslTheme.muted, size: 26),
                    const SizedBox(height: 8),
                    const Text('التلفاز', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 2),
                    Text(tvOn ? 'متصل الآن ✓' : 'غير متصل', style: TextStyle(color: tvOn ? WaslTheme.ok : WaslTheme.muted, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // زر مباشر وواضح لتفعيل البث واللقطة (يتغيّر فورياً!)
        CleanCard(
          glass: widget.config.glassEffects,
          borderColor: castOk ? WaslTheme.ok.withOpacity(0.5) : pal.primary.withOpacity(0.5),
          child: Row(
            children: [
              Icon(castOk ? Icons.check_circle_rounded : Icons.cast_rounded,
                  color: castOk ? WaslTheme.ok : pal.primary, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(castOk ? 'البث واللقطة مُفعّلان ✓' : 'إذن بث ولقطة الشاشة',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    Text(castOk ? 'جاهز للبث على الكمبيوتر والتلفاز' : 'مطلوب مرة واحدة لتظهر الشاشة على الكمبيوتر',
                        style: const TextStyle(color: WaslTheme.muted, fontSize: 12)),
                  ],
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: castOk ? WaslTheme.ok : pal.primary,
                ),
                onPressed: _requestingCast ? null : _requestCastPermission,
                child: Text(_requestingCast ? '...' : (castOk ? 'مُفعّل' : 'تفعيل')),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // بث الهاتف على التلفاز + الأوضاع الذكية بضغطة واحدة
        CleanCard(
          glass: widget.config.glassEffects,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CleanSectionTitle(icon: Icons.auto_awesome_rounded, title: 'أوضاع ذكية وبث سريع', color: pal.primary),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionTileBtn(
                    icon: _mirroringToTv ? Icons.stop_screen_share_rounded : Icons.screen_share_rounded,
                    label: _mirroringToTv ? 'إيقاف البث على التلفاز' : 'بث شاشتي على التلفاز',
                    color: _mirroringToTv ? WaslTheme.danger : pal.primary,
                    active: _mirroringToTv,
                    onTap: () async {
                      if (_mirroringToTv) {
                        setState(() => _mirroringToTv = false);
                        await AndroidBridge.stopLiveStream();
                        _net.sendToRole('tv', WaslProtocol.cmdTvMirrorClose);
                        return;
                      }
                      if (!_net.isRoleConnected('tv')) {
                        _toast('اربط التلفاز أولاً من تبويب التلفاز');
                        return;
                      }
                      if (_perms['screenCapture'] != true) {
                        await _requestCastPermission();
                      }
                      final ok = await AndroidBridge.startLiveStream(fps: 5, quality: 45, maxWidth: 540);
                      if (ok) {
                        setState(() => _mirroringToTv = true);
                        _toast('جاري عرض شاشة هاتفك على التلفاز ✓');
                      } else {
                        _toast('فعّل إذن بث الشاشة أولاً');
                      }
                    },
                  ),
                  ActionTileBtn(
                    icon: Icons.movie_filter_rounded,
                    label: 'وضع الفيلم',
                    color: pal.secondary,
                    onTap: () async {
                      await AndroidBridge.setRingerMode('vibrate');
                      await AndroidBridge.setScreenBrightness(25);
                      _net.sendToRole('tv', WaslProtocol.cmdHomeScene, {'scene': 'cinema'});
                      _toast('تم تفعيل وضع الفيلم ✓');
                    },
                  ),
                  ActionTileBtn(
                    icon: Icons.bedtime_rounded,
                    label: 'نوم جميع الأجهزة',
                    color: WaslTheme.warn,
                    onTap: () async {
                      _net.sendToRole('pc', WaslProtocol.cmdPcPower, {'action': 'lock'});
                      _net.sendToRole('tv', WaslProtocol.cmdHomeScene, {'scene': 'sleep_all'});
                      await AndroidBridge.performGlobalAction('lock_screen');
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        CleanCard(
          glass: widget.config.glassEffects,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CleanSectionTitle(icon: Icons.record_voice_over_rounded, title: 'أكتب واجعل الجهاز يتكلم!', color: pal.secondary),
              const SizedBox(height: 8),
              TextField(
                controller: _speakCtrl,
                decoration: const InputDecoration(hintText: 'اكتب جملة ينطقها الكمبيوتر أو التلفاز...'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: ActionTileBtn(
                      icon: Icons.computer_rounded,
                      label: 'انطق في الكمبيوتر',
                      color: pal.primary,
                      onTap: () {
                        if (_speakCtrl.text.isNotEmpty) {
                          _net.sendToRole('pc', WaslProtocol.cmdPcSpeakTts, {'text': _speakCtrl.text});
                          _toast('تم إرسال الكلام للكمبيوتر ✓');
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ActionTileBtn(
                      icon: Icons.tv_rounded,
                      label: 'انطق في التلفاز',
                      color: pal.secondary,
                      onTap: () {
                        if (_speakCtrl.text.isNotEmpty) {
                          _net.sendToRole('tv', WaslProtocol.cmdPhoneSpeakTts, {'text': _speakCtrl.text, 'loud': true});
                          _toast('تم إرسال الكلام للتلفاز ✓');
                        }
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_discovered.isNotEmpty) ...[
          const SizedBox(height: 14),
          CleanSectionTitle(icon: Icons.wifi_find_rounded, title: 'أجهزة قريبة على نفس الشبكة', color: pal.primary),
          const SizedBox(height: 8),
          ..._discovered.map((d) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: CleanCard(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      Icon(d.role == 'tv' ? Icons.tv_rounded : Icons.computer_rounded, color: pal.primary),
                      const SizedBox(width: 10),
                      Expanded(child: Text('${d.name} (${d.ip})', style: const TextStyle(fontSize: 13))),
                      TextButton(
                        onPressed: () {
                          if (d.role == 'tv') {
                            _tvIpCtrl.text = d.ip;
                            setState(() => _tab = 2);
                          }
                        },
                        child: const Text('اختيار'),
                      ),
                    ],
                  ),
                ),
              )),
        ],
      ],
    );
  }

  // ======================= TAB 1: التحكم بالكمبيوتر =======================
  Widget _buildPcTab(WaslPalette pal) {
    final pcOn = _net.isRoleConnected('pc');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        children: [
          if (!pcOn)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: StatusDot(active: false, label: 'اربط الهاتف من برنامج الكمبيوتر أولاً'),
            ),
          // لوحة اللمس (مقفلة التمرير تماماً)
          Expanded(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => _activePointers++,
              onPointerMove: (e) {
                final s = widget.config.touchSensitivity;
                if (_activePointers >= 2) {
                  _scrollY += e.delta.dy;
                } else {
                  _dx += e.delta.dx * s;
                  _dy += e.delta.dy * s;
                }
              },
              onPointerUp: (_) {
                _activePointers = (_activePointers - 1).clamp(0, 10);
                if (_activePointers == 0 && _draggingLeft) {
                  _draggingLeft = false;
                  _net.sendToRole('pc', WaslProtocol.cmdPcMouseButton, {'button': 'left', 'down': false});
                }
              },
              onPointerCancel: (_) => _activePointers = 0,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _net.sendToRole('pc', WaslProtocol.cmdPcMouseClick, {'button': 'left'}),
                onDoubleTap: () => _net.sendToRole('pc', WaslProtocol.cmdPcMouseClick, {'button': 'double'}),
                onLongPressStart: (_) {
                  _draggingLeft = true;
                  _net.sendToRole('pc', WaslProtocol.cmdPcMouseButton, {'button': 'left', 'down': true});
                },
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: WaslTheme.card,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: pal.primary.withOpacity(0.45)),
                  ),
                  child: _pcFrame != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: Image.memory(_pcFrame!, fit: BoxFit.contain, gaplessPlayback: true),
                        )
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.mouse_rounded, size: 36, color: pal.primary.withOpacity(0.7)),
                            const SizedBox(height: 8),
                            const Text('لوحة لمس الكمبيوتر', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            const SizedBox(height: 4),
                            const Text('إصبع: تحريك • إصبعان: تمرير • ضغط مطوّل: سحب',
                                style: TextStyle(color: WaslTheme.muted, fontSize: 11.5)),
                          ],
                        ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: ActionTileBtn(icon: Icons.ads_click_rounded, label: 'يسار', color: pal.primary, onTap: () => _net.sendToRole('pc', WaslProtocol.cmdPcMouseClick, {'button': 'left'}))),
              const SizedBox(width: 8),
              Expanded(child: ActionTileBtn(icon: Icons.touch_app_rounded, label: 'يمين', color: pal.secondary, onTap: () => _net.sendToRole('pc', WaslProtocol.cmdPcMouseClick, {'button': 'right'}))),
              const SizedBox(width: 8),
              Expanded(child: ActionTileBtn(icon: Icons.screenshot_monitor_rounded, label: 'لقطة', color: WaslTheme.ok, onTap: () => _net.sendToRole('pc', WaslProtocol.cmdPcScreenshot))),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _pcTextCtrl,
                  decoration: const InputDecoration(hintText: 'اكتب نصاً للكمبيوتر...'),
                  onSubmitted: (v) {
                    if (v.isNotEmpty) {
                      _net.sendToRole('pc', WaslProtocol.cmdPcText, {'text': v});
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
                    _net.sendToRole('pc', WaslProtocol.cmdPcText, {'text': _pcTextCtrl.text});
                    _pcTextCtrl.clear();
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(icon: const Icon(Icons.volume_down_rounded), onPressed: () => _net.sendToRole('pc', WaslProtocol.cmdPcMedia, {'action': 'vol_down'})),
              IconButton(icon: const Icon(Icons.volume_off_rounded), onPressed: () => _net.sendToRole('pc', WaslProtocol.cmdPcMedia, {'action': 'vol_mute'})),
              IconButton(icon: const Icon(Icons.play_arrow_rounded), onPressed: () => _net.sendToRole('pc', WaslProtocol.cmdPcMedia, {'action': 'play_pause'})),
              IconButton(icon: const Icon(Icons.volume_up_rounded), onPressed: () => _net.sendToRole('pc', WaslProtocol.cmdPcMedia, {'action': 'vol_up'})),
              IconButton(icon: const Icon(Icons.lock_rounded), onPressed: () => _net.sendToRole('pc', WaslProtocol.cmdPcPower, {'action': 'lock'})),
            ],
          ),
        ],
      ),
    );
  }

  // ======================= TAB 2: ريموت التلفاز الكامل =======================
  Widget _buildTvTab(WaslPalette pal) {
    final tvOn = _net.isRoleConnected('tv');
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        if (!tvOn)
          CleanCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CleanSectionTitle(icon: Icons.tv_rounded, title: 'ربط التلفاز (مرة واحدة فقط)', color: pal.primary),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _tvIpCtrl, decoration: const InputDecoration(labelText: 'IP التلفاز'))),
                    const SizedBox(width: 8),
                    SizedBox(width: 105, child: TextField(controller: _tvPinCtrl, decoration: const InputDecoration(labelText: 'PIN'))),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        final ok = await _net.connectToPeer(ip: _tvIpCtrl.text.trim(), pin: _tvPinCtrl.text.trim(), roleHint: 'tv');
                        _toast(ok ? 'تم ربط التلفاز بنجاح ✓' : 'تعذر الربط — تأكد من IP و PIN');
                      },
                      child: const Text('ربط'),
                    ),
                  ],
                ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: StatusDot(active: true, label: 'التلفاز متصل وجاهز للتحكم'),
          ),
        const SizedBox(height: 10),
        CleanCard(
          padding: const EdgeInsets.all(16),
          child: TvRemotePad(
            accent: pal.primary,
            onKey: (k) => _net.sendToRole('tv', WaslProtocol.cmdTvRemoteKey, {'key': k}),
          ),
        ),
        const SizedBox(height: 12),
        CleanCard(
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _tvTextCtrl,
                      decoration: const InputDecoration(hintText: 'اكتب للبحث أو إرسال رسالة للتلفاز...'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'إرسال كنص',
                    icon: const Icon(Icons.keyboard_rounded),
                    onPressed: () {
                      if (_tvTextCtrl.text.isNotEmpty) {
                        _net.sendToRole('tv', WaslProtocol.cmdPhoneInputText, {'text': _tvTextCtrl.text});
                        _tvTextCtrl.clear();
                      }
                    },
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: 'عرض كإشعار على التلفاز',
                    icon: const Icon(Icons.campaign_rounded),
                    onPressed: () {
                      if (_tvTextCtrl.text.isNotEmpty) {
                        _net.sendToRole('tv', WaslProtocol.cmdTvNotify, {'title': 'رسالة من الهاتف', 'body': _tvTextCtrl.text});
                        _tvTextCtrl.clear();
                      }
                    },
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: 'فتح الرابط على التلفاز',
                    icon: const Icon(Icons.open_in_new_rounded),
                    onPressed: () {
                      final u = _tvTextCtrl.text.trim();
                      if (u.startsWith('http')) {
                        _net.sendToRole('tv', WaslProtocol.cmdTvOpenUrl, {'url': u});
                        _tvTextCtrl.clear();
                        _toast('تم فتح الرابط على التلفاز ✓');
                      } else {
                        _toast('أدخل رابطاً يبدأ بـ http أو https');
                      }
                    },
                  ),
                ],
              ),
              if (_tvFrame != null) ...[
                const SizedBox(height: 10),
                ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(_tvFrame!, fit: BoxFit.contain)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ======================= TAB 3: الصلاحيات، الملفات والإعدادات =======================
  Widget _buildSettingsTab(WaslPalette pal) {
    final castOk = _perms['screenCapture'] == true;
    final accOk = _perms['accessibility'] == true;
    final batOk = _perms['ignoringBattery'] == true;
    final ovlOk = _perms['overlay'] == true;
    final permDone = [accOk, castOk, batOk, ovlOk].where((e) => e).length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        CleanCard(
          child: Column(
            children: [
              CleanSectionTitle(
                icon: Icons.verified_user_rounded,
                title: 'الصلاحيات الأساسية ($permDone/4)',
                color: WaslTheme.ok,
                trailing: IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _refreshPerms),
              ),
              _permRow('التحكم الكامل وفتح القفل (الوصول)', accOk, () => AndroidBridge.openAccessibilitySettings()),
              _permRow('إذن بث ولقطة الشاشة', castOk, _requestCastPermission),
              _permRow('استثناء البطارية للاتصال الدائم', batOk, () => AndroidBridge.requestIgnoreBatteryOptimizations()),
              _permRow('الظهور فوق التطبيقات (للافتات والمكالمة)', ovlOk, () => AndroidBridge.openSystemSettings('overlay')),
              const SizedBox(height: 6),
              ActionTileBtn(
                icon: Icons.rocket_launch_rounded,
                label: 'تشغيل تلقائي لهواتف Xiaomi / MIUI',
                color: WaslTheme.warn,
                onTap: () => AndroidBridge.openSystemSettings('miui_autostart'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        CleanCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CleanSectionTitle(
                icon: Icons.system_update_rounded,
                title: 'التحديث التلقائي من GitHub (v${WaslAutoUpdater.currentVersion})',
                color: WaslTheme.ok,
              ),
              const SizedBox(height: 8),
              if (_updateInfo != null && _updateInfo!.hasUpdate)
                ActionTileBtn(
                  icon: Icons.download_rounded,
                  label: 'تنزيل التحديث الجديد (${_updateInfo!.latestVersion})',
                  color: WaslTheme.ok,
                  onTap: () => AndroidBridge.openUrl(_updateInfo!.assetUrl ?? _updateInfo!.releaseUrl),
                )
              else
                ActionTileBtn(
                  icon: Icons.refresh_rounded,
                  label: _checkingUpdate ? 'جاري الفحص...' : 'التحقق من وجود تحديث',
                  color: pal.primary,
                  onTap: () async {
                    setState(() => _checkingUpdate = true);
                    final info = await WaslAutoUpdater.checkLatest();
                    if (!mounted) return;
                    setState(() { _checkingUpdate = false; _updateInfo = info; });
                    if (info == null) _toast('تعذر الاتصال بـ GitHub');
                    else if (info.hasUpdate) _toast('يوجد تحديث جديد: ${info.latestVersion}');
                    else _toast('لديك أحدث إصدار ✓');
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        CleanCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CleanSectionTitle(icon: Icons.palette_rounded, title: 'المظهر ووضع الجهاز', color: pal.primary),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: WaslTheme.palettes.values.map((p) => ChoiceChip(
                  label: Text(p.label),
                  selected: widget.config.accentKey == p.key,
                  onSelected: (_) async {
                    widget.config.accentKey = p.key;
                    await widget.config.save();
                    widget.onConfigChanged();
                  },
                )).toList(),
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: widget.config.glassEffects,
                title: const Text('تأثيرات الزجاج الخفيف', style: TextStyle(fontSize: 13.5)),
                subtitle: const Text('اتركها مغلقة لأقل استهلاك بطارية ورام', style: TextStyle(fontSize: 11.5, color: WaslTheme.muted)),
                onChanged: (v) async {
                  widget.config.glassEffects = v;
                  await widget.config.save();
                  widget.onConfigChanged();
                },
              ),
              const SizedBox(height: 6),
              ActionTileBtn(
                icon: Icons.tv_rounded,
                label: 'تحويل هذا الجهاز إلى وضع التلفاز (TV)',
                color: pal.secondary,
                onTap: () async {
                  widget.config.deviceMode = 'tv';
                  await widget.config.save();
                  widget.onConfigChanged();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        CleanCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CleanSectionTitle(
                icon: Icons.folder_rounded,
                title: 'ملفاتي (إرسال للكمبيوتر)',
                color: pal.primary,
                trailing: IconButton(
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: () async {
                    final l = await AndroidBridge.listPhoneFiles(category: _fileCat);
                    if (mounted) setState(() => _files = l);
                  },
                ),
              ),
              const SizedBox(height: 6),
              ..._files.take(10).map((f) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.insert_drive_file_rounded, color: pal.primary),
                    title: Text(f['name']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: IconButton(
                      icon: const Icon(Icons.send_rounded, color: WaslTheme.ok),
                      onPressed: () async {
                        final b64 = await AndroidBridge.readFileBase64(f['path']?.toString() ?? '');
                        if (b64 != null) {
                          try {
                            _net.sendToRole('pc', WaslProtocol.cmdFileMeta, {'name': f['name']});
                            _net.sendFrameToRole('pc', WaslProtocol.frameFileToPc, base64Decode(b64));
                            _toast('تم إرسال ${f['name']} للكمبيوتر');
                          } catch (_) {
                            _toast('تعذر قراءة الملف');
                          }
                        }
                      },
                    ),
                  )),
            ],
          ),
        ),
      ],
    );
  }

  Widget _permRow(String title, bool ok, VoidCallback onTap) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(ok ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
          color: ok ? WaslTheme.ok : WaslTheme.warn),
      title: Text(title, style: const TextStyle(fontSize: 13)),
      trailing: FilledButton.tonal(
        style: FilledButton.styleFrom(
          backgroundColor: ok ? WaslTheme.ok.withOpacity(0.18) : null,
          foregroundColor: ok ? WaslTheme.ok : null,
        ),
        onPressed: onTap,
        child: Text(ok ? 'مُفعّل ✓' : 'تفعيل'),
      ),
    );
  }
}
