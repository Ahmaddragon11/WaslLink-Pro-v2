import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/auto_updater.dart';
import '../core/config_store.dart';
import '../core/file_transfer_manager.dart';
import '../core/network_engine.dart';
import '../core/protocol.dart';
import '../platform/windows_controller.dart';
import 'qr_widget.dart';
import 'theme.dart';

class PcDashboard extends StatefulWidget {
  final WaslConfigStore config;
  final VoidCallback onConfigChanged;

  const PcDashboard({
    super.key,
    required this.config,
    required this.onConfigChanged,
  });

  @override
  State<PcDashboard> createState() => _PcDashboardState();
}

class _PcDashboardState extends State<PcDashboard> {
  late WaslNetworkEngine _engine;
  late WaslFileTransferManager _transfers;
  final WindowsController _win = WindowsController();

  int _tabIndex = 0;
  List<String> _localIps = [];
  List<DiscoveredDevice> _discovered = [];
  List<WaslSession> _peers = [];
  List<TransferTask> _tasks = [];
  final List<String> _logs = [];
  final List<String> _clipHistory = [];
  int _latencyMs = 0;
  UpdateInfo? _updateInfo;
  bool _checkingUpdate = false;

  // الاتصال بالهاتف والتلفاز
  final _phoneIpCtrl = TextEditingController();
  final _phonePinCtrl = TextEditingController();
  final _tvIpCtrl = TextEditingController();
  final _tvPinCtrl = TextEditingController();
  final _sharedNoteCtrl = TextEditingController();

  // شاشة الهاتف + فتح القفل + التطبيقات
  Uint8List? _phoneFrame;
  bool _phoneStreaming = false;
  String _streamPreset = 'balanced'; // low | balanced | hd
  final List<Map<String, double>> _dragPoints = [];
  final _phoneTextCtrl = TextEditingController();
  final _phoneUrlCtrl = TextEditingController();
  final _unlockPinCtrl = TextEditingController();
  final _unlockPatternCtrl = TextEditingController(text: '1-2-3-6-9');
  List<Map<String, String>> _phoneApps = [];
  String _phoneAppSearch = '';
  bool _lockGuardOn = false;
  String? _focusGuardPkg;

  // الفحص الشامل والمؤقت والمنبه وإنذار الحركة
  Map<String, dynamic> _diag = {};
  double _brightness = 60;
  bool _keepAwake = false;
  bool _motionAlarmOn = false;
  String? _motionAlertText;
  int _timerMinutes = 15;
  String _timerAction = 'lock';
  int _timerRemainingSec = 0;
  int _alarmHour = 7;
  int _alarmMin = 30;
  final _alarmLabelCtrl = TextEditingController(text: 'منبه وصل لينك');

  // الصوت والتنبيهات والموسيقى
  String _ttsTarget = 'phone';
  final _ttsCtrl = TextEditingController();
  bool _ttsLoud = true;
  final _bannerTitleCtrl = TextEditingController(text: 'رسالة مهمة');
  final _bannerMsgCtrl = TextEditingController();
  String? _lastBannerAck;
  final _fakeCallerCtrl = TextEditingController(text: 'الوالد');
  double _volMedia = 60;
  double _volRing = 70;
  double _volAlarm = 80;
  bool _torchOn = false;
  bool _sirenOn = false;
  List<Map<String, dynamic>> _audioTracks = [];

  // التلفاز
  Uint8List? _tvFrame;
  bool _mirrorPcToTv = false;
  Timer? _pcMirrorTimer;
  List<Map<String, String>> _tvApps = [];
  String _tvAppSearch = '';
  final _tvTextCtrl = TextEditingController();
  final _tvUrlCtrl = TextEditingController();

  // مركز الملفات والتنزيلات المتقدم
  String _phoneFileCategory = 'all';
  String _phoneFileSearch = '';
  List<Map<String, dynamic>> _phoneFiles = [];
  String _pcFolderKey = 'received'; // received | downloads | desktop | documents | pictures
  List<Map<String, dynamic>> _pcFiles = [];
  String? _pendingLegacyFileName;

  StreamSubscription? _discSub;
  StreamSubscription? _peersSub;
  StreamSubscription? _tasksSub;
  StreamSubscription? _logSub;
  StreamSubscription? _latSub;

  @override
  void initState() {
    super.initState();
    _engine = WaslNetworkEngine(config: widget.config, deviceRole: 'pc');
    _transfers = WaslFileTransferManager(
      engine: _engine,
      windowsController: _win,
      onReceivedCompleted: () {
        _loadPcFiles();
        _toast('اكتمل تنزيل الملف في Downloads\\WaslLink ✓');
      },
    );
    // التوقيع الصحيح لـ WaslNetworkEngine
    _engine.onCommand = (msg, session) => _handleIncomingJson(session, msg);
    _engine.onFrame = (kind, bytes, session) => _handleIncomingFrame(session, kind, bytes);

    _phoneIpCtrl.text = widget.config.savedPeers['phone']?['ip'] ?? '';
    _tvIpCtrl.text = widget.config.savedPeers['tv']?['ip'] ?? '';
    _unlockPinCtrl.text = widget.config.savedUnlockPin ?? '';
    if ((widget.config.savedUnlockPattern ?? '').isNotEmpty) {
      _unlockPatternCtrl.text = widget.config.savedUnlockPattern!;
    }

    _discSub = _engine.discoveredDevices.listen((d) {
      if (mounted) setState(() => _discovered = d);
    });
    _peersSub = _engine.connectedPeersStream.listen((p) {
      if (mounted) setState(() => _peers = p);
    });
    _tasksSub = _transfers.tasksStream.listen((t) {
      if (mounted) setState(() => _tasks = t);
    });
    _logSub = _engine.logs.listen((l) {
      if (mounted) {
        setState(() {
          _logs.insert(0, l);
          if (_logs.length > 60) _logs.removeLast();
        });
      }
    });
    _latSub = _engine.latencyMs.listen((ms) {
      if (mounted) setState(() => _latencyMs = ms);
    });

    _boot();
  }

  Future<void> _boot() async {
    await _engine.startServer();
    await _engine.startDiscovery(advertiseSelf: true);
    final ips = await _engine.getLocalIps();
    await _loadPcFiles();
    if (mounted) setState(() => _localIps = ips);
    await _engine.autoConnectSavedPeer();
  }

  Future<void> _loadPcFiles() async {
    final list = await _win.listPcFiles(folder: _pcFolderKey);
    if (mounted) setState(() => _pcFiles = list);
  }

  @override
  void dispose() {
    _pcMirrorTimer?.cancel();
    _discSub?.cancel();
    _peersSub?.cancel();
    _tasksSub?.cancel();
    _logSub?.cancel();
    _latSub?.cancel();
    _phoneIpCtrl.dispose();
    _phonePinCtrl.dispose();
    _tvIpCtrl.dispose();
    _tvPinCtrl.dispose();
    _sharedNoteCtrl.dispose();
    _phoneTextCtrl.dispose();
    _phoneUrlCtrl.dispose();
    _unlockPinCtrl.dispose();
    _unlockPatternCtrl.dispose();
    _alarmLabelCtrl.dispose();
    _ttsCtrl.dispose();
    _bannerTitleCtrl.dispose();
    _bannerMsgCtrl.dispose();
    _fakeCallerCtrl.dispose();
    _tvTextCtrl.dispose();
    _tvUrlCtrl.dispose();
    _transfers.dispose();
    _engine.dispose();
    super.dispose();
  }

  bool get _phoneConnected => _peers.any((s) => s.peerRole == 'phone');
  bool get _tvConnected => _peers.any((s) => s.peerRole == 'tv');
  int get _activeTransfersCount => _tasks.where((t) => t.status == 'active').length;

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? WaslTheme.danger : WaslTheme.surfaceAlt,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  bool _sendPhone(String type, [Map<String, dynamic>? data]) {
    final ok = _engine.sendToRole('phone', type, data);
    if (!ok) _toast('الهاتف غير متصل حالياً', error: true);
    return ok;
  }

  bool _sendTv(String type, [Map<String, dynamic>? data]) {
    final ok = _engine.sendToRole('tv', type, data);
    if (!ok) _toast('التلفاز غير متصل حالياً', error: true);
    return ok;
  }

  ({int fps, int quality, int width}) _streamConfigForPreset() {
    return switch (_streamPreset) {
      'low' => (fps: 4, quality: 38, width: 420),
      'hd' => (fps: 8, quality: 65, width: 720),
      _ => (fps: 6, quality: 50, width: 540),
    };
  }

