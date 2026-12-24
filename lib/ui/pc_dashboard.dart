import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/auto_updater.dart';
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
  final List<StreamSubscription<dynamic>> _subs = [];

  int _tab = 0; // 0: الأجهزة | 1: الهاتف | 2: التلفاز | 3: الملفات | 4: الإعدادات
  List<DiscoveredDevice> _devices = [];
  List<WaslSession> _peers = [];
  Map<String, dynamic> _diag = {};
  Uint8List? _phoneFrame;
  Uint8List? _tvFrame;
  bool _phoneStreaming = false;
  bool _tvStreaming = false;
  bool _mirrorPcToTv = false;
  Timer? _pcMirrorTimer;
  String? _streamStatusMsg;

  final List<Offset> _dragPts = [];
  String _incomingFile = 'file.bin';

  final TextEditingController _phoneIpCtrl = TextEditingController();
  final TextEditingController _phonePinCtrl = TextEditingController();
  final TextEditingController _tvIpCtrl = TextEditingController();
  final TextEditingController _tvPinCtrl = TextEditingController();
  final TextEditingController _msgCtrl = TextEditingController();
  final TextEditingController _unlockPinCtrl = TextEditingController();
  final TextEditingController _tvTextCtrl = TextEditingController();
  final TextEditingController _filePathCtrl = TextEditingController();
  final TextEditingController _clipCtrl = TextEditingController();
  final TextEditingController _speakCtrl = TextEditingController();
  bool _speakLoud = true;
  bool _checkingUpdate = false;
  UpdateInfo? _updateInfo;

  @override
  void initState() {
    super.initState();
    _phoneIpCtrl.text = widget.config.savedPeers['phone']?['ip'] ?? widget.config.trustedPeerIp ?? '';
    _tvIpCtrl.text = widget.config.savedPeers['tv']?['ip'] ?? '';
    _unlockPinCtrl.text = widget.config.savedUnlockPin ?? '';

    _net = WaslNetworkEngine(config: widget.config, deviceRole: 'pc');
    _net.onCommand = _handleCommand;
    _net.onFrame = _handleFrame;

    _subs.add(_net.discoveredDevices.listen((d) {
      if (mounted) setState(() => _devices = d);
    }));
    _subs.add(_net.connectedPeersStream.listen((p) {
      if (mounted) setState(() => _peers = p);
      if (_net.isRoleConnected('phone')) {
        _net.sendToRole('phone', WaslProtocol.cmdDeepDiagnostics);
      }
    }));

    _boot();
  }

  Future<void> _boot() async {
    await _net.startServer();
    await _net.autoConnectSavedPeer();
  }

  Future<void> _handleCommand(Map<String, dynamic> msg, WaslSession session) async {
    final type = msg['type']?.toString() ?? '';
    switch (type) {
      case WaslProtocol.cmdDeepDiagnosticsResponse:
      case WaslProtocol.cmdStatusResponse:
        if (mounted) {
          setState(() => _diag = Map<String, dynamic>.from(msg['data'] as Map? ?? msg));
        }
        break;
      case WaslProtocol.cmdStreamReady:
        final role = msg['role']?.toString() ?? 'phone';
        if (mounted) {
          setState(() {
            _streamStatusMsg = null;
            if (role == 'tv') _tvStreaming = true;
            else _phoneStreaming = true;
          });
        }
        break;
      case WaslProtocol.cmdStreamError:
        final reason = msg['reason']?.toString() ?? 'تعذر بدء البث';
        final role = msg['role']?.toString() ?? 'phone';
        if (mounted) {
          setState(() {
            _streamStatusMsg = reason;
            if (role == 'tv') _tvStreaming = false;
            else _phoneStreaming = false;
          });
        }
        _toast(reason);
        break;
      case WaslProtocol.cmdPhoneClipboardResponse:
        final txt = msg['text']?.toString() ?? '';
        await Clipboard.setData(ClipboardData(text: txt));
        if (mounted) _clipCtrl.text = txt;
        _toast('تم نسخ حافظة الهاتف إلى الكمبيوتر');
        break;
      case WaslProtocol.cmdPhoneBannerAck:
        _toast('تمت قراءة الرسالة ✓');
        break;
      case WaslProtocol.cmdPhoneMotionAlert:
        _toast('تنبيه حركة على الهاتف!');
        break;
      case WaslProtocol.cmdFileMeta:
        _incomingFile = msg['name']?.toString() ?? 'file.bin';
        break;
      // تحكم الهاتف بالكمبيوتر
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
        _win.scrollMouse((msg['delta'] as num?)?.toInt() ?? 0);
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
        await _win.powerAction(msg['action']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcOpenUrl:
        await _win.openUrl(msg['url']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcScreenshot:
        final jpg = await _win.captureScreenJpeg(quality: 50);
        if (jpg != null) session.sendFrame(WaslProtocol.framePcScreenshot, jpg);
        break;
      case WaslProtocol.cmdPcSpeakTts:
        await _win.speakText(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdSilenceAll:
        _win.mediaAction('vol_mute');
        break;
      case WaslProtocol.cmdPcNotify:
        _toast('من الهاتف: ${msg['body'] ?? ''}');
        break;
    }
  }

  void _handleFrame(int kind, Uint8List bytes, WaslSession session) async {
    if (kind == WaslProtocol.framePhoneScreenshot || kind == WaslProtocol.framePhoneLive) {
      if (mounted) setState(() { _phoneFrame = bytes; _streamStatusMsg = null; });
    } else if (kind == WaslProtocol.frameTvScreenshot || kind == WaslProtocol.frameTvLive) {
      if (mounted) setState(() { _tvFrame = bytes; _streamStatusMsg = null; });
    } else if (kind == WaslProtocol.frameFileToPc) {
      final path = await _win.saveFileToPc(_incomingFile, bytes);
      _toast(path != null ? 'تم حفظ الملف: $_incomingFile' : 'تعذر حفظ الملف');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _toPhone(String cmd, [Map<String, dynamic>? data]) {
    if (!_net.sendToRole('phone', cmd, data)) {
      _toast('الهاتف غير متصل — اربطه من قسم الأجهزة');
    }
  }

  void _toTv(String cmd, [Map<String, dynamic>? data]) {
    if (!_net.sendToRole('tv', cmd, data)) {
      _toast('التلفاز غير متصل — اربطه من قسم الأجهزة');
    }
  }

  Future<void> _sendFileTo(String role) async {
    final path = _filePathCtrl.text.trim().replaceAll('"', '');
    if (path.isEmpty) return;
    final f = File(path);
    if (!await f.exists()) {
      _toast('الملف غير موجود');
      return;
    }
    if (!_net.isRoleConnected(role)) {
      _toast(role == 'tv' ? 'التلفاز غير متصل' : 'الهاتف غير متصل');
      return;
    }
    final bytes = await f.readAsBytes();
    final name = f.uri.pathSegments.last;
    _net.sendToRole(role, WaslProtocol.cmdFileMeta, {'name': name, 'size': bytes.length});
    _net.sendFrameToRole(role, WaslProtocol.frameFileToPhone, bytes);
    _toast('تم إرسال "$name" بنجاح ✓');
  }

  void _togglePcMirrorToTv() {
    if (_mirrorPcToTv) {
      _pcMirrorTimer?.cancel();
      _pcMirrorTimer = null;
      setState(() => _mirrorPcToTv = false);
      _net.sendToRole('tv', WaslProtocol.cmdTvMirrorClose);
      _toast('تم إيقاف عرض الكمبيوتر على التلفاز');
      return;
    }
    if (!_net.isRoleConnected('tv')) {
      _toast('اربط التلفاز أولاً من قسم الأجهزة');
      return;
    }
    setState(() => _mirrorPcToTv = true);
    _toast('جاري عرض شاشة الكمبيوتر على التلفاز ✓');
    _pcMirrorTimer = Timer.periodic(const Duration(milliseconds: 550), (_) async {
      if (!_mirrorPcToTv || !_net.isRoleConnected('tv')) {
        _pcMirrorTimer?.cancel();
        if (mounted) setState(() => _mirrorPcToTv = false);
        return;
      }
      final jpg = await _win.captureScreenJpeg(quality: 42);
      if (jpg != null) _net.sendFrameToRole('tv', WaslProtocol.framePcScreenshot, jpg);
    });
  }

  Future<void> _checkUpdates({bool silent = false}) async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    final info = await WaslAutoUpdater.checkLatest();
    if (!mounted) return;
    setState(() {
      _checkingUpdate = false;
      _updateInfo = info;
    });
    if (info == null) {
      if (!silent) _toast('تعذر الاتصال بـ GitHub (تأكد من الإنترنت)');
    } else if (info.hasUpdate) {
      _toast('يوجد تحديث جديد: ${info.latestVersion}');
    } else if (!silent) {
      _toast('لديك أحدث إصدار (${WaslAutoUpdater.currentVersion}) ✓');
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    for (final c in [_phoneIpCtrl, _phonePinCtrl, _tvIpCtrl, _tvPinCtrl, _msgCtrl, _unlockPinCtrl, _tvTextCtrl, _filePathCtrl, _clipCtrl, _speakCtrl]) {
      c.dispose();
    }
    _pcMirrorTimer?.cancel();
    _net.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = WaslTheme.paletteOf(widget.config.accentKey);
    final nav = [
      (icon: Icons.devices_rounded, label: 'الأجهزة (3)'),
      (icon: Icons.smartphone_rounded, label: 'الهاتف'),
      (icon: Icons.tv_rounded, label: 'التلفاز'),
      (icon: Icons.folder_rounded, label: 'الملفات'),
      (icon: Icons.settings_rounded, label: 'الإعدادات'),
    ];

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () => setState(() => _tab = 0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () => setState(() => _tab = 1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () => setState(() => _tab = 2),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true): () => setState(() => _tab = 3),
        const SingleActivator(LogicalKeyboardKey.digit5, control: true): () => setState(() => _tab = 4),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Row(
            children: [
              // قائمة جانبية نظيفة جداً وبسيطة
              Container(
                width: 196,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                decoration: const BoxDecoration(
                  color: WaslTheme.card,
                  border: Border(left: BorderSide(color: WaslTheme.border)),
                ),
                child: Column(
                  children: [
                    const Row(
                      children: [
                        AppLogoBadge(size: 38),
                        SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('وصل لينك', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                              Text('Home v6.0', style: TextStyle(color: WaslTheme.muted, fontSize: 11)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    ...List.generate(nav.length, (i) {
                      final sel = _tab == i;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: ListTile(
                          dense: true,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          tileColor: sel ? pal.primary.withOpacity(0.16) : null,
                          leading: Icon(nav[i].icon, color: sel ? pal.primary : WaslTheme.muted, size: 20),
                          title: Text(
                            nav[i].label,
                            style: TextStyle(
                              color: sel ? WaslTheme.text : WaslTheme.muted,
                              fontWeight: sel ? FontWeight.bold : FontWeight.w500,
                              fontSize: 13.5,
                            ),
                          ),
                          onTap: () => setState(() => _tab = i),
                        ),
                      );
                    }),
                    const Spacer(),
                    StatusDot(active: _net.isRoleConnected('phone'), label: _net.isRoleConnected('phone') ? 'الهاتف متصل' : 'الهاتف غير متصل'),
                    const SizedBox(height: 6),
                    StatusDot(active: _net.isRoleConnected('tv'), label: _net.isRoleConnected('tv') ? 'التلفاز متصل' : 'التلفاز غير متصل'),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: switch (_tab) {
                    0 => _buildDevicesHub(pal),
                    1 => _buildPhoneControlTab(pal),
                    2 => _buildTvControlTab(pal),
                    3 => _buildFilesTab(pal),
                    _ => _buildSettingsTab(pal),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ======================= TAB 0: مركز الأجهزة الـ 3 =======================
  Widget _buildDevicesHub(WaslPalette pal) {
    final phoneOn = _net.isRoleConnected('phone');
    final tvOn = _net.isRoleConnected('tv');

    return ListView(
      children: [
        Row(
          children: [
            Expanded(
              child: CleanCard(
                borderColor: phoneOn ? WaslTheme.ok.withOpacity(0.5) : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(Icons.smartphone_rounded, color: phoneOn ? WaslTheme.ok : pal.primary, size: 26),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('الهاتف', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
                      StatusDot(active: phoneOn, label: phoneOn ? 'متصل' : 'غير متصل'),
                    ]),
                    const SizedBox(height: 12),
                    TextField(controller: _phoneIpCtrl, decoration: const InputDecoration(labelText: 'IP الهاتف')),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: TextField(controller: _phonePinCtrl, decoration: const InputDecoration(labelText: 'رمز PIN'))),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () async {
                            final ok = await _net.connectToPeer(ip: _phoneIpCtrl.text, pin: _phonePinCtrl.text, roleHint: 'phone');
                            _toast(ok ? 'تم ربط الهاتف دائماً ✓' : 'تعذر الربط — تأكد من IP و PIN');
                          },
                          child: const Text('ربط'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: CleanCard(
                borderColor: tvOn ? WaslTheme.ok.withOpacity(0.5) : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(Icons.tv_rounded, color: tvOn ? WaslTheme.ok : pal.secondary, size: 26),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('التلفاز', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
                      StatusDot(active: tvOn, label: tvOn ? 'متصل' : 'غير متصل'),
                    ]),
                    const SizedBox(height: 12),
                    TextField(controller: _tvIpCtrl, decoration: const InputDecoration(labelText: 'IP التلفاز')),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: TextField(controller: _tvPinCtrl, decoration: const InputDecoration(labelText: 'رمز PIN'))),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () async {
                            final ok = await _net.connectToPeer(ip: _tvIpCtrl.text, pin: _tvPinCtrl.text, roleHint: 'tv');
                            _toast(ok ? 'تم ربط التلفاز دائماً ✓' : 'تعذر الربط — تأكد من IP و PIN');
                          },
                          child: const Text('ربط'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_devices.isNotEmpty) ...[
          const SizedBox(height: 16),
          CleanSectionTitle(icon: Icons.radar_rounded, title: 'الأجهزة المكتشفة تلقائياً على الشبكة', color: pal.primary),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: _devices.map((d) => ActionChip(
              avatar: Icon(d.role == 'tv' ? Icons.tv_rounded : Icons.smartphone_rounded, size: 17),
              label: Text('${d.name} (${d.ip})'),
              onPressed: () {
                if (d.role == 'tv') _tvIpCtrl.text = d.ip;
                else _phoneIpCtrl.text = d.ip;
                _toast('تم تعبئة IP ${d.name} — أدخل رمز PIN واضغط ربط');
              },
            )).toList(),
          ),
        ],
        const SizedBox(height: 16),
        CleanCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CleanSectionTitle(icon: Icons.auto_awesome_rounded, title: 'أوامر ذكية لجميع الأجهزة (ضغطة واحدة)', color: pal.primary),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  ActionTileBtn(
                    icon: _mirrorPcToTv ? Icons.stop_screen_share_rounded : Icons.cast_for_education_rounded,
                    label: _mirrorPcToTv ? 'إيقاف عرض الكمبيوتر على التلفاز' : 'عرض شاشة الكمبيوتر على التلفاز',
                    color: _mirrorPcToTv ? WaslTheme.danger : pal.primary,
                    active: _mirrorPcToTv,
                    onTap: _togglePcMirrorToTv,
                  ),
                  ActionTileBtn(
                    icon: Icons.movie_filter_rounded,
                    label: 'وضع الفيلم',
                    color: pal.secondary,
                    onTap: () {
                      _net.broadcastCommand(WaslProtocol.cmdHomeScene, {'scene': 'cinema'});
                      _toast('تم تفعيل وضع الفيلم على الهاتف والتلفاز ✓');
                    },
                  ),
                  ActionTileBtn(
                    icon: Icons.bedtime_rounded,
                    label: 'نوم جميع الأجهزة',
                    color: WaslTheme.warn,
                    onTap: () async {
                      _net.broadcastCommand(WaslProtocol.cmdHomeScene, {'scene': 'sleep_all'});
                      await _win.powerAction('lock');
                    },
                  ),
                  ActionTileBtn(
                    icon: Icons.content_copy_rounded,
                    label: 'نسخ الحافظة لكل الأجهزة',
                    color: WaslTheme.ok,
                    onTap: () async {
                      final d = await Clipboard.getData('text/plain');
                      final t = d?.text ?? '';
                      if (t.isNotEmpty) {
                        _net.broadcastCommand(WaslProtocol.cmdClipboardBroadcast, {'text': t});
                        _toast('تم إرسال الحافظة إلى الهاتف والتلفاز ✓');
                      }
                    },
                  ),
                  ActionTileBtn(
                    icon: Icons.radar_rounded,
                    label: 'البحث عن الهاتف',
                    color: WaslTheme.danger,
                    onTap: () => _toPhone(WaslProtocol.cmdPhoneRunMacro, {'macro': 'find_phone'}),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        CleanCard(
          child: Row(
            children: [
              const Icon(Icons.info_outline_rounded, color: WaslTheme.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'الأجهزة المتصلة الآن: ${_peers.length}  |  جميع الأجهزة تعمل عبر الواي فاي المحلي فقط بدون إنترنت.',
                  style: const TextStyle(color: WaslTheme.muted, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ======================= TAB 1: التحكم الكامل بالهاتف =======================
  Widget _buildPhoneControlTab(WaslPalette pal) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: CleanCard(
            child: Column(
              children: [
                Row(
                  children: [
                    CleanSectionTitle(icon: Icons.smartphone_rounded, title: 'شاشة الهاتف المباشرة', color: pal.primary),
                    ActionTileBtn(
                      icon: Icons.screenshot_rounded,
                      label: 'لقطة',
                      color: pal.secondary,
                      onTap: () => _toPhone(WaslProtocol.cmdPhoneScreenshot, {'silent': true}),
                    ),
                    const SizedBox(width: 8),
                    ActionTileBtn(
                      icon: _phoneStreaming ? Icons.stop_circle_rounded : Icons.play_arrow_rounded,
                      label: _phoneStreaming ? 'إيقاف' : 'بث حي',
                      color: _phoneStreaming ? WaslTheme.danger : WaslTheme.ok,
                      active: _phoneStreaming,
                      onTap: () {
                        if (_phoneStreaming) {
                          setState(() => _phoneStreaming = false);
                          _toPhone(WaslProtocol.cmdPhoneStreamStop);
                        } else {
                          _toPhone(WaslProtocol.cmdPhoneStreamStart, {'fps': 5, 'quality': 46, 'maxWidth': 540});
                        }
                      },
                    ),
                  ],
                ),
                if (_streamStatusMsg != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: WaslTheme.warn.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(_streamStatusMsg!, style: const TextStyle(color: WaslTheme.warn, fontSize: 12)),
                  ),
                ],
                const SizedBox(height: 10),
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 9 / 19.5,
                      child: LayoutBuilder(
                        builder: (_, box) => Listener(
                          onPointerSignal: (s) {
                            if (s is PointerScrollEvent) {
                              final down = s.scrollDelta.dy > 0;
                              _toPhone(WaslProtocol.cmdPhoneSwipe, {'x1': 0.5, 'y1': down ? 0.72 : 0.28, 'x2': 0.5, 'y2': down ? 0.28 : 0.72, 'durationMs': 240});
                            }
                          },
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapUp: (d) => _toPhone(WaslProtocol.cmdPhoneTap, {'x': (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0), 'y': (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0)}),
                            onPanStart: (d) {
                              _dragPts.clear();
                              _dragPts.add(Offset((d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0), (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0)));
                            },
                            onPanUpdate: (d) {
                              _dragPts.add(Offset((d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0), (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0)));
                            },
                            onPanEnd: (_) {
                              if (_dragPts.length >= 2) {
                                _toPhone(WaslProtocol.cmdPhoneSmoothPath, {
                                  'points': _dragPts.map((p) => {'x': p.dx, 'y': p.dy}).toList(),
                                  'durationMs': 220,
                                });
                              }
                              _dragPts.clear();
                            },
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: pal.primary.withOpacity(0.45)),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: _phoneFrame != null
                                  ? Image.memory(_phoneFrame!, fit: BoxFit.fill, gaplessPlayback: true)
                                  : const Center(child: Text('اضغط "لقطة" أو "بث حي"', style: TextStyle(color: WaslTheme.muted, fontSize: 12))),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          flex: 5,
          child: ListView(
            children: [
              CleanCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CleanSectionTitle(icon: Icons.touch_app_rounded, title: 'أزرار الهاتف السريعة', color: pal.primary),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionTileBtn(icon: Icons.arrow_back_rounded, label: 'رجوع', color: pal.primary, onTap: () => _toPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'back'})),
                        ActionTileBtn(icon: Icons.home_rounded, label: 'الرئيسية', color: pal.primary, onTap: () => _toPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'home'})),
                        ActionTileBtn(icon: Icons.apps_rounded, label: 'التطبيقات', color: pal.primary, onTap: () => _toPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'recents'})),
                        ActionTileBtn(icon: Icons.lock_rounded, label: 'قفل الشاشة', color: WaslTheme.danger, onTap: () => _toPhone(WaslProtocol.cmdPhoneGlobalAction, {'action': 'lock_screen'})),
                        ActionTileBtn(icon: Icons.wb_sunny_rounded, label: 'إيقاظ', color: WaslTheme.warn, onTap: () => _toPhone(WaslProtocol.cmdPhoneWake, {'swipeUp': true})),
                        ActionTileBtn(icon: Icons.radar_rounded, label: 'البحث عن الهاتف', color: WaslTheme.danger, onTap: () => _toPhone(WaslProtocol.cmdPhoneRunMacro, {'macro': 'find_phone'})),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              CleanCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CleanSectionTitle(icon: Icons.lock_open_rounded, title: 'فتح شاشة القفل بالرمز', color: pal.secondary),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: TextField(controller: _unlockPinCtrl, obscureText: true, decoration: const InputDecoration(hintText: 'رمز PIN الهاتف...'))),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () {
                            widget.config.savedUnlockPin = _unlockPinCtrl.text.trim();
                            widget.config.save();
                            _toPhone(WaslProtocol.cmdPhoneUnlockPin, {'pin': _unlockPinCtrl.text.trim()});
                          },
                          child: const Text('فتح'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              CleanCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CleanSectionTitle(icon: Icons.record_voice_over_rounded, title: 'أكتب واجعل الجهاز يتكلم!', color: pal.primary),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _speakCtrl,
                      decoration: const InputDecoration(hintText: 'اكتب أي جملة لينطقها الهاتف أو التلفاز بصوته...'),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final q in ['أمي أحتاج الهاتف لدقيقة', 'تعال للعشاء', 'وقت النوم يا بطل', 'أهلاً بك في المنزل'])
                          ActionChip(label: Text(q, style: const TextStyle(fontSize: 11.5)), onPressed: () => _speakCtrl.text = q),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ActionTileBtn(
                            icon: Icons.smartphone_rounded,
                            label: 'انطق في الهاتف',
                            color: pal.primary,
                            onTap: () { final t = _speakCtrl.text.trim(); if (t.isNotEmpty) _toPhone(WaslProtocol.cmdPhoneSpeakTts, {'text': t, 'loud': _speakLoud}); },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ActionTileBtn(
                            icon: Icons.tv_rounded,
                            label: 'انطق في التلفاز',
                            color: pal.secondary,
                            onTap: () { final t = _speakCtrl.text.trim(); if (t.isNotEmpty) _toTv(WaslProtocol.cmdPhoneSpeakTts, {'text': t, 'loud': _speakLoud}); },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: _speakLoud,
                      title: const Text('رفع الصوت تلقائياً قبل النطق', style: TextStyle(fontSize: 12.5)),
                      onChanged: (v) => setState(() => _speakLoud = v ?? true),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              CleanCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CleanSectionTitle(icon: Icons.campaign_rounded, title: 'إرسال رسالة / لافتة للهاتف', color: WaslTheme.ok),
                    const SizedBox(height: 8),
                    TextField(controller: _msgCtrl, decoration: const InputDecoration(hintText: 'اكتب الرسالة...')),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionTileBtn(icon: Icons.fullscreen_rounded, label: 'لافتة كاملة', color: pal.primary, onTap: () => _toPhone(WaslProtocol.cmdPhoneFullBanner, {'title': 'رسالة من الكمبيوتر', 'body': _msgCtrl.text, 'sound': true})),
                        ActionTileBtn(icon: Icons.notifications_rounded, label: 'إشعار صامت', color: pal.secondary, onTap: () => _toPhone(WaslProtocol.cmdPhoneNotify, {'title': 'وصل لينك', 'body': _msgCtrl.text})),
                        ActionTileBtn(icon: Icons.call_rounded, label: 'مكالمة وهمية', color: WaslTheme.ok, onTap: () => _toPhone(WaslProtocol.cmdPhoneFakeCall, {'caller': 'أحمد'})),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ======================= TAB 2: التحكم الكامل بالتلفاز =======================
  Widget _buildTvControlTab(WaslPalette pal) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: CleanCard(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  CleanSectionTitle(icon: Icons.tv_rounded, title: 'ريموت التلفاز الذكي', color: pal.primary),
                  const SizedBox(height: 16),
                  TvRemotePad(
                    accent: pal.primary,
                    onKey: (k) => _toTv(WaslProtocol.cmdTvRemoteKey, {'key': k}),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          flex: 5,
          child: Column(
            children: [
              Expanded(
                child: CleanCard(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          CleanSectionTitle(icon: Icons.monitor_rounded, title: 'شاشة التلفاز', color: pal.secondary),
                          ActionTileBtn(icon: Icons.screenshot_rounded, label: 'لقطة', color: pal.secondary, onTap: () => _toTv(WaslProtocol.cmdTvScreenshot)),
                          const SizedBox(width: 8),
                          ActionTileBtn(
                            icon: _tvStreaming ? Icons.stop_circle_rounded : Icons.play_arrow_rounded,
                            label: _tvStreaming ? 'إيقاف' : 'بث حي',
                            color: _tvStreaming ? WaslTheme.danger : WaslTheme.ok,
                            active: _tvStreaming,
                            onTap: () {
                              if (_tvStreaming) {
                                setState(() => _tvStreaming = false);
                                _toTv(WaslProtocol.cmdTvStreamStop);
                              } else {
                                _toTv(WaslProtocol.cmdTvStreamStart, {'fps': 4, 'quality': 44, 'maxWidth': 640});
                              }
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: WaslTheme.border),
                          ),
                          child: _tvFrame != null
                              ? ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(_tvFrame!, fit: BoxFit.contain, gaplessPlayback: true))
                              : const Center(child: Text('اضغط "لقطة" أو "بث حي" لعرض التلفاز', style: TextStyle(color: WaslTheme.muted, fontSize: 12.5))),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              CleanCard(
                child: Row(
                  children: [
                    Expanded(child: TextField(controller: _tvTextCtrl, decoration: const InputDecoration(hintText: 'اكتب للبحث أو إرسال رسالة أو رابط للتلفاز...'))),
                    const SizedBox(width: 8),
                    ActionTileBtn(icon: Icons.keyboard_rounded, label: 'كتابة', color: pal.primary, onTap: () => _toTv(WaslProtocol.cmdPhoneInputText, {'text': _tvTextCtrl.text})),
                    const SizedBox(width: 6),
                    ActionTileBtn(icon: Icons.campaign_rounded, label: 'رسالة', color: WaslTheme.ok, onTap: () => _toTv(WaslProtocol.cmdTvNotify, {'title': 'من الكمبيوتر', 'body': _tvTextCtrl.text})),
                    const SizedBox(width: 6),
                    ActionTileBtn(icon: Icons.open_in_new_rounded, label: 'رابط', color: pal.secondary, onTap: () => _toTv(WaslProtocol.cmdTvOpenUrl, {'url': _tvTextCtrl.text.trim()})),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ======================= TAB 3: الملفات والحافظة =======================
  Widget _buildFilesTab(WaslPalette pal) {
    return ListView(
      children: [
        CleanCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CleanSectionTitle(icon: Icons.upload_file_rounded, title: 'إرسال ملف من الكمبيوتر', color: pal.primary),
              const SizedBox(height: 10),
              TextField(controller: _filePathCtrl, decoration: const InputDecoration(hintText: 'ألصق مسار الملف هنا...')),
              const SizedBox(height: 10),
              Row(
                children: [
                  ActionTileBtn(icon: Icons.smartphone_rounded, label: 'إرسال للهاتف', color: WaslTheme.ok, onTap: () => _sendFileTo('phone')),
                  const SizedBox(width: 10),
                  ActionTileBtn(icon: Icons.tv_rounded, label: 'إرسال للتلفاز', color: pal.secondary, onTap: () => _sendFileTo('tv')),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        CleanCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CleanSectionTitle(icon: Icons.content_paste_rounded, title: 'الحافظة بين الكمبيوتر والهاتف', color: pal.secondary),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: TextField(controller: _clipCtrl, decoration: const InputDecoration(hintText: 'نص الحافظة...'))),
                  const SizedBox(width: 8),
                  ActionTileBtn(icon: Icons.send_to_mobile_rounded, label: 'إرسال', color: pal.primary, onTap: () => _toPhone(WaslProtocol.cmdPhoneClipboard, {'text': _clipCtrl.text})),
                  const SizedBox(width: 6),
                  ActionTileBtn(icon: Icons.download_rounded, label: 'سحب', color: WaslTheme.ok, onTap: () => _toPhone(WaslProtocol.cmdPhonePullClipboard)),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ======================= TAB 4: الإعدادات =======================
  Widget _buildSettingsTab(WaslPalette pal) {
    return ListView(
      children: [
        CleanCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CleanSectionTitle(icon: Icons.palette_rounded, title: 'الألوان والأداء الخفيف', color: pal.primary),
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
                title: const Text('تأثيرات الزجاج'),
                subtitle: const Text('مغلقة افتراضياً لأقل استهلاك رام وسرعة قصوى'),
                onChanged: (v) async {
                  widget.config.glassEffects = v;
                  await widget.config.save();
                  widget.onConfigChanged();
                },
              ),
              if (_diag.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('معلومات الهاتف: بطارية ${_diag['battery'] ?? '--'}% • حرارة ${_diag['tempC'] ?? '--'}°C • رام ${_diag['ramUsedMb'] ?? '--'}/${_diag['ramTotalMb'] ?? '--'} MB',
                    style: const TextStyle(color: WaslTheme.muted, fontSize: 12.5)),
              ],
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
                title: 'التحديث التلقائي من GitHub (الإصدار ${WaslAutoUpdater.currentVersion})',
                color: WaslTheme.ok,
              ),
              const SizedBox(height: 10),
              if (_updateInfo != null && _updateInfo!.hasUpdate) ...[
                Text('تحديث جديد متوفر: ${_updateInfo!.title}',
                    style: const TextStyle(color: WaslTheme.ok, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                ActionTileBtn(
                  icon: Icons.download_rounded,
                  label: 'تنزيل التحديث الآن',
                  color: WaslTheme.ok,
                  onTap: () => _win.openUrl(_updateInfo!.assetUrl ?? _updateInfo!.releaseUrl),
                ),
              ] else
                ActionTileBtn(
                  icon: Icons.refresh_rounded,
                  label: _checkingUpdate ? 'جاري الفحص...' : 'التحقق من أحدث إصدار على GitHub',
                  color: pal.primary,
                  onTap: () => _checkUpdates(),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
