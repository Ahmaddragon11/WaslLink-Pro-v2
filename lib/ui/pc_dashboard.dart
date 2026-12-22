import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/config_store.dart';
import '../core/network_engine.dart';
import '../core/protocol.dart';
import '../platform/windows_controller.dart';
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
  late final WaslNetworkEngine _net;
  final WindowsController _win = WindowsController();

  int _tab = 0;
  bool _connected = false;
  int _latency = 0;
  List<DiscoveredDevice> _devices = [];
  Map<String, dynamic> _diag = {};
  Uint8List? _phoneFrame;
  bool _streaming = false;
  bool _motionAlarmOn = false;
  int _timerRemainingSec = 0;
  String _timerLabel = '';
  int _brightness = 65;
  int _volMusic = 60, _volRing = 70, _volAlarm = 80;

  List<Map<String, String>> _apps = [];
  List<Map<String, dynamic>> _tracks = [];
  List<Map<String, dynamic>> _files = [];
  String _fileCategory = 'all';
  String _appSearch = '';
  String _incomingFileName = 'file.bin';

  // مسار السحب السلس فوق شاشة الهاتف (بدون تمرير الصفحة)
  final List<Offset> _dragNormPoints = [];
  Offset? _lastRipple;
  Timer? _rippleTimer;
  final List<StreamSubscription<dynamic>> _subs = [];

  final TextEditingController _ipCtrl = TextEditingController();
  final TextEditingController _pinCtrl = TextEditingController();
  final TextEditingController _msgTitleCtrl = TextEditingController(text: 'رسالة من الكمبيوتر');
  final TextEditingController _msgBodyCtrl = TextEditingController();
  final TextEditingController _ttsCtrl = TextEditingController();
  final TextEditingController _fakeCallerCtrl = TextEditingController(text: 'أحمد (الكمبيوتر)');
  final TextEditingController _inputTextCtrl = TextEditingController();
  final TextEditingController _clipCtrl = TextEditingController();
  final TextEditingController _unlockPinCtrl = TextEditingController();
  final TextEditingController _unlockPatternCtrl = TextEditingController();
  final TextEditingController _sendFilePathCtrl = TextEditingController();

  int _timerMinutes = 15;
  String _timerAction = 'lock_screen';
  int _alarmHour = 7;
  int _alarmMinute = 0;
  final TextEditingController _alarmLabelCtrl = TextEditingController(text: 'منبه وصل لينك');

  @override
  void initState() {
    super.initState();
    _ipCtrl.text = widget.config.trustedPeerIp ?? '';
    _unlockPinCtrl.text = widget.config.savedUnlockPin ?? '';
    _unlockPatternCtrl.text = widget.config.savedUnlockPattern ?? '';

    _net = WaslNetworkEngine(config: widget.config, deviceRole: 'pc');
    _net.onCommand = _handleCommand;
    _net.onFrame = _handleFrame;
    _subs.add(_net.discoveredDevices.listen((d) {
      if (mounted) setState(() => _devices = d);
    }));
    _subs.add(_net.connectionState.listen((c) {
      if (mounted) setState(() => _connected = c);
      if (c) {
        _net.sendCommand(WaslProtocol.cmdDeepDiagnostics);
      }
    }));
    _subs.add(_net.latencyMs.listen((ms) {
      if (mounted) setState(() => _latency = ms);
    }));
    _bootNetwork();
  }

  Future<void> _bootNetwork() async {
    await _net.startServer();
    await _net.startDiscovery(advertiseSelf: true);
    await _net.autoConnectSavedPeer();
  }

  Future<void> _handleCommand(Map<String, dynamic> msg, WaslSession session) async {
    final type = msg['type']?.toString() ?? '';
    switch (type) {
      case WaslProtocol.cmdDeepDiagnosticsResponse:
      case WaslProtocol.cmdStatusResponse:
        final data = Map<String, dynamic>.from(msg['data'] as Map? ?? msg);
        if (mounted) {
          setState(() {
            _diag = data;
            _volMusic = (data['volMusic'] as num?)?.toInt() ?? _volMusic;
            _volRing = (data['volRing'] as num?)?.toInt() ?? _volRing;
            _volAlarm = (data['volAlarm'] as num?)?.toInt() ?? _volAlarm;
            _motionAlarmOn = data['motionAlarm'] == true;
          });
        }
        break;
      case WaslProtocol.cmdPhoneAppsResponse:
        final list = (msg['apps'] as List<dynamic>? ?? [])
            .map((e) => Map<String, String>.from(e as Map))
            .toList();
        if (mounted) setState(() => _apps = list);
        break;
      case WaslProtocol.cmdPhoneAudioResponse:
        final list = (msg['tracks'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        if (mounted) setState(() => _tracks = list);
        break;
      case WaslProtocol.cmdPhoneFilesResponse:
        final list = (msg['files'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        if (mounted) setState(() => _files = list);
        break;
      case WaslProtocol.cmdPhoneClipboardResponse:
        final text = msg['text']?.toString() ?? '';
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted) {
          _clipCtrl.text = text;
          _toast('تم سحب حافظة الهاتف ونسخها في الكمبيوتر');
        }
        break;
      case WaslProtocol.cmdPhoneTimerTick:
        if (mounted) {
          setState(() {
            _timerRemainingSec = (msg['remaining'] as num?)?.toInt() ?? 0;
            _timerLabel = msg['label']?.toString() ?? '';
          });
        }
        break;
      case WaslProtocol.cmdPhoneBannerAck:
        _toast('تمت قراءة الرسالة على الهاتف ✓');
        break;
      case WaslProtocol.cmdPhoneMotionAlert:
        _toast('⚠️ تنبيه حركة! شخص ما حرّك الهاتف الآن!');
        break;
      case WaslProtocol.cmdFileMeta:
        _incomingFileName = msg['name']?.toString() ?? 'file.bin';
        break;
      // تحكم الهاتف بالكمبيوتر
      case WaslProtocol.cmdPcMouseMove:
        _win.moveMouseRelative(
          (msg['dx'] as num?)?.toInt() ?? 0,
          (msg['dy'] as num?)?.toInt() ?? 0,
        );
        break;
      case WaslProtocol.cmdPcMouseClick:
        _win.clickMouse(msg['button']?.toString() ?? 'left');
        break;
      case WaslProtocol.cmdPcMouseButton:
        _win.mouseButtonState(
          msg['button']?.toString() ?? 'left',
          msg['down'] == true,
        );
        break;
      case WaslProtocol.cmdPcMouseScroll:
        _win.scrollMouse(
          (msg['delta'] as num?)?.toInt() ?? 0,
          horizontal: msg['horizontal'] == true,
        );
        break;
      case WaslProtocol.cmdPcKeyPress:
        _win.performShortcut(msg['key']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcText:
        await _win.typeText(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcMedia:
        _win.mediaAction(msg['action']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcMacro:
        await _win.runPcMacro(msg['macro']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcPower:
        await _win.powerAction(
          msg['action']?.toString() ?? '',
          delaySeconds: (msg['delay'] as num?)?.toInt() ?? 10,
        );
        break;
      case WaslProtocol.cmdPcPowerTimer:
        final mins = (msg['minutes'] as num?)?.toInt() ?? 0;
        if (mins <= 0) {
          await _win.powerAction('cancel_shutdown');
          _toast('تم إلغاء مؤقت إطفاء الكمبيوتر');
        } else {
          await _win.powerAction('shutdown', delaySeconds: mins * 60);
          _toast('سيُطفأ الكمبيوتر تلقائياً بعد $mins دقيقة');
        }
        break;
      case WaslProtocol.cmdPcOpenUrl:
        await _win.openUrl(msg['url']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcScreenshot:
        final jpg = await _win.captureScreenJpeg(quality: 52);
        if (jpg != null) session.sendFrame(WaslProtocol.framePcScreenshot, jpg);
        break;
      case WaslProtocol.cmdPcNotify:
        _toast('من الهاتف: ${msg['body'] ?? ''}');
        break;
    }
  }

  void _handleFrame(int kind, Uint8List bytes, WaslSession session) async {
    if (kind == WaslProtocol.framePhoneScreenshot || kind == WaslProtocol.framePhoneLive) {
      if (mounted) setState(() => _phoneFrame = bytes);
    } else if (kind == WaslProtocol.frameFileToPc) {
      final path = await _win.saveFileToPc(_incomingFileName, bytes);
      if (mounted) _toast(path != null ? 'تم حفظ الملف: $_incomingFileName' : 'تعذر حفظ الملف');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _send(String cmd, [Map<String, dynamic>? data]) {
    if (!_connected) {
      _toast('الهاتف غير متصل حالياً');
      return;
    }
    _net.sendCommand(cmd, data);
  }

  void _showRipple(Offset localPos) {
    setState(() => _lastRipple = localPos);
    _rippleTimer?.cancel();
    _rippleTimer = Timer(const Duration(milliseconds: 360), () {
      if (mounted) setState(() => _lastRipple = null);
    });
  }

  Future<void> _sendFileFromPc() async {
    final path = _sendFilePathCtrl.text.trim().replaceAll('"', '');
    if (path.isEmpty) return;
    final f = File(path);
    if (!await f.exists()) {
      _toast('الملف غير موجود في هذا المسار');
      return;
    }
    final bytes = await f.readAsBytes();
    final name = f.uri.pathSegments.last;
    _send(WaslProtocol.cmdFileMeta, {'name': name, 'size': bytes.length});
    _net.sendFrame(WaslProtocol.frameFileToPhone, bytes);
    _toast('تم إرسال "$name" إلى الهاتف');
  }

  void _openCommandPalette() {
    final items = <({String title, IconData icon, VoidCallback run})>[
      (title: 'التقاط لقطة صامتة لشاشة الهاتف', icon: Icons.screenshot_rounded, run: () => _send(WaslProtocol.cmdPhoneScreenshot, {'silent': true})),
      (title: 'فتح شاشة قفل الهاتف بالرمز المحفوظ', icon: Icons.lock_open_rounded, run: _quickUnlockWithSaved),
      (title: 'قفل شاشة الهاتف فوراً', icon: Icons.lock_rounded, run: () => _send(WaslProtocol.cmdPhoneGlobalAction, {'action': 'lock_screen'})),
      (title: 'تلقائي: وضع النوم الشامل للهاتف', icon: Icons.bedtime_rounded, run: () => _send(WaslProtocol.cmdPhoneRunMacro, {'macro': 'sleep'})),
      (title: 'تلقائي: البحث الفوري عن الهاتف (صوت + فلاش)', icon: Icons.radar_rounded, run: () => _send(WaslProtocol.cmdPhoneRunMacro, {'macro': 'find_phone'})),
      (title: 'تلقائي: استعادة الهاتف بلطف (رسالة + مؤقت)', icon: Icons.volunteer_activism_rounded, run: () => _send(WaslProtocol.cmdPhoneRunMacro, {'macro': 'need_phone'})),
      (title: 'تلقائي: وضع الدراسة والتركيز (45 د)', icon: Icons.school_rounded, run: () => _send(WaslProtocol.cmdPhoneRunMacro, {'macro': 'study'})),
      (title: 'تبديل إنذار الحركة واللمس (Anti-Touch)', icon: Icons.sensors_rounded, run: _toggleMotionAlarm),
      (title: 'تحديث الفحص العميق للجهاز', icon: Icons.monitor_heart_rounded, run: () => _send(WaslProtocol.cmdDeepDiagnostics)),
      (title: 'سحب حافظة الهاتف للكمبيوتر', icon: Icons.content_paste_go_rounded, run: () => _send(WaslProtocol.cmdPhonePullClipboard)),
    ];
    String query = '';
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final filtered = items.where((i) => i.title.contains(query)).toList();
          return Dialog(
            backgroundColor: WaslTheme.bgElevated,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            child: SizedBox(
              width: 480,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: 'ابحث عن أي أمر سريع... (Ctrl+K)',
                        prefixIcon: Icon(Icons.search_rounded),
                      ),
                      onChanged: (v) => setS(() => query = v.trim()),
                    ),
                    const SizedBox(height: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 340),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        itemBuilder: (_, i) {
                          final it = filtered[i];
                          return ListTile(
                            leading: Icon(it.icon, color: WaslTheme.paletteOf(widget.config.accentKey).primary),
                            title: Text(it.title, style: const TextStyle(fontSize: 13.5)),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            onTap: () {
                              Navigator.pop(ctx);
                              it.run();
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _quickUnlockWithSaved() {
    final pin = widget.config.savedUnlockPin?.trim() ?? '';
    final pat = widget.config.savedUnlockPattern?.trim() ?? '';
    if (pin.isNotEmpty) {
      _send(WaslProtocol.cmdPhoneUnlockPin, {'pin': pin});
      _toast('جاري إيقاظ الهاتف وإدخال رمز القفل تلقائياً...');
    } else if (pat.isNotEmpty) {
      final nodes = pat.split(RegExp(r'[^0-9]+')).where((e) => e.isNotEmpty).map(int.parse).toList();
      _send(WaslProtocol.cmdPhoneUnlockPattern, {'pattern': nodes});
      _toast('جاري إيقاظ الهاتف ورسم النمط تلقائياً...');
    } else {
      setState(() => _tab = 1);
      _toast('أدخل رمز PIN أو النمط في قسم فتح شاشة القفل أولاً');
    }
  }

  void _toggleMotionAlarm() {
    final next = !_motionAlarmOn;
    setState(() => _motionAlarmOn = next);
    _send(WaslProtocol.cmdPhoneMotionAlarm, {'enabled': next, 'siren': true, 'sensitivity': 2.5});
    _toast(next ? 'تم تفعيل إنذار الحركة واللمس على الهاتف' : 'تم إيقاف إنذار الحركة');
  }

  @override
  void dispose() {
    _rippleTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    for (final c in [
      _ipCtrl, _pinCtrl, _msgTitleCtrl, _msgBodyCtrl, _ttsCtrl,
      _fakeCallerCtrl, _inputTextCtrl, _clipCtrl, _unlockPinCtrl,
      _unlockPatternCtrl, _sendFilePathCtrl, _alarmLabelCtrl,
    ]) {
      c.dispose();
    }
    _net.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = WaslTheme.paletteOf(widget.config.accentKey);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () => setState(() => _tab = 0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () => setState(() => _tab = 1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () => setState(() => _tab = 2),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true): () => setState(() => _tab = 3),
        const SingleActivator(LogicalKeyboardKey.digit5, control: true): () => setState(() => _tab = 4),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _openCommandPalette,
        const SingleActivator(LogicalKeyboardKey.keyL, control: true): () => _send(WaslProtocol.cmdPhoneGlobalAction, {'action': 'lock_screen'}),
        const SingleActivator(LogicalKeyboardKey.keyU, control: true): _quickUnlockWithSaved,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () => _send(WaslProtocol.cmdPhoneScreenshot, {'silent': true}),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => _send(WaslProtocol.cmdPhoneRunMacro, {'macro': 'find_phone'}),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: InfinityAuroraBackdrop(
            palette: pal,
            liteMode: widget.config.liteMode,
            child: Row(
              children: [
                _buildSideRail(pal),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: Column(
                      children: [
                        _buildTopStatusBar(pal),
                        const SizedBox(height: 12),
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 240),
                            switchInCurve: Curves.easeOutCubic,
                            child: KeyedSubtree(
                              key: ValueKey(_tab),
                              child: _buildActiveTab(pal),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSideRail(WaslPalette pal) {
    final navItems = [
      (icon: Icons.phonelink_rounded, label: 'الشاشة والتحكم'),
      (icon: Icons.auto_awesome_rounded, label: 'التلقائي والقفل'),
      (icon: Icons.monitor_heart_rounded, label: 'الفحص والمؤقت'),
      (icon: Icons.notifications_active_rounded, label: 'التنبيهات والصوت'),
      (icon: Icons.folder_special_rounded, label: 'الملفات والتصميم'),
    ];
    return Container(
      width: 215,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.28),
        border: Border(left: BorderSide(color: Colors.white.withOpacity(0.08))),
      ),
      child: Column(
        children: [
          Row(
            children: [
              WaslAppBadge(size: 42, glowColor: pal.primary),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('وصل لينك', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    Text('Infinity v5.0', style: TextStyle(color: WaslTheme.textMuted, fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          ...List.generate(navItems.length, (i) {
            final selected = _tab == i;
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() => _tab = i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: selected ? pal.primary.withOpacity(0.18) : Colors.transparent,
                    border: Border.all(
                      color: selected ? pal.primary.withOpacity(0.45) : Colors.transparent,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(navItems[i].icon, size: 20, color: selected ? pal.primary : WaslTheme.textMuted),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          navItems[i].label,
                          style: TextStyle(
                            color: selected ? WaslTheme.textPrimary : WaslTheme.textMuted,
                            fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
          const Spacer(),
          InfinityTapButton(
            icon: Icons.search_rounded,
            label: 'الأوامر السريعة',
            subtitle: 'Ctrl + K',
            color: pal.secondary,
            compact: true,
            onTap: _openCommandPalette,
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: (_connected ? WaslTheme.success : WaslTheme.warning).withOpacity(0.10),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: (_connected ? WaslTheme.success : WaslTheme.warning).withOpacity(0.35),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  _connected ? Icons.wifi_tethering_rounded : Icons.wifi_tethering_off_rounded,
                  color: _connected ? WaslTheme.success : WaslTheme.warning,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _connected ? 'متصل دائم (${_latency}ms)' : 'بانتظار الهاتف...',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopStatusBar(WaslPalette pal) {
    final bat = _diag['battery'];
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      radius: 16,
      glassIntensity: widget.config.glassIntensity,
      liteMode: widget.config.liteMode,
      child: Row(
        children: [
          Icon(Icons.devices_rounded, color: pal.primary, size: 18),
          const SizedBox(width: 8),
          Text(
            _connected ? 'الهاتف المتصل: ${_net.peerName}' : 'ربط محلي دائم (بدون إنترنت)',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
          ),
          if (bat != null) ...[
            const SizedBox(width: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: WaslTheme.success.withOpacity(0.14),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text('🔋 $bat%  •  ${_diag['tempC'] ?? '--'}°C', style: const TextStyle(fontSize: 11.5)),
            ),
          ],
          if (_timerRemainingSec > 0) ...[
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: WaslTheme.warning.withOpacity(0.18),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '⏱ ${_timerRemainingSec ~/ 60}:${(_timerRemainingSec % 60).toString().padLeft(2, '0')} $_timerLabel',
                style: const TextStyle(fontSize: 11.5, color: WaslTheme.warning, fontWeight: FontWeight.bold),
              ),
            ),
          ],
          const Spacer(),
          InfinityTapButton(
            icon: Icons.lock_open_rounded,
            label: 'فتح القفل',
            color: pal.primary,
            compact: true,
            onTap: _quickUnlockWithSaved,
          ),
          const SizedBox(width: 8),
          InfinityTapButton(
            icon: Icons.screenshot_rounded,
            label: 'لقطة صامتة',
            color: pal.secondary,
            compact: true,
            onTap: () => _send(WaslProtocol.cmdPhoneScreenshot, {'silent': true}),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveTab(WaslPalette pal) {
    switch (_tab) {
      case 0:
        return _buildLiveControlTab(pal);
      case 1:
        return _buildAutoPilotAndUnlockTab(pal);
      case 2:
        return _buildDiagnosticsAndTimersTab(pal);
      case 3:
        return _buildAlertsAndAudioTab(pal);
      default:
        return _buildFilesAndDesignTab(pal);
    }
  }

  // =========================================================================
  // TAB 0: الشاشة والتحكم السلس (مقفل التمرير تماماً — Zero Scroll Conflict!)
  // =========================================================================
  Widget _buildLiveControlTab(WaslPalette pal) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // شاشة الهاتف التفاعلية الثابتة (لا تتحرك الصفحة أبداً عند السحب)
        Expanded(
          flex: 6,
          child: GlassCard(
            padding: const EdgeInsets.all(12),
            glassIntensity: widget.config.glassIntensity,
            liteMode: widget.config.liteMode,
            child: Column(
              children: [
                Row(
                  children: [
                    SectionHeader(
                      icon: Icons.touch_app_rounded,
                      title: 'التحكم السلس بالشاشة (سحب ولمس مباشر بدون تحرك الصفحة)',
                      color: pal.primary,
                    ),
                    const SizedBox(width: 8),
                    InfinityTapButton(
                      icon: _streaming ? Icons.stop_circle_rounded : Icons.play_circle_fill_rounded,
                      label: _streaming ? 'إيقاف البث' : 'بث حي',
                      color: _streaming ? WaslTheme.danger : WaslTheme.success,
                      compact: true,
                      active: _streaming,
                      onTap: () {
                        setState(() => _streaming = !_streaming);
                        if (_streaming) {
                          _send(WaslProtocol.cmdPhoneStreamStart, {'fps': 6, 'quality': 50, 'maxWidth': 540});
                        } else {
                          _send(WaslProtocol.cmdPhoneStreamStop);
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 9 / 19.5,
                      child: LayoutBuilder(
                        builder: (context, box) {
                          return Listener(
                            onPointerSignal: (sig) {
                              if (sig is PointerScrollEvent) {
                                final down = sig.scrollDelta.dy > 0;
                                _send(WaslProtocol.cmdPhoneSwipe, {
                                  'x1': 0.5,
                                  'y1': down ? 0.72 : 0.28,
                                  'x2': 0.5,
                                  'y2': down ? 0.28 : 0.72,
                                  'durationMs': 240,
                                });
                              }
                            },
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapUp: (d) {
                                final nx = (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0);
                                final ny = (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0);
                                _showRipple(d.localPosition);
                                _send(WaslProtocol.cmdPhoneTap, {'x': nx, 'y': ny});
                              },
                              onLongPressStart: (d) {
                                final nx = (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0);
                                final ny = (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0);
                                _showRipple(d.localPosition);
                                _send(WaslProtocol.cmdPhoneLongPress, {'x': nx, 'y': ny});
                              },
                              onPanStart: (d) {
                                _dragNormPoints.clear();
                                _dragNormPoints.add(Offset(
                                  (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
                                  (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
                                ));
                              },
                              onPanUpdate: (d) {
                                final pt = Offset(
                                  (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
                                  (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
                                );
                                if (_dragNormPoints.isEmpty ||
                                    (_dragNormPoints.last - pt).distance > 0.015) {
                                  setState(() => _dragNormPoints.add(pt));
                                }
                              },
                              onPanEnd: (_) {
                                if (_dragNormPoints.length >= 2) {
                                  final pts = _dragNormPoints
                                      .map((p) => {'x': p.dx, 'y': p.dy})
                                      .toList();
                                  _send(WaslProtocol.cmdPhoneSmoothPath, {
                                    'points': pts,
                                    'durationMs': (pts.length * 16).clamp(160, 650),
                                  });
                                }
                                setState(() => _dragNormPoints.clear());
                              },
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.black.withOpacity(0.55),
                                  borderRadius: BorderRadius.circular(24),
                                  border: Border.all(color: pal.primary.withOpacity(0.45), width: 1.5),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (_phoneFrame != null)
                                      Image.memory(_phoneFrame!, fit: BoxFit.fill, gaplessPlayback: true)
                                    else
                                      Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Icon(Icons.smartphone_rounded, size: 48, color: pal.primary.withOpacity(0.5)),
                                          const SizedBox(height: 10),
                                          const Text('اضغط "لقطة صامتة" أو "بث حي"',
                                              style: TextStyle(color: WaslTheme.textMuted, fontSize: 12.5)),
                                          const Text('اسحب أو انقر هنا للتحكم المباشر السلس',
                                              style: TextStyle(color: WaslTheme.textMuted, fontSize: 11)),
                                        ],
                                      ),
                                    if (_lastRipple != null)
                                      Positioned(
                                        left: _lastRipple!.dx - 18,
                                        top: _lastRipple!.dy - 18,
                                        child: Container(
                                          width: 36,
                                          height: 36,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: pal.primary.withOpacity(0.28),
                                            border: Border.all(color: pal.primary, width: 2),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 14),
        // شريط التحكم المنظم الجانبي
        Expanded(
          flex: 5,
          child: SingleChildScrollView(
            child: Column(
              children: [
                GlassCard(
                  glassIntensity: widget.config.glassIntensity,
                  liteMode: widget.config.liteMode,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SectionHeader(icon: Icons.gamepad_rounded, title: 'أزرار النظام السريعة', color: pal.primary),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          InfinityTapButton(icon: Icons.arrow_back_rounded, label: 'رجوع', color: pal.primary, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneGlobalAction, {'action': 'back'})),
                          InfinityTapButton(icon: Icons.home_rounded, label: 'الرئيسية', color: pal.primary, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneGlobalAction, {'action': 'home'})),
                          InfinityTapButton(icon: Icons.apps_rounded, label: 'التطبيقات', color: pal.primary, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneGlobalAction, {'action': 'recents'})),
                          InfinityTapButton(icon: Icons.notifications_rounded, label: 'الإشعارات', color: pal.secondary, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneGlobalAction, {'action': 'notifications'})),
                          InfinityTapButton(icon: Icons.view_agenda_rounded, label: 'تقسيم الشاشة', color: pal.secondary, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneGlobalAction, {'action': 'split_screen'})),
                          InfinityTapButton(icon: Icons.wb_sunny_rounded, label: 'إيقاظ الشاشة', color: WaslTheme.warning, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneWake, {'swipeUp': true})),
                          InfinityTapButton(icon: Icons.lock_rounded, label: 'قفل الشاشة', color: WaslTheme.danger, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneGlobalAction, {'action': 'lock_screen'})),
                        ],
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
                      SectionHeader(icon: Icons.keyboard_rounded, title: 'الكتابة المباشرة داخل الهاتف', color: pal.secondary),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _inputTextCtrl,
                              decoration: const InputDecoration(hintText: 'اكتب نصاً لإرساله فوراً لحقل الكتابة في الهاتف...'),
                              onSubmitted: (v) {
                                if (v.isNotEmpty) {
                                  _send(WaslProtocol.cmdPhoneInputText, {'text': v});
                                  _inputTextCtrl.clear();
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          InfinityTapButton(
                            icon: Icons.send_rounded,
                            label: 'إرسال',
                            color: pal.primary,
                            compact: true,
                            onTap: () {
                              if (_inputTextCtrl.text.isNotEmpty) {
                                _send(WaslProtocol.cmdPhoneInputText, {'text': _inputTextCtrl.text});
                                _inputTextCtrl.clear();
                              }
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _buildPairingCard(pal),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // =========================================================================
  // TAB 1: الأوامر التلقائية (Auto-Pilot) + فتح شاشة القفل (PIN / Pattern)
  // =========================================================================
  Widget _buildAutoPilotAndUnlockTab(WaslPalette pal) {
    final filteredApps = _apps.where((a) => (a['name'] ?? '').toLowerCase().contains(_appSearch.toLowerCase())).toList();
    return SingleChildScrollView(
      child: Column(
        children: [
          GlassCard(
            glassIntensity: widget.config.glassIntensity,
            liteMode: widget.config.liteMode,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(icon: Icons.auto_awesome_rounded, title: 'أزرار التحكم التلقائي (ضغطة واحدة تنفّذ كل شيء)', color: pal.primary),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    InfinityTapButton(icon: Icons.bedtime_rounded, label: 'وضع النوم الشامل', subtitle: 'كتم + إيقاف الموسيقى + قفل', color: const Color(0xFF818CF8), onTap: () => _send(WaslProtocol.cmdPhoneRunMacro, {'macro': 'sleep'})),
                    InfinityTapButton(icon: Icons.school_rounded, label: 'وضع الدراسة والتركيز', subtitle: 'صامت + مؤقت 45 د + تذكير', color: WaslTheme.success, onTap: () => _send(WaslProtocol.cmdPhoneRunMacro, {'macro': 'study'})),
                    InfinityTapButton(icon: Icons.volunteer_activism_rounded, label: 'استعادة الهاتف بلطف', subtitle: 'رسالة كاملة + مؤقت 3 د', color: WaslTheme.warning, onTap: () => _send(WaslProtocol.cmdPhoneRunMacro, {'macro': 'need_phone'})),
                    InfinityTapButton(icon: Icons.radar_rounded, label: 'البحث عن الهاتف الضائع', subtitle: 'صفارة + فلاش SOS + اهتزاز', color: WaslTheme.danger, onTap: () => _send(WaslProtocol.cmdPhoneRunMacro, {'macro': 'find_phone'})),
                    InfinityTapButton(icon: Icons.sensors_rounded, label: _motionAlarmOn ? 'إنذار الحركة: مُفعّل' : 'إنذار اللمس والحركة', subtitle: 'ينبّهك فوراً لو تحرّك الهاتف', color: _motionAlarmOn ? WaslTheme.danger : pal.primary, active: _motionAlarmOn, onTap: _toggleMotionAlarm),
                  ],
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
                SectionHeader(icon: Icons.lock_open_rounded, title: 'فتح الهاتف مع شاشة القفل تلقائياً (رمز PIN أو نمط)', color: pal.secondary),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _unlockPinCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: 'رمز قفل الشاشة (PIN)', hintText: 'مثال: 1234'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    InfinityTapButton(
                      icon: Icons.password_rounded,
                      label: 'فتح بالرمز الآن',
                      color: pal.primary,
                      onTap: () {
                        final pin = _unlockPinCtrl.text.trim();
                        if (pin.isEmpty) return;
                        _send(WaslProtocol.cmdPhoneUnlockPin, {'pin': pin});
                        _toast('جاري إيقاظ الهاتف وإدخال الرمز...');
                      },
                    ),
                    const SizedBox(width: 8),
                    InfinityTapButton(
                      icon: Icons.save_rounded,
                      label: 'حفظ للفتح السريع',
                      color: WaslTheme.success,
                      compact: true,
                      onTap: () async {
                        widget.config.savedUnlockPin = _unlockPinCtrl.text.trim();
                        await widget.config.save();
                        _toast('تم حفظ رمز القفل محلياً للفتح بضغطة واحدة (Ctrl+U)');
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _unlockPatternCtrl,
                        decoration: const InputDecoration(
                          labelText: 'أو نمط القفل (أرقام النقاط 1 إلى 9)',
                          hintText: 'مثال: 1-2-3-6-9',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    InfinityTapButton(
                      icon: Icons.pattern_rounded,
                      label: 'فتح بالنمط',
                      color: pal.secondary,
                      onTap: () {
                        final nodes = _unlockPatternCtrl.text
                            .split(RegExp(r'[^0-9]+'))
                            .where((e) => e.isNotEmpty)
                            .map(int.parse)
                            .toList();
                        if (nodes.length < 2) return;
                        widget.config.savedUnlockPattern = _unlockPatternCtrl.text.trim();
                        widget.config.save();
                        _send(WaslProtocol.cmdPhoneUnlockPattern, {'pattern': nodes});
                        _toast('جاري إيقاظ الهاتف ورسم النمط...');
                      },
                    ),
                  ],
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
                SectionHeader(
                  icon: Icons.apps_outage_rounded,
                  title: 'التطبيقات المثبتة وحارس التركيز',
                  color: pal.primary,
                  trailing: InfinityTapButton(
                    icon: Icons.refresh_rounded,
                    label: 'جلب التطبيقات',
                    color: pal.primary,
                    compact: true,
                    onTap: () => _send(WaslProtocol.cmdPhoneListApps),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  decoration: const InputDecoration(hintText: 'ابحث عن تطبيق لفتحه أو قفل التركيز عليه...', prefixIcon: Icon(Icons.search_rounded)),
                  onChanged: (v) => setState(() => _appSearch = v),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: filteredApps.take(24).map((a) {
                    return ActionChip(
                      label: Text(a['name'] ?? ''),
                      avatar: const Icon(Icons.open_in_new_rounded, size: 16),
                      onPressed: () => _send(WaslProtocol.cmdPhoneLaunchApp, {'package': a['package']}),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 2: الفحص العميق (Radial Bento Gauges) + المؤقتات والمنبه
  // =========================================================================
  Widget _buildDiagnosticsAndTimersTab(WaslPalette pal) {
    final bat = (_diag['battery'] as num?)?.toDouble() ?? 0;
    final ramUsed = (_diag['ramUsedMb'] as num?)?.toDouble() ?? 0;
    final ramTotal = (_diag['ramTotalMb'] as num?)?.toDouble() ?? 1;
    final wifi = (_diag['wifiPct'] as num?)?.toDouble() ?? 0;
    final stFree = double.tryParse('${_diag['storageFreeGb'] ?? '0'}') ?? 0;
    final stTotal = double.tryParse('${_diag['storageTotalGb'] ?? '1'}') ?? 1;

    return SingleChildScrollView(
      child: Column(
        children: [
          GlassCard(
            glassIntensity: widget.config.glassIntensity,
            liteMode: widget.config.liteMode,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(
                  icon: Icons.monitor_heart_rounded,
                  title: 'لوحة الفحص العميق الحية للهاتف',
                  color: pal.primary,
                  trailing: InfinityTapButton(
                    icon: Icons.refresh_rounded,
                    label: 'فحص الآن',
                    color: pal.primary,
                    compact: true,
                    onTap: () => _send(WaslProtocol.cmdDeepDiagnostics),
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    RadialMetricGauge(label: 'البطارية (${_diag['tempC'] ?? '--'}°C)', valueText: '${bat.toInt()}%', progress: bat / 100, color: WaslTheme.success, icon: Icons.battery_charging_full_rounded),
                    RadialMetricGauge(label: 'الرام (${ramUsed.toInt()}/${ramTotal.toInt()}MB)', valueText: '${((ramUsed / ramTotal) * 100).toInt()}%', progress: ramUsed / ramTotal, color: pal.primary, icon: Icons.memory_rounded),
                    RadialMetricGauge(label: 'التخزين المتاح (${stFree.toStringAsFixed(1)}GB)', valueText: '${((stFree / stTotal) * 100).toInt()}%', progress: stFree / stTotal, color: pal.secondary, icon: Icons.storage_rounded),
                    RadialMetricGauge(label: 'إشارة الواي فاي', valueText: '${wifi.toInt()}%', progress: wifi / 100, color: WaslTheme.warning, icon: Icons.wifi_rounded),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Icon(Icons.brightness_6_rounded, size: 18, color: WaslTheme.warning),
                    const SizedBox(width: 8),
                    Text('سطوع الشاشة: $_brightness%'),
                    Expanded(
                      child: Slider(
                        value: _brightness.toDouble(),
                        min: 5,
                        max: 100,
                        onChanged: (v) => setState(() => _brightness = v.toInt()),
                        onChangeEnd: (v) => _send(WaslProtocol.cmdPhoneBrightness, {'percent': v.toInt()}),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: GlassCard(
                  glassIntensity: widget.config.glassIntensity,
                  liteMode: widget.config.liteMode,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SectionHeader(icon: Icons.timer_rounded, title: 'المؤقت الذكي للهاتف', color: WaslTheme.warning),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Text('المدة: $_timerMinutes دقيقة'),
                          Expanded(
                            child: Slider(
                              value: _timerMinutes.toDouble(),
                              min: 1,
                              max: 120,
                              onChanged: (v) => setState(() => _timerMinutes = v.toInt()),
                            ),
                          ),
                        ],
                      ),
                      DropdownButtonFormField<String>(
                        value: _timerAction,
                        decoration: const InputDecoration(labelText: 'الإجراء التلقائي عند الانتهاء'),
                        items: const [
                          DropdownMenuItem(value: 'lock_screen', child: Text('قفل شاشة الهاتف تلقائياً')),
                          DropdownMenuItem(value: 'home_notify', child: Text('العودة للرئيسية + رسالة لطيفة')),
                          DropdownMenuItem(value: 'speak', child: Text('تنبيه صوتي ناطق')),
                          DropdownMenuItem(value: 'ring', child: Text('تشغيل جرس تنبيه')),
                        ],
                        onChanged: (v) => setState(() => _timerAction = v ?? 'lock_screen'),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          InfinityTapButton(
                            icon: Icons.play_arrow_rounded,
                            label: 'بدء المؤقت',
                            color: WaslTheme.warning,
                            onTap: () => _send(WaslProtocol.cmdPhoneSetTimer, {
                              'minutes': _timerMinutes,
                              'action': _timerAction,
                              'label': 'انتهى الوقت',
                            }),
                          ),
                          const SizedBox(width: 8),
                          InfinityTapButton(
                            icon: Icons.cancel_rounded,
                            label: 'إلغاء',
                            color: WaslTheme.danger,
                            compact: true,
                            onTap: () => _send(WaslProtocol.cmdPhoneCancelTimer),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GlassCard(
                  glassIntensity: widget.config.glassIntensity,
                  liteMode: widget.config.liteMode,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SectionHeader(icon: Icons.alarm_add_rounded, title: 'ضبط منبه النظام عن بُعد', color: pal.secondary),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              value: _alarmHour,
                              decoration: const InputDecoration(labelText: 'الساعة'),
                              items: List.generate(24, (h) => DropdownMenuItem(value: h, child: Text('${h.toString().padLeft(2, '0')}:00'))),
                              onChanged: (v) => setState(() => _alarmHour = v ?? 7),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              value: _alarmMinute,
                              decoration: const InputDecoration(labelText: 'الدقيقة'),
                              items: [0, 5, 10, 15, 20, 30, 45].map((m) => DropdownMenuItem(value: m, child: Text(m.toString().padLeft(2, '0')))).toList(),
                              onChanged: (v) => setState(() => _alarmMinute = v ?? 0),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(controller: _alarmLabelCtrl, decoration: const InputDecoration(labelText: 'عنوان المنبه')),
                      const SizedBox(height: 10),
                      InfinityTapButton(
                        icon: Icons.alarm_on_rounded,
                        label: 'تعيين المنبه على الهاتف',
                        color: pal.secondary,
                        onTap: () => _send(WaslProtocol.cmdPhoneSetAlarm, {
                          'hour': _alarmHour,
                          'minute': _alarmMinute,
                          'label': _alarmLabelCtrl.text.trim(),
                        }),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 3: التنبيهات، المكالمة الوهمية، الصوت، والموسيقى
  // =========================================================================
  Widget _buildAlertsAndAudioTab(WaslPalette pal) {
    return SingleChildScrollView(
      child: Column(
        children: [
          GlassCard(
            glassIntensity: widget.config.glassIntensity,
            liteMode: widget.config.liteMode,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(icon: Icons.campaign_rounded, title: 'إرسال رسالة أو لافتة ملء الشاشة (مع تأكيد القراءة)', color: pal.primary),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _msgTitleCtrl, decoration: const InputDecoration(labelText: 'العنوان'))),
                    const SizedBox(width: 10),
                    Expanded(flex: 2, child: TextField(controller: _msgBodyCtrl, decoration: const InputDecoration(labelText: 'نص الرسالة للهاتف'))),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    InfinityTapButton(icon: Icons.fullscreen_rounded, label: 'لافتة ملء الشاشة', color: pal.primary, onTap: () => _send(WaslProtocol.cmdPhoneFullBanner, {'title': _msgTitleCtrl.text, 'body': _msgBodyCtrl.text, 'sound': true})),
                    InfinityTapButton(icon: Icons.notifications_rounded, label: 'إشعار صامت', color: pal.secondary, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneNotify, {'title': _msgTitleCtrl.text, 'body': _msgBodyCtrl.text, 'urgent': false})),
                    InfinityTapButton(icon: Icons.sticky_note_2_rounded, label: 'ملاحظة عائمة', color: WaslTheme.warning, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneFloatingNote, {'text': _msgBodyCtrl.text})),
                    ...widget.config.quickMessages.map((qm) => ActionChip(label: Text(qm), onPressed: () => _msgBodyCtrl.text = qm)),
                  ],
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
                SectionHeader(icon: Icons.graphic_eq_rounded, title: 'الأدوات الصاخبة والصامتة والمكالمة الوهمية', color: WaslTheme.danger),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _fakeCallerCtrl, decoration: const InputDecoration(labelText: 'اسم المتصل الوهمي'))),
                    const SizedBox(width: 8),
                    InfinityTapButton(icon: Icons.call_rounded, label: 'مكالمة وهمية', color: WaslTheme.success, onTap: () => _send(WaslProtocol.cmdPhoneFakeCall, {'caller': _fakeCallerCtrl.text})),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: _ttsCtrl, decoration: const InputDecoration(labelText: 'نص ينطقه الهاتف بصوت عالٍ'))),
                    const SizedBox(width: 8),
                    InfinityTapButton(icon: Icons.record_voice_over_rounded, label: 'نطق صوتي', color: pal.primary, onTap: () => _send(WaslProtocol.cmdPhoneSpeakTts, {'text': _ttsCtrl.text, 'loud': true})),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    InfinityTapButton(icon: Icons.volume_up_rounded, label: 'تشغيل الصفارة', color: WaslTheme.danger, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneRingAlert, {'play': true})),
                    InfinityTapButton(icon: Icons.volume_off_rounded, label: 'إيقاف الصفارة', color: WaslTheme.textMuted, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneRingAlert, {'play': false})),
                    InfinityTapButton(icon: Icons.flashlight_on_rounded, label: 'فلاش SOS', color: WaslTheme.warning, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneTorchStrobe, {'cycles': 8})),
                    InfinityTapButton(icon: Icons.vibration_rounded, label: 'اهتزاز نبض', color: pal.secondary, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneVibrate, {'pattern': 'heartbeat'})),
                    InfinityTapButton(icon: Icons.notifications_off_rounded, label: 'وضع صامت', color: pal.primary, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneRingerMode, {'mode': 'silent'})),
                    InfinityTapButton(icon: Icons.notifications_active_rounded, label: 'وضع عام', color: WaslTheme.success, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneRingerMode, {'mode': 'normal'})),
                  ],
                ),
                const SizedBox(height: 12),
                _volRow('صوت الوسائط', _volMusic, (v) => setState(() => _volMusic = v), (v) => _send(WaslProtocol.cmdPhoneSetChannelVolume, {'channel': 'music', 'percent': v})),
                _volRow('صوت الرنين', _volRing, (v) => setState(() => _volRing = v), (v) => _send(WaslProtocol.cmdPhoneSetChannelVolume, {'channel': 'ring', 'percent': v})),
                _volRow('صوت المنبه', _volAlarm, (v) => setState(() => _volAlarm = v), (v) => _send(WaslProtocol.cmdPhoneSetChannelVolume, {'channel': 'alarm', 'percent': v})),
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
                SectionHeader(
                  icon: Icons.music_note_rounded,
                  title: 'مشغل موسيقى الهاتف عن بُعد',
                  color: pal.secondary,
                  trailing: InfinityTapButton(icon: Icons.refresh_rounded, label: 'جلب الصوتيات', color: pal.secondary, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneListAudio)),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _tracks.take(12).map((t) => ActionChip(
                    avatar: const Icon(Icons.play_arrow_rounded, size: 16),
                    label: Text(t['title']?.toString() ?? ''),
                    onPressed: () => _send(WaslProtocol.cmdPhoneAudioControl, {'action': 'play', 'path': t['path'], 'title': t['title']}),
                  )).toList(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _volRow(String label, int val, ValueChanged<int> onSlide, ValueChanged<int> onDone) {
    return Row(
      children: [
        SizedBox(width: 95, child: Text('$label: $val%', style: const TextStyle(fontSize: 12.5))),
        Expanded(
          child: Slider(
            value: val.toDouble(),
            min: 0,
            max: 100,
            onChanged: (v) => onSlide(v.toInt()),
            onChangeEnd: (v) => onDone(v.toInt()),
          ),
        ),
      ],
    );
  }

  // =========================================================================
  // TAB 4: الملفات، الحافظة، واستوديو التصميم والأنميشن
  // =========================================================================
  Widget _buildFilesAndDesignTab(WaslPalette pal) {
    return SingleChildScrollView(
      child: Column(
        children: [
          GlassCard(
            glassIntensity: widget.config.glassIntensity,
            liteMode: widget.config.liteMode,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(
                  icon: Icons.folder_copy_rounded,
                  title: 'مدير الملفات المرتب بين الجهازين',
                  color: pal.primary,
                  trailing: InfinityTapButton(
                    icon: Icons.refresh_rounded,
                    label: 'تحديث الملفات',
                    color: pal.primary,
                    compact: true,
                    onTap: () => _send(WaslProtocol.cmdPhoneListFiles, {'category': _fileCategory}),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _sendFilePathCtrl, decoration: const InputDecoration(hintText: 'مسار ملف من الكمبيوتر لإرساله للهاتف...'))),
                    const SizedBox(width: 8),
                    InfinityTapButton(icon: Icons.upload_file_rounded, label: 'إرسال للهاتف', color: WaslTheme.success, onTap: _sendFileFromPc),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final c in [('all', 'الكل'), ('images', 'صور'), ('audio', 'صوتيات'), ('docs', 'مستندات')])
                      ChoiceChip(
                        label: Text(c.$2),
                        selected: _fileCategory == c.$1,
                        onSelected: (_) {
                          setState(() => _fileCategory = c.$1);
                          _send(WaslProtocol.cmdPhoneListFiles, {'category': c.$1});
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ..._files.take(10).map((f) => ListTile(
                      dense: true,
                      leading: Icon(Icons.insert_drive_file_rounded, color: pal.primary),
                      title: Text(f['name']?.toString() ?? ''),
                      trailing: IconButton(
                        icon: const Icon(Icons.download_rounded),
                        tooltip: 'تنزيل للكمبيوتر',
                        onPressed: () => _send(WaslProtocol.cmdPhonePullFile, {'path': f['path'], 'name': f['name']}),
                      ),
                    )),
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
                SectionHeader(icon: Icons.content_paste_rounded, title: 'مزامنة الحافظة (نسخ ولصق بين الجهازين)', color: pal.secondary),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _clipCtrl, decoration: const InputDecoration(hintText: 'نص الحافظة...'))),
                    const SizedBox(width: 8),
                    InfinityTapButton(icon: Icons.send_to_mobile_rounded, label: 'إرسال للهاتف', color: pal.primary, compact: true, onTap: () => _send(WaslProtocol.cmdPhoneClipboard, {'text': _clipCtrl.text})),
                    const SizedBox(width: 8),
                    InfinityTapButton(icon: Icons.download_for_offline_rounded, label: 'سحب من الهاتف', color: pal.secondary, compact: true, onTap: () => _send(WaslProtocol.cmdPhonePullClipboard)),
                  ],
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
                SectionHeader(icon: Icons.palette_rounded, title: 'استوديو التصميم والأنميشن والأداء', color: pal.primary),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: WaslTheme.palettes.values.map((p) {
                    final sel = widget.config.accentKey == p.key;
                    return ChoiceChip(
                      label: Text(p.label),
                      selected: sel,
                      selectedColor: p.primary.withOpacity(0.28),
                      avatar: CircleAvatar(backgroundColor: p.primary, radius: 7),
                      onSelected: (_) async {
                        widget.config.accentKey = p.key;
                        await widget.config.save();
                        widget.onConfigChanged();
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  value: widget.config.liteMode,
                  title: const Text('وضع الأداء الخفيف (Lite Mode)'),
                  subtitle: const Text('يوقف الأنميشن الخلفي والزجاج الثقيل لأقصى سرعة على أجهزة 4GB RAM'),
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
      ),
    );
  }

  Widget _buildPairingCard(WaslPalette pal) {
    return GlassCard(
      glassIntensity: widget.config.glassIntensity,
      liteMode: widget.config.liteMode,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(icon: Icons.link_rounded, title: 'الربط المحلي الدائم (Wi-Fi / Hotspot)', color: WaslTheme.success),
          const SizedBox(height: 8),
          if (_devices.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _devices.map((d) => ActionChip(
                avatar: const Icon(Icons.phone_android_rounded, size: 16),
                label: Text('${d.name} (${d.ip})'),
                onPressed: () {
                  _ipCtrl.text = d.ip;
                },
              )).toList(),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: TextField(controller: _ipCtrl, decoration: const InputDecoration(labelText: 'IP الهاتف'))),
              const SizedBox(width: 8),
              SizedBox(width: 120, child: TextField(controller: _pinCtrl, decoration: const InputDecoration(labelText: 'رمز PIN'))),
              const SizedBox(width: 8),
              InfinityTapButton(
                icon: Icons.bolt_rounded,
                label: 'ربط دائم',
                color: WaslTheme.success,
                onTap: () async {
                  final ok = await _net.connectToPeer(ip: _ipCtrl.text.trim(), pin: _pinCtrl.text.trim());
                  _toast(ok ? 'تم الربط الدائم بنجاح ✓' : 'تعذر الربط — تأكد من نفس الشبكة والرمز');
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
