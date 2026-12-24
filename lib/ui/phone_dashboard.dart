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

  int _tabIndex = 0;
  List<String> _ips = [];
  List<DiscoveredDevice> _discovered = [];
  List<WaslSession> _peers = [];
  List<TransferTask> _tasks = [];
  Map<String, dynamic> _perms = {};
  Map<String, dynamic> _pcDiag = {};
  UpdateInfo? _updateInfo;
  bool _checkingUpdate = false;

  // اتصال الكمبيوتر والتلفاز
  final _pcIpCtrl = TextEditingController();
  final _pcPinCtrl = TextEditingController();
  final _tvIpCtrl = TextEditingController();
  final _tvPinCtrl = TextEditingController();
  final _sharedNoteCtrl = TextEditingController();

  // لوحة اللمس والتحكم بالكمبيوتر
  bool _touchpadLocked = false;
  bool _dragHold = false;
  Offset? _lastTouchPos;
  int _lastMoveMs = 0;
  Uint8List? _pcFrame;
  final _pcTextCtrl = TextEditingController();
  final _pcUrlCtrl = TextEditingController();

  // التلفاز
  Uint8List? _tvFrame;
  bool _mirrorPhoneToTv = false;
  List<Map<String, String>> _tvApps = [];
  String _tvAppSearch = '';
  final _tvTextCtrl = TextEditingController();
  final _tvUrlCtrl = TextEditingController();

  // النطق الصوتي
  String _ttsTarget = 'pc';
  final _ttsCtrl = TextEditingController();

  // مركز الملفات المتقدم
  String _fileCategory = 'all';
  String _fileSearch = '';
  List<Map<String, dynamic>> _files = [];
  List<Map<String, dynamic>> _receivedFiles = [];
  String _remotePcFolder = 'downloads';
  List<Map<String, dynamic>> _remotePcFiles = [];
  String? _pendingLegacyFileName;

  // المؤقت والبث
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
      onReceivedCompleted: () {
        _loadReceivedFiles();
        _toast('اكتمل تنزيل الملف في Downloads/WaslLink ✓');
      },
    );
    // التوقيع الصحيح 100% لـ WaslNetworkEngine
    _engine.onCommand = (msg, session) => _handleCommand(session, msg);
    _engine.onFrame = (kind, bytes, session) => _handleBinaryFrame(session, kind, bytes);

    _pcIpCtrl.text = widget.config.savedPeers['pc']?['ip'] ?? '';
    _tvIpCtrl.text = widget.config.savedPeers['tv']?['ip'] ?? '';

    _discSub = _engine.discoveredDevices.listen((d) {
      if (mounted) setState(() => _discovered = d);
    });
    _peersSub = _engine.connectedPeersStream.listen((p) {
      if (mounted) setState(() => _peers = p);
    });
    _tasksSub = _transfers.tasksStream.listen((t) {
      if (mounted) setState(() => _tasks = t);
    });
    _frameSub = AndroidBridge.liveFrames.listen((bytes) {
      if (_streamingToPc) _engine.sendFrameToRole('pc', WaslProtocol.framePhoneLive, bytes);
      if (_streamingToTv) _engine.sendFrameToRole('tv', WaslProtocol.framePhoneLive, bytes);
    });
    _nativeSub = AndroidBridge.nativeEvents.listen((ev) {
      final type = ev['event']?.toString() ?? '';
      if (type == 'screen_capture_state') {
        _refreshPerms();
      } else if (type == 'banner_ack') {
        _engine.sendToRole('pc', WaslProtocol.cmdPhoneBannerAck);
      } else if (type == 'motion_alert') {
        _engine.sendToRole('pc', WaslProtocol.cmdPhoneMotionAlert, ev);
      } else if (type == 'qr_connect') {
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
    if (mounted) {
      setState(() {
        _ips = ips;
        _perms = perms;
      });
    }
    await _engine.autoConnectSavedPeer();
    final initialQr = await AndroidBridge.getInitialQrLink();
    if (initialQr != null && initialQr.isNotEmpty) {
      await _connectViaQrUri(initialQr);
    }
    _loadFiles();
    _loadReceivedFiles();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPerms();
    }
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

  bool get _pcConnected => _peers.any((s) => s.peerRole == 'pc');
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

  bool _sendPc(String type, [Map<String, dynamic>? data]) {
    final ok = _engine.sendToRole('pc', type, data);
    if (!ok) _toast('الكمبيوتر غير متصل حالياً', error: true);
    return ok;
  }

  bool _sendTv(String type, [Map<String, dynamic>? data]) {
    final ok = _engine.sendToRole('tv', type, data);
    if (!ok) _toast('التلفاز غير متصل — اتصل بالتلفاز أولاً عبر IP أو QR', error: true);
    return ok;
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
      _pcIpCtrl.text = parsed.ip;
      _pcPinCtrl.text = parsed.pin;
    }
    final ok = await _engine.connectToPeer(ip: parsed.ip, pin: parsed.pin);
    _toast(ok ? 'تم الاتصال الفوري عبر QR بـ ${parsed.name} ✓' : 'تعذر الاتصال بالجهاز', error: !ok);
    if (ok && parsed.role == 'tv' && mounted) {
      setState(() => _tabIndex = 2);
    }
  }

  Future<void> _pickAndUploadTo(String targetRole) async {
    if (!_engine.isRoleConnected(targetRole)) {
      _toast(targetRole == 'tv' ? 'التلفاز غير متصل' : 'الكمبيوتر غير متصل', error: true);
      return;
    }
    final picked = await AndroidBridge.pickLocalFile();
    if (picked == null) return;
    final path = picked['path']?.toString() ?? '';
    final name = picked['name']?.toString() ?? 'file.bin';
    final size = (picked['size'] as num?)?.toInt() ?? 0;
    if (path.isEmpty || size <= 0) {
      _toast('تعذر قراءة الملف المختار', error: true);
      return;
    }
    _toast('بدأ رفع $name بالتدفق السريع...');
    unawaited(_transfers.sendFile(targetRole: targetRole, localPath: path, fileName: name, knownSize: size));
  }

  Future<void> _sendListedFile(Map<String, dynamic> file, String targetRole) async {
    if (!_engine.isRoleConnected(targetRole)) {
      _toast(targetRole == 'tv' ? 'التلفاز غير متصل' : 'الكمبيوتر غير متصل', error: true);
      return;
    }
    final path = file['path']?.toString() ?? '';
    final name = file['name']?.toString() ?? 'file.bin';
    final size = (file['size'] as num?)?.toInt() ?? 0;
    if (path.isEmpty) return;
    _toast('بدأ إرسال $name...');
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
    if (!_tvConnected) {
      _toast('اتصل بالتلفاز أولاً قبل البث', error: true);
      return;
    }
    if (_perms['screenCapture'] != true) {
      await AndroidBridge.requestScreenCapture();
      await _refreshPerms();
    }
    final ok = await AndroidBridge.startLiveStream(fps: 5, quality: 46, maxWidth: 540);
    if (ok) {
      _streamingToTv = true;
      setState(() => _mirrorPhoneToTv = true);
      _toast('بدأ بث شاشة الهاتف على التلفاز ✓');
    } else {
      _toast('يرجى السماح بصلاحية بث الشاشة أولاً', error: true);
    }
  }

  Future<void> _handleCommand(WaslSession session, Map<String, dynamic> msg) async {
    if (await _transfers.handleJson(session, msg)) return;

    final type = msg['type']?.toString() ?? '';
    switch (type) {
      case WaslProtocol.cmdPcDiagnosticsResponse:
        if (mounted) setState(() => _pcDiag = Map<String, dynamic>.from(msg));
        break;
      case WaslProtocol.cmdPcFilesResponse:
        final raw = (msg['files'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (mounted) setState(() => _remotePcFiles = raw);
        break;
      case WaslProtocol.cmdSharedNote:
        final note = msg['text']?.toString() ?? '';
        if (note.isNotEmpty && mounted) {
          setState(() => _sharedNoteCtrl.text = note);
          _toast('ملاحظة مشتركة جديدة من ${session.peerName}');
        }
        break;
      case WaslProtocol.cmdDeepDiagnostics:
        final d = await AndroidBridge.getDeepDiagnostics();
        session.sendJson(WaslProtocol.cmdDeepDiagnosticsResponse, d);
        break;
      case WaslProtocol.cmdStatus:
        final s = await AndroidBridge.getDeviceStatus();
        session.sendJson(WaslProtocol.cmdStatusResponse, s);
        break;
      case WaslProtocol.cmdPhoneScreenshot:
        final bytes = await AndroidBridge.captureSingleFrame(silent: true);
        if (bytes != null) {
          session.sendFrame(WaslProtocol.framePhoneScreenshot, bytes);
        } else {
          session.sendJson(WaslProtocol.cmdStreamError, {'message': 'يرجى تفعيل إذن بث الشاشة على الهاتف أولاً'});
        }
        break;
      case WaslProtocol.cmdPhoneStreamStart:
        final ok = await AndroidBridge.startLiveStream(
          fps: (msg['fps'] as num?)?.toInt() ?? 5,
          quality: (msg['quality'] as num?)?.toInt() ?? 48,
          maxWidth: (msg['maxWidth'] as num?)?.toInt() ?? 540,
        );
        if (ok) {
          _streamingToPc = true;
          session.sendJson(WaslProtocol.cmdStreamReady);
        } else {
          session.sendJson(WaslProtocol.cmdStreamError, {'message': 'يرجى تفعيل إذن بث الشاشة من إعدادات الهاتف'});
        }
        break;
      case WaslProtocol.cmdPhoneStreamStop:
        _streamingToPc = false;
        if (!_streamingToTv) await AndroidBridge.stopLiveStream();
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
            .whereType<Map>()
            .map((p) => {'x': (p['x'] as num).toDouble(), 'y': (p['y'] as num).toDouble()})
            .toList();
        await AndroidBridge.performSmoothPath(pts, durationMs: (msg['durationMs'] as num?)?.toInt() ?? 280);
        break;
      case WaslProtocol.cmdPhoneGlobalAction:
        await AndroidBridge.performGlobalAction(msg['action']?.toString() ?? 'home');
        break;
      case WaslProtocol.cmdPhoneInputText:
        await AndroidBridge.inputText(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneOpenUrl:
        await AndroidBridge.openUrl(msg['url']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneWake:
        await AndroidBridge.wakeScreenOnly(swipeUp: msg['swipeUp'] == true);
        break;
      case WaslProtocol.cmdPhoneUnlockPin:
        await AndroidBridge.unlockPhoneWithPin(msg['pin']?.toString() ?? '', launchPkg: msg['launchPkg']?.toString());
        break;
      case WaslProtocol.cmdPhoneUnlockPattern:
        final pat = (msg['pattern'] as List<dynamic>? ?? []).map((e) => (e as num).toInt()).toList();
        await AndroidBridge.unlockPhoneWithPattern(pat, launchPkg: msg['launchPkg']?.toString());
        break;
      case WaslProtocol.cmdPhoneMotionAlarm:
        await AndroidBridge.setMotionAlarm(
          enabled: msg['enable'] == true,
          sensitivity: (msg['threshold'] as num?)?.toDouble() ?? 2.2,
          siren: msg['triggerSiren'] != false,
        );
        break;
      case WaslProtocol.cmdPhoneBrightness:
        await AndroidBridge.setScreenBrightness((msg['percent'] as num?)?.toInt() ?? 50);
        break;
      case WaslProtocol.cmdPhoneKeepAwake:
        await AndroidBridge.setKeepScreenAwake(msg['enable'] == true);
        break;
      case WaslProtocol.cmdPhoneLockGuard:
        await AndroidBridge.setLockGuard(msg['enable'] == true);
        break;
      case WaslProtocol.cmdPhoneFocusGuard:
        final pkg = msg['packageName']?.toString();
        await AndroidBridge.setFocusGuard((pkg == null || pkg.isEmpty) ? null : pkg);
        break;
      case WaslProtocol.cmdPhoneSetTimer:
        final mins = (msg['minutes'] as num?)?.toInt() ?? 15;
        final endAct = msg['action']?.toString() ?? 'lock';
        _usageTimer?.cancel();
        _timerSecLeft = mins * 60;
        _usageTimer = Timer.periodic(const Duration(seconds: 1), (t) async {
          _timerSecLeft--;
          if (_timerSecLeft % 5 == 0 || _timerSecLeft <= 10) {
            session.sendJson(WaslProtocol.cmdPhoneTimerTick, {'remaining': _timerSecLeft});
          }
          if (_timerSecLeft <= 0) {
            t.cancel();
            if (endAct == 'lock') {
              await AndroidBridge.performGlobalAction('lock');
            } else if (endAct == 'siren') {
              await AndroidBridge.triggerSiren(true);
            } else {
              await AndroidBridge.showFullScreenBanner(title: 'انتهى الوقت', body: 'انتهت مدة الاستخدام المحددة', withSound: true);
            }
          }
        });
        break;
      case WaslProtocol.cmdPhoneCancelTimer:
        _usageTimer?.cancel();
        _timerSecLeft = 0;
        break;
      case WaslProtocol.cmdPhoneSetAlarm:
        await AndroidBridge.setSystemAlarm(
          hour: (msg['hour'] as num?)?.toInt() ?? 7,
          minute: (msg['minute'] as num?)?.toInt() ?? 0,
          label: msg['label']?.toString() ?? 'منبه وصل لينك',
        );
        break;
      case WaslProtocol.cmdPhoneRunMacro:
        final macro = msg['macro']?.toString() ?? '';
        if (macro == 'find_phone') {
          await AndroidBridge.triggerSiren(true);
          await AndroidBridge.triggerTorchStrobe(cycles: 8);
        } else if (macro == 'sleep') {
          await AndroidBridge.setRingerMode('silent');
          await AndroidBridge.setScreenBrightness(10);
          await AndroidBridge.performGlobalAction('lock');
        } else if (macro == 'need_phone') {
          await AndroidBridge.showFullScreenBanner(title: 'تنبيه', body: 'أحتاج الهاتف لدقيقة من فضلك', withSound: true);
        } else if (macro == 'study_45') {
          await AndroidBridge.setRingerMode('silent');
          await AndroidBridge.showNotification(title: 'وضع الدراسة', body: 'تم تفعيل وضع الدراسة 45 دقيقة', urgent: false);
        }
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
          title: msg['title']?.toString() ?? 'رسالة',
          body: msg['body']?.toString() ?? msg['message']?.toString() ?? '',
          withSound: msg['urgent'] == true,
        );
        break;
      case WaslProtocol.cmdPhoneFloatingNote:
        await AndroidBridge.showFloatingNote(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneFakeCall:
        await AndroidBridge.triggerFakeCall(
          callerName: msg['caller']?.toString() ?? 'مكالمة واردة',
          subtitle: msg['number']?.toString() ?? '+213 550 00 00 00',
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
      case WaslProtocol.cmdPhoneVibrate:
        await AndroidBridge.vibratePattern(msg['pattern']?.toString() ?? 'short');
        break;
      case WaslProtocol.cmdPhoneSetChannelVolume:
        await AndroidBridge.setVolumeChannel(msg['channel']?.toString() ?? 'media', (msg['percent'] as num?)?.toInt() ?? 50);
        break;
      case WaslProtocol.cmdPhoneRingerMode:
        await AndroidBridge.setRingerMode(msg['mode']?.toString() ?? 'normal');
        break;
      case WaslProtocol.cmdPhoneListApps:
        final apps = await AndroidBridge.listInstalledApps();
        session.sendJson(WaslProtocol.cmdPhoneAppsResponse, {'apps': apps, 'source': 'phone'});
        break;
      case WaslProtocol.cmdPhoneAppsResponse:
        if (session.peerRole == 'tv' || msg['source'] == 'tv') {
          final raw = (msg['apps'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .map((e) => {'name': '${e['name'] ?? ''}', 'package': '${e['package'] ?? ''}'})
              .toList();
          if (mounted) setState(() => _tvApps = raw);
        }
        break;
      case WaslProtocol.cmdPhoneLaunchApp:
        await AndroidBridge.launchApp(msg['packageName']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneListAudio:
        final tracks = await AndroidBridge.listAudioTracks();
        session.sendJson(WaslProtocol.cmdPhoneAudioResponse, {'tracks': tracks});
        break;
      case WaslProtocol.cmdPhoneAudioControl:
        final act = msg['action']?.toString() ?? '';
        if (act == 'play') {
          await AndroidBridge.playLocalTrack(msg['path']?.toString() ?? '', msg['title']?.toString() ?? '');
        } else if (act == 'pause') {
          await AndroidBridge.pauseLocalTrack();
        } else if (act == 'stop') {
          await AndroidBridge.stopLocalTrack();
        }
        break;
      case WaslProtocol.cmdPhoneListFiles:
        final list = await AndroidBridge.listPhoneFiles(category: msg['category']?.toString() ?? 'all');
        session.sendJson(WaslProtocol.cmdPhoneFilesResponse, {'files': list});
        break;
      case WaslProtocol.cmdPhonePullFile:
        final path = msg['path']?.toString() ?? '';
        final name = msg['name']?.toString() ?? path.split('/').last;
        final size = (msg['size'] as num?)?.toInt() ?? 0;
        if (path.isNotEmpty) {
          unawaited(_transfers.sendFile(targetRole: session.peerRole, localPath: path, fileName: name, knownSize: size));
        }
        break;
      case WaslProtocol.cmdPhoneClipboard:
      case WaslProtocol.cmdClipboardBroadcast:
        await AndroidBridge.setClipboard(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhonePullClipboard:
        final txt = await AndroidBridge.getClipboard();
        session.sendJson(WaslProtocol.cmdPhoneClipboardResponse, {'text': txt});
        break;
      case WaslProtocol.cmdFileMeta:
        _pendingLegacyFileName = msg['name']?.toString() ?? 'file.bin';
        break;
      case WaslProtocol.cmdSilenceAll:
        await AndroidBridge.setRingerMode('silent');
        await AndroidBridge.setVolumeChannel('media', 0);
        break;
      case WaslProtocol.cmdHomeScene:
        if (msg['scene'] == 'sleep_all') {
          await AndroidBridge.setRingerMode('silent');
          await AndroidBridge.performGlobalAction('lock');
        }
        break;
      case WaslProtocol.cmdStreamError:
        _toast(msg['message']?.toString() ?? 'تعذر البث', error: true);
        break;
    }
  }

  Future<void> _handleBinaryFrame(WaslSession session, int kind, Uint8List bytes) async {
    if (await _transfers.handleFrame(session, kind, bytes)) return;

    if (kind == WaslProtocol.framePcScreenshot) {
      if (mounted) setState(() => _pcFrame = bytes);
    } else if (kind == WaslProtocol.frameTvScreenshot || kind == WaslProtocol.frameTvLive) {
      if (mounted) setState(() => _tvFrame = bytes);
    } else if (kind == WaslProtocol.frameFileToPhone) {
      final name = _pendingLegacyFileName ?? 'received_${DateTime.now().millisecondsSinceEpoch}.bin';
      final saved = await AndroidBridge.saveReceivedFile(name, base64Encode(bytes));
      session.sendJson(WaslProtocol.cmdFileSaved, {'name': name, 'path': saved ?? ''});
      _toast('تم استلام وحفظ الملف: $name ✓');
      _loadReceivedFiles();
    }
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
        _toast('يتوفر إصدار جديد v${info.latestVersion}!');
      } else {
        _toast('التطبيق محدث لآخر إصدار v${WaslAutoUpdater.currentVersion} ✓');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final primaryIp = _ips.isNotEmpty ? _ips.first : '0.0.0.0';
    final qrUri = WaslQrCodec.buildUri(
      ip: primaryIp,
      pin: widget.config.fixedPin,
      role: 'phone',
      name: widget.config.deviceName,
    );

    return Scaffold(
      appBar: AppBar(
        backgroundColor: WaslTheme.surface,
        elevation: 0,
        title: Row(
          children: [
            Icon(Icons.hub_rounded, color: Theme.of(context).colorScheme.primary, size: 22),
            const SizedBox(width: 8),
            const Text('وصل لينك v8.0', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: StatusDotPill(label: 'PC', active: _pcConnected),
          ),
          const SizedBox(width: 6),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: StatusDotPill(label: 'TV', active: _tvConnected),
          ),
          IconButton(
            tooltip: 'رمز QR للاتصال',
            icon: const Icon(Icons.qr_code_2_rounded),
            onPressed: () => showQrPairingDialog(
              context: context,
              title: 'رمز QR للهاتف / لصق رابط',
              qrUri: qrUri,
              ip: primaryIp,
              pin: widget.config.fixedPin,
              onConnectUri: _connectViaQrUri,
            ),
          ),
        ],
      ),
      body: IndexedStack(
        index: _tabIndex,
        children: [
          _buildHomeTab(primaryIp, qrUri),
          _buildPcTab(),
          _buildTvTab(),
          _buildFilesHubTab(),
          _buildSettingsTab(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: WaslTheme.surface,
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) {
          setState(() => _tabIndex = i);
          if (i == 3) _loadReceivedFiles();
        },
        destinations: [
          const NavigationDestination(icon: Icon(Icons.home_rounded), label: 'الرئيسية'),
          const NavigationDestination(icon: Icon(Icons.computer_rounded), label: 'الكمبيوتر'),
          const NavigationDestination(icon: Icon(Icons.tv_rounded), label: 'التلفاز'),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: _activeTransfersCount > 0,
              label: Text('$_activeTransfersCount'),
              child: const Icon(Icons.folder_copy_rounded),
            ),
            label: 'الملفات',
          ),
          const NavigationDestination(icon: Icon(Icons.settings_rounded), label: 'الإعدادات'),
        ],
      ),
    );
  }

  // ==================== TAB 0: الرئيسية (حاويات قابلة للطي) ====================
  Widget _buildHomeTab(String primaryIp, String qrUri) {
    final castOk = _perms['screenCapture'] == true;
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
                      const Text('بيانات الربط الدائم للهاتف', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      const SizedBox(height: 4),
                      Text('IP: $primaryIp', style: const TextStyle(fontSize: 12.5)),
                      Text('PIN: ${widget.config.fixedPin}', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.primary)),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        onPressed: () => showQrPairingDialog(
                          context: context,
                          title: 'اتصال عبر QR',
                          qrUri: qrUri,
                          ip: primaryIp,
                          pin: widget.config.fixedPin,
                          onConnectUri: _connectViaQrUri,
                        ),
                        icon: const Icon(Icons.qr_code_scanner_rounded, size: 16),
                        label: const Text('تكبير QR / لصق رابط'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslCard(
            glass: widget.config.glassEffects,
            borderColor: castOk ? WaslTheme.success.withValues(alpha: 0.5) : WaslTheme.warning.withValues(alpha: 0.5),
            child: Row(
              children: [
                Icon(castOk ? Icons.check_circle_rounded : Icons.cast_rounded, color: castOk ? WaslTheme.success : WaslTheme.warning),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(castOk ? 'صلاحية البث واللقطة: مُفعّل ✓' : 'صلاحية بث الشاشة غير مفعّلة', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                      Text(castOk ? 'جاهز للبث واللقطة الصامتة' : 'اضغط لتفعيل البث على الكمبيوتر والتلفاز', style: const TextStyle(fontSize: 11, color: WaslTheme.textSecondary)),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: () async {
                    await AndroidBridge.requestScreenCapture();
                    await _refreshPerms();
                  },
                  child: Text(castOk ? 'مُفعّل ✓' : 'تفعيل'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.auto_awesome_rounded,
            title: 'مشاهد التحكم السريع والملاحظة المشتركة',
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _toggleMirrorPhoneToTv,
                      icon: Icon(_mirrorPhoneToTv ? Icons.stop_rounded : Icons.cast_connected_rounded, size: 16),
                      label: Text(_mirrorPhoneToTv ? 'إيقاف البث للتلفاز' : 'بث شاشة الهاتف للتلفاز'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        _engine.broadcastCommand(WaslProtocol.cmdSilenceAll);
                        _toast('تم كتم الجميع');
                      },
                      icon: const Icon(Icons.volume_off_rounded, size: 16),
                      label: const Text('كتم الجميع'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final d = await Clipboard.getData('text/plain');
                        if ((d?.text ?? '').isNotEmpty) {
                          _engine.broadcastCommand(WaslProtocol.cmdClipboardBroadcast, {'text': d!.text});
                          _toast('تمت مزامنة الحافظة ✓');
                        }
                      },
                      icon: const Icon(Icons.content_paste_go_rounded, size: 16),
                      label: const Text('مزامنة الحافظة'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _sharedNoteCtrl, decoration: const InputDecoration(hintText: 'ملاحظة مشتركة للكمبيوتر والتلفاز...'))),
                    const SizedBox(width: 6),
                    OutlinedButton(
                      onPressed: () {
                        if (_sharedNoteCtrl.text.trim().isEmpty) return;
                        _engine.broadcastCommand(WaslProtocol.cmdSharedNote, {'text': _sharedNoteCtrl.text.trim()});
                        _toast('تمت مزامنة الملاحظة ✓');
                      },
                      child: const Text('إرسال'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.record_voice_over_rounded,
            title: 'اجعل الكمبيوتر أو التلفاز يتكلم (TTS)',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  children: [
                    ChoiceChip(label: const Text('الكمبيوتر'), selected: _ttsTarget == 'pc', onSelected: (_) => setState(() => _ttsTarget = 'pc')),
                    ChoiceChip(label: const Text('التلفاز'), selected: _ttsTarget == 'tv', onSelected: (_) => setState(() => _ttsTarget = 'tv')),
                    ChoiceChip(label: const Text('كلاهما'), selected: _ttsTarget == 'all', onSelected: (_) => setState(() => _ttsTarget = 'all')),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _ttsCtrl, decoration: const InputDecoration(hintText: 'اكتب جملة لينطقها الجهاز...'))),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () {
                        final txt = _ttsCtrl.text.trim();
                        if (txt.isEmpty) return;
                        if (_ttsTarget == 'pc' || _ttsTarget == 'all') {
                          _engine.sendToRole('pc', WaslProtocol.cmdPcSpeakTts, {'text': txt});
                        }
                        if (_ttsTarget == 'tv' || _ttsTarget == 'all') {
                          _engine.sendToRole('tv', WaslProtocol.cmdPhoneSpeakTts, {'text': txt, 'loud': true});
                        }
                        _ttsCtrl.clear();
                      },
                      child: const Text('نطق'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.radar_rounded,
            title: 'الأجهزة القريبة على الشبكة',
            badge: '${_discovered.length}',
            initiallyExpanded: _discovered.isNotEmpty,
            glass: widget.config.glassEffects,
            child: _discovered.isEmpty
                ? const Text('جاري البحث عن الكمبيوتر والتلفاز...', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _discovered.map((d) => ActionChip(
                      avatar: Icon(d.role == 'tv' ? Icons.tv_rounded : Icons.computer_rounded, size: 16),
                      label: Text('${d.name} (${d.ip})'),
                      onPressed: () {
                        if (d.role == 'tv') {
                          _tvIpCtrl.text = d.ip;
                          setState(() => _tabIndex = 2);
                        } else {
                          _pcIpCtrl.text = d.ip;
                          setState(() => _tabIndex = 1);
                        }
                        _toast('تم تعبئة IP: ${d.ip}');
                      },
                    )).toList(),
                  ),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 1: التحكم بالكمبيوتر (حاويات قابلة للطي + مراقبة الكمبيوتر) ====================
  Widget _buildPcTab() {
    final pcRam = ((_pcDiag['ramPercent'] as num?)?.toDouble() ?? 0).clamp(0, 100);
    final pcDisk = ((_pcDiag['diskPercent'] as num?)?.toDouble() ?? 0).clamp(0, 100);

    return SingleChildScrollView(
      physics: _touchpadLocked ? const NeverScrollableScrollPhysics() : const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_pcConnected) ...[
            WaslExpandableCard(
              icon: Icons.link_rounded,
              title: 'الاتصال بالكمبيوتر',
              glass: widget.config.glassEffects,
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: TextField(controller: _pcIpCtrl, decoration: const InputDecoration(labelText: 'IP الكمبيوتر'))),
                      const SizedBox(width: 8),
                      SizedBox(width: 105, child: TextField(controller: _pcPinCtrl, decoration: const InputDecoration(labelText: 'PIN'))),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: () async {
                      final ok = await _engine.connectToPeer(ip: _pcIpCtrl.text.trim(), pin: _pcPinCtrl.text.trim());
                      _toast(ok ? 'تم الاتصال بالكمبيوتر ✓' : 'فشل الاتصال بالكمبيوتر', error: !ok);
                    },
                    icon: const Icon(Icons.computer_rounded, size: 16),
                    label: const Text('اتصال بالكمبيوتر'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          // لوحة اللمس 60Hz المقفلة
          WaslCard(
            glass: widget.config.glassEffects,
            padding: const EdgeInsets.all(10),
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(Icons.touch_app_rounded, size: 17),
                    const SizedBox(width: 6),
                    const Text('لوحة لمس سلسة (60Hz)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                    const Spacer(),
                    OutlinedButton.icon(
                      onPressed: () => _sendPc(WaslProtocol.cmdPcScreenshot),
                      icon: const Icon(Icons.screenshot_monitor_rounded, size: 15),
                      label: const Text('لقطة PC'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Listener(
                  onPointerDown: (e) {
                    setState(() => _touchpadLocked = true);
                    _lastTouchPos = e.localPosition;
                  },
                  onPointerMove: (e) {
                    if (_lastTouchPos == null) return;
                    final now = DateTime.now().millisecondsSinceEpoch;
                    if (now - _lastMoveMs < 14) return;
                    _lastMoveMs = now;
                    final dx = ((e.localPosition.dx - _lastTouchPos!.dx) * widget.config.touchSensitivity).round();
                    final dy = ((e.localPosition.dy - _lastTouchPos!.dy) * widget.config.touchSensitivity).round();
                    _lastTouchPos = e.localPosition;
                    if (dx != 0 || dy != 0) {
                      _engine.sendToRole('pc', WaslProtocol.cmdPcMouseMove, {'dx': dx, 'dy': dy});
                    }
                  },
                  onPointerUp: (_) {
                    _lastTouchPos = null;
                    setState(() => _touchpadLocked = false);
                  },
                  onPointerCancel: (_) {
                    _lastTouchPos = null;
                    setState(() => _touchpadLocked = false);
                  },
                  child: GestureDetector(
                    onTap: () => _sendPc(WaslProtocol.cmdPcMouseClick, {'button': 'left'}),
                    onDoubleTap: () => _sendPc(WaslProtocol.cmdPcMouseClick, {'button': 'double'}),
                    child: Container(
                      height: 180,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: WaslTheme.bg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.4)),
                      ),
                      child: _pcFrame != null
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(11),
                              child: Opacity(opacity: 0.8, child: Image.memory(_pcFrame!, fit: BoxFit.cover, gaplessPlayback: true)),
                            )
                          : const Center(
                              child: Text('اسحب هنا لتحريك الماوس — الصفحة مقفلة تلقائياً أثناء السحب', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary)),
                            ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMouseClick, {'button': 'left'}), child: const Text('يسار'))),
                    const SizedBox(width: 6),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          setState(() => _dragHold = !_dragHold);
                          _sendPc(WaslProtocol.cmdPcMouseButton, {'button': 'left', 'down': _dragHold});
                        },
                        child: Text(_dragHold ? 'إفلات' : 'سحب'),
                      ),
                    ),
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
            icon: Icons.keyboard_rounded,
            title: 'الكتابة وفتح الروابط وبرامج الكمبيوتر',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: TextField(controller: _pcTextCtrl, decoration: const InputDecoration(hintText: 'اكتب نصاً للكمبيوتر...'))),
                    const SizedBox(width: 6),
                    FilledButton(
                      onPressed: () {
                        if (_pcTextCtrl.text.isEmpty) return;
                        _sendPc(WaslProtocol.cmdPcText, {'text': _pcTextCtrl.text});
                        _pcTextCtrl.clear();
                      },
                      child: const Text('إرسال'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _pcUrlCtrl, decoration: const InputDecoration(hintText: 'رابط لفتحه على الكمبيوتر...'))),
                    const SizedBox(width: 6),
                    OutlinedButton(
                      onPressed: () {
                        if (_pcUrlCtrl.text.trim().isEmpty) return;
                        _sendPc(WaslProtocol.cmdPcOpenUrl, {'url': _pcUrlCtrl.text.trim()});
                      },
                      child: const Text('فتح'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ('explorer', 'مستكشف الملفات'),
                    ('downloads', 'التنزيلات'),
                    ('chrome', 'كروم'),
                    ('edge', 'إيدج'),
                    ('notepad', 'المفكرة'),
                    ('calc', 'الحاسبة'),
                    ('settings', 'الإعدادات'),
                  ].map((app) => ActionChip(
                    label: Text(app.$2, style: const TextStyle(fontSize: 11.5)),
                    onPressed: () => _sendPc(WaslProtocol.cmdPcLaunchApp, {'app': app.$1}),
                  )).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.bolt_rounded,
            title: 'الوسائط والأوضاع التلقائية واختصارات الكمبيوتر',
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
                OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcMacro, {'macro': 'cinema_mode'}), child: const Text('سينما')),
                OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcKeyPress, {'key': 'alt_tab'}), child: const Text('Alt+Tab')),
                OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcKeyPress, {'key': 'undo'}), child: const Text('تراجع')),
                OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcKeyPress, {'key': 'copy'}), child: const Text('نسخ')),
                OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcKeyPress, {'key': 'paste'}), child: const Text('لصق')),
                OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcKeyPress, {'key': 'alt_f4'}), child: const Text('إغلاق')),
                OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcKeyPress, {'key': 'task_manager'}), child: const Text('المهام')),
                OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcPower, {'action': 'lock'}), child: const Text('قفل PC')),
                OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcPowerTimer, {'action': 'shutdown_timer', 'seconds': 1800}), child: const Text('إطفاء 30د')),
                OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcPowerTimer, {'action': 'cancel_shutdown'}), child: const Text('إلغاء الإطفاء')),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.monitor_heart_rounded,
            title: 'مراقبة أداء الكمبيوتر (RAM والقرص)',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            trailing: OutlinedButton(onPressed: () => _sendPc(WaslProtocol.cmdPcDiagnostics), child: const Text('فحص')),
            child: _pcDiag.isEmpty
                ? const Text('اضغط "فحص" لقراءة استهلاك الرام ومساحة القرص C على الكمبيوتر', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                : Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      RadialMetricGauge(label: 'رام PC', valueText: '${pcRam.toInt()}%', progress: pcRam / 100, color: Theme.of(context).colorScheme.primary, icon: Icons.memory_rounded),
                      RadialMetricGauge(label: 'القرص C', valueText: '${pcDisk.toInt()}%', progress: pcDisk / 100, color: WaslTheme.warning, icon: Icons.storage_rounded),
                      RadialMetricGauge(label: 'المتاح GB', valueText: '${_pcDiag['diskFreeGb'] ?? 0}', progress: 1 - (pcDisk / 100), color: WaslTheme.success, icon: Icons.sd_storage_rounded),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 2: التلفاز (حاويات قابلة للطي) ====================
  Widget _buildTvTab() {
    final filteredTvApps = _tvApps
        .where((a) => _tvAppSearch.isEmpty || (a['name'] ?? '').toLowerCase().contains(_tvAppSearch.toLowerCase()))
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WaslExpandableCard(
            icon: Icons.tv_rounded,
            title: _tvConnected ? 'التلفاز متصل وجاهز ✓' : 'اتصال بتلفاز أندرويد (IP أو QR)',
            initiallyExpanded: !_tvConnected,
            glass: widget.config.glassEffects,
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: TextField(controller: _tvIpCtrl, decoration: const InputDecoration(labelText: 'IP التلفاز'))),
                    const SizedBox(width: 8),
                    SizedBox(width: 105, child: TextField(controller: _tvPinCtrl, decoration: const InputDecoration(labelText: 'PIN'))),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () async {
                        final ok = await _engine.connectToPeer(ip: _tvIpCtrl.text.trim(), pin: _tvPinCtrl.text.trim());
                        _toast(ok ? 'تم الاتصال بالتلفاز ✓' : 'تعذر الاتصال بالتلفاز', error: !ok);
                      },
                      icon: const Icon(Icons.link_rounded, size: 16),
                      label: const Text('اتصال بالتلفاز'),
                    ),
                    OutlinedButton.icon(onPressed: () => _sendTv(WaslProtocol.cmdTvScreenshot), icon: const Icon(Icons.screenshot_rounded, size: 15), label: const Text('لقطة من التلفاز')),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslCard(
            glass: widget.config.glassEffects,
            child: Column(
              children: [
                const SectionHeader(
                  icon: Icons.settings_remote_rounded,
                  title: 'ريموت تلفاز أندرويد الكامل',
                  subtitle: 'تنقل حقيقي بين القوائم والتطبيقات (D-Pad Focus Traversal)',
                ),
                const SizedBox(height: 12),
                TvRemotePad(enabled: _tvConnected, onKey: (k) => _sendTv(WaslProtocol.cmdTvRemoteKey, {'key': k})),
              ],
            ),
          ),
          if (_tvFrame != null) ...[
            const SizedBox(height: 10),
            WaslCard(
              glass: widget.config.glassEffects,
              child: ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(_tvFrame!, height: 165, fit: BoxFit.contain, gaplessPlayback: true)),
            ),
          ],
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.keyboard_rounded,
            title: 'الكتابة وفتح الروابط على التلفاز',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: TextField(controller: _tvTextCtrl, decoration: const InputDecoration(hintText: 'كتابة نص أو بحث على التلفاز...'))),
                    const SizedBox(width: 6),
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
                    const SizedBox(width: 6),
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
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.apps_rounded,
            title: 'تطبيقات التلفاز المثبتة',
            badge: '${_tvApps.length}',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            trailing: OutlinedButton(onPressed: () => _sendTv(WaslProtocol.cmdPhoneListApps), child: const Text('جلب')),
            child: Column(
              children: [
                TextField(
                  onChanged: (v) => setState(() => _tvAppSearch = v),
                  decoration: const InputDecoration(hintText: 'بحث في تطبيقات التلفاز...', prefixIcon: Icon(Icons.search_rounded, size: 17)),
                ),
                const SizedBox(height: 8),
                if (filteredTvApps.isEmpty)
                  const Text('اضغط "جلب" لتشغيل يوتيوب أو أي تطبيق على التلفاز', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                else
                  ...filteredTvApps.take(25).map((app) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(app['name'] ?? '', style: const TextStyle(fontSize: 13)),
                        trailing: IconButton(
                          icon: const Icon(Icons.play_circle_fill_rounded),
                          onPressed: () => _sendTv(WaslProtocol.cmdPhoneLaunchApp, {'packageName': app['package']}),
                        ),
                      )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 3: مركز نقل الملفات والتنزيلات المتقدم ====================
  Widget _buildFilesHubTab() {
    final filteredPhone = _files
        .where((f) => _fileSearch.isEmpty || '${f['name'] ?? ''}'.toLowerCase().contains(_fileSearch.toLowerCase()))
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. اختيار أي ملف ورفعه + شريط التحميلات والرفع النشط
          WaslExpandableCard(
            icon: Icons.swap_vert_circle_rounded,
            title: 'رفع واختيار الملفات + التحميلات النشطة',
            badge: _activeTransfersCount > 0 ? '$_activeTransfersCount نشط' : '${_tasks.length}',
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _pickAndUploadTo('pc'),
                      icon: const Icon(Icons.upload_file_rounded, size: 16),
                      label: const Text('اختيار ملف ورفعه للكمبيوتر'),
                    ),
                    FilledButton.icon(
                      onPressed: () => _pickAndUploadTo('tv'),
                      icon: const Icon(Icons.tv_rounded, size: 16),
                      label: const Text('اختيار ملف ورفعه للتلفاز'),
                    ),
                    if (_tasks.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: _transfers.clearCompleted,
                        icon: const Icon(Icons.cleaning_services_rounded, size: 15),
                        label: const Text('مسح السجل'),
                      ),
                  ],
                ),
                if (_tasks.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ..._tasks.take(8).map((t) => TransferTaskTile(
                        task: t,
                        onCancel: () => _transfers.cancelTransfer(t.id),
                        onOpen: t.savedPath != null ? () => AndroidBridge.openLocalFile(t.savedPath!) : null,
                      )),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          // 2. التنزيلات والملفات المستلمة (Downloads/WaslLink)
          WaslExpandableCard(
            icon: Icons.download_done_rounded,
            title: 'التنزيلات والملفات المستلمة (WaslLink)',
            badge: '${_receivedFiles.length}',
            glass: widget.config.glassEffects,
            trailing: IconButton(onPressed: _loadReceivedFiles, icon: const Icon(Icons.refresh_rounded, size: 18)),
            child: _receivedFiles.isEmpty
                ? const Text('لا توجد تنزيلات مستلمة بعد — أي ملف تستلمه يظهر هنا مع زر الفتح والحذف', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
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
                            OutlinedButton(
                              onPressed: () => AndroidBridge.openLocalFile(p),
                              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
                              child: const Text('فتح', style: TextStyle(fontSize: 11)),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline_rounded, size: 18, color: WaslTheme.danger),
                              onPressed: () async {
                                await AndroidBridge.deleteLocalFile(p);
                                _loadReceivedFiles();
                              },
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
          ),
          const SizedBox(height: 10),
          // 3. تصفح وتنزيل ملفات الكمبيوتر عن بُعد!
          WaslExpandableCard(
            icon: Icons.computer_rounded,
            title: 'تصفح وتنزيل ملفات الكمبيوتر عن بُعد',
            badge: '${_remotePcFiles.length}',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            trailing: OutlinedButton(
              onPressed: () => _sendPc(WaslProtocol.cmdPcListFiles, {'folder': _remotePcFolder}),
              child: const Text('جلب'),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ('downloads', 'التنزيلات'),
                    ('received', 'WaslLink'),
                    ('desktop', 'سطح المكتب'),
                    ('documents', 'المستندات'),
                    ('pictures', 'الصور'),
                  ].map((c) => ChoiceChip(
                    label: Text(c.$2, style: const TextStyle(fontSize: 11.5)),
                    selected: _remotePcFolder == c.$1,
                    onSelected: (_) {
                      setState(() => _remotePcFolder = c.$1);
                      _sendPc(WaslProtocol.cmdPcListFiles, {'folder': c.$1});
                    },
                  )).toList(),
                ),
                const SizedBox(height: 8),
                if (_remotePcFiles.isEmpty)
                  const Text('اضغط "جلب" لاستعراض مجلدات الكمبيوتر وتنزيل أي ملف مباشرة لهاتفك', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                else
                  ..._remotePcFiles.take(30).map((f) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.insert_drive_file_rounded, size: 18),
                        title: Text('${f['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                        subtitle: Text(WaslFileTransferManager.formatSize((f['size'] as num?)?.toInt() ?? 0), style: const TextStyle(fontSize: 11)),
                        trailing: FilledButton.icon(
                          onPressed: () {
                            _sendPc(WaslProtocol.cmdPcPullFile, {'path': f['path'], 'name': f['name']});
                            _toast('بدأ تنزيل ${f['name']} من الكمبيوتر...');
                          },
                          style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10)),
                          icon: const Icon(Icons.download_rounded, size: 14),
                          label: const Text('تنزيل', style: TextStyle(fontSize: 11)),
                        ),
                      )),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // 4. ملفات الهاتف المصنفة للإرسال السريع
          WaslExpandableCard(
            icon: Icons.smartphone_rounded,
            title: 'ملفات هذا الهاتف (إرسال سريع للكمبيوتر والتلفاز)',
            badge: '${filteredPhone.length}',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            trailing: IconButton(onPressed: _loadFiles, icon: const Icon(Icons.refresh_rounded, size: 18)),
            child: Column(
              children: [
                Wrap(
                  spacing: 6,
                  children: [
                    ('all', 'الكل'),
                    ('images', 'صور'),
                    ('audio', 'صوتيات'),
                    ('docs', 'مستندات'),
                  ].map((c) => ChoiceChip(
                    label: Text(c.$2),
                    selected: _fileCategory == c.$1,
                    onSelected: (_) {
                      setState(() => _fileCategory = c.$1);
                      _loadFiles();
                    },
                  )).toList(),
                ),
                const SizedBox(height: 8),
                TextField(
                  onChanged: (v) => setState(() => _fileSearch = v),
                  decoration: const InputDecoration(hintText: 'ابحث في ملفات الهاتف...', prefixIcon: Icon(Icons.search_rounded, size: 18)),
                ),
                const SizedBox(height: 8),
                if (filteredPhone.isEmpty)
                  const Text('لا توجد ملفات في هذا التصنيف', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                else
                  ...filteredPhone.take(30).map((f) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.insert_drive_file_rounded, size: 18),
                        title: Text('${f['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                        subtitle: Text(WaslFileTransferManager.formatSize((f['size'] as num?)?.toInt() ?? 0), style: const TextStyle(fontSize: 11)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            OutlinedButton(
                              onPressed: () => _sendListedFile(f, 'pc'),
                              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
                              child: const Text('لـ PC', style: TextStyle(fontSize: 11)),
                            ),
                            const SizedBox(width: 4),
                            OutlinedButton(
                              onPressed: () => _sendListedFile(f, 'tv'),
                              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
                              child: const Text('لـ TV', style: TextStyle(fontSize: 11)),
                            ),
                          ],
                        ),
                      )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 4: الإعدادات (حاويات قابلة للطي) ====================
  Widget _buildSettingsTab() {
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
          WaslExpandableCard(
            icon: Icons.verified_user_rounded,
            title: 'مركز الصلاحيات',
            badge: '$score/4 مفعّل',
            glass: widget.config.glassEffects,
            trailing: IconButton(onPressed: _refreshPerms, icon: const Icon(Icons.refresh_rounded, size: 18)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _permRow('إمكانية الوصول (اللمس والريموت)', acc, () => AndroidBridge.openAccessibilitySettings()),
                _permRow('بث الشاشة واللقطة الصامتة', cast, () async { await AndroidBridge.requestScreenCapture(); await _refreshPerms(); }),
                _permRow('الإشعارات والتنبيهات', notif, () => AndroidBridge.requestNotificationPermission()),
                _permRow('العمل الدائم في الخلفية', batt, () => AndroidBridge.requestIgnoreBatteryOptimizations()),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: () => AndroidBridge.openSystemSettings('miui_autostart'),
                  icon: const Icon(Icons.rocket_launch_rounded, size: 16),
                  label: const Text('فتح التشغيل التلقائي (MIUI / شاومي)'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.tune_rounded,
            title: 'المظهر وحساسية لوحة اللمس ووضع التلفاز',
            glass: widget.config.glassEffects,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('حساسية الماوس:', style: TextStyle(fontSize: 12.5)),
                    Expanded(
                      child: Slider(
                        value: widget.config.touchSensitivity.clamp(0.5, 3.5),
                        min: 0.5,
                        max: 3.5,
                        onChanged: (v) => setState(() => widget.config.touchSensitivity = v),
                        onChangeEnd: (_) => widget.config.save(),
                      ),
                    ),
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
                OutlinedButton.icon(
                  onPressed: () async {
                    widget.config.deviceMode = 'tv';
                    await widget.config.save();
                    widget.onConfigChanged();
                  },
                  icon: const Icon(Icons.tv_rounded, size: 16),
                  label: const Text('تحويل الجهاز إلى وضع التلفاز (TV Mode)'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          WaslExpandableCard(
            icon: Icons.system_update_rounded,
            title: 'التحديث التلقائي من GitHub (v${WaslAutoUpdater.currentVersion})',
            initiallyExpanded: false,
            glass: widget.config.glassEffects,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _checkingUpdate ? null : _checkUpdates,
                  icon: const Icon(Icons.cloud_download_rounded, size: 16),
                  label: Text(_checkingUpdate ? 'جاري الفحص...' : 'فحص التحديثات'),
                ),
                if (_updateInfo?.hasUpdate == true)
                  OutlinedButton(
                    onPressed: () => AndroidBridge.openUrl(_updateInfo!.releaseUrl),
                    child: Text('تحميل v${_updateInfo!.latestVersion}'),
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
      leading: Icon(ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: ok ? WaslTheme.success : WaslTheme.warning, size: 20),
      title: Text(label, style: const TextStyle(fontSize: 12.5)),
      trailing: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
        child: Text(ok ? 'مُفعّل ✓' : 'تفعيل'),
      ),
    );
  }
}
