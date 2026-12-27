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
import '../platform/desktop_controller.dart';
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
  final DesktopController _desk = DesktopController();
  final PageController _bookCtrl = PageController();

  int _pageIndex = 0; // 0: مسرح الأجهزة والتحكم | 1: الملفات والتنزيلات | 2: الربط و QR والإعدادات
  String _selectedTarget = 'phone'; // phone | tv (يتعرف تلقائياً على الجهاز المتصل)

  List<String> _localIps = [];
  List<DiscoveredDevice> _discovered = [];
  List<WaslSession> _peers = [];
  List<TransferTask> _tasks = [];
  final List<String> _logs = [];
  final List<String> _clipHistory = [];
  int _latencyMs = 0;
  UpdateInfo? _updateInfo;
  bool _checkingUpdate = false;

  // الاتصال
  final _phoneIpCtrl = TextEditingController();
  final _phonePinCtrl = TextEditingController();
  final _tvIpCtrl = TextEditingController();
  final _tvPinCtrl = TextEditingController();
  final _sharedNoteCtrl = TextEditingController();

  // شاشة الهاتف + فتح القفل + التطبيقات
  Uint8List? _phoneFrame;
  bool _phoneStreaming = false;
  String _streamPreset = 'balanced';
  final List<Map<String, double>> _dragPoints = [];
  final _phoneTextCtrl = TextEditingController();
  final _phoneUrlCtrl = TextEditingController();
  final _unlockPinCtrl = TextEditingController();
  final _unlockPatternCtrl = TextEditingController(text: '1-2-3-6-9');
  List<Map<String, String>> _phoneApps = [];
  String _phoneAppSearch = '';
  bool _lockGuardOn = false;
  String? _focusGuardPkg;

  // الفحص والمؤقت والمنبه والحركة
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

  // مركز الملفات
  String _phoneFileCategory = 'all';
  String _phoneFileSearch = '';
  List<Map<String, dynamic>> _phoneFiles = [];
  String _pcFolderKey = 'received';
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
      onReceivedCompleted: () {
        _loadPcFiles();
        _toast('اكتمل تنزيل الملف في Downloads/WaslLink ✓');
      },
    );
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
      if (!mounted) return;
      setState(() {
        _peers = p;
        // تعرف تلقائي على الجهاز المتصل إذا لم يكن الجهاز المختار متصلاً
        final selOk = p.any((s) => s.peerRole == _selectedTarget);
        if (!selOk && p.isNotEmpty) {
          _selectedTarget = p.first.peerRole == 'tv' ? 'tv' : 'phone';
        }
      });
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
    final list = await _desk.listPcFiles(folder: _pcFolderKey);
    if (mounted) setState(() => _pcFiles = list);
  }

  @override
  void dispose() {
    _pcMirrorTimer?.cancel();
    _bookCtrl.dispose();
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

  void _flipTo(int page) {
    final target = page.clamp(0, 2);
    setState(() => _pageIndex = target);
    _bookCtrl.animateToPage(
      target,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
    if (target == 1) _loadPcFiles();
  }

  void _flipNext() => _flipTo((_pageIndex + 1) % 3);

  bool get _phoneConnected => _peers.any((s) => s.peerRole == 'phone');
  bool get _tvConnected => _peers.any((s) => s.peerRole == 'tv');
  WaslSession? get _phonePeer => _engine.sessionForRole('phone');
  WaslSession? get _tvPeer => _engine.sessionForRole('tv');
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
        final raw = (msg['tracks'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if (mounted) setState(() => _audioTracks = raw);
        break;
      case WaslProtocol.cmdPhoneFilesResponse:
        final raw = (msg['files'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if (mounted) setState(() => _phoneFiles = raw);
        break;
      case WaslProtocol.cmdPhoneTimerTick:
        if (mounted) setState(() => _timerRemainingSec = (msg['remaining'] as num?)?.toInt() ?? 0);
        break;
      case WaslProtocol.cmdPhoneBannerAck:
        if (mounted) setState(() => _lastBannerAck = 'تمت قراءة اللافتة في ${TimeOfDay.now().format(context)}');
        _toast('تأكيد: تمت قراءة اللافتة على الهاتف ✓');
        break;
      case WaslProtocol.cmdPhoneMotionAlert:
        if (mounted) setState(() => _motionAlertText = 'تنبيه حركة! (${TimeOfDay.now().format(context)})');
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
        if (mounted && session.peerRole != 'tv') setState(() => _phoneStreaming = false);
        break;
      case WaslProtocol.cmdFileMeta:
        _pendingLegacyFileName = msg['name']?.toString() ?? 'file.bin';
        break;
      case WaslProtocol.cmdFileSaved:
        _toast('تم حفظ الملف على ${session.peerName}: ${msg['name'] ?? ''}');
        break;
      case WaslProtocol.cmdPcListFiles:
        final folder = msg['folder']?.toString() ?? 'downloads';
        final files = await _desk.listPcFiles(folder: folder);
        session.sendJson(WaslProtocol.cmdPcFilesResponse, {'folder': folder, 'files': files});
        break;
      case WaslProtocol.cmdPcPullFile:
        final path = msg['path']?.toString() ?? '';
        final name = msg['name']?.toString() ?? path.split(RegExp(r'[/\\]')).last;
        if (path.isNotEmpty) unawaited(_transfers.sendFile(targetRole: session.peerRole, localPath: path, fileName: name));
        break;
      case WaslProtocol.cmdPcDiagnostics:
        session.sendJson(WaslProtocol.cmdPcDiagnosticsResponse, await _desk.getPcDiagnostics());
        break;
      case WaslProtocol.cmdPcLaunchApp:
        await _desk.launchPcQuickApp(msg['app']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcMouseMove:
        _desk.moveMouseRelative((msg['dx'] as num?)?.toInt() ?? 0, (msg['dy'] as num?)?.toInt() ?? 0);
        break;
      case WaslProtocol.cmdPcMouseClick:
        _desk.clickMouse(msg['button']?.toString() ?? 'left');
        break;
      case WaslProtocol.cmdPcMouseButton:
        _desk.mouseButtonState(msg['button']?.toString() ?? 'left', msg['down'] == true);
        break;
      case WaslProtocol.cmdPcMouseScroll:
        _desk.scrollMouse((msg['delta'] as num?)?.toInt() ?? 0, horizontal: msg['horizontal'] == true);
        break;
      case WaslProtocol.cmdPcKeyPress:
        _desk.performShortcut(msg['key']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcText:
        await _desk.typeText(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcMedia:
        _desk.mediaAction(msg['action']?.toString() ?? 'play_pause');
        break;
      case WaslProtocol.cmdPcMacro:
        await _desk.runPcMacro(msg['macro']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcPower:
        await _desk.powerAction(msg['action']?.toString() ?? 'lock');
        break;
      case WaslProtocol.cmdPcPowerTimer:
        await _desk.powerAction(msg['action']?.toString() ?? 'shutdown_timer', delaySeconds: (msg['seconds'] as num?)?.toInt() ?? 1800);
        break;
      case WaslProtocol.cmdPcOpenUrl:
        await _desk.openUrl(msg['url']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcSpeakTts:
        await _desk.speakText(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcNotify:
        _toast('إشعار من ${session.peerName}: ${msg['body'] ?? msg['title'] ?? ''}');
        break;
      case WaslProtocol.cmdPcScreenshot:
        final bytes = await _desk.captureScreenJpeg(quality: 52);
        if (bytes != null) session.sendFrame(WaslProtocol.framePcScreenshot, bytes);
        break;
      case WaslProtocol.cmdSilenceAll:
        _desk.mediaAction('mute');
        break;
      case WaslProtocol.cmdHomeScene:
        if (msg['scene'] == 'sleep_all') await _desk.powerAction('lock');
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
      final saved = await _desk.saveFileToPc(name, bytes);
      if (saved != null) {
        await _loadPcFiles();
        _toast('تم حفظ الملف: $name');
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
    _toast(ok ? 'تم الاتصال عبر QR بـ ${parsed.name} ✓' : 'تعذر الاتصال بالجهاز', error: !ok);
    if (ok) {
      setState(() => _selectedTarget = parsed.role == 'tv' ? 'tv' : 'phone');
      _flipTo(0);
    }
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
      _toast('اتصل بالتلفاز أولاً', error: true);
      return;
    }
    setState(() => _mirrorPcToTv = true);
    _pcMirrorTimer = Timer.periodic(const Duration(milliseconds: 550), (_) async {
      if (!_mirrorPcToTv || !_tvConnected) return;
      final jpg = await _desk.captureScreenJpeg(quality: 45);
      if (jpg != null) _engine.sendFrameToRole('tv', WaslProtocol.framePcScreenshot, jpg);
    });
  }

  Future<void> _pickAndUploadFilesTo(String targetRole) async {
    if (!_engine.isRoleConnected(targetRole)) {
      _toast(targetRole == 'tv' ? 'التلفاز غير متصل' : 'الهاتف غير متصل', error: true);
      return;
    }
    final picked = await _desk.pickLocalFiles();
    if (picked.isEmpty) return;
    _toast('بدأ رفع ${picked.length} ملف(ات)...');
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
      (title: 'قفل شاشة الهاتف', icon: Icons.lock_rounded, run: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'lock'})),
      (title: 'لقطة صامتة للهاتف', icon: Icons.screenshot_rounded, run: () => _sendPhone(WaslProtocol.cmdPhoneScreenshot)),
      (title: 'رفع ملفات للهاتف (500MB)', icon: Icons.upload_file_rounded, run: () => _pickAndUploadFilesTo('phone')),
      (title: 'فتح مجلد التنزيلات المستلمة', icon: Icons.folder_open_rounded, run: () => _desk.openFolder(_desk.getWaslDownloadsDir())),
      (title: 'بث الشاشة للتلفاز', icon: Icons.cast_connected_rounded, run: _togglePcToTvMirror),
      (title: 'كتم جميع الأجهزة', icon: Icons.volume_off_rounded, run: () => _engine.broadcastCommand(WaslProtocol.cmdSilenceAll)),
    ];
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: WaslTheme.surface,
          title: const Text('الأوامر السريعة (Ctrl+K)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 360,
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: actions.length,
              separatorBuilder: (_, __) => const Divider(color: WaslTheme.border, height: 1),
              itemBuilder: (_, i) => ListTile(
                leading: Icon(actions[i].icon, size: 19),
                title: Text(actions[i].title, style: const TextStyle(fontSize: 13)),
                onTap: () { Navigator.pop(ctx); actions[i].run(); },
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
      setState(() { _checkingUpdate = false; _updateInfo = info; });
      if (info == null) _toast('تعذر الاتصال بـ GitHub', error: true);
      else if (info.hasUpdate) _toast('يتوفر تحديث جديد v${info.latestVersion}');
      else _toast('أحدث إصدار v${WaslAutoUpdater.currentVersion} ✓');
    }
  }

  @override
  Widget build(BuildContext context) {
    final primaryIp = _localIps.isNotEmpty ? _localIps.first : '127.0.0.1';
    final qrUri = WaslQrCodec.buildUri(ip: primaryIp, pin: widget.config.fixedPin, role: 'pc', name: widget.config.deviceName);
    final osLabel = WaslOsHelper.label(_desk.osName);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () => _flipTo(0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () => _flipTo(1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () => _flipTo(2),
        const SingleActivator(LogicalKeyboardKey.tab, control: true): _flipNext,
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
              // شريط علوي رحب وبسيط مع الأيقونة الجديدة وزر QR وزر الأوامر
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                decoration: const BoxDecoration(
                  color: WaslTheme.surface,
                  border: Border(bottom: BorderSide(color: WaslTheme.border)),
                ),
                child: Row(
                  children: [
                    const WaslBrandIcon(size: 32),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('وصل لينك v9.0', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                        Text('$osLabel • ${_peers.length} أجهزة متصلة ${_latencyMs > 0 ? "• ${_latencyMs}ms" : ""}', style: const TextStyle(fontSize: 11, color: WaslTheme.textSecondary)),
                      ],
                    ),
                    const Spacer(),
                    if (_activeTransfersCount > 0) ...[
                      StatusDotPill(label: 'نقل ($_activeTransfersCount)', active: true, activeColor: WaslTheme.warning, icon: Icons.swap_vert_rounded),
                      const SizedBox(width: 8),
                    ],
                    OutlinedButton.icon(
                      onPressed: () => showQrPairingDialog(
                        context: context,
                        title: 'QR للكمبيوتر ($osLabel)',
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
                      label: const Text('أوامر'),
                    ),
                  ],
                ),
              ),
              // محتوى الكتاب ثلاثي الأبعاد (3 صفحات فقط بدون ازدحام!)
              Expanded(
                child: BookFlipPager(
                  controller: _bookCtrl,
                  onPageChanged: (i) => setState(() => _pageIndex = i),
                  pages: [
                    _buildControlStagePage(),
                    _buildFilesHubPage(),
                    _buildConnectSettingsPage(primaryIp, qrUri),
                  ],
                ),
              ),
              // شريط تقليب الصفحات السفلي بزر واحد "اقلب"
              BookFlipBar(
                currentPage: _pageIndex,
                labels: const ['مسرح التحكم', 'الملفات والتنزيلات', 'الربط والإعدادات'],
                onJumpTo: _flipTo,
                onFlipNext: _flipNext,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==================== صفحة 0: مسرح الأجهزة والتحكم (تختار الجهاز ويعرض لك تحكمه بمساحة مريحة!) ====================
  Widget _buildControlStagePage() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // منتقي الأجهزة المرئي مع تعرف تلقائي على نظام التشغيل
          Row(
            children: [
              Expanded(
                child: DeviceStageCard(
                  icon: Icons.smartphone_rounded,
                  title: _phonePeer?.peerName ?? 'الهاتف الذكي',
                  osLabel: _phonePeer != null ? WaslOsHelper.label(_phonePeer!.peerOs) : 'Android / iOS',
                  status: _phoneConnected ? 'متصل الآن' : 'اضغط للتحكم',
                  connected: _phoneConnected,
                  selected: _selectedTarget == 'phone',
                  onTap: () => setState(() => _selectedTarget = 'phone'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DeviceStageCard(
                  icon: Icons.tv_rounded,
                  title: _tvPeer?.peerName ?? 'تلفاز المنزل',
                  osLabel: _tvPeer != null ? WaslOsHelper.label(_tvPeer!.peerOs) : 'Android TV',
                  status: _tvConnected ? 'متصل الآن' : 'اضغط للتحكم',
                  connected: _tvConnected,
                  selected: _selectedTarget == 'tv',
                  onTap: () => setState(() => _selectedTarget = 'tv'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // أزرار المشاهد الشاملة لكل الأجهزة معاً
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilledButton.icon(
                  onPressed: _togglePcToTvMirror,
                  icon: Icon(_mirrorPcToTv ? Icons.stop_rounded : Icons.cast_connected_rounded, size: 16),
                  label: Text(_mirrorPcToTv ? 'إيقاف البث للتلفاز' : 'بث شاشتي للتلفاز'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneRunMacro, {'macro': 'find_phone'}), icon: const Icon(Icons.ring_volume_rounded, size: 16), label: const Text('ابحث عن الهاتف')),
                const SizedBox(width: 8),
                OutlinedButton.icon(onPressed: () { _engine.broadcastCommand(WaslProtocol.cmdSilenceAll); _toast('تم كتم الجميع'); }, icon: const Icon(Icons.volume_off_rounded, size: 16), label: const Text('كتم الجميع')),
                const SizedBox(width: 8),
                OutlinedButton.icon(onPressed: () { _engine.broadcastCommand(WaslProtocol.cmdHomeScene, {'scene': 'sleep_all'}); _toast('وضع النوم الشامل'); }, icon: const Icon(Icons.bedtime_rounded, size: 16), label: const Text('نوم شامل')),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // انتقال ناعم بين لوحة تحكم الهاتف ولوحة تحكم التلفاز
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(position: Tween<Offset>(begin: const Offset(0.04, 0), end: Offset.zero).animate(anim), child: child),
            ),
            child: _selectedTarget == 'tv' ? _buildTvControlCanvas() : _buildPhoneControlCanvas(),
          ),
        ],
      ),
    );
  }

  Widget _buildPhoneControlCanvas() {
    final batt = ((_diag['battery'] as num?)?.toDouble() ?? 0).clamp(0, 100);
    final temp = (_diag['temperature'] as num?)?.toDouble() ?? 0;
    final ramUsed = ((_diag['ramUsedPercent'] as num?)?.toDouble() ?? 0).clamp(0, 100);
    final storageUsed = ((_diag['storageUsedPercent'] as num?)?.toDouble() ?? 0).clamp(0, 100);
    final filteredApps = _phoneApps.where((a) => _phoneAppSearch.isEmpty || (a['name'] ?? '').toLowerCase().contains(_phoneAppSearch.toLowerCase())).toList();

    return Column(
      key: const ValueKey('phone_canvas'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // شاشة الهاتف المباشرة + التنقل
        WaslExpandableCard(
          icon: Icons.screen_share_rounded,
          title: 'شاشة الهاتف المباشرة والتحكم باللمس',
          glass: widget.config.glassEffects,
          trailing: Wrap(
            spacing: 6,
            children: [
              FilledButton(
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
                child: Text(_phoneStreaming ? 'إيقاف' : 'بث'),
              ),
              OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneScreenshot), child: const Text('لقطة')),
            ],
          ),
          child: Column(
            children: [
              SizedBox(
                height: 300,
                child: LayoutBuilder(
                  builder: (ctx, box) => Listener(
                    onPointerSignal: (sig) {
                      if (sig is PointerScrollEvent) {
                        final down = sig.scrollDelta.dy > 0;
                        _sendPhone(WaslProtocol.cmdPhoneSwipe, {'x1': 0.5, 'y1': down ? 0.72 : 0.28, 'x2': 0.5, 'y2': down ? 0.28 : 0.72, 'durationMs': 240});
                      }
                    },
                    child: GestureDetector(
                      onTapUp: (d) => _sendPhone(WaslProtocol.cmdPhoneTap, {'x': (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0), 'y': (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0)}),
                      onLongPressStart: (d) => _sendPhone(WaslProtocol.cmdPhoneLongPress, {'x': (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0), 'y': (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0)}),
                      onPanStart: (d) { _dragPoints.clear(); _dragPoints.add({'x': (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0), 'y': (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0)}); },
                      onPanUpdate: (d) { if (_dragPoints.length < 24) _dragPoints.add({'x': (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0), 'y': (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0)}); },
                      onPanEnd: (_) { if (_dragPoints.length >= 2) _sendPhone(WaslProtocol.cmdPhoneSmoothPath, {'points': List<Map<String, double>>.from(_dragPoints), 'durationMs': 280}); _dragPoints.clear(); },
                      child: Container(
                        width: double.infinity,
                        decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(14), border: Border.all(color: WaslTheme.border)),
                        child: _phoneFrame == null
                            ? const Center(child: Text('اضغط "بث" أو "لقطة" لعرض شاشة الهاتف والتحكم بها بسلاسة', style: TextStyle(color: WaslTheme.textSecondary, fontSize: 12.5)))
                            : ClipRRect(borderRadius: BorderRadius.circular(13), child: Image.memory(_phoneFrame!, fit: BoxFit.contain, gaplessPlayback: true)),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'back'}), icon: const Icon(Icons.arrow_back_rounded, size: 15), label: const Text('رجوع')),
                  OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'home'}), icon: const Icon(Icons.home_rounded, size: 15), label: const Text('الرئيسية')),
                  OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'recents'}), icon: const Icon(Icons.apps_rounded, size: 15), label: const Text('الأخيرة')),
                  OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'notifications'}), icon: const Icon(Icons.notifications_rounded, size: 15), label: const Text('الإشعارات')),
                  OutlinedButton.icon(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'lock'}), icon: const Icon(Icons.lock_rounded, size: 15), label: const Text('قفل')),
                  DropdownButton<String>(
                    value: _streamPreset,
                    underline: const SizedBox(),
                    dropdownColor: WaslTheme.surfaceAlt,
                    items: const [
                      DropdownMenuItem(value: 'low', child: Text('خفيف (2GB)')),
                      DropdownMenuItem(value: 'balanced', child: Text('متوازن')),
                      DropdownMenuItem(value: 'hd', child: Text('HD')),
                    ],
                    onChanged: (v) => setState(() => _streamPreset = v ?? 'balanced'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // النطق والتنبيهات والاتصال المزيف
        WaslExpandableCard(
          icon: Icons.record_voice_over_rounded,
          title: 'النطق الصوتي والتنبيهات والاتصال المزيف',
          subtitle: _lastBannerAck,
          initiallyExpanded: false,
          glass: widget.config.glassEffects,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: TextField(controller: _ttsCtrl, decoration: const InputDecoration(hintText: 'اكتب جملة لينطقها الهاتف أو التلفاز...'))),
                  const SizedBox(width: 8),
                  FilterChip(label: const Text('عالٍ'), selected: _ttsLoud, onSelected: (v) => setState(() => _ttsLoud = v)),
                  const SizedBox(width: 6),
                  FilledButton(onPressed: () { if (_ttsCtrl.text.trim().isNotEmpty) _engine.sendToRole(_ttsTarget, WaslProtocol.cmdPhoneSpeakTts, {'text': _ttsCtrl.text.trim(), 'loud': _ttsLoud}); }, child: const Text('نطق')),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: TextField(controller: _bannerTitleCtrl, decoration: const InputDecoration(labelText: 'عنوان'))),
                  const SizedBox(width: 8),
                  Expanded(flex: 2, child: TextField(controller: _bannerMsgCtrl, decoration: const InputDecoration(labelText: 'الرسالة'))),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  FilledButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneFullBanner, {'title': _bannerTitleCtrl.text, 'message': _bannerMsgCtrl.text, 'urgent': true}), child: const Text('لافتة ملء الشاشة')),
                  OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneNotify, {'title': _bannerTitleCtrl.text, 'body': _bannerMsgCtrl.text}), child: const Text('إشعار صامت')),
                  OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneFloatingNote, {'text': _bannerMsgCtrl.text.isEmpty ? _bannerTitleCtrl.text : _bannerMsgCtrl.text}), child: const Text('ملاحظة عائمة')),
                  OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneFakeCall, {'caller': _fakeCallerCtrl.text.trim(), 'number': '+213 550 00 00 00'}), child: const Text('اتصال مزيف')),
                  FilterChip(label: const Text('صفارة'), selected: _sirenOn, onSelected: (v) { setState(() => _sirenOn = v); _sendPhone(WaslProtocol.cmdPhoneRingAlert, {'play': v}); }),
                  FilterChip(label: const Text('فلاش'), selected: _torchOn, onSelected: (v) { setState(() => _torchOn = v); _sendPhone(WaslProtocol.cmdPhoneTorch, {'on': v}); }),
                  OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneTorchStrobe, {'cycles': 8}), child: const Text('SOS فلاش')),
                  OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneVibrate, {'pattern': 'heartbeat'}), child: const Text('اهتزاز نبض')),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // الكتابة وفتح القفل والتطبيقات
        WaslExpandableCard(
          icon: Icons.lock_open_rounded,
          title: 'الكتابة وفتح القفل (PIN/نمط) والتطبيقات',
          initiallyExpanded: false,
          glass: widget.config.glassEffects,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: TextField(controller: _phoneTextCtrl, decoration: const InputDecoration(hintText: 'كتابة نص مباشر على الهاتف...'))),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: () { if (_phoneTextCtrl.text.isNotEmpty) { _sendPhone(WaslProtocol.cmdPhoneInputText, {'text': _phoneTextCtrl.text}); _phoneTextCtrl.clear(); } }, child: const Text('إرسال')),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: TextField(controller: _unlockPinCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'PIN القفل'))),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: () async { final p = _unlockPinCtrl.text.trim(); if (p.isEmpty) return; widget.config.savedUnlockPin = p; await widget.config.save(); _sendPhone(WaslProtocol.cmdPhoneUnlockPin, {'pin': p}); }, child: const Text('فتح بـ PIN')),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: TextField(controller: _unlockPatternCtrl, decoration: const InputDecoration(labelText: 'النمط (1-2-3-6-9)'))),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: () { final nums = _unlockPatternCtrl.text.split(RegExp(r'[^0-9]+')).where((e) => e.isNotEmpty).map(int.parse).where((n) => n >= 1 && n <= 9).toList(); if (nums.length >= 4) _sendPhone(WaslProtocol.cmdPhoneUnlockPattern, {'pattern': nums}); }, child: const Text('فتح بالنمط')),
                  const SizedBox(width: 6),
                  OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneWake, {'swipeUp': true}), child: const Text('إيقاظ')),
                ],
              ),
              const Divider(color: WaslTheme.border, height: 22),
              Row(
                children: [
                  Expanded(child: TextField(onChanged: (v) => setState(() => _phoneAppSearch = v), decoration: const InputDecoration(hintText: 'ابحث في تطبيقات الهاتف...', prefixIcon: Icon(Icons.search_rounded, size: 17)))),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneListApps), child: const Text('جلب التطبيقات')),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  FilterChip(label: const Text('حارس القفل'), selected: _lockGuardOn, onSelected: (v) { setState(() => _lockGuardOn = v); _sendPhone(WaslProtocol.cmdPhoneLockGuard, {'enable': v}); }),
                  if (_focusGuardPkg != null) ActionChip(label: const Text('إلغاء حارس التركيز'), onPressed: () { setState(() => _focusGuardPkg = null); _sendPhone(WaslProtocol.cmdPhoneFocusGuard, {'packageName': ''}); }),
                ],
              ),
              if (filteredApps.isNotEmpty)
                SizedBox(
                  height: 150,
                  child: ListView.builder(
                    itemCount: filteredApps.length,
                    itemBuilder: (_, i) => ListTile(
                      dense: true,
                      title: Text(filteredApps[i]['name'] ?? '', style: const TextStyle(fontSize: 12.5)),
                      trailing: IconButton(icon: const Icon(Icons.play_arrow_rounded), onPressed: () => _sendPhone(WaslProtocol.cmdPhoneLaunchApp, {'packageName': filteredApps[i]['package']})),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // الفحص الشامل والمؤقت والمنبه وإنذار الحركة
        WaslExpandableCard(
          icon: Icons.monitor_heart_rounded,
          title: 'الفحص الشامل والمؤقت والمنبه وإنذار الحركة',
          initiallyExpanded: false,
          glass: widget.config.glassEffects,
          trailing: OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdDeepDiagnostics), child: const Text('فحص')),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  RadialMetricGauge(label: 'البطارية', valueText: '${batt.toInt()}%', progress: batt / 100, color: batt > 25 ? WaslTheme.success : WaslTheme.danger, icon: Icons.battery_charging_full_rounded),
                  RadialMetricGauge(label: 'الحرارة', valueText: '${temp.toStringAsFixed(1)}°', progress: (temp / 60).clamp(0, 1), color: WaslTheme.warning, icon: Icons.thermostat_rounded),
                  RadialMetricGauge(label: 'الرام', valueText: '${ramUsed.toInt()}%', progress: ramUsed / 100, color: Theme.of(context).colorScheme.primary, icon: Icons.memory_rounded),
                  RadialMetricGauge(label: 'التخزين', valueText: '${storageUsed.toInt()}%', progress: storageUsed / 100, color: const Color(0xFFA78BFA), icon: Icons.storage_rounded),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('السطوع:'),
                  Expanded(child: Slider(value: _brightness, min: 5, max: 100, onChanged: (v) => setState(() => _brightness = v), onChangeEnd: (v) => _sendPhone(WaslProtocol.cmdPhoneBrightness, {'percent': v.toInt()}))),
                  FilterChip(label: const Text('إبقاء مضاءة'), selected: _keepAwake, onSelected: (v) { setState(() => _keepAwake = v); _sendPhone(WaslProtocol.cmdPhoneKeepAwake, {'enable': v}); }),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final m in [10, 15, 30, 45]) ChoiceChip(label: Text('$mد'), selected: _timerMinutes == m, onSelected: (_) => setState(() => _timerMinutes = m)),
                  FilledButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneSetTimer, {'minutes': _timerMinutes, 'action': _timerAction}), child: Text(_timerRemainingSec > 0 ? '${_timerRemainingSec ~/ 60}:${(_timerRemainingSec % 60).toString().padLeft(2, '0')}' : 'بدء المؤقت')),
                  OutlinedButton(onPressed: () { _sendPhone(WaslProtocol.cmdPhoneCancelTimer); setState(() => _timerRemainingSec = 0); }, child: const Text('إلغاء')),
                  OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneSetAlarm, {'hour': _alarmHour, 'minute': _alarmMin, 'label': _alarmLabelCtrl.text}), child: Text('منبه ${_alarmHour.toString().padLeft(2, '0')}:${_alarmMin.toString().padLeft(2, '0')}')),
                  FilterChip(label: const Text('إنذار الحركة'), selected: _motionAlarmOn, onSelected: (v) { setState(() { _motionAlarmOn = v; if (!v) _motionAlertText = null; }); _sendPhone(WaslProtocol.cmdPhoneMotionAlarm, {'enable': v, 'threshold': 2.2, 'triggerSiren': true}); }),
                ],
              ),
              if (_motionAlertText != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_motionAlertText!, style: const TextStyle(color: WaslTheme.danger, fontWeight: FontWeight.w700))),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // قنوات الصوت والموسيقى
        WaslExpandableCard(
          icon: Icons.music_note_rounded,
          title: 'قنوات الصوت الـ3 ومشغل أغاني الهاتف',
          initiallyExpanded: false,
          glass: widget.config.glassEffects,
          trailing: OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneListAudio), child: const Text('جلب الأغاني')),
          child: Column(
            children: [
              _volRow('الوسائط', _volMedia, (v) => setState(() => _volMedia = v), (v) => _sendPhone(WaslProtocol.cmdPhoneSetChannelVolume, {'channel': 'media', 'percent': v.toInt()})),
              _volRow('الرنين', _volRing, (v) => setState(() => _volRing = v), (v) => _sendPhone(WaslProtocol.cmdPhoneSetChannelVolume, {'channel': 'ring', 'percent': v.toInt()})),
              _volRow('المنبه', _volAlarm, (v) => setState(() => _volAlarm = v), (v) => _sendPhone(WaslProtocol.cmdPhoneSetChannelVolume, {'channel': 'alarm', 'percent': v.toInt()})),
              if (_audioTracks.isNotEmpty)
                SizedBox(
                  height: 120,
                  child: ListView.builder(
                    itemCount: _audioTracks.length,
                    itemBuilder: (_, i) => ListTile(
                      dense: true,
                      title: Text('${_audioTracks[i]['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                      trailing: IconButton(icon: const Icon(Icons.play_arrow_rounded), onPressed: () => _sendPhone(WaslProtocol.cmdPhoneAudioControl, {'action': 'play', 'path': _audioTracks[i]['path'], 'title': _audioTracks[i]['title']})),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTvControlCanvas() {
    final filteredTvApps = _tvApps.where((a) => _tvAppSearch.isEmpty || (a['name'] ?? '').toLowerCase().contains(_tvAppSearch.toLowerCase())).toList();
    return Column(
      key: const ValueKey('tv_canvas'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WaslCard(
          glass: widget.config.glassEffects,
          child: Column(
            children: [
              SectionHeader(icon: Icons.settings_remote_rounded, title: 'ريموت تلفاز أندرويد الاحترافي', subtitle: _tvConnected ? 'التنقل الحقيقي مفعّل ✓' : 'اتصل بالتلفاز من صفحة الربط أولاً'),
              const SizedBox(height: 12),
              TvRemotePad(enabled: _tvConnected, onKey: (k) => _sendTv(WaslProtocol.cmdTvRemoteKey, {'key': k})),
            ],
          ),
        ),
        const SizedBox(height: 12),
        WaslExpandableCard(
          icon: Icons.apps_rounded,
          title: 'الكتابة وفتح الروابط وتطبيقات التلفاز',
          badge: '${_tvApps.length}',
          glass: widget.config.glassEffects,
          trailing: OutlinedButton(onPressed: () => _sendTv(WaslProtocol.cmdPhoneListApps), child: const Text('جلب')),
          child: Column(
            children: [
              if (_tvFrame != null) ...[
                ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(_tvFrame!, height: 150, fit: BoxFit.contain, gaplessPlayback: true)),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  Expanded(child: TextField(controller: _tvTextCtrl, decoration: const InputDecoration(hintText: 'كتابة نص أو بحث على التلفاز...'))),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: () { if (_tvTextCtrl.text.isNotEmpty) { _sendTv(WaslProtocol.cmdPhoneInputText, {'text': _tvTextCtrl.text}); _tvTextCtrl.clear(); } }, child: const Text('كتابة')),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: TextField(controller: _tvUrlCtrl, decoration: const InputDecoration(hintText: 'رابط YouTube أو موقع...'))),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: () { if (_tvUrlCtrl.text.trim().isNotEmpty) _sendTv(WaslProtocol.cmdTvOpenUrl, {'url': _tvUrlCtrl.text.trim()}); }, child: const Text('فتح')),
                ],
              ),
              const SizedBox(height: 8),
              TextField(onChanged: (v) => setState(() => _tvAppSearch = v), decoration: const InputDecoration(hintText: 'بحث في تطبيقات التلفاز...', prefixIcon: Icon(Icons.search_rounded, size: 17))),
              if (filteredTvApps.isNotEmpty)
                SizedBox(
                  height: 150,
                  child: ListView.builder(
                    itemCount: filteredTvApps.length,
                    itemBuilder: (_, i) => ListTile(
                      dense: true,
                      title: Text(filteredTvApps[i]['name'] ?? '', style: const TextStyle(fontSize: 12.5)),
                      trailing: IconButton(icon: const Icon(Icons.play_arrow_rounded), onPressed: () => _sendTv(WaslProtocol.cmdPhoneLaunchApp, {'packageName': filteredTvApps[i]['package']})),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _volRow(String label, double val, ValueChanged<double> onChanged, ValueChanged<double> onEnd) {
    return Row(
      children: [
        SizedBox(width: 56, child: Text(label, style: const TextStyle(fontSize: 12))),
        Expanded(child: Slider(value: val, min: 0, max: 100, onChanged: onChanged, onChangeEnd: onEnd)),
        SizedBox(width: 36, child: Text('${val.toInt()}%', style: const TextStyle(fontSize: 11.5))),
      ],
    );
  }

  // ==================== صفحة 1: مركز الملفات والتنزيلات المتقدم ====================
  Widget _buildFilesHubPage() {
    final filteredPhone = _phoneFiles.where((f) => _phoneFileSearch.isEmpty || '${f['name'] ?? ''}'.toLowerCase().contains(_phoneFileSearch.toLowerCase())).toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WaslExpandableCard(
            icon: Icons.swap_vert_circle_rounded,
            title: 'الرفع والتنزيل المباشر (حتى 500MB)',
            badge: _activeTransfersCount > 0 ? '$_activeTransfersCount نشط' : '${_tasks.length}',
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(onPressed: () => _pickAndUploadFilesTo('phone'), icon: const Icon(Icons.upload_file_rounded, size: 16), label: const Text('رفع ملفات للهاتف')),
                    FilledButton.icon(onPressed: () => _pickAndUploadFilesTo('tv'), icon: const Icon(Icons.tv_rounded, size: 16), label: const Text('رفع ملفات للتلفاز')),
                    OutlinedButton.icon(onPressed: () => _desk.openFolder(_desk.getWaslDownloadsDir()), icon: const Icon(Icons.folder_open_rounded, size: 16), label: const Text('فتح مجلد التنزيلات')),
                    if (_tasks.isNotEmpty) OutlinedButton(onPressed: _transfers.clearCompleted, child: const Text('مسح المكتمل')),
                  ],
                ),
                if (_tasks.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ..._tasks.take(10).map((t) => TransferTaskTile(task: t, onCancel: () => _transfers.cancelTransfer(t.id), onOpen: t.savedPath != null ? () => _desk.openLocalFile(t.savedPath!) : null)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          WaslExpandableCard(
            icon: Icons.download_done_rounded,
            title: 'التنزيلات والملفات على هذا الجهاز',
            badge: '${_pcFiles.length}',
            glass: widget.config.glassEffects,
            trailing: IconButton(onPressed: _loadPcFiles, icon: const Icon(Icons.refresh_rounded, size: 18)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [('received', 'WaslLink'), ('downloads', 'التنزيلات'), ('desktop', 'سطح المكتب'), ('documents', 'المستندات'), ('pictures', 'الصور')].map((c) => ChoiceChip(
                    label: Text(c.$2, style: const TextStyle(fontSize: 12)),
                    selected: _pcFolderKey == c.$1,
                    onSelected: (_) { setState(() => _pcFolderKey = c.$1); _loadPcFiles(); },
                  )).toList(),
                ),
                const SizedBox(height: 8),
                if (_pcFiles.isEmpty)
                  const Text('لا توجد ملفات في هذا المجلد', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                else
                  SizedBox(
                    height: 200,
                    child: ListView.builder(
                      itemCount: _pcFiles.length,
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
                              OutlinedButton(onPressed: () => _desk.openLocalFile(p), child: const Text('فتح', style: TextStyle(fontSize: 11))),
                              OutlinedButton(onPressed: () => _transfers.sendFile(targetRole: 'phone', localPath: p, fileName: n, knownSize: sz), child: const Text('للهاتف', style: TextStyle(fontSize: 11))),
                              if (_pcFolderKey == 'received') IconButton(icon: const Icon(Icons.delete_outline_rounded, size: 17, color: WaslTheme.danger), onPressed: () async { await _desk.deleteReceivedFile(p); _loadPcFiles(); }),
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
          WaslExpandableCard(
            icon: Icons.smartphone_rounded,
            title: 'تصفح وتنزيل ملفات الهاتف عن بُعد',
            badge: '${_phoneFiles.length}',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            trailing: OutlinedButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhoneListFiles, {'category': _phoneFileCategory}), child: const Text('جلب')),
            child: Column(
              children: [
                TextField(onChanged: (v) => setState(() => _phoneFileSearch = v), decoration: const InputDecoration(hintText: 'ابحث في ملفات الهاتف...', prefixIcon: Icon(Icons.search_rounded, size: 17))),
                const SizedBox(height: 8),
                ...filteredPhone.take(25).map((f) => ListTile(
                      dense: true,
                      title: Text('${f['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                      trailing: FilledButton(onPressed: () => _sendPhone(WaslProtocol.cmdPhonePullFile, {'path': f['path'], 'name': f['name'], 'size': f['size']}), child: const Text('تنزيل')),
                    )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==================== صفحة 2: الربط و QR والإعدادات والتحديث ====================
  Widget _buildConnectSettingsPage(String primaryIp, String qrUri) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 14,
            runSpacing: 14,
            children: [
              SizedBox(
                width: 260,
                child: WaslCard(
                  glass: widget.config.glassEffects,
                  child: Column(
                    children: [
                      WaslQrBox(data: qrUri, size: 144),
                      const SizedBox(height: 8),
                      Text('IP: $primaryIp', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                      Text('PIN: ${widget.config.fixedPin}', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.primary)),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 340,
                child: WaslExpandableCard(
                  icon: Icons.link_rounded,
                  title: 'ربط الهاتف والتلفاز',
                  glass: widget.config.glassEffects,
                  child: Column(
                    children: [
                      TextField(controller: _phoneIpCtrl, decoration: const InputDecoration(labelText: 'IP الهاتف')),
                      const SizedBox(height: 6),
                      TextField(controller: _phonePinCtrl, decoration: const InputDecoration(labelText: 'PIN الهاتف')),
                      const SizedBox(height: 8),
                      FilledButton(onPressed: () async { final ok = await _engine.connectToPeer(ip: _phoneIpCtrl.text.trim(), pin: _phonePinCtrl.text.trim()); _toast(ok ? 'تم ربط الهاتف ✓' : 'فشل الاتصال', error: !ok); }, child: const Text('اتصال بالهاتف')),
                      const Divider(color: WaslTheme.border, height: 18),
                      TextField(controller: _tvIpCtrl, decoration: const InputDecoration(labelText: 'IP التلفاز')),
                      const SizedBox(height: 6),
                      TextField(controller: _tvPinCtrl, decoration: const InputDecoration(labelText: 'PIN التلفاز')),
                      const SizedBox(height: 8),
                      FilledButton(onPressed: () async { final ok = await _engine.connectToPeer(ip: _tvIpCtrl.text.trim(), pin: _tvPinCtrl.text.trim()); _toast(ok ? 'تم ربط التلفاز ✓' : 'فشل الاتصال', error: !ok); }, child: const Text('اتصال بالتلفاز')),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          WaslExpandableCard(
            icon: Icons.content_paste_rounded,
            title: 'الملاحظة المشتركة وسجل الحافظة',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: Row(
              children: [
                Expanded(child: TextField(controller: _sharedNoteCtrl, decoration: const InputDecoration(hintText: 'ملاحظة لكل الأجهزة...'))),
                const SizedBox(width: 8),
                FilledButton(onPressed: () { if (_sharedNoteCtrl.text.trim().isNotEmpty) _engine.broadcastCommand(WaslProtocol.cmdSharedNote, {'text': _sharedNoteCtrl.text.trim()}); }, child: const Text('مزامنة')),
              ],
            ),
          ),
          const SizedBox(height: 12),
          WaslExpandableCard(
            icon: Icons.palette_rounded,
            title: 'المظهر والتحديث التلقائي (v${WaslAutoUpdater.currentVersion})',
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
                    onSelected: (_) async { widget.config.accentKey = p.key; await widget.config.save(); widget.onConfigChanged(); },
                  )).toList(),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('تأثيرات الزجاج الخفيف', style: TextStyle(fontSize: 13)),
                  value: widget.config.glassEffects,
                  onChanged: (v) async { widget.config.glassEffects = v; await widget.config.save(); widget.onConfigChanged(); },
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.icon(onPressed: _checkingUpdate ? null : _checkUpdates, icon: const Icon(Icons.cloud_download_rounded, size: 16), label: Text(_checkingUpdate ? 'جاري الفحص...' : 'فحص تحديثات GitHub')),
                    if (_updateInfo?.hasUpdate == true) OutlinedButton(onPressed: () => _desk.openUrl(_updateInfo!.releaseUrl), child: Text('تحميل v${_updateInfo!.latestVersion}')),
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