  Future<void> _handleIncomingJson(WaslSession session, Map<String, dynamic> msg) async {
    if (await _transfers.handleJson(session, msg)) return;

    final type = msg['type']?.toString() ?? '';
    switch (type) {
      case WaslProtocol.cmdDeepDiagnosticsResponse:
      case WaslProtocol.cmdStatusResponse:
        if (mounted) {
          setState(() {
            _diag = Map<String, dynamic>.from(msg);
            if (msg['brightness'] is num) {
              _brightness = (msg['brightness'] as num).toDouble().clamp(0, 100);
            }
          });
        }
        break;
      case WaslProtocol.cmdPhoneAppsResponse:
        final raw = (msg['apps'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => {'name': '${e['name'] ?? ''}', 'package': '${e['package'] ?? ''}'})
            .toList();
        if (mounted) {
          setState(() {
            if (session.peerRole == 'tv' || msg['source'] == 'tv') {
              _tvApps = raw;
            } else {
              _phoneApps = raw;
            }
          });
        }
        break;
      case WaslProtocol.cmdPhoneAudioResponse:
        final raw = (msg['tracks'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (mounted) setState(() => _audioTracks = raw);
        break;
      case WaslProtocol.cmdPhoneFilesResponse:
        final raw = (msg['files'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (mounted) setState(() => _phoneFiles = raw);
        break;
      case WaslProtocol.cmdPhoneTimerTick:
        if (mounted) {
          setState(() => _timerRemainingSec = (msg['remaining'] as num?)?.toInt() ?? 0);
        }
        break;
      case WaslProtocol.cmdPhoneBannerAck:
        if (mounted) {
          setState(() => _lastBannerAck = 'تمت قراءة اللافتة في ${TimeOfDay.now().format(context)}');
        }
        _toast('تأكيد: تمت قراءة اللافتة على الهاتف ✓');
        break;
      case WaslProtocol.cmdPhoneMotionAlert:
        if (mounted) {
          setState(() => _motionAlertText = 'تنبيه حركة! تم تحريك الهاتف للتو (${TimeOfDay.now().format(context)})');
        }
        _toast('تحذير: تم رصد حركة على الهاتف!', error: true);
        break;
      case WaslProtocol.cmdPhoneClipboardResponse:
      case WaslProtocol.cmdClipboardBroadcast:
        final text = msg['text']?.toString() ?? '';
        if (text.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: text));
          if (mounted) {
            setState(() {
              _clipHistory.remove(text);
              _clipHistory.insert(0, text);
              if (_clipHistory.length > 8) _clipHistory.removeLast();
            });
          }
          _toast('تم استلام نص الحافظة من ${session.peerName}');
        }
        break;
      case WaslProtocol.cmdSharedNote:
        final note = msg['text']?.toString() ?? '';
        if (note.isNotEmpty && mounted) {
          setState(() => _sharedNoteCtrl.text = note);
          _toast('ملاحظة مشتركة جديدة من ${session.peerName}');
        }
        break;
      case WaslProtocol.cmdStreamError:
        _toast(msg['message']?.toString() ?? 'تعذر البث', error: true);
        if (mounted && session.peerRole != 'tv') {
          setState(() => _phoneStreaming = false);
        }
        break;
      case WaslProtocol.cmdFileMeta:
        _pendingLegacyFileName = msg['name']?.toString() ?? 'file.bin';
        break;
      case WaslProtocol.cmdFileSaved:
        _toast('تم حفظ الملف على ${session.peerName}: ${msg['name'] ?? ''}');
        break;

      // طلبات الهاتف لتصفح وسحب ملفات الكمبيوتر + تشخيص الكمبيوتر + تشغيل تطبيقات سريعة
      case WaslProtocol.cmdPcListFiles:
        final folder = msg['folder']?.toString() ?? 'downloads';
        final files = await _win.listPcFiles(folder: folder);
        session.sendJson(WaslProtocol.cmdPcFilesResponse, {'folder': folder, 'files': files});
        break;
      case WaslProtocol.cmdPcPullFile:
        final path = msg['path']?.toString() ?? '';
        final name = msg['name']?.toString() ?? path.split(RegExp(r'[/\\]')).last;
        if (path.isNotEmpty) {
          unawaited(_transfers.sendFile(targetRole: session.peerRole, localPath: path, fileName: name));
        }
        break;
      case WaslProtocol.cmdPcDiagnostics:
        final diag = await _win.getPcDiagnostics();
        session.sendJson(WaslProtocol.cmdPcDiagnosticsResponse, diag);
        break;
      case WaslProtocol.cmdPcLaunchApp:
        await _win.launchPcQuickApp(msg['app']?.toString() ?? '');
        break;

      // أوامر الهاتف للتحكم بالكمبيوتر
      case WaslProtocol.cmdPcMouseMove:
        _win.moveMouseRelative((msg['dx'] as num?)?.toInt() ?? 0, (msg['dy'] as num?)?.toInt() ?? 0);
        break;
      case WaslProtocol.cmdPcMouseClick:
        _win.clickMouse(msg['button']?.toString() ?? 'left');
        break;
      case WaslProtocol.cmdPcMouseButton:
        _win.mouseButtonState(msg['button']?.toString() ?? 'left', msg['down'] == true);
        break;
      case WaslProtocol.cmdPcMouseScroll:
        _win.scrollMouse((msg['delta'] as num?)?.toInt() ?? 0, horizontal: msg['horizontal'] == true);
        break;
      case WaslProtocol.cmdPcKeyPress:
        _win.performShortcut(msg['key']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcText:
        await _win.typeText(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcMedia:
        _win.mediaAction(msg['action']?.toString() ?? 'play_pause');
        break;
      case WaslProtocol.cmdPcMacro:
        await _win.runPcMacro(msg['macro']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcPower:
        await _win.powerAction(msg['action']?.toString() ?? 'lock');
        break;
      case WaslProtocol.cmdPcPowerTimer:
        await _win.powerAction(
          msg['action']?.toString() ?? 'shutdown_timer',
          delaySeconds: (msg['seconds'] as num?)?.toInt() ?? 1800,
        );
        break;
      case WaslProtocol.cmdPcOpenUrl:
        await _win.openUrl(msg['url']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcSpeakTts:
        await _win.speakText(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcNotify:
        _toast('إشعار من ${session.peerName}: ${msg['body'] ?? msg['title'] ?? ''}');
        break;
      case WaslProtocol.cmdPcScreenshot:
        final bytes = await _win.captureScreenJpeg(quality: 52);
        if (bytes != null) {
          session.sendFrame(WaslProtocol.framePcScreenshot, bytes);
        }
        break;
      case WaslProtocol.cmdSilenceAll:
        _win.mediaAction('mute');
        break;
      case WaslProtocol.cmdHomeScene:
        if (msg['scene'] == 'sleep_all') {
          await _win.powerAction('lock');
        }
        break;
    }
  }

  Future<void> _handleIncomingFrame(WaslSession session, int kind, Uint8List bytes) async {
    if (await _transfers.handleFrame(session, kind, bytes)) return;

    if (kind == WaslProtocol.framePhoneLive || kind == WaslProtocol.framePhoneScreenshot) {
      if (mounted) setState(() => _phoneFrame = bytes);
    } else if (kind == WaslProtocol.frameTvLive || kind == WaslProtocol.frameTvScreenshot) {
      if (mounted) setState(() => _tvFrame = bytes);
    } else if (kind == WaslProtocol.frameFileToPc) {
      final name = _pendingLegacyFileName ?? 'phone_file_${DateTime.now().millisecondsSinceEpoch}.bin';
      final saved = await _win.saveFileToPc(name, bytes);
      if (saved != null) {
        await _loadPcFiles();
        _toast('تم حفظ الملف على الكمبيوتر: $name');
        session.sendJson(WaslProtocol.cmdFileSaved, {'name': name, 'path': saved});
      }
    }
  }

  Future<void> _connectViaQrUri(String raw) async {
    final parsed = WaslQrCodec.parseUri(raw);
    if (parsed == null) {
      _toast('رابط QR غير صالح', error: true);
      return;
    }
    if (parsed.role == 'tv') {
      _tvIpCtrl.text = parsed.ip;
      _tvPinCtrl.text = parsed.pin;
    } else {
      _phoneIpCtrl.text = parsed.ip;
      _phonePinCtrl.text = parsed.pin;
    }
    final ok = await _engine.connectToPeer(ip: parsed.ip, pin: parsed.pin);
    _toast(ok ? 'تم الاتصال الفوري عبر QR بـ ${parsed.name} ✓' : 'تعذر الاتصال بالجهاز', error: !ok);
  }

  Future<void> _togglePcToTvMirror() async {
    if (_mirrorPcToTv) {
      _pcMirrorTimer?.cancel();
      _pcMirrorTimer = null;
      setState(() => _mirrorPcToTv = false);
      _engine.sendToRole('tv', WaslProtocol.cmdTvMirrorClose);
      return;
    }
    if (!_tvConnected) {
      _toast('يرجى الاتصال بالتلفاز أولاً', error: true);
      return;
    }
    setState(() => _mirrorPcToTv = true);
    _pcMirrorTimer = Timer.periodic(const Duration(milliseconds: 550), (_) async {
      if (!_mirrorPcToTv || !_tvConnected) return;
      final jpg = await _win.captureScreenJpeg(quality: 45);
      if (jpg != null) {
        _engine.sendFrameToRole('tv', WaslProtocol.framePcScreenshot, jpg);
      }
    });
  }

  Future<void> _pickAndUploadFilesTo(String targetRole) async {
    if (!_engine.isRoleConnected(targetRole)) {
      _toast(targetRole == 'tv' ? 'التلفاز غير متصل' : 'الهاتف غير متصل', error: true);
      return;
    }
    final picked = await _win.pickLocalFiles();
    if (picked.isEmpty) return;
    _toast('بدأ رفع ${picked.length} ملف(ات) بالتدفق السريع...');
    for (final item in picked) {
      await _transfers.sendFile(
        targetRole: targetRole,
        localPath: item['path'].toString(),
        fileName: item['name'].toString(),
        knownSize: (item['size'] as num?)?.toInt(),
      );
    }
  }

  void _openCommandPalette() {
    final actions = <({String title, IconData icon, VoidCallback run})>[
      (title: 'العثور على الهاتف (رنين + فلاش)', icon: Icons.ring_volume_rounded, run: () => _sendPhone(WaslProtocol.cmdPhoneRunMacro, {'macro': 'find_phone'})),
      (title: 'قفل شاشة الهاتف فوراً', icon: Icons.lock_rounded, run: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'lock'})),
      (title: 'لقطة شاشة صامتة للهاتف', icon: Icons.screenshot_rounded, run: () => _sendPhone(WaslProtocol.cmdPhoneScreenshot)),
      (title: 'إرسال ملفات للهاتف (حتى 500MB)', icon: Icons.upload_file_rounded, run: () => _pickAndUploadFilesTo('phone')),
      (title: 'فتح مجلد التنزيلات المستلمة', icon: Icons.folder_open_rounded, run: () => _win.openFolder(_win.getWaslDownloadsDir())),
      (title: 'بث شاشة الكمبيوتر للتلفاز', icon: Icons.cast_connected_rounded, run: _togglePcToTvMirror),
      (title: 'كتم جميع الأجهزة المتصلة', icon: Icons.volume_off_rounded, run: () => _engine.broadcastCommand(WaslProtocol.cmdSilenceAll)),
    ];
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: WaslTheme.surface,
          title: const Text('لوحة الأوامر السريعة (Ctrl+K)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 370,
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: actions.length,
              separatorBuilder: (_, __) => const Divider(color: WaslTheme.border, height: 1),
              itemBuilder: (_, i) => ListTile(
                leading: Icon(actions[i].icon, size: 19),
                title: Text(actions[i].title, style: const TextStyle(fontSize: 13)),
                onTap: () {
                  Navigator.pop(ctx);
                  actions[i].run();
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _checkUpdates() async {
    setState(() => _checkingUpdate = true);
    final info = await WaslAutoUpdater.checkLatest();
    if (mounted) {
      setState(() {
        _checkingUpdate = false;
        _updateInfo = info;
      });
      if (info == null) {
        _toast('تعذر الاتصال بـ GitHub', error: true);
      } else if (info.hasUpdate) {
        _toast('يتوفر إصدار جديد: v${info.latestVersion}!');
      } else {
        _toast('لديك أحدث إصدار (v${WaslAutoUpdater.currentVersion}) ✓');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final primaryIp = _localIps.isNotEmpty ? _localIps.first : '127.0.0.1';
    final qrUri = WaslQrCodec.buildUri(
      ip: primaryIp,
      pin: widget.config.fixedPin,
      role: 'pc',
      name: widget.config.deviceName,
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () => setState(() => _tabIndex = 0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () => setState(() => _tabIndex = 1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () => setState(() => _tabIndex = 2),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true): () => setState(() => _tabIndex = 3),
        const SingleActivator(LogicalKeyboardKey.digit5, control: true): () => setState(() => _tabIndex = 4),
        const SingleActivator(LogicalKeyboardKey.digit6, control: true): () => setState(() => _tabIndex = 5),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _openCommandPalette,
        const SingleActivator(LogicalKeyboardKey.keyL, control: true): () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'lock'}),
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () => _sendPhone(WaslProtocol.cmdPhoneScreenshot),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => _sendPhone(WaslProtocol.cmdPhoneRunMacro, {'macro': 'find_phone'}),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Column(
            children: [
              // الشريط العلوي
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: const BoxDecoration(
                  color: WaslTheme.surface,
                  border: Border(bottom: BorderSide(color: WaslTheme.border)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.hub_rounded, color: Theme.of(context).colorScheme.primary, size: 24),
                    const SizedBox(width: 10),
                    const Text('وصل لينك ألتيميت', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text('v8.0', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary)),
                    ),
                    const SizedBox(width: 12),
                    StatusDotPill(label: _phoneConnected ? 'الهاتف متصل' : 'الهاتف غير متصل', active: _phoneConnected, icon: Icons.smartphone_rounded),
                    const SizedBox(width: 8),
                    StatusDotPill(label: _tvConnected ? 'التلفاز متصل' : 'التلفاز غير متصل', active: _tvConnected, icon: Icons.tv_rounded),
                    if (_activeTransfersCount > 0) ...[
                      const SizedBox(width: 8),
                      StatusDotPill(label: 'نقل نشط ($_activeTransfersCount)', active: true, activeColor: WaslTheme.warning, icon: Icons.swap_vert_rounded),
                    ],
                    if (_latencyMs > 0) ...[
                      const SizedBox(width: 8),
                      StatusDotPill(label: '${_latencyMs}ms', active: _latencyMs < 120),
                    ],
                    const Spacer(),
                    OutlinedButton.icon(
                      onPressed: () => showQrPairingDialog(
                        context: context,
                        title: 'رمز QR للكمبيوتر',
                        qrUri: qrUri,
                        ip: primaryIp,
                        pin: widget.config.fixedPin,
                        onConnectUri: _connectViaQrUri,
                      ),
                      icon: const Icon(Icons.qr_code_2_rounded, size: 17),
                      label: const Text('QR'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _openCommandPalette,
                      icon: const Icon(Icons.bolt_rounded, size: 17),
                      label: const Text('أوامر (Ctrl+K)'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    NavigationRail(
                      backgroundColor: WaslTheme.surface,
                      selectedIndex: _tabIndex,
                      onDestinationSelected: (i) {
                        setState(() => _tabIndex = i);
                        if (i == 2 && _phoneConnected) _sendPhone(WaslProtocol.cmdDeepDiagnostics);
                        if (i == 5) _loadPcFiles();
                      },
                      labelType: NavigationRailLabelType.all,
                      destinations: const [
                        NavigationRailDestination(icon: Icon(Icons.devices_rounded), label: Text('الأجهزة و QR')),
                        NavigationRailDestination(icon: Icon(Icons.phone_android_rounded), label: Text('شاشة الهاتف')),
                        NavigationRailDestination(icon: Icon(Icons.monitor_heart_rounded), label: Text('الفحص والمؤقت')),
                        NavigationRailDestination(icon: Icon(Icons.campaign_rounded), label: Text('الصوت والتنبيهات')),
                        NavigationRailDestination(icon: Icon(Icons.tv_rounded), label: Text('التلفاز')),
                        NavigationRailDestination(icon: Icon(Icons.folder_copy_rounded), label: Text('مركز الملفات')),
                      ],
                    ),
                    const VerticalDivider(width: 1, color: WaslTheme.border),
                    Expanded(
                      child: IndexedStack(
                        index: _tabIndex,
                        children: [
                          _buildDevicesTab(primaryIp, qrUri),
                          _buildPhoneScreenTab(),
                          _buildDiagnosticsTab(),
                          _buildAudioAlertsTab(),
                          _buildTvTab(),
                          _buildFilesSettingsTab(),
                        ],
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

  // ==================== TAB 0: الأجهزة و QR والمشاهد (حاويات قابلة للطي) ====================
  Widget _buildDevicesTab(String primaryIp, String qrUri) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 14,
            runSpacing: 14,
            children: [
              SizedBox(
                width: 340,
                child: WaslExpandableCard(
                  icon: Icons.smartphone_rounded,
                  title: 'ربط الهاتف (دائم)',
                  badge: _phoneConnected ? 'متصل' : 'غير متصل',
                  glass: widget.config.glassEffects,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(controller: _phoneIpCtrl, decoration: const InputDecoration(labelText: 'عنوان IP الهاتف')),
                      const SizedBox(height: 8),
                      TextField(controller: _phonePinCtrl, decoration: const InputDecoration(labelText: 'رمز PIN الهاتف (6 أرقام)')),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: () async {
                              final ok = await _engine.connectToPeer(ip: _phoneIpCtrl.text.trim(), pin: _phonePinCtrl.text.trim());
                              _toast(ok ? 'تم الربط بالهاتف ✓' : 'فشل الربط بالهاتف', error: !ok);
                            },
                            icon: const Icon(Icons.link_rounded, size: 16),
                            label: const Text('اتصال بالهاتف'),
                          ),
                          if (_phoneConnected)
                            OutlinedButton(onPressed: () => _engine.forgetPeer('phone'), child: const Text('إلغاء الربط')),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 340,
                child: WaslExpandableCard(
                  icon: Icons.tv_rounded,
                  title: 'ربط تلفاز أندرويد',
                  badge: _tvConnected ? 'متصل' : 'غير متصل',
                  glass: widget.config.glassEffects,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(controller: _tvIpCtrl, decoration: const InputDecoration(labelText: 'عنوان IP التلفاز')),
                      const SizedBox(height: 8),
                      TextField(controller: _tvPinCtrl, decoration: const InputDecoration(labelText: 'رمز PIN التلفاز')),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: () async {
                              final ok = await _engine.connectToPeer(ip: _tvIpCtrl.text.trim(), pin: _tvPinCtrl.text.trim());
                              _toast(ok ? 'تم الربط بالتلفاز ✓' : 'فشل الربط بالتلفاز', error: !ok);
                            },
                            icon: const Icon(Icons.tv_rounded, size: 16),
                            label: const Text('اتصال بالتلفاز'),
                          ),
                          if (_tvConnected)
                            OutlinedButton(onPressed: () => _engine.forgetPeer('tv'), child: const Text('إلغاء الربط')),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 260,
                child: WaslExpandableCard(
                  icon: Icons.qr_code_2_rounded,
                  title: 'رمز QR للكمبيوتر',
                  glass: widget.config.glassEffects,
                  child: Column(
                    children: [
                      WaslQrBox(data: qrUri, size: 130),
                      const SizedBox(height: 8),
                      Text('IP: $primaryIp', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      Text('PIN: ${widget.config.fixedPin}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.primary)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          WaslExpandableCard(
            icon: Icons.auto_awesome_rounded,
            title: 'مشاهد التحكم الشامل (3 أجهزة معاً)',
            subtitle: 'بث شاشة، سينما، نوم شامل، كتم، وملاحظة مشتركة',
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _togglePcToTvMirror,
                      icon: Icon(_mirrorPcToTv ? Icons.stop_screen_share_rounded : Icons.cast_connected_rounded, size: 16),
                      label: Text(_mirrorPcToTv ? 'إيقاف بث الكمبيوتر للتلفاز' : 'بث شاشة الكمبيوتر للتلفاز'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        _sendPhone(WaslProtocol.cmdPhoneRingerMode, {'mode': 'silent'});
                        _sendPhone(WaslProtocol.cmdPhoneBrightness, {'percent': 15});
                        _toast('تم تفعيل وضع السينما');
                      },
                      icon: const Icon(Icons.movie_rounded, size: 16),
                      label: const Text('وضع السينما'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        _engine.broadcastCommand(WaslProtocol.cmdHomeScene, {'scene': 'sleep_all'});
                        _toast('تم إرسال أمر النوم الشامل');
                      },
                      icon: const Icon(Icons.bedtime_rounded, size: 16),
                      label: const Text('نوم شامل للكل'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        _engine.broadcastCommand(WaslProtocol.cmdSilenceAll);
                        _toast('تم كتم جميع الأجهزة');
                      },
                      icon: const Icon(Icons.volume_off_rounded, size: 16),
                      label: const Text('كتم الجميع'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _sendPhone(WaslProtocol.cmdPhoneRunMacro, {'macro': 'find_phone'}),
                      icon: const Icon(Icons.ring_volume_rounded, size: 16),
                      label: const Text('العثور على الهاتف'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _sharedNoteCtrl, decoration: const InputDecoration(hintText: 'ملاحظة مشتركة سريعة ترسل للهاتف والتلفاز...'))),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () {
                        if (_sharedNoteCtrl.text.trim().isEmpty) return;
                        _engine.broadcastCommand(WaslProtocol.cmdSharedNote, {'text': _sharedNoteCtrl.text.trim()});
                        _toast('تمت مزامنة الملاحظة لجميع الأجهزة ✓');
                      },
                      icon: const Icon(Icons.send_rounded, size: 15),
                      label: const Text('مزامنة للكل'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          WaslExpandableCard(
            icon: Icons.radar_rounded,
            title: 'الأجهزة المكتشفة تلقائياً',
            badge: '${_discovered.length}',
            glass: widget.config.glassEffects,
            child: _discovered.isEmpty
                ? const Text('جاري البحث عبر Wi-Fi / نقطة الاتصال...', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _discovered.map((d) => ActionChip(
                      avatar: Icon(d.role == 'tv' ? Icons.tv_rounded : Icons.smartphone_rounded, size: 16),
                      label: Text('${d.name} (${d.ip})'),
                      onPressed: () {
                        if (d.role == 'tv') {
                          _tvIpCtrl.text = d.ip;
                        } else {
                          _phoneIpCtrl.text = d.ip;
                        }
                        _toast('تم تعبئة IP: ${d.ip} — أدخل PIN واضغط اتصال');
                      },
                    )).toList(),
                  ),
          ),
          const SizedBox(height: 14),
          WaslExpandableCard(
            icon: Icons.terminal_rounded,
            title: 'سجل النشاط المباشر',
            badge: '${_logs.length}',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: SizedBox(
              height: 120,
              child: ListView.builder(
                itemCount: _logs.length,
                itemBuilder: (_, i) => Text(_logs[i], style: const TextStyle(fontSize: 11.5, color: WaslTheme.textSecondary)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 1: شاشة الهاتف + فتح القفل + التطبيقات ====================
  Widget _buildPhoneScreenTab() {
    final filteredApps = _phoneApps
        .where((a) => _phoneAppSearch.isEmpty || (a['name'] ?? '').toLowerCase().contains(_phoneAppSearch.toLowerCase()))
        .toList();

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: WaslCard(
              glass: widget.config.glassEffects,
              child: Column(
                children: [
                  Row(
                    children: [
                      const Icon(Icons.screen_share_rounded, size: 18),
                      const SizedBox(width: 6),
                      const Text('شاشة الهاتف', style: TextStyle(fontWeight: FontWeight.w700)),
                      const Spacer(),
                      DropdownButton<String>(
                        value: _streamPreset,
                        underline: const SizedBox(),
                        style: const TextStyle(fontSize: 12, color: WaslTheme.textPrimary),
                        dropdownColor: WaslTheme.surfaceAlt,
                        items: const [
                          DropdownMenuItem(value: 'low', child: Text('خفيف (2GB)')),
                          DropdownMenuItem(value: 'balanced', child: Text('متوازن')),
                          DropdownMenuItem(value: 'hd', child: Text('عالي الدقة')),
                        ],
                        onChanged: (v) => setState(() => _streamPreset = v ?? 'balanced'),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.icon(
                        onPressed: () {
                          if (_phoneStreaming) {
                            _sendPhone(WaslProtocol.cmdPhoneStreamStop);
                            setState(() => _phoneStreaming = false);
                          } else {
                            final cfg = _streamConfigForPreset();
                            if (_sendPhone(WaslProtocol.cmdPhoneStreamStart, {'fps': cfg.fps, 'quality': cfg.quality, 'maxWidth': cfg.width})) {
                              setState(() => _phoneStreaming = true);
                            }
                          }
                        },
                        icon: Icon(_phoneStreaming ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 16),
                        label: Text(_phoneStreaming ? 'إيقاف' : 'بث'),
                      ),
                      const SizedBox(width: 6),
                      OutlinedButton(
                        onPressed: () => _sendPhone(WaslProtocol.cmdPhoneScreenshot),
                        child: const Text('لقطة'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (ctx, box) {
                        return Listener(
                          onPointerSignal: (sig) {
                            if (sig is PointerScrollEvent) {
                              final down = sig.scrollDelta.dy > 0;
                              _sendPhone(WaslProtocol.cmdPhoneSwipe, {
                                'x1': 0.5,
                                'y1': down ? 0.72 : 0.28,
                                'x2': 0.5,
                                'y2': down ? 0.28 : 0.72,
                                'durationMs': 240,
                              });
                            }
                          },
                          child: GestureDetector(
                            onTapUp: (d) {
                              if (box.maxWidth <= 0 || box.maxHeight <= 0) return;
                              _sendPhone(WaslProtocol.cmdPhoneTap, {
                                'x': (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
                                'y': (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
                              });
                            },
                            onLongPressStart: (d) {
                              if (box.maxWidth <= 0 || box.maxHeight <= 0) return;
                              _sendPhone(WaslProtocol.cmdPhoneLongPress, {
                                'x': (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
                                'y': (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
                              });
                            },
                            onPanStart: (d) {
                              _dragPoints.clear();
                              _dragPoints.add({
                                'x': (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
                                'y': (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
                              });
                            },
                            onPanUpdate: (d) {
                              if (_dragPoints.length < 24) {
                                _dragPoints.add({
                                  'x': (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
                                  'y': (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
                                });
                              }
                            },
                            onPanEnd: (_) {
                              if (_dragPoints.length >= 2) {
                                _sendPhone(WaslProtocol.cmdPhoneSmoothPath, {
                                  'points': List<Map<String, double>>.from(_dragPoints),
                                  'durationMs': 280,
                                });
                              }
                              _dragPoints.clear();
                            },
                            child: Container(
                              width: double.infinity,
                              decoration: BoxDecoration(
                                color: Colors.black,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: WaslTheme.border),
                              ),
                              child: _phoneFrame == null
                                  ? const Center(
                                      child: Text(
                                        'اضغط "بث" أو "لقطة"\nيدعم النقر، الضغط المطول، السحب السلس، وعجلة الفأرة',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(color: WaslTheme.textSecondary, fontSize: 12.5),
                                      ),
                                    )
                                  : ClipRRect(
                                      borderRadius: BorderRadius.circular(11),
                                      child: Image.memory(_phoneFrame!, fit: BoxFit.contain, gaplessPlayback: true),
                                    ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'back'}), icon: const Icon(Icons.arrow_back_rounded, size: 15), label: const Text('رجوع')),
                      OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'home'}), icon: const Icon(Icons.home_rounded, size: 15), label: const Text('الرئيسية')),
                      OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'recents'}), icon: const Icon(Icons.apps_rounded, size: 15), label: const Text('الأخيرة')),
                      OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'notifications'}), icon: const Icon(Icons.notifications_rounded, size: 15), label: const Text('الإشعارات')),
                      OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'lock'}), icon: const Icon(Icons.lock_rounded, size: 15), label: const Text('قفل')),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          flex: 5,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 14, 0, 14),
            child: Column(
              children: [
                WaslExpandableCard(
                  icon: Icons.keyboard_rounded,
                  title: 'كتابة مباشرة وفتح روابط على الهاتف',
                  glass: widget.config.glassEffects,
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: TextField(controller: _phoneTextCtrl, decoration: const InputDecoration(hintText: 'اكتب نصاً ليظهر فوراً على الهاتف...'))),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () {
                              if (_phoneTextCtrl.text.isEmpty) return;
                              _sendPhone(WaslProtocol.cmdPhoneInputText, {'text': _phoneTextCtrl.text});
                              _phoneTextCtrl.clear();
                            },
                            child: const Text('إرسال'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(child: TextField(controller: _phoneUrlCtrl, decoration: const InputDecoration(hintText: 'https://... رابط لفتحه على الهاتف'))),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () {
                              if (_phoneUrlCtrl.text.trim().isEmpty) return;
                              _sendPhone(WaslProtocol.cmdPhoneOpenUrl, {'url': _phoneUrlCtrl.text.trim()});
                            },
                            child: const Text('فتح'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                WaslExpandableCard(
                  icon: Icons.lock_open_rounded,
                  title: 'فتح قفل الهاتف عن بُعد (PIN + النمط)',
                  initiallyExpanded: false,
                  glass: widget.config.glassEffects,
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: TextField(controller: _unlockPinCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'رمز PIN القفل'))),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed: () async {
                              final pin = _unlockPinCtrl.text.trim();
                              if (pin.isEmpty) return;
                              widget.config.savedUnlockPin = pin;
                              await widget.config.save();
                              _sendPhone(WaslProtocol.cmdPhoneUnlockPin, {'pin': pin});
                              _toast('تم إرسال أمر فتح القفل بالرمز');
                            },
                            icon: const Icon(Icons.pin_rounded, size: 16),
                            label: const Text('فتح بـ PIN'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(child: TextField(controller: _unlockPatternCtrl, decoration: const InputDecoration(labelText: 'النمط (مثل 1-2-3-6-9)'))),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () async {
                              final nums = _unlockPatternCtrl.text
                                  .split(RegExp(r'[^0-9]+'))
                                  .where((e) => e.isNotEmpty)
                                  .map(int.parse)
                                  .where((n) => n >= 1 && n <= 9)
                                  .toList();
                              if (nums.length < 4) {
                                _toast('أدخل 4 نقاط على الأقل', error: true);
                                return;
                              }
                              widget.config.savedUnlockPattern = nums.join('-');
                              await widget.config.save();
                              _sendPhone(WaslProtocol.cmdPhoneUnlockPattern, {'pattern': nums});
                              _toast('تم إرسال أمر فتح القفل بالنمط');
                            },
                            child: const Text('فتح بالنمط'),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton(
                            onPressed: () => _sendPhone(WaslProtocol.cmdPhoneWake, {'swipeUp': true}),
                            child: const Text('إيقاظ'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                WaslExpandableCard(
                  icon: Icons.apps_rounded,
                  title: 'تطبيقات الهاتف وحارس التركيز',
                  badge: '${_phoneApps.length}',
                  glass: widget.config.glassEffects,
                  trailing: OutlinedButton(
                    onPressed: () => _sendPhone(WaslProtocol.cmdPhoneListApps),
                    child: const Text('جلب'),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilterChip(
                            label: Text(_lockGuardOn ? 'حارس القفل مفعّل' : 'تفعيل حارس القفل'),
                            selected: _lockGuardOn,
                            onSelected: (v) {
                              setState(() => _lockGuardOn = v);
                              _sendPhone(WaslProtocol.cmdPhoneLockGuard, {'enable': v});
                            },
                          ),
                          if (_focusGuardPkg != null)
                            ActionChip(
                              avatar: const Icon(Icons.shield_rounded, size: 15),
                              label: const Text('إلغاء حارس التركيز'),
                              onPressed: () {
                                setState(() => _focusGuardPkg = null);
                                _sendPhone(WaslProtocol.cmdPhoneFocusGuard, {'packageName': ''});
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        onChanged: (v) => setState(() => _phoneAppSearch = v),
                        decoration: const InputDecoration(hintText: 'ابحث في تطبيقات الهاتف...', prefixIcon: Icon(Icons.search_rounded, size: 18)),
                      ),
                      const SizedBox(height: 8),
                      if (filteredApps.isEmpty)
                        const Text('اضغط "جلب" لعرض تطبيقات الهاتف وتشغيلها', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                      else
                        SizedBox(
                          height: 180,
                          child: ListView.builder(
                            itemCount: filteredApps.length,
                            itemBuilder: (_, i) {
                              final app = filteredApps[i];
                              return ListTile(
                                dense: true,
                                title: Text(app['name'] ?? '', style: const TextStyle(fontSize: 12.5)),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'تشغيل',
                                      icon: const Icon(Icons.play_circle_outline_rounded, size: 19),
                                      onPressed: () => _sendPhone(WaslProtocol.cmdPhoneLaunchApp, {'packageName': app['package']}),
                                    ),
                                    IconButton(
                                      tooltip: 'حارس التركيز',
                                      icon: const Icon(Icons.shield_outlined, size: 18),
                                      onPressed: () {
                                        setState(() => _focusGuardPkg = app['package']);
                                        _sendPhone(WaslProtocol.cmdPhoneFocusGuard, {'packageName': app['package']});
                                        _toast('تم تفعيل حارس التركيز على ${app['name']}');
                                      },
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ==================== TAB 2: الفحص الشامل والمؤقت والمنبه ====================
  Widget _buildDiagnosticsTab() {
    final batt = ((_diag['battery'] as num?)?.toDouble() ?? 0).clamp(0, 100);
    final temp = (_diag['temperature'] as num?)?.toDouble() ?? 0;
    final ramUsed = ((_diag['ramUsedPercent'] as num?)?.toDouble() ?? 0).clamp(0, 100);
    final storageUsed = ((_diag['storageUsedPercent'] as num?)?.toDouble() ?? 0).clamp(0, 100);
    final wifi = _diag['wifiSsid']?.toString() ?? 'غير معروف';
    final fgApp = _diag['foregroundApp']?.toString() ?? '—';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WaslExpandableCard(
            icon: Icons.monitor_heart_rounded,
            title: 'الفحص الشامل للهاتف (مباشر)',
            subtitle: 'الشبكة: $wifi  |  التطبيق المفتوح: $fgApp',
            glass: widget.config.glassEffects,
            trailing: FilledButton.icon(
              onPressed: () => _sendPhone(WaslProtocol.cmdDeepDiagnostics),
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: const Text('فحص'),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    RadialMetricGauge(label: 'البطارية', valueText: '${batt.toInt()}%', progress: batt / 100, color: batt > 25 ? WaslTheme.success : WaslTheme.danger, icon: Icons.battery_charging_full_rounded),
                    RadialMetricGauge(label: 'الحرارة', valueText: '${temp.toStringAsFixed(1)}°', progress: (temp / 60).clamp(0, 1), color: temp < 40 ? WaslTheme.warning : WaslTheme.danger, icon: Icons.thermostat_rounded),
                    RadialMetricGauge(label: 'الرام RAM', valueText: '${ramUsed.toInt()}%', progress: ramUsed / 100, color: Theme.of(context).colorScheme.primary, icon: Icons.memory_rounded),
                    RadialMetricGauge(label: 'التخزين', valueText: '${storageUsed.toInt()}%', progress: storageUsed / 100, color: const Color(0xFFA78BFA), icon: Icons.storage_rounded),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Icon(Icons.brightness_6_rounded, size: 18),
                    const SizedBox(width: 8),
                    const Text('السطوع:'),
                    Expanded(
                      child: Slider(
                        value: _brightness,
                        min: 5,
                        max: 100,
                        onChanged: (v) => setState(() => _brightness = v),
                        onChangeEnd: (v) => _sendPhone(WaslProtocol.cmdPhoneBrightness, {'percent': v.toInt()}),
                      ),
                    ),
                    Text('${_brightness.toInt()}%'),
                    const SizedBox(width: 14),
                    FilterChip(
                      label: const Text('إبقاء الشاشة مضاءة'),
                      selected: _keepAwake,
                      onSelected: (v) {
                        setState(() => _keepAwake = v);
                        _sendPhone(WaslProtocol.cmdPhoneKeepAwake, {'enable': v});
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          WaslExpandableCard(
            icon: Icons.timer_rounded,
            title: 'مؤقت الاستخدام الذكي للهاتف',
            subtitle: _timerRemainingSec > 0 ? 'المتبقي: ${(_timerRemainingSec ~/ 60)}د ${(_timerRemainingSec % 60)}ث' : 'حدد المدة والإجراء التلقائي',
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [5, 10, 15, 30, 45, 60].map((m) => ChoiceChip(
                    label: Text('$m دقيقة'),
                    selected: _timerMinutes == m,
                    onSelected: (_) => setState(() => _timerMinutes = m),
                  )).toList(),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  children: [
                    ChoiceChip(label: const Text('قفل الشاشة'), selected: _timerAction == 'lock', onSelected: (_) => setState(() => _timerAction = 'lock')),
                    ChoiceChip(label: const Text('لافتة تنبيه'), selected: _timerAction == 'banner', onSelected: (_) => setState(() => _timerAction = 'banner')),
                    ChoiceChip(label: const Text('صفارة إنذار'), selected: _timerAction == 'siren', onSelected: (_) => setState(() => _timerAction = 'siren')),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: () {
                        _sendPhone(WaslProtocol.cmdPhoneSetTimer, {'minutes': _timerMinutes, 'action': _timerAction});
                        _toast('تم تشغيل مؤقت $_timerMinutes دقيقة');
                      },
                      icon: const Icon(Icons.play_arrow_rounded, size: 16),
                      label: const Text('بدء المؤقت'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () {
                        _sendPhone(WaslProtocol.cmdPhoneCancelTimer);
                        setState(() => _timerRemainingSec = 0);
                      },
                      child: const Text('إلغاء'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          WaslExpandableCard(
            icon: Icons.alarm_add_rounded,
            title: 'تعيين منبه على الهاتف عن بُعد',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    final picked = await showTimePicker(context: context, initialTime: TimeOfDay(hour: _alarmHour, minute: _alarmMin));
                    if (picked != null) setState(() { _alarmHour = picked.hour; _alarmMin = picked.minute; });
                  },
                  icon: const Icon(Icons.access_time_rounded, size: 16),
                  label: Text('${_alarmHour.toString().padLeft(2, '0')}:${_alarmMin.toString().padLeft(2, '0')}'),
                ),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: _alarmLabelCtrl, decoration: const InputDecoration(labelText: 'عنوان المنبه'))),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () {
                    _sendPhone(WaslProtocol.cmdPhoneSetAlarm, {'hour': _alarmHour, 'minute': _alarmMin, 'label': _alarmLabelCtrl.text.trim()});
                    _toast('تم تعيين المنبه على الهاتف ✓');
                  },
                  icon: const Icon(Icons.alarm_on_rounded, size: 16),
                  label: const Text('تفعيل'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          WaslExpandableCard(
            icon: Icons.security_rounded,
            title: 'سيناريوهات تلقائية وإنذار الحركة (ضد اللمس)',
            borderColor: _motionAlertText != null ? WaslTheme.danger : null,
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_motionAlertText != null) ...[
                  Text(_motionAlertText!, style: const TextStyle(color: WaslTheme.danger, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                ],
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () {
                        final next = !_motionAlarmOn;
                        setState(() {
                          _motionAlarmOn = next;
                          if (!next) _motionAlertText = null;
                        });
                        _sendPhone(WaslProtocol.cmdPhoneMotionAlarm, {'enable': next, 'threshold': 2.2, 'triggerSiren': true});
                      },
                      icon: Icon(_motionAlarmOn ? Icons.sensors_off_rounded : Icons.sensors_rounded, size: 16),
                      label: Text(_motionAlarmOn ? 'إيقاف إنذار الحركة' : 'تفعيل إنذار الحركة'),
                    ),
                    OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneRunMacro, {'macro': 'study_45'}), icon: const Icon(Icons.school_rounded, size: 16), label: const Text('دراسة 45د')),
                    OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneRunMacro, {'macro': 'sleep'}), icon: const Icon(Icons.nightlight_rounded, size: 16), label: const Text('وضع النوم')),
                    OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneRunMacro, {'macro': 'need_phone'}), icon: const Icon(Icons.pan_tool_rounded, size: 16), label: const Text('أحتاج الهاتف')),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 3: الصوت والتنبيهات والموسيقى ====================
  Widget _buildAudioAlertsTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WaslExpandableCard(
            icon: Icons.record_voice_over_rounded,
            title: 'استوديو النطق الصوتي (اكتب وسيتكلم الجهاز الآخر)',
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(label: const Text('الهاتف'), selected: _ttsTarget == 'phone', onSelected: (_) => setState(() => _ttsTarget = 'phone')),
                    ChoiceChip(label: const Text('التلفاز'), selected: _ttsTarget == 'tv', onSelected: (_) => setState(() => _ttsTarget = 'tv')),
                    ChoiceChip(label: const Text('الجميع'), selected: _ttsTarget == 'all', onSelected: (_) => setState(() => _ttsTarget = 'all')),
                    FilterChip(label: const Text('بصوت عالٍ'), selected: _ttsLoud, onSelected: (v) => setState(() => _ttsLoud = v)),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _ttsCtrl, decoration: const InputDecoration(hintText: 'اكتب الجملة التي تريد أن ينطقها الجهاز...'))),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () {
                        final txt = _ttsCtrl.text.trim();
                        if (txt.isEmpty) return;
                        if (_ttsTarget == 'all') {
                          _engine.broadcastCommand(WaslProtocol.cmdPhoneSpeakTts, {'text': txt, 'loud': _ttsLoud});
                        } else {
                          _engine.sendToRole(_ttsTarget, WaslProtocol.cmdPhoneSpeakTts, {'text': txt, 'loud': _ttsLoud});
                        }
                      },
                      icon: const Icon(Icons.volume_up_rounded, size: 16),
                      label: const Text('نطق الآن'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    'مرحباً! أنا الكمبيوتر أتحدث معك',
                    'أين أنت؟ أحتاج الهاتف لدقيقة',
                    'انتهى وقت اللعب، حان وقت الدراسة',
                    'تنبيه! هناك رسالة مهمة بانتظارك',
                  ].map((q) => ActionChip(
                    label: Text(q, style: const TextStyle(fontSize: 11.5)),
                    onPressed: () {
                      _ttsCtrl.text = q;
                      _engine.sendToRole(_ttsTarget == 'all' ? 'phone' : _ttsTarget, WaslProtocol.cmdPhoneSpeakTts, {'text': q, 'loud': _ttsLoud});
                    },
                  )).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          WaslExpandableCard(
            icon: Icons.notifications_active_rounded,
            title: 'تنبيهات صامتة وصاخبة + اتصال مزيف + فلاش واهتزاز',
            subtitle: _lastBannerAck,
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: TextField(controller: _bannerTitleCtrl, decoration: const InputDecoration(labelText: 'العنوان'))),
                    const SizedBox(width: 8),
                    Expanded(flex: 2, child: TextField(controller: _bannerMsgCtrl, decoration: const InputDecoration(labelText: 'نص الرسالة'))),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    FilledButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneFullBanner, {'title': _bannerTitleCtrl.text, 'message': _bannerMsgCtrl.text, 'urgent': true}), child: const Text('لافتة ملء الشاشة')),
                    OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneNotify, {'title': _bannerTitleCtrl.text, 'body': _bannerMsgCtrl.text, 'urgent': false}), child: const Text('إشعار صامت')),
                    OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneFloatingNote, {'text': _bannerMsgCtrl.text.isEmpty ? _bannerTitleCtrl.text : _bannerMsgCtrl.text}), child: const Text('ملاحظة عائمة')),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _fakeCallerCtrl, decoration: const InputDecoration(labelText: 'اسم المتصل المزيف'))),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () => _sendPhone(WaslProtocol.cmdPhoneFakeCall, {'caller': _fakeCallerCtrl.text.trim(), 'number': '+213 550 00 00 00'}),
                      icon: const Icon(Icons.call_rounded, size: 16),
                      label: const Text('اتصال مزيف'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    FilterChip(
                      label: Text(_sirenOn ? 'إيقاف الصفارة' : 'صفارة إنذار'),
                      selected: _sirenOn,
                      onSelected: (v) {
                        setState(() => _sirenOn = v);
                        _sendPhone(WaslProtocol.cmdPhoneRingAlert, {'play': v});
                      },
                    ),
                    FilterChip(
                      label: Text(_torchOn ? 'إطفاء الفلاش' : 'تشغيل الفلاش'),
                      selected: _torchOn,
                      onSelected: (v) {
                        setState(() => _torchOn = v);
                        _sendPhone(WaslProtocol.cmdPhoneTorch, {'on': v});
                      },
                    ),
                    OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneTorchStrobe, {'cycles': 8}), child: const Text('فلاش SOS')),
                    OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneVibrate, {'pattern': 'short'}), child: const Text('اهتزاز قصير')),
                    OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneVibrate, {'pattern': 'heartbeat'}), child: const Text('نبض')),
                    OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneVibrate, {'pattern': 'sos'}), child: const Text('SOS')),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          WaslExpandableCard(
            icon: Icons.equalizer_rounded,
            title: 'قنوات الصوت الـ3 + مشغل أغاني الهاتف عن بُعد',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _volSlider('الوسائط', _volMedia, (v) => setState(() => _volMedia = v), (v) => _sendPhone(WaslProtocol.cmdPhoneSetChannelVolume, {'channel': 'media', 'percent': v.toInt()})),
                _volSlider('الرنين', _volRing, (v) => setState(() => _volRing = v), (v) => _sendPhone(WaslProtocol.cmdPhoneSetChannelVolume, {'channel': 'ring', 'percent': v.toInt()})),
                _volSlider('المنبه', _volAlarm, (v) => setState(() => _volAlarm = v), (v) => _sendPhone(WaslProtocol.cmdPhoneSetChannelVolume, {'channel': 'alarm', 'percent': v.toInt()})),
                Wrap(
                  spacing: 6,
                  children: [
                    OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneRingerMode, {'mode': 'normal'}), child: const Text('عادي')),
                    OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneRingerMode, {'mode': 'vibrate'}), child: const Text('اهتزاز')),
                    OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneRingerMode, {'mode': 'silent'}), child: const Text('صامت')),
                  ],
                ),
                const Divider(color: WaslTheme.border, height: 20),
                Row(
                  children: [
                    const Text('أغاني وصوتيات الهاتف', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                    const Spacer(),
                    OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneListAudio), icon: const Icon(Icons.library_music_rounded, size: 15), label: const Text('جلب الأغاني')),
                    IconButton(icon: const Icon(Icons.pause_rounded, size: 19), onPressed: () => _sendPhone(WaslProtocol.cmdPhoneAudioControl, {'action': 'pause'})),
                    IconButton(icon: const Icon(Icons.stop_rounded, size: 19), onPressed: () => _sendPhone(WaslProtocol.cmdPhoneAudioControl, {'action': 'stop'})),
                  ],
                ),
                if (_audioTracks.isNotEmpty)
                  SizedBox(
                    height: 140,
                    child: ListView.builder(
                      itemCount: _audioTracks.length,
                      itemBuilder: (_, i) {
                        final t = _audioTracks[i];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.music_note_rounded, size: 16),
                          title: Text('${t['title'] ?? 'صوت'}', style: const TextStyle(fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: IconButton(
                            icon: const Icon(Icons.play_arrow_rounded, size: 19),
                            onPressed: () => _sendPhone(WaslProtocol.cmdPhoneAudioControl, {'action': 'play', 'path': t['path'], 'title': t['title']}),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _volSlider(String label, double val, ValueChanged<double> onChanged, ValueChanged<double> onEnd) {
    return Row(
      children: [
        SizedBox(width: 56, child: Text(label, style: const TextStyle(fontSize: 12))),
        Expanded(child: Slider(value: val, min: 0, max: 100, onChanged: onChanged, onChangeEnd: onEnd)),
        SizedBox(width: 36, child: Text('${val.toInt()}%', style: const TextStyle(fontSize: 11.5))),
      ],
    );
  }

  // ==================== TAB 4: التلفاز ====================
  Widget _buildTvTab() {
    final filteredTvApps = _tvApps
        .where((a) => _tvAppSearch.isEmpty || (a['name'] ?? '').toLowerCase().contains(_tvAppSearch.toLowerCase()))
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Wrap(
        spacing: 14,
        runSpacing: 14,
        children: [
          SizedBox(
            width: 360,
            child: WaslCard(
              glass: widget.config.glassEffects,
              child: Column(
                children: [
                  SectionHeader(
                    icon: Icons.settings_remote_rounded,
                    title: 'ريموت تلفاز أندرويد الاحترافي',
                    subtitle: _tvConnected ? 'التنقل الحقيقي مفعّل ✓' : 'اتصل بالتلفاز من تبويب الأجهزة أولاً',
                  ),
                  const SizedBox(height: 14),
                  TvRemotePad(enabled: _tvConnected, onKey: (k) => _sendTv(WaslProtocol.cmdTvRemoteKey, {'key': k})),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 470,
            child: Column(
              children: [
                WaslExpandableCard(
                  icon: Icons.live_tv_rounded,
                  title: 'بث الشاشة والكتابة وفتح الروابط على التلفاز',
                  glass: widget.config.glassEffects,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: _togglePcToTvMirror,
                            icon: Icon(_mirrorPcToTv ? Icons.stop_rounded : Icons.cast_rounded, size: 15),
                            label: Text(_mirrorPcToTv ? 'إيقاف البث' : 'بث PC للتلفاز'),
                          ),
                          OutlinedButton(onPressed: () => _sendTv(WaslProtocol.cmdTvScreenshot), child: const Text('لقطة من التلفاز')),
                          OutlinedButton.icon(onPressed: () => _pickAndUploadFilesTo('tv'), icon: const Icon(Icons.upload_file_rounded, size: 15), label: const Text('إرسال ملف للتلفاز')),
                        ],
                      ),
                      if (_tvFrame != null) ...[
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(_tvFrame!, height: 170, width: double.infinity, fit: BoxFit.contain, gaplessPlayback: true),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: TextField(controller: _tvTextCtrl, decoration: const InputDecoration(hintText: 'كتابة نص أو بحث على التلفاز...'))),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () {
                              if (_tvTextCtrl.text.isEmpty) return;
                              _sendTv(WaslProtocol.cmdPhoneInputText, {'text': _tvTextCtrl.text});
                              _tvTextCtrl.clear();
                            },
                            child: const Text('كتابة'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(child: TextField(controller: _tvUrlCtrl, decoration: const InputDecoration(hintText: 'رابط YouTube أو موقع...'))),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () {
                              if (_tvUrlCtrl.text.trim().isEmpty) return;
                              _sendTv(WaslProtocol.cmdTvOpenUrl, {'url': _tvUrlCtrl.text.trim()});
                            },
                            child: const Text('فتح'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                WaslExpandableCard(
                  icon: Icons.apps_rounded,
                  title: 'تطبيقات التلفاز المثبتة',
                  badge: '${_tvApps.length}',
                  glass: widget.config.glassEffects,
                  trailing: OutlinedButton(onPressed: () => _sendTv(WaslProtocol.cmdPhoneListApps), child: const Text('جلب')),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        onChanged: (v) => setState(() => _tvAppSearch = v),
                        decoration: const InputDecoration(hintText: 'بحث في تطبيقات التلفاز...', prefixIcon: Icon(Icons.search_rounded, size: 17)),
                      ),
                      const SizedBox(height: 8),
                      if (filteredTvApps.isEmpty)
                        const Text('اضغط "جلب" لعرض تطبيقات التلفاز وتشغيلها مباشرة', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                      else
                        SizedBox(
                          height: 160,
                          child: ListView.builder(
                            itemCount: filteredTvApps.length,
                            itemBuilder: (_, i) {
                              final app = filteredTvApps[i];
                              return ListTile(
                                dense: true,
                                title: Text(app['name'] ?? '', style: const TextStyle(fontSize: 12.5)),
                                trailing: IconButton(
                                  icon: const Icon(Icons.play_arrow_rounded, size: 19),
                                  onPressed: () => _sendTv(WaslProtocol.cmdPhoneLaunchApp, {'packageName': app['package']}),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 5: مركز نقل الملفات والتنزيلات المتقدم + الإعدادات ====================
  Widget _buildFilesSettingsTab() {
    final filteredPhoneFiles = _phoneFiles
        .where((f) => _phoneFileSearch.isEmpty || '${f['name'] ?? ''}'.toLowerCase().contains(_phoneFileSearch.toLowerCase()))
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. لوحة الرفع السريع ومتابعة التحميلات النشطة
          WaslExpandableCard(
            icon: Icons.swap_vert_circle_rounded,
            title: 'مركز الرفع والتنزيل المباشر (يدعم حتى 500MB)',
            badge: _activeTransfersCount > 0 ? '$_activeTransfersCount نشط' : '${_tasks.length} سجل',
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _pickAndUploadFilesTo('phone'),
                      icon: const Icon(Icons.upload_file_rounded, size: 16),
                      label: const Text('اختيار ورفع ملفات للهاتف'),
                    ),
                    FilledButton.icon(
                      onPressed: () => _pickAndUploadFilesTo('tv'),
                      icon: const Icon(Icons.tv_rounded, size: 16),
                      label: const Text('اختيار ورفع ملفات للتلفاز'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _win.openFolder(_win.getWaslDownloadsDir()),
                      icon: const Icon(Icons.folder_open_rounded, size: 16),
                      label: const Text('فتح مجلد التنزيلات'),
                    ),
                    if (_tasks.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: _transfers.clearCompleted,
                        icon: const Icon(Icons.cleaning_services_rounded, size: 15),
                        label: const Text('مسح المكتمل'),
                      ),
                  ],
                ),
                if (_tasks.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ..._tasks.take(10).map((t) => TransferTaskTile(
                        task: t,
                        onCancel: () => _transfers.cancelTransfer(t.id),
                        onOpen: t.savedPath != null ? () => _win.openLocalFile(t.savedPath!) : null,
                      )),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          // 2. التنزيلات والملفات المستلمة + ملفات الكمبيوتر
          WaslExpandableCard(
            icon: Icons.download_done_rounded,
            title: 'التنزيلات والملفات على الكمبيوتر',
            badge: '${_pcFiles.length}',
            glass: widget.config.glassEffects,
            trailing: IconButton(onPressed: _loadPcFiles, icon: const Icon(Icons.refresh_rounded, size: 18)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ('received', 'المستلمة (WaslLink)'),
                    ('downloads', 'التنزيلات'),
                    ('desktop', 'سطح المكتب'),
                    ('documents', 'المستندات'),
                    ('pictures', 'الصور'),
                  ].map((c) => ChoiceChip(
                    label: Text(c.$2, style: const TextStyle(fontSize: 12)),
                    selected: _pcFolderKey == c.$1,
                    onSelected: (_) {
                      setState(() => _pcFolderKey = c.$1);
                      _loadPcFiles();
                    },
                  )).toList(),
                ),
                const SizedBox(height: 8),
                if (_pcFiles.isEmpty)
                  const Text('لا توجد ملفات في هذا المجلد حالياً', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                else
                  SizedBox(
                    height: 200,
                    child: ListView.separated(
                      itemCount: _pcFiles.length,
                      separatorBuilder: (_, __) => const Divider(color: WaslTheme.border, height: 1),
                      itemBuilder: (_, i) {
                        final f = _pcFiles[i];
                        final p = '${f['path'] ?? ''}';
                        final n = '${f['name'] ?? ''}';
                        final sz = (f['size'] as num?)?.toInt() ?? 0;
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.insert_drive_file_rounded, size: 18),
                          title: Text(n, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                          subtitle: Text(WaslFileTransferManager.formatSize(sz), style: const TextStyle(fontSize: 11)),
                          trailing: Wrap(
                            spacing: 4,
                            children: [
                              OutlinedButton(onPressed: () => _win.openLocalFile(p), child: const Text('فتح', style: TextStyle(fontSize: 11))),
                              OutlinedButton(
                                onPressed: () => _transfers.sendFile(targetRole: 'phone', localPath: p, fileName: n, knownSize: sz),
                                child: const Text('للهاتف', style: TextStyle(fontSize: 11)),
                              ),
                              OutlinedButton(
                                onPressed: () => _transfers.sendFile(targetRole: 'tv', localPath: p, fileName: n, knownSize: sz),
                                child: const Text('للتلفاز', style: TextStyle(fontSize: 11)),
                              ),
                              if (_pcFolderKey == 'received')
                                IconButton(
                                  tooltip: 'حذف',
                                  icon: const Icon(Icons.delete_outline_rounded, size: 17, color: WaslTheme.danger),
                                  onPressed: () async {
                                    await _win.deleteReceivedFile(p);
                                    _loadPcFiles();
                                  },
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // 3. تصفح وتنزيل ملفات الهاتف عن بُعد
          WaslExpandableCard(
            icon: Icons.smartphone_rounded,
            title: 'تصفح وتنزيل ملفات الهاتف عن بُعد',
            badge: '${_phoneFiles.length}',
            glass: widget.config.glassEffects,
            trailing: OutlinedButton(
              onPressed: () => _sendPhone(WaslProtocol.cmdPhoneListFiles, {'category': _phoneFileCategory}),
              child: const Text('تحديث'),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ('all', 'الكل'),
                    ('images', 'صور'),
                    ('audio', 'صوتيات'),
                    ('docs', 'مستندات'),
                  ].map((c) => ChoiceChip(
                    label: Text(c.$2),
                    selected: _phoneFileCategory == c.$1,
                    onSelected: (_) {
                      setState(() => _phoneFileCategory = c.$1);
                      _sendPhone(WaslProtocol.cmdPhoneListFiles, {'category': c.$1});
                    },
                  )).toList(),
                ),
                const SizedBox(height: 8),
                TextField(
                  onChanged: (v) => setState(() => _phoneFileSearch = v),
                  decoration: const InputDecoration(hintText: 'ابحث في ملفات الهاتف...', prefixIcon: Icon(Icons.search_rounded, size: 18)),
                ),
                const SizedBox(height: 8),
                if (filteredPhoneFiles.isEmpty)
                  const Text('اضغط "تحديث" لجلب ملفات الهاتف وتنزيل أي ملف مباشرة للكمبيوتر', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                else
                  SizedBox(
                    height: 200,
                    child: ListView.separated(
                      itemCount: filteredPhoneFiles.length,
                      separatorBuilder: (_, __) => const Divider(color: WaslTheme.border, height: 1),
                      itemBuilder: (_, i) {
                        final f = filteredPhoneFiles[i];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.description_rounded, size: 17),
                          title: Text('${f['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                          subtitle: Text(WaslFileTransferManager.formatSize((f['size'] as num?)?.toInt() ?? 0), style: const TextStyle(fontSize: 11)),
                          trailing: FilledButton.icon(
                            onPressed: () {
                              _sendPhone(WaslProtocol.cmdPhonePullFile, {'path': f['path'], 'name': f['name'], 'size': f['size']});
                              _toast('بدأ تنزيل ${f['name']} من الهاتف...');
                            },
                            icon: const Icon(Icons.download_rounded, size: 15),
                            label: const Text('تنزيل'),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // 4. سجل الحافظة المشتركة
          WaslExpandableCard(
            icon: Icons.content_paste_rounded,
            title: 'سجل الحافظة المشتركة',
            badge: '${_clipHistory.length}',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () async {
                        final d = await Clipboard.getData('text/plain');
                        if ((d?.text ?? '').isNotEmpty) {
                          _engine.broadcastCommand(WaslProtocol.cmdClipboardBroadcast, {'text': d!.text});
                          _toast('تم إرسال الحافظة لجميع الأجهزة ✓');
                        }
                      },
                      icon: const Icon(Icons.send_rounded, size: 15),
                      label: const Text('إرسال حافظة الكمبيوتر للكل'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _sendPhone(WaslProtocol.cmdPhonePullClipboard),
                      icon: const Icon(Icons.download_rounded, size: 15),
                      label: const Text('سحب حافظة الهاتف'),
                    ),
                  ],
                ),
                if (_clipHistory.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ..._clipHistory.map((c) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(c, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                        trailing: IconButton(
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: c));
                            _toast('تم النسخ');
                          },
                        ),
                      )),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          // 5. المظهر والتحديث التلقائي
          WaslExpandableCard(
            icon: Icons.palette_rounded,
            title: 'المظهر والأداء والتحديث التلقائي (v${WaslAutoUpdater.currentVersion})',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: WaslTheme.palettes.map((p) => ChoiceChip(
                    avatar: CircleAvatar(backgroundColor: p.accent, radius: 7),
                    label: Text(p.label),
                    selected: widget.config.accentKey == p.key,
                    onSelected: (_) async {
                      widget.config.accentKey = p.key;
                      await widget.config.save();
                      widget.onConfigChanged();
                    },
                  )).toList(),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('تأثيرات الزجاج الخفيف', style: TextStyle(fontSize: 13)),
                  value: widget.config.glassEffects,
                  onChanged: (v) async {
                    widget.config.glassEffects = v;
                    await widget.config.save();
                    widget.onConfigChanged();
                  },
                ),
                const Divider(color: WaslTheme.border),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: _checkingUpdate ? null : _checkUpdates,
                      icon: const Icon(Icons.cloud_download_rounded, size: 16),
                      label: Text(_checkingUpdate ? 'جاري الفحص...' : 'فحص تحديثات GitHub'),
                    ),
                    if (_updateInfo?.hasUpdate == true)
                      OutlinedButton(
                        onPressed: () => _win.openUrl(_updateInfo!.releaseUrl),
                        child: Text('تحميل v${_updateInfo!.latestVersion}'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
