import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/auto_updater.dart';
import '../core/config_store.dart';
import '../core/file_transfer_manager.dart';
import '../core/network_engine.dart';
import '../core/protocol.dart';
import '../platform/android_bridge.dart';
import 'qr_widget.dart';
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
  late WaslNetworkEngine _engine;
  late WaslFileTransferManager _transfers;
  final PageController _bookCtrl = PageController();

  int _pageIndex = 0; // 0: مسرح الأجهزة والتحكم | 1: الملفات والتنزيلات | 2: الربط والإعدادات
  String _selectedTarget = 'pc'; // pc | tv

  List<String> _ips = [];
  List<DiscoveredDevice> _discovered = [];
  List<WaslSession> _peers = [];
  List<TransferTask> _tasks = [];
  Map<String, dynamic> _perms = {};
  Map<String, dynamic> _pcDiag = {};
  UpdateInfo? _updateInfo;
  bool _checkingUpdate = false;

  final _pcIpCtrl = TextEditingController();
  final _pcPinCtrl = TextEditingController();
  final _tvIpCtrl = TextEditingController();
  final _tvPinCtrl = TextEditingController();
  final _sharedNoteCtrl = TextEditingController();

  bool _touchpadLocked = false;
  bool _dragHold = false;
  Offset? _lastTouchPos;
  int _lastMoveMs = 0;
  Uint8List? _pcFrame;
  final _pcTextCtrl = TextEditingController();
  final _pcUrlCtrl = TextEditingController();

  Uint8List? _tvFrame;
  bool _mirrorPhoneToTv = false;
  List<Map<String, String>> _tvApps = [];
  String _tvAppSearch = '';
  final _tvTextCtrl = TextEditingController();
  final _tvUrlCtrl = TextEditingController();

  String _ttsTarget = 'pc';
  final _ttsCtrl = TextEditingController();

  String _fileCategory = 'all';
  String _fileSearch = '';
  List<Map<String, dynamic>> _files = [];
  List<Map<String, dynamic>> _receivedFiles = [];
  String _remotePcFolder = 'downloads';
  List<Map<String, dynamic>> _remotePcFiles = [];
  String? _pendingLegacyFileName;

  Timer? _usageTimer;
  int _timerSecLeft = 0;
  bool _streamingToPc = false;
  bool _streamingToTv = false;

  StreamSubscription? _discSub;
  StreamSubscription? _peersSub;
  StreamSubscription? _tasksSub;
  StreamSubscription? _frameSub;
  StreamSubscription? _nativeSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _engine = WaslNetworkEngine(config: widget.config, deviceRole: 'phone');
    _transfers = WaslFileTransferManager(
      engine: _engine,
      onReceivedCompleted: () { _loadReceivedFiles(); _toast('اكتمل تنزيل الملف في Downloads/WaslLink ✓'); },
    );
    _engine.onCommand = (msg, session) => _handleCommand(session, msg);
    _engine.onFrame = (kind, bytes, session) => _handleBinaryFrame(session, kind, bytes);

    _pcIpCtrl.text = widget.config.savedPeers['pc']?['ip'] ?? '';
    _tvIpCtrl.text = widget.config.savedPeers['tv']?['ip'] ?? '';

    _discSub = _engine.discoveredDevices.listen((d) { if (mounted) setState(() => _discovered = d); });
    _peersSub = _engine.connectedPeersStream.listen((p) {
      if (!mounted) return;
      setState(() {
        _peers = p;
        final selOk = p.any((s) => s.peerRole == _selectedTarget);
        if (!selOk && p.isNotEmpty) {
          _selectedTarget = p.first.peerRole == 'tv' ? 'tv' : 'pc';
        }
      });
    });
    _tasksSub = _transfers.tasksStream.listen((t) { if (mounted) setState(() => _tasks = t); });
    _frameSub = AndroidBridge.liveFrames.listen((bytes) {
      if (_streamingToPc) _engine.sendFrameToRole('pc', WaslProtocol.framePhoneLive, bytes);
      if (_streamingToTv) _engine.sendFrameToRole('tv', WaslProtocol.framePhoneLive, bytes);
    });
    _nativeSub = AndroidBridge.nativeEvents.listen((ev) {
      final type = ev['event']?.toString() ?? '';
      if (type == 'screen_capture_state') _refreshPerms();
      else if (type == 'banner_ack') _engine.sendToRole('pc', WaslProtocol.cmdPhoneBannerAck);
      else if (type == 'motion_alert') _engine.sendToRole('pc', WaslProtocol.cmdPhoneMotionAlert, ev);
      else if (type == 'qr_connect') {
        final uri = ev['uri']?.toString() ?? '';
        if (uri.isNotEmpty) _connectViaQrUri(uri);
      }
    });
    _boot();
  }

  Future<void> _boot() async {
    await AndroidBridge.setPersistentBackground(true);
    await _engine.startServer();
    await _engine.startDiscovery(advertiseSelf: true);
    final ips = await _engine.getLocalIps();
    final perms = await AndroidBridge.checkPermissions();
    if (mounted) setState(() { _ips = ips; _perms = perms; });
    await _engine.autoConnectSavedPeer();
    final initialQr = await AndroidBridge.getInitialQrLink();
    if (initialQr != null && initialQr.isNotEmpty) await _connectViaQrUri(initialQr);
    _loadFiles();
    _loadReceivedFiles();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshPerms();
  }

  Future<void> _refreshPerms() async {
    final perms = await AndroidBridge.checkPermissions();
    if (mounted) setState(() => _perms = perms);
  }

  Future<void> _loadFiles() async {
    final list = await AndroidBridge.listPhoneFiles(category: _fileCategory);
    if (mounted) setState(() => _files = list);
  }

  Future<void> _loadReceivedFiles() async {
    final list = await AndroidBridge.listReceivedFiles();
    if (mounted) setState(() => _receivedFiles = list);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _usageTimer?.cancel();
    _bookCtrl.dispose();
    _discSub?.cancel();
    _peersSub?.cancel();
    _tasksSub?.cancel();
    _frameSub?.cancel();
    _nativeSub?.cancel();
    _pcIpCtrl.dispose();
    _pcPinCtrl.dispose();
    _tvIpCtrl.dispose();
    _tvPinCtrl.dispose();
    _sharedNoteCtrl.dispose();
    _pcTextCtrl.dispose();
    _pcUrlCtrl.dispose();
    _tvTextCtrl.dispose();
    _tvUrlCtrl.dispose();
    _ttsCtrl.dispose();
    _transfers.dispose();
    _engine.dispose();
    super.dispose();
  }

  void _flipTo(int page) {
    final target = page.clamp(0, 2);
    setState(() => _pageIndex = target);
    _bookCtrl.animateToPage(target, duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic);
    if (target == 1) _loadReceivedFiles();
  }

  void _flipNext() => _flipTo((_pageIndex + 1) % 3);

  bool get _pcConnected => _peers.any((s) => s.peerRole == 'pc');
  bool get _tvConnected => _peers.any((s) => s.peerRole == 'tv');
  WaslSession? get _pcPeer => _engine.sessionForRole('pc');
  WaslSession? get _tvPeer => _engine.sessionForRole('tv');
  int get _activeTransfersCount => _tasks.where((t) => t.status == 'active').length;

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: error ? WaslTheme.danger : WaslTheme.surfaceAlt, duration: const Duration(seconds: 2)),
    );
  }

  bool _sendPc(String type, [Map<String, dynamic>? data]) {
    final ok = _engine.sendToRole('pc', type, data);
    if (!ok) _toast('الكمبيوتر غير متصل حالياً', error: true);
    return ok;
  }

  bool _sendTv(String type, [Map<String, dynamic>? data]) {
    final ok = _engine.sendToRole('tv', type, data);
    if (!ok) _toast('التلفاز غير متصل — اتصل أولاً عبر IP أو QR', error: true);
    return ok;
  }

  Future<void> _connectViaQrUri(String raw) async {
    final parsed = WaslQrCodec.parseUri(raw);
    if (parsed == null) { _toast('رابط QR غير صالح', error: true); return; }
    if (parsed.role == 'tv') { _tvIpCtrl.text = parsed.ip; _tvPinCtrl.text = parsed.pin; }
    else { _pcIpCtrl.text = parsed.ip; _pcPinCtrl.text = parsed.pin; }
    final ok = await _engine.connectToPeer(ip: parsed.ip, pin: parsed.pin);
    _toast(ok ? 'تم الاتصال عبر QR بـ ${parsed.name} ✓' : 'تعذر الاتصال', error: !ok);
    if (ok) { setState(() => _selectedTarget = parsed.role == 'tv' ? 'tv' : 'pc'); _flipTo(0); }
  }

  Future<void> _pickAndUploadTo(String targetRole) async {
    if (!_engine.isRoleConnected(targetRole)) { _toast(targetRole == 'tv' ? 'التلفاز غير متصل' : 'الكمبيوتر غير متصل', error: true); return; }
    final picked = await AndroidBridge.pickLocalFile();
    if (picked == null) return;
    final path = picked['path']?.toString() ?? '';
    final name = picked['name']?.toString() ?? 'file.bin';
    final size = (picked['size'] as num?)?.toInt() ?? 0;
    if (path.isEmpty || size <= 0) { _toast('تعذر قراءة الملف', error: true); return; }
    _toast('بدأ رفع $name...');
    unawaited(_transfers.sendFile(targetRole: targetRole, localPath: path, fileName: name, knownSize: size));
  }

  Future<void> _toggleMirrorPhoneToTv() async {
    if (_mirrorPhoneToTv) {
      _streamingToTv = false;
      if (!_streamingToPc) await AndroidBridge.stopLiveStream();
      _engine.sendToRole('tv', WaslProtocol.cmdTvMirrorClose);
      setState(() => _mirrorPhoneToTv = false);
      return;
    }
    if (!_tvConnected) { _toast('اتصل بالتلفاز أولاً', error: true); return; }
    if (_perms['screenCapture'] != true) { await AndroidBridge.requestScreenCapture(); await _refreshPerms(); }
    final ok = await AndroidBridge.startLiveStream(fps: 5, quality: 46, maxWidth: 540);
    if (ok) { _streamingToTv = true; setState(() => _mirrorPhoneToTv = true); _toast('بدأ البث للتلفاز ✓'); }
    else _toast('يرجى السماح بصلاحية البث أولاً', error: true);
  }

  Future<void> _handleCommand(WaslSession session, Map<String, dynamic> msg) async {
    if (await _transfers.handleJson(session, msg)) return;
    final type = msg['type']?.toString() ?? '';
    switch (type) {
      case WaslProtocol.cmdPcDiagnosticsResponse: if (mounted) setState(() => _pcDiag = Map<String, dynamic>.from(msg)); break;
      case WaslProtocol.cmdPcFilesResponse:
        final raw = (msg['files'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if (mounted) setState(() => _remotePcFiles = raw);
        break;
      case WaslProtocol.cmdSharedNote:
        final note = msg['text']?.toString() ?? '';
        if (note.isNotEmpty && mounted) { setState(() => _sharedNoteCtrl.text = note); _toast('ملاحظة مشتركة جديدة'); }
        break;
      case WaslProtocol.cmdDeepDiagnostics: session.sendJson(WaslProtocol.cmdDeepDiagnosticsResponse, await AndroidBridge.getDeepDiagnostics()); break;
      case WaslProtocol.cmdStatus: session.sendJson(WaslProtocol.cmdStatusResponse, await AndroidBridge.getDeviceStatus()); break;
      case WaslProtocol.cmdPhoneScreenshot:
        final bytes = await AndroidBridge.captureSingleFrame(silent: true);
        if (bytes != null) session.sendFrame(WaslProtocol.framePhoneScreenshot, bytes);
        else session.sendJson(WaslProtocol.cmdStreamError, {'message': 'فعّل إذن البث أولاً'});
        break;
      case WaslProtocol.cmdPhoneStreamStart:
        final ok = await AndroidBridge.startLiveStream(fps: (msg['fps'] as num?)?.toInt() ?? 5, quality: (msg['quality'] as num?)?.toInt() ?? 48, maxWidth: (msg['maxWidth'] as num?)?.toInt() ?? 540);
        if (ok) { _streamingToPc = true; session.sendJson(WaslProtocol.cmdStreamReady); }
        else session.sendJson(WaslProtocol.cmdStreamError, {'message': 'فعّل إذن البث أولاً'});
        break;
      case WaslProtocol.cmdPhoneStreamStop: _streamingToPc = false; if (!_streamingToTv) await AndroidBridge.stopLiveStream(); break;
      case WaslProtocol.cmdPhoneTap: await AndroidBridge.performTap((msg['x'] as num).toDouble(), (msg['y'] as num).toDouble()); break;
      case WaslProtocol.cmdPhoneLongPress: await AndroidBridge.performLongPress((msg['x'] as num).toDouble(), (msg['y'] as num).toDouble()); break;
      case WaslProtocol.cmdPhoneSwipe: await AndroidBridge.performSwipe((msg['x1'] as num).toDouble(), (msg['y1'] as num).toDouble(), (msg['x2'] as num).toDouble(), (msg['y2'] as num).toDouble(), durationMs: (msg['durationMs'] as num?)?.toInt() ?? 260); break;
      case WaslProtocol.cmdPhoneSmoothPath:
        final pts = (msg['points'] as List<dynamic>? ?? []).whereType<Map>().map((p) => {'x': (p['x'] as num).toDouble(), 'y': (p['y'] as num).toDouble()}).toList();
        await AndroidBridge.performSmoothPath(pts, durationMs: (msg['durationMs'] as num?)?.toInt() ?? 280);
        break;
      case WaslProtocol.cmdPhoneGlobalAction: await AndroidBridge.performGlobalAction(msg['action']?.toString() ?? 'home'); break;
      case WaslProtocol.cmdPhoneInputText: await AndroidBridge.inputText(msg['text']?.toString() ?? ''); break;
      case WaslProtocol.cmdPhoneOpenUrl: await AndroidBridge.openUrl(msg['url']?.toString() ?? ''); break;
      case WaslProtocol.cmdPhoneWake: await AndroidBridge.wakeScreenOnly(swipeUp: msg['swipeUp'] == true); break;
      case WaslProtocol.cmdPhoneUnlockPin: await AndroidBridge.unlockPhoneWithPin(msg['pin']?.toString() ?? ''); break;
      case WaslProtocol.cmdPhoneUnlockPattern: await AndroidBridge.unlockPhoneWithPattern((msg['pattern'] as List<dynamic>? ?? []).map((e) => (e as num).toInt()).toList()); break;
      case WaslProtocol.cmdPhoneMotionAlarm: await AndroidBridge.setMotionAlarm(enabled: msg['enable'] == true, sensitivity: (msg['threshold'] as num?)?.toDouble() ?? 2.6, siren: msg['triggerSiren'] != false); break;
      case WaslProtocol.cmdPhoneBrightness: await AndroidBridge.setScreenBrightness((msg['percent'] as num?)?.toInt() ?? 50); break;
      case WaslProtocol.cmdPhoneKeepAwake: await AndroidBridge.setKeepScreenAwake(msg['enable'] == true); break;
      case WaslProtocol.cmdPhoneLockGuard: await AndroidBridge.setLockGuard(msg['enable'] == true); break;
      case WaslProtocol.cmdPhoneFocusGuard: final p = msg['packageName']?.toString(); await AndroidBridge.setFocusGuard((p == null || p.isEmpty) ? null : p); break;
      case WaslProtocol.cmdPhoneSetTimer:
        final mins = (msg['minutes'] as num?)?.toInt() ?? 15;
        final endAct = msg['action']?.toString() ?? 'lock';
        _usageTimer?.cancel();
        _timerSecLeft = mins * 60;
        _usageTimer = Timer.periodic(const Duration(seconds: 1), (t) async {
          _timerSecLeft--;
          if (_timerSecLeft % 5 == 0 || _timerSecLeft <= 10) session.sendJson(WaslProtocol.cmdPhoneTimerTick, {'remaining': _timerSecLeft});
          if (_timerSecLeft <= 0) {
            t.cancel();
            if (endAct == 'lock') await AndroidBridge.performGlobalAction('lock');
            else if (endAct == 'siren') await AndroidBridge.triggerSiren(true);
            else await AndroidBridge.showFullScreenBanner(title: 'انتهى الوقت', body: 'انتهت المدة المحددة');
          }
        });
        break;
      case WaslProtocol.cmdPhoneCancelTimer: _usageTimer?.cancel(); _timerSecLeft = 0; break;
      case WaslProtocol.cmdPhoneSetAlarm: await AndroidBridge.setSystemAlarm(hour: (msg['hour'] as num?)?.toInt() ?? 7, minute: (msg['minute'] as num?)?.toInt() ?? 0, label: msg['label']?.toString() ?? 'منبه'); break;
      case WaslProtocol.cmdPhoneRunMacro:
        final m = msg['macro']?.toString() ?? '';
        if (m == 'find_phone') { await AndroidBridge.triggerSiren(true); await AndroidBridge.triggerTorchStrobe(cycles: 8); }
        else if (m == 'sleep') { await AndroidBridge.setRingerMode('silent'); await AndroidBridge.setScreenBrightness(10); await AndroidBridge.performGlobalAction('lock'); }
        break;
      case WaslProtocol.cmdPhoneNotify: await AndroidBridge.showNotification(title: msg['title']?.toString() ?? 'وصل لينك', body: msg['body']?.toString() ?? '', urgent: msg['urgent'] == true); break;
      case WaslProtocol.cmdPhoneFullBanner: await AndroidBridge.showFullScreenBanner(title: msg['title']?.toString() ?? 'رسالة', body: msg['message']?.toString() ?? '', withSound: msg['urgent'] == true); break;
      case WaslProtocol.cmdPhoneFloatingNote: await AndroidBridge.showFloatingNote(msg['text']?.toString() ?? ''); break;
      case WaslProtocol.cmdPhoneFakeCall: await AndroidBridge.triggerFakeCall(callerName: msg['caller']?.toString() ?? 'مكالمة', subtitle: msg['number']?.toString() ?? '+213 550 00 00 00'); break;
      case WaslProtocol.cmdPhoneSpeakTts: await AndroidBridge.speakText(msg['text']?.toString() ?? '', loud: msg['loud'] == true); break;
      case WaslProtocol.cmdPhoneRingAlert: await AndroidBridge.triggerSiren(msg['play'] == true); break;
      case WaslProtocol.cmdPhoneTorch: await AndroidBridge.toggleTorch(msg['on'] == true); break;
      case WaslProtocol.cmdPhoneTorchStrobe: await AndroidBridge.triggerTorchStrobe(cycles: (msg['cycles'] as num?)?.toInt() ?? 6); break;
      case WaslProtocol.cmdPhoneVibrate: await AndroidBridge.vibratePattern(msg['pattern']?.toString() ?? 'short'); break;
      case WaslProtocol.cmdPhoneSetChannelVolume: await AndroidBridge.setVolumeChannel(msg['channel']?.toString() ?? 'media', (msg['percent'] as num?)?.toInt() ?? 50); break;
      case WaslProtocol.cmdPhoneRingerMode: await AndroidBridge.setRingerMode(msg['mode']?.toString() ?? 'normal'); break;
      case WaslProtocol.cmdPhoneListApps: session.sendJson(WaslProtocol.cmdPhoneAppsResponse, {'apps': await AndroidBridge.listInstalledApps(), 'source': 'phone'}); break;
      case WaslProtocol.cmdPhoneAppsResponse:
        if (session.peerRole == 'tv' || msg['source'] == 'tv') {
          final raw = (msg['apps'] as List<dynamic>? ?? []).whereType<Map>().map((e) => {'name': '${e['name'] ?? ''}', 'package': '${e['package'] ?? ''}'}).toList();
          if (mounted) setState(() => _tvApps = raw);
        }
        break;
      case WaslProtocol.cmdPhoneLaunchApp: await AndroidBridge.launchApp(msg['packageName']?.toString() ?? ''); break;
      case WaslProtocol.cmdPhoneListAudio: session.sendJson(WaslProtocol.cmdPhoneAudioResponse, {'tracks': await AndroidBridge.listAudioTracks()}); break;
      case WaslProtocol.cmdPhoneAudioControl:
        final act = msg['action']?.toString() ?? '';
        if (act == 'play') await AndroidBridge.playLocalTrack(msg['path']?.toString() ?? '', msg['title']?.toString() ?? '');
        else if (act == 'pause') await AndroidBridge.pauseLocalTrack();
        else if (act == 'stop') await AndroidBridge.stopLocalTrack();
        break;
      case WaslProtocol.cmdPhoneListFiles: session.sendJson(WaslProtocol.cmdPhoneFilesResponse, {'files': await AndroidBridge.listPhoneFiles(category: msg['category']?.toString() ?? 'all')}); break;
      case WaslProtocol.cmdPhonePullFile:
        final path = msg['path']?.toString() ?? '';
        if (path.isNotEmpty) unawaited(_transfers.sendFile(targetRole: session.peerRole, localPath: path, fileName: msg['name']?.toString() ?? path.split('/').last, knownSize: (msg['size'] as num?)?.toInt() ?? 0));
        break;
      case WaslProtocol.cmdPhoneClipboard:
      case WaslProtocol.cmdClipboardBroadcast: await AndroidBridge.setClipboard(msg['text']?.toString() ?? ''); break;
      case WaslProtocol.cmdPhonePullClipboard: session.sendJson(WaslProtocol.cmdPhoneClipboardResponse, {'text': await AndroidBridge.getClipboard()}); break;
      case WaslProtocol.cmdFileMeta: _pendingLegacyFileName = msg['name']?.toString() ?? 'file.bin'; break;
      case WaslProtocol.cmdSilenceAll: await AndroidBridge.setRingerMode('silent'); await AndroidBridge.setVolumeChannel('media', 0); break;
      case WaslProtocol.cmdHomeScene: if (msg['scene'] == 'sleep_all') { await AndroidBridge.setRingerMode('silent'); await AndroidBridge.performGlobalAction('lock'); } break;
      case WaslProtocol.cmdStreamError: _toast(msg['message']?.toString() ?? 'تعذر البث', error: true); break;
    }
  }

  Future<void> _handleBinaryFrame(WaslSession session, int kind, Uint8List bytes) async {
    if (await _transfers.handleFrame(session, kind, bytes)) return;
    if (kind == WaslProtocol.framePcScreenshot) { if (mounted) setState(() => _pcFrame = bytes); }
    else if (kind == WaslProtocol.frameTvScreenshot || kind == WaslProtocol.frameTvLive) { if (mounted) setState(() => _tvFrame = bytes); }
    else if (kind == WaslProtocol.frameFileToPhone) {
      final name = _pendingLegacyFileName ?? 'received_${DateTime.now().millisecondsSinceEpoch}.bin';
      final saved = await AndroidBridge.saveReceivedFile(name, base64Encode(bytes));
      session.sendJson(WaslProtocol.cmdFileSaved, {'name': name, 'path': saved ?? ''});
      _loadReceivedFiles();
    }
  }

  Future<void> _checkUpdates() async {
    setState(() => _checkingUpdate = true);
    final info = await WaslAutoUpdater.checkLatest();
    if (mounted) {
      setState(() { _checkingUpdate = false; _updateInfo = info; });
      if (info == null) _toast('تعذر الاتصال بـ GitHub', error: true);
      else if (info.hasUpdate) _toast('يتوفر إصدار v${info.latestVersion}');
      else _toast('محدث لآخر إصدار ✓');
    }
  }

  @override
  Widget build(BuildContext context) {
    final primaryIp = _ips.isNotEmpty ? _ips.first : '0.0.0.0';
    final qrUri = WaslQrCodec.buildUri(ip: primaryIp, pin: widget.config.fixedPin, role: 'phone', name: widget.config.deviceName);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: WaslTheme.surface,
        elevation: 0,
        title: const Row(
          children: [
            WaslBrandIcon(size: 28),
            SizedBox(width: 9),
            Text('وصل لينك v9.0', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          if (_activeTransfersCount > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: StatusDotPill(label: '$_activeTransfersCount', active: true, activeColor: WaslTheme.warning, icon: Icons.swap_vert_rounded),
            ),
          IconButton(
            tooltip: 'رمز QR',
            icon: const Icon(Icons.qr_code_2_rounded),
            onPressed: () => showQrPairingDialog(
              context: context,
              title: 'رمز QR للهاتف',
              qrUri: qrUri,
              ip: primaryIp,
              pin: widget.config.fixedPin,
              onConnectUri: _connectViaQrUri,
            ),
          ),
        ],
      ),
      body: BookFlipPager(
        controller: _bookCtrl,
        onPageChanged: (i) => setState(() => _pageIndex = i),
        pages: [
          _buildStagePage(),
          _buildFilesHubPage(),
          _buildConnectSettingsPage(primaryIp, qrUri),
        ],
      ),
      bottomNavigationBar: BookFlipBar(
        currentPage: _pageIndex,
        labels: const ['الأجهزة والتحكم', 'الملفات والتنزيلات', 'الربط والضبط'],
        onJumpTo: _flipTo,
        onFlipNext: _flipNext,
      ),
    );
  }

  // ==================== صفحة 0: مسرح الأجهزة (يتعرف على الجهاز ويبدل بين الكمبيوتر والتلفاز بسلاسة!) ====================
  Widget _buildStagePage() {
    final castOk = _perms['screenCapture'] == true;
    return SingleChildScrollView(
      physics: _touchpadLocked ? const NeverScrollableScrollPhysics() : const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DeviceStageCard(
            icon: Icons.computer_rounded,
            title: _pcPeer?.peerName ?? 'الكمبيوتر',
            osLabel: _pcPeer != null ? WaslOsHelper.label(_pcPeer!.peerOs) : 'Win / Linux / Mac',
            status: _pcConnected ? 'متصل الآن' : 'اضغط للتحكم',
            connected: _pcConnected,
            selected: _selectedTarget == 'pc',
            onTap: () => setState(() => _selectedTarget = 'pc'),
          ),
          const SizedBox(height: 8),
          DeviceStageCard(
            icon: Icons.tv_rounded,
            title: _tvPeer?.peerName ?? 'تلفاز المنزل',
            osLabel: _tvPeer != null ? WaslOsHelper.label(_tvPeer!.peerOs) : 'Android TV',
            status: _tvConnected ? 'متصل الآن' : 'اضغط للتحكم',
            connected: _tvConnected,
            selected: _selectedTarget == 'tv',
            onTap: () => setState(() => _selectedTarget = 'tv'),
          ),
          const SizedBox(height: 10),
          if (!castOk)
            WaslCard(
              borderColor: WaslTheme.warning.withValues(alpha: 0.5),
              child: Row(
                children: [
                  const Icon(Icons.cast_rounded, color: WaslTheme.warning, size: 20),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('فعّل صلاحية بث الشاشة للعرض واللقطة', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700))),
                  FilledButton(onPressed: () async { await AndroidBridge.requestScreenCapture(); await _refreshPerms(); }, child: const Text('تفعيل')),
                ],
              ),
            ),
          if (!castOk) const SizedBox(height: 10),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 280),
            child: _selectedTarget == 'tv' ? _buildTvCanvas() : _buildPcCanvas(),
          ),
        ],
      ),
    );
  }

  Widget _buildPcCanvas() {
    final pcRam = ((_pcDiag['ramPercent'] as num?)?.toDouble() ?? 0).clamp(0, 100);
    final pcDisk = ((_pcDiag['diskPercent'] as num?)?.toDouble() ?? 0).clamp(0, 100);
    return Column(
      key: const ValueKey('pc_canvas'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WaslCard(
          glass: widget.config.glassEffects,
          padding: const EdgeInsets.all(10),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(Icons.touch_app_rounded, size: 17),
                  const SizedBox(width: 6),
                  const Text('لوحة لمس 60Hz', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  const Spacer(),
                  OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcScreenshot), child: const Text('لقطة')),
                ],
              ),
              const SizedBox(height: 8),
              Listener(
                onPointerDown: (e) { setState(() => _touchpadLocked = true); _lastTouchPos = e.localPosition; },
                onPointerMove: (e) {
                  if (_lastTouchPos == null) return;
                  final now = DateTime.now().millisecondsSinceEpoch;
                  if (now - _lastMoveMs < 14) return;
                  _lastMoveMs = now;
                  final dx = ((e.localPosition.dx - _lastTouchPos!.dx) * widget.config.touchSensitivity).round();
                  final dy = ((e.localPosition.dy - _lastTouchPos!.dy) * widget.config.touchSensitivity).round();
                  _lastTouchPos = e.localPosition;
                  if (dx != 0 || dy != 0) _engine.sendToRole('pc', WaslProtocol.cmdPcMouseMove, {'dx': dx, 'dy': dy});
                },
                onPointerUp: (_) { _lastTouchPos = null; setState(() => _touchpadLocked = false); },
                onPointerCancel: (_) { _lastTouchPos = null; setState(() => _touchpadLocked = false); },
                child: GestureDetector(
                  onTap: () => _sendPc(WaslProtocol.cmdPcMouseClick, {'button': 'left'}),
                  onDoubleTap: () => _sendPc(WaslProtocol.cmdPcMouseClick, {'button': 'double'}),
                  child: Container(
                    height: 175,
                    width: double.infinity,
                    decoration: BoxDecoration(color: WaslTheme.bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.4))),
                    child: _pcFrame != null
                        ? ClipRRect(borderRadius: BorderRadius.circular(13), child: Opacity(opacity: 0.82, child: Image.memory(_pcFrame!, fit: BoxFit.cover, gaplessPlayback: true)))
                        : const Center(child: Text('اسحب لتحريك الماوس — الصفحة مقفلة أثناء السحب', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMouseClick, {'button': 'left'}), child: const Text('يسار'))),
                  const SizedBox(width: 6),
                  Expanded(child: OutlinedButton(onPressed: () { setState(() => _dragHold = !_dragHold); _sendPc(WaslProtocol.cmdPcMouseButton, {'button': 'left', 'down': _dragHold}); }, child: Text(_dragHold ? 'إفلات' : 'سحب'))),
                  const SizedBox(width: 6),
                  Expanded(child: OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMouseClick, {'button': 'right'}), child: const Text('يمين'))),
                  IconButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMouseScroll, {'delta': 180}), icon: const Icon(Icons.arrow_upward_rounded)),
                  IconButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMouseScroll, {'delta': -180}), icon: const Icon(Icons.arrow_downward_rounded)),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        WaslExpandableCard(
          icon: Icons.bolt_rounded,
          title: 'الوسائط والاختصارات والأوضاع التلقائية',
          glass: widget.config.glassEffects,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMedia, {'action': 'play_pause'}), child: const Text('تشغيل/إيقاف')),
              OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMedia, {'action': 'vol_down'}), child: const Text('صوت -')),
              OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMedia, {'action': 'vol_up'}), child: const Text('صوت +')),
              OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMedia, {'action': 'mute'}), child: const Text('كتم')),
              FilledButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMacro, {'macro': 'privacy_mode'}), child: const Text('خصوصية')),
              OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMacro, {'macro': 'study_mode'}), child: const Text('دراسة')),
              OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcKeyPress, {'key': 'alt_tab'}), child: const Text('Alt+Tab')),
              OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcKeyPress, {'key': 'copy'}), child: const Text('نسخ')),
              OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcKeyPress, {'key': 'paste'}), child: const Text('لصق')),
              OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcPower, {'action': 'lock'}), child: const Text('قفل')),
              OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcPowerTimer, {'action': 'shutdown_timer', 'seconds': 1800}), child: const Text('إطفاء 30د')),
              OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcPowerTimer, {'action': 'cancel_shutdown'}), child: const Text('إلغاء الإطفاء')),
            ],
          ),
        ),
        const SizedBox(height: 10),
        WaslExpandableCard(
          icon: Icons.keyboard_rounded,
          title: 'الكتابة والنطق وبرامج ومراقبة الكمبيوتر',
          initiallyExpanded: false,
          glass: widget.config.glassEffects,
          trailing: OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcDiagnostics), child: const Text('فحص')),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: TextField(controller: _pcTextCtrl, decoration: const InputDecoration(hintText: 'كتابة نص للكمبيوتر...'))),
                  const SizedBox(width: 6),
                  FilledButton(onPressed: () { if (_pcTextCtrl.text.isNotEmpty) { _sendPc(WaslProtocol.cmdPcText, {'text': _pcTextCtrl.text}); _pcTextCtrl.clear(); } }, child: const Text('إرسال')),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: TextField(controller: _ttsCtrl, decoration: const InputDecoration(hintText: 'جملة ينطقها الكمبيوتر...'))),
                  const SizedBox(width: 6),
                  OutlinedButton(onPressed: () { if (_ttsCtrl.text.trim().isNotEmpty) { _sendPc(WaslProtocol.cmdPcSpeakTts, {'text': _ttsCtrl.text.trim()}); _ttsCtrl.clear(); } }, child: const Text('نطق')),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [('explorer', 'الملفات'), ('downloads', 'التنزيلات'), ('chrome', 'كروم'), ('notepad', 'المفكرة'), ('calc', 'الحاسبة')].map((a) => ActionChip(label: Text(a.$2), onPressed: () => _sendPc(WaslProtocol.cmdPcLaunchApp, {'app': a.$1}))).toList(),
              ),
              if (_pcDiag.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  children: [
                    RadialMetricGauge(label: 'رام PC', valueText: '${pcRam.toInt()}%', progress: pcRam / 100, color: Theme.of(context).colorScheme.primary, icon: Icons.memory_rounded),
                    RadialMetricGauge(label: 'القرص', valueText: '${pcDisk.toInt()}%', progress: pcDisk / 100, color: WaslTheme.warning, icon: Icons.storage_rounded),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTvCanvas() {
    final filteredTvApps = _tvApps.where((a) => _tvAppSearch.isEmpty || (a['name'] ?? '').toLowerCase().contains(_tvAppSearch.toLowerCase())).toList();
    return Column(
      key: const ValueKey('tv_canvas'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WaslCard(
          glass: widget.config.glassEffects,
          child: Column(
            children: [
              Row(
                children: [
                  const Expanded(child: Text('ريموت تلفاز أندرويد', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14))),
                  FilledButton.icon(onPressed: _toggleMirrorPhoneToTv, icon: Icon(_mirrorPhoneToTv ? Icons.stop_rounded : Icons.cast_rounded, size: 15), label: Text(_mirrorPhoneToTv ? 'إيقاف البث' : 'بث شاشتي')),
                ],
              ),
              const SizedBox(height: 12),
              TvRemotePad(enabled: _tvConnected, onKey: (k) => _sendTv(WaslProtocol.cmdTvRemoteKey, {'key': k})),
            ],
          ),
        ),
        const SizedBox(height: 10),
        WaslExpandableCard(
          icon: Icons.apps_rounded,
          title: 'الكتابة والروابط وتطبيقات التلفاز',
          badge: '${_tvApps.length}',
          initiallyExpanded: false,
          glass: widget.config.glassEffects,
          trailing: OutlinedButton(onPressed: () => _sendTv(WaslProtocol.cmdPhoneListApps), child: const Text('جلب')),
          child: Column(
            children: [
              if (_tvFrame != null) ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(_tvFrame!, height: 150, fit: BoxFit.contain, gaplessPlayback: true)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: TextField(controller: _tvTextCtrl, decoration: const InputDecoration(hintText: 'كتابة نص أو بحث على التلفاز...'))),
                  const SizedBox(width: 6),
                  FilledButton(onPressed: () { if (_tvTextCtrl.text.isNotEmpty) { _sendTv(WaslProtocol.cmdPhoneInputText, {'text': _tvTextCtrl.text}); _tvTextCtrl.clear(); } }, child: const Text('كتابة')),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: TextField(controller: _tvUrlCtrl, decoration: const InputDecoration(hintText: 'رابط YouTube أو موقع...'))),
                  const SizedBox(width: 6),
                  OutlinedButton(onPressed: () { if (_tvUrlCtrl.text.trim().isNotEmpty) _sendTv(WaslProtocol.cmdTvOpenUrl, {'url': _tvUrlCtrl.text.trim()}); }, child: const Text('فتح')),
                ],
              ),
              const SizedBox(height: 8),
              TextField(onChanged: (v) => setState(() => _tvAppSearch = v), decoration: const InputDecoration(hintText: 'بحث في تطبيقات التلفاز...', prefixIcon: Icon(Icons.search_rounded, size: 17))),
              ...filteredTvApps.take(20).map((app) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(app['name'] ?? '', style: const TextStyle(fontSize: 13)),
                    trailing: IconButton(icon: const Icon(Icons.play_circle_fill_rounded), onPressed: () => _sendTv(WaslProtocol.cmdPhoneLaunchApp, {'packageName': app['package']})),
                  )),
            ],
          ),
        ),
      ],
    );
  }

  // ==================== صفحة 1: الملفات والتنزيلات ====================
  Widget _buildFilesHubPage() {
    final filteredPhone = _files.where((f) => _fileSearch.isEmpty || '${f['name'] ?? ''}'.toLowerCase().contains(_fileSearch.toLowerCase())).toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WaslExpandableCard(
            icon: Icons.swap_vert_circle_rounded,
            title: 'اختيار ورفع الملفات + التحميلات النشطة',
            badge: _activeTransfersCount > 0 ? '$_activeTransfersCount نشط' : '${_tasks.length}',
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(onPressed: () => _pickAndUploadTo('pc'), icon: const Icon(Icons.upload_file_rounded, size: 16), label: const Text('رفع للكمبيوتر')),
                    FilledButton.icon(onPressed: () => _pickAndUploadTo('tv'), icon: const Icon(Icons.tv_rounded, size: 16), label: const Text('رفع للتلفاز')),
                    if (_tasks.isNotEmpty) OutlinedButton(onPressed: _transfers.clearCompleted, child: const Text('مسح السجل')),
                  ],
                ),
                if (_tasks.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ..._tasks.take(8).map((t) => TransferTaskTile(task: t, onCancel: () => _transfers.cancelTransfer(t.id), onOpen: t.savedPath != null ? () => AndroidBridge.openLocalFile(t.savedPath!) : null)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.download_done_rounded,
            title: 'التنزيلات المستلمة (WaslLink)',
            badge: '${_receivedFiles.length}',
            glass: widget.config.glassEffects,
            trailing: IconButton(onPressed: _loadReceivedFiles, icon: const Icon(Icons.refresh_rounded, size: 18)),
            child: _receivedFiles.isEmpty
                ? const Text('لا توجد تنزيلات مستلمة بعد', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                : Column(
                    children: _receivedFiles.take(30).map((f) {
                      final p = '${f['path'] ?? ''}';
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.file_download_done_rounded, size: 19, color: WaslTheme.success),
                        title: Text('${f['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                        subtitle: Text(WaslFileTransferManager.formatSize((f['size'] as num?)?.toInt() ?? 0), style: const TextStyle(fontSize: 11)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            OutlinedButton(onPressed: () => AndroidBridge.openLocalFile(p), child: const Text('فتح', style: TextStyle(fontSize: 11))),
                            IconButton(icon: const Icon(Icons.delete_outline_rounded, size: 18, color: WaslTheme.danger), onPressed: () async { await AndroidBridge.deleteLocalFile(p); _loadReceivedFiles(); }),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.computer_rounded,
            title: 'تصفح وتنزيل ملفات الكمبيوتر',
            badge: '${_remotePcFiles.length}',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            trailing: OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcListFiles, {'folder': _remotePcFolder}), child: const Text('جلب')),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [('downloads', 'التنزيلات'), ('received', 'WaslLink'), ('desktop', 'سطح المكتب'), ('documents', 'المستندات'), ('pictures', 'الصور')].map((c) => ChoiceChip(
                    label: Text(c.$2, style: const TextStyle(fontSize: 11.5)),
                    selected: _remotePcFolder == c.$1,
                    onSelected: (_) { setState(() => _remotePcFolder = c.$1); _sendPc(WaslProtocol.cmdPcListFiles, {'folder': c.$1}); },
                  )).toList(),
                ),
                ..._remotePcFiles.take(25).map((f) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${f['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                      trailing: FilledButton(onPressed: () => _sendPc(WaslProtocol.cmdPcPullFile, {'path': f['path'], 'name': f['name']}), child: const Text('تنزيل')),
                    )),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.smartphone_rounded,
            title: 'ملفات الهاتف المصنفة',
            badge: '${filteredPhone.length}',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            trailing: IconButton(onPressed: _loadFiles, icon: const Icon(Icons.refresh_rounded, size: 18)),
            child: Column(
              children: [
                Wrap(
                  spacing: 6,
                  children: [('all', 'الكل'), ('images', 'صور'), ('audio', 'صوتيات'), ('docs', 'مستندات')].map((c) => ChoiceChip(
                    label: Text(c.$2),
                    selected: _fileCategory == c.$1,
                    onSelected: (_) { setState(() => _fileCategory = c.$1); _loadFiles(); },
                  )).toList(),
                ),
                const SizedBox(height: 6),
                TextField(onChanged: (v) => setState(() => _fileSearch = v), decoration: const InputDecoration(hintText: 'ابحث...', prefixIcon: Icon(Icons.search_rounded, size: 18))),
                ...filteredPhone.take(25).map((f) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${f['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                      trailing: OutlinedButton(onPressed: () => _transfers.sendFile(targetRole: 'pc', localPath: '${f['path']}', fileName: '${f['name']}', knownSize: (f['size'] as num?)?.toInt()), child: const Text('لـ PC')),
                    )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==================== صفحة 2: الربط و QR والإعدادات ====================
  Widget _buildConnectSettingsPage(String primaryIp, String qrUri) {
    final acc = _perms['accessibility'] == true;
    final cast = _perms['screenCapture'] == true;
    final notif = _perms['notifications'] == true;
    final batt = _perms['batteryOptimizationIgnored'] == true;
    final score = [acc, cast, notif, batt].where((e) => e).length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WaslCard(
            glass: widget.config.glassEffects,
            child: Row(
              children: [
                WaslQrBox(data: qrUri, size: 100),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('الربط الدائم للهاتف', style: TextStyle(fontWeight: FontWeight.w800)),
                      Text('IP: $primaryIp', style: const TextStyle(fontSize: 12.5)),
                      Text('PIN: ${widget.config.fixedPin}', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.primary)),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        onPressed: () => showQrPairingDialog(context: context, title: 'رمز QR / لصق رابط', qrUri: qrUri, ip: primaryIp, pin: widget.config.fixedPin, onConnectUri: _connectViaQrUri),
                        icon: const Icon(Icons.qr_code_scanner_rounded, size: 16),
                        label: const Text('تكبير / لصق'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.link_rounded,
            title: 'اتصال يدوي بالكمبيوتر أو التلفاز',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: Column(
              children: [
                Row(children: [Expanded(child: TextField(controller: _pcIpCtrl, decoration: const InputDecoration(labelText: 'IP PC'))), const SizedBox(width: 6), SizedBox(width: 90, child: TextField(controller: _pcPinCtrl, decoration: const InputDecoration(labelText: 'PIN')))]),
                const SizedBox(height: 6),
                FilledButton(onPressed: () async { final ok = await _engine.connectToPeer(ip: _pcIpCtrl.text.trim(), pin: _pcPinCtrl.text.trim()); _toast(ok ? 'تم الاتصال ✓' : 'فشل الاتصال', error: !ok); }, child: const Text('اتصال بالكمبيوتر')),
                const Divider(color: WaslTheme.border, height: 18),
                Row(children: [Expanded(child: TextField(controller: _tvIpCtrl, decoration: const InputDecoration(labelText: 'IP TV'))), const SizedBox(width: 6), SizedBox(width: 90, child: TextField(controller: _tvPinCtrl, decoration: const InputDecoration(labelText: 'PIN')))]),
                const SizedBox(height: 6),
                FilledButton(onPressed: () async { final ok = await _engine.connectToPeer(ip: _tvIpCtrl.text.trim(), pin: _tvPinCtrl.text.trim()); _toast(ok ? 'تم الاتصال بالتلفاز ✓' : 'فشل الاتصال', error: !ok); }, child: const Text('اتصال بالتلفاز')),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.verified_user_rounded,
            title: 'مركز الصلاحيات',
            badge: '$score/4',
            glass: widget.config.glassEffects,
            trailing: IconButton(onPressed: _refreshPerms, icon: const Icon(Icons.refresh_rounded, size: 18)),
            child: Column(
              children: [
                _permRow('إمكانية الوصول', acc, () => AndroidBridge.openAccessibilitySettings()),
                _permRow('بث الشاشة واللقطة', cast, () async { await AndroidBridge.requestScreenCapture(); await _refreshPerms(); }),
                _permRow('الإشعارات', notif, () => AndroidBridge.requestNotificationPermission()),
                _permRow('العمل الدائم بالخلفية', batt, () => AndroidBridge.requestIgnoreBatteryOptimizations()),
                OutlinedButton(onPressed: () => AndroidBridge.openSystemSettings('miui_autostart'), child: const Text('التشغيل التلقائي (شاومي / MIUI)')),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.tune_rounded,
            title: 'المظهر وحساسية اللمس والتحديث (v${WaslAutoUpdater.currentVersion})',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('حساسية الماوس:'),
                    Expanded(child: Slider(value: widget.config.touchSensitivity.clamp(0.5, 3.5), min: 0.5, max: 3.5, onChanged: (v) => setState(() => widget.config.touchSensitivity = v), onChangeEnd: (_) => widget.config.save())),
                    Text('${widget.config.touchSensitivity.toStringAsFixed(1)}x'),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: WaslTheme.palettes.map((p) => ChoiceChip(
                    avatar: CircleAvatar(backgroundColor: p.accent, radius: 6),
                    label: Text(p.label, style: const TextStyle(fontSize: 11.5)),
                    selected: widget.config.accentKey == p.key,
                    onSelected: (_) async { widget.config.accentKey = p.key; await widget.config.save(); widget.onConfigChanged(); },
                  )).toList(),
                ),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('تأثيرات الزجاج الخفيف', style: TextStyle(fontSize: 13)), value: widget.config.glassEffects, onChanged: (v) async { widget.config.glassEffects = v; await widget.config.save(); widget.onConfigChanged(); }),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(onPressed: () async { widget.config.deviceMode = 'tv'; await widget.config.save(); widget.onConfigChanged(); }, icon: const Icon(Icons.tv_rounded, size: 16), label: const Text('وضع التلفاز')),
                    FilledButton.icon(onPressed: _checkingUpdate ? null : _checkUpdates, icon: const Icon(Icons.cloud_download_rounded, size: 16), label: Text(_checkingUpdate ? 'جاري الفحص...' : 'فحص التحديث')),
                    if (_updateInfo?.hasUpdate == true) OutlinedButton(onPressed: () => AndroidBridge.openUrl(_updateInfo!.releaseUrl), child: Text('تحميل v${_updateInfo!.latestVersion}')),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _permRow(String label, bool ok, VoidCallback onTap) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: ok ? WaslTheme.success : WaslTheme.warning, size: 19),
      title: Text(label, style: const TextStyle(fontSize: 12.5)),
      trailing: OutlinedButton(onPressed: onTap, child: Text(ok ? 'مُفعّل ✓' : 'تفعيل')),
    );
  }
}
