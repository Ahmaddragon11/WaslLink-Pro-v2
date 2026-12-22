import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/network_engine.dart';
import '../core/protocol.dart';
import '../platform/windows_controller.dart';
import 'theme.dart';

/// لوحة تحكم الكمبيوتر المطوّرة (WaslLink Pro v2.0)
/// تصميم رحب ومريح للعين مناسب لشاشات 1366x768 فأعلى مع لمس وسحب دقيق 1:1
class PcDashboard extends StatefulWidget {
  const PcDashboard({super.key});

  @override
  State<PcDashboard> createState() => _PcDashboardState();
}

class _PcDashboardState extends State<PcDashboard> {
  late final WaslNetworkEngine _engine;
  final WindowsController _win = WindowsController();

  final TextEditingController _ipCtrl =
      TextEditingController(text: '192.168.43.1');
  final TextEditingController _pinCtrl = TextEditingController();
  final TextEditingController _notifTitleCtrl =
      TextEditingController(text: 'رسالة من أحمد');
  final TextEditingController _notifBodyCtrl = TextEditingController();
  final TextEditingController _phoneInputCtrl = TextEditingController();
  final TextEditingController _appSearchCtrl = TextEditingController();
  final TextEditingController _filePathCtrl = TextEditingController();

  List<String> _localIps = [];
  List<DiscoveredDevice> _devices = [];
  final List<String> _logs = [];
  List<Map<String, String>> _phoneApps = [];
  Map<String, dynamic> _phoneStatus = {};

  Uint8List? _phoneFrame;
  bool _isStreaming = false;
  bool _isConnected = false;
  bool _urgentNotif = true;
  bool _pcServerMode = false;
  bool _torchOn = false;
  int _selectedSection = 0; // 0: الاتصال والإشعارات، 1: النظام والتطبيقات، 2: الملفات والسجل
  int _latencyMs = 0;
  double _streamFps = 6;
  double _streamQuality = 45;

  Offset? _swipeStart;
  Offset? _swipeLast;
  Offset? _touchFeedbackPos;
  Timer? _statusTimer;
  Timer? _touchFeedbackTimer;

  @override
  void initState() {
    super.initState();
    _engine = WaslNetworkEngine(
      deviceName: Platform.localHostname,
      deviceRole: 'pc',
    );
    _engine.onCommand = _handleIncomingCommand;
    _engine.onFrame = _handleIncomingFrame;

    _engine.discoveredDevices.listen((list) {
      if (mounted) setState(() => _devices = list);
    });
    _engine.logs.listen((msg) {
      if (mounted) {
        setState(() {
          _logs.insert(0, msg);
          if (_logs.length > 40) _logs.removeLast();
        });
      }
    });
    _engine.latencyMs.listen((ms) {
      if (mounted) setState(() => _latencyMs = ms);
    });
    _engine.connectionState.listen((connected) {
      if (mounted) {
        setState(() {
          _isConnected = connected;
          if (!connected) {
            _isStreaming = false;
            _latencyMs = 0;
          }
        });
      }
      _statusTimer?.cancel();
      if (connected && !_pcServerMode) {
        _statusTimer = Timer.periodic(const Duration(seconds: 5), (_) {
          _engine.sendCommand(WaslProtocol.cmdStatus);
        });
      }
    });

    _initNetwork();
  }

  Future<void> _initNetwork() async {
    final ips = await _engine.getLocalIps();
    await _engine.startDiscovery(advertiseSelf: false);
    if (mounted) setState(() => _localIps = ips);
  }

  Future<void> _togglePcServer(bool enable) async {
    if (enable) {
      await _engine.disconnectClient();
      await _engine.startServer();
    } else {
      await _engine.stopServer();
    }
    if (mounted) setState(() => _pcServerMode = enable);
  }

  Future<void> _handleIncomingCommand(
      Map<String, dynamic> msg, WaslSession session) async {
    final type = msg['type'] as String? ?? '';
    switch (type) {
      case WaslProtocol.cmdStatusResponse:
        if (mounted) setState(() => _phoneStatus = msg);
        break;
      case WaslProtocol.cmdPhoneAppsResponse:
        final raw = msg['apps'] as List<dynamic>? ?? [];
        if (mounted) {
          setState(() {
            _phoneApps = raw
                .map((e) => Map<String, String>.from(e as Map))
                .toList();
          });
        }
        break;
      case WaslProtocol.cmdFileSaved:
        _toast('تم حفظ الملف على الهاتف: ${msg['path'] ?? ''}');
        break;

      // أوامر الهاتف للتحكم بالكمبيوتر
      case WaslProtocol.cmdPcMouseMove:
        _win.moveMouseRelative(
          (msg['dx'] as num? ?? 0).round(),
          (msg['dy'] as num? ?? 0).round(),
        );
        break;
      case WaslProtocol.cmdPcMouseClick:
        _win.clickMouse(msg['button']?.toString() ?? 'left');
        break;
      case WaslProtocol.cmdPcMouseScroll:
        _win.scrollMouse((msg['delta'] as num? ?? 0).round());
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
      case WaslProtocol.cmdPcPower:
        await _win.powerAction(msg['action']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPcScreenshot:
        final jpg = await _win.captureScreenJpeg(quality: 50);
        if (jpg != null) {
          session.sendFrame(WaslProtocol.framePcScreenshot, jpg);
        }
        break;
      case WaslProtocol.cmdPcNotify:
        final text = msg['body']?.toString() ?? '';
        if (text.isNotEmpty) _toast('تنبيه من الهاتف: $text');
        break;
    }
  }

  void _handleIncomingFrame(
      int frameKind, Uint8List payload, WaslSession session) {
    if (frameKind == WaslProtocol.framePhoneScreenshot ||
        frameKind == WaslProtocol.framePhoneLive) {
      if (mounted) setState(() => _phoneFrame = payload);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white)),
        backgroundColor: const Color(0xFF172548),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _connectToPhone() async {
    if (_pcServerMode) await _togglePcServer(false);
    final ok = await _engine.connectToPeer(
      ip: _ipCtrl.text.trim(),
      pin: _pinCtrl.text.trim(),
    );
    if (ok) {
      _engine.sendCommand(WaslProtocol.cmdStatus);
      _engine.sendCommand(WaslProtocol.cmdPhoneListApps);
      _toast('تم الربط بالهاتف بنجاح');
    } else {
      _toast('تعذّر الاتصال — تحقق من عنوان IP ورمز PIN');
    }
  }

  void _sendPhoneNotification(
      {String? presetTitle, String? presetBody, bool? urgent}) {
    final title = presetTitle ?? _notifTitleCtrl.text.trim();
    final body = presetBody ?? _notifBodyCtrl.text.trim();
    if (body.isEmpty) return;
    _engine.sendCommand(WaslProtocol.cmdPhoneNotify, {
      'title': title.isEmpty ? 'تنبيه من الكمبيوتر' : title,
      'body': body,
      'urgent': urgent ?? _urgentNotif,
    });
    if (presetBody == null) _notifBodyCtrl.clear();
    _toast('تم إرسال الإشعار إلى الهاتف');
  }

  void _toggleLiveStream() {
    if (_isStreaming) {
      _engine.sendCommand(WaslProtocol.cmdPhoneStreamStop);
      setState(() => _isStreaming = false);
    } else {
      _engine.sendCommand(WaslProtocol.cmdPhoneStreamStart, {
        'fps': _streamFps.round(),
        'quality': _streamQuality.round(),
      });
      setState(() => _isStreaming = true);
    }
  }

  Future<void> _sendLocalFileToPhone() async {
    final path = _filePathCtrl.text.trim().replaceAll('"', '');
    if (path.isEmpty) return;
    final file = File(path);
    if (!await file.exists()) {
      _toast('الملف غير موجود في هذا المسار');
      return;
    }
    final size = await file.length();
    if (size > 25 * 1024 * 1024) {
      _toast('الحد الأقصى للإرسال السريع هو 25 ميغابايت');
      return;
    }
    final name = path.split(Platform.pathSeparator).last;
    final bytes = await file.readAsBytes();
    _engine.sendCommand(WaslProtocol.cmdFileMeta, {'name': name, 'size': size});
    _engine.sendFrame(WaslProtocol.frameFileTransfer, bytes);
    _filePathCtrl.clear();
    _toast('جاري إرسال "$name" إلى الهاتف...');
  }

  void _showTouchRipple(Offset localPos) {
    _touchFeedbackTimer?.cancel();
    setState(() => _touchFeedbackPos = localPos);
    _touchFeedbackTimer = Timer(const Duration(milliseconds: 360), () {
      if (mounted) setState(() => _touchFeedbackPos = null);
    });
  }

  double get _phoneAspectRatio {
    final w = (_phoneStatus['screen_w'] as num?)?.toDouble() ?? 720.0;
    final h = (_phoneStatus['screen_h'] as num?)?.toDouble() ?? 1600.0;
    if (w <= 0 || h <= 0) return 9 / 20;
    return (w / h).clamp(0.35, 2.2);
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _touchFeedbackTimer?.cancel();
    _engine.dispose();
    _ipCtrl.dispose();
    _pinCtrl.dispose();
    _notifTitleCtrl.dispose();
    _notifBodyCtrl.dispose();
    _phoneInputCtrl.dispose();
    _appSearchCtrl.dispose();
    _filePathCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: LiquidBackdrop(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                _buildTopBar(),
                const SizedBox(height: 12),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // القائمة الجانبية الزجاجية
                      SizedBox(width: 190, child: _buildNavRail()),
                      const SizedBox(width: 12),
                      // لوحة التحكم المتغيرة حسب التبويب المختار
                      Expanded(
                        flex: 5,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          child: _buildActiveWorkspace(),
                        ),
                      ),
                      const SizedBox(width: 12),
                      // معاينة شاشة الهاتف والتحكم المباشر باللمس (ثابتة دائماً للوصول الفوري)
                      Expanded(
                        flex: 4,
                        child: _buildPhoneScreenPanel(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final bat = _phoneStatus['battery']?.toString() ?? '--';
    final activeApp =
        (_phoneStatus['active_app']?.toString() ?? '').split('.').last;
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [WaslTheme.cyan, WaslTheme.indigo],
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.hub_rounded, color: WaslTheme.bgDeep, size: 22),
          ),
          const SizedBox(width: 12),
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'وصل لينك برو — v2.0',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              Text(
                'تحكم أصلي مباشر عبر الشبكة المحلية أو نقطة الاتصال',
                style: TextStyle(fontSize: 11.5, color: Colors.white60),
              ),
            ],
          ),
          const Spacer(),
          if (_isConnected && !_pcServerMode) ...[
            StatusPill(
              icon: Icons.speed_rounded,
              label: _latencyMs > 0 ? '$_latencyMs ms' : 'متصل',
              color: WaslTheme.cyan,
            ),
            const SizedBox(width: 8),
            StatusPill(
              icon: Icons.battery_charging_full_rounded,
              label: '$bat%',
              color: WaslTheme.emerald,
            ),
            if (activeApp.isNotEmpty) ...[
              const SizedBox(width: 8),
              StatusPill(
                icon: Icons.apps_rounded,
                label: activeApp,
                color: WaslTheme.gold,
              ),
            ],
            const SizedBox(width: 12),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.05),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: WaslTheme.borderSubtle),
            ),
            child: Row(
              children: [
                const Text('استقبال تحكم الهاتف',
                    style: TextStyle(fontSize: 12, color: Colors.white70)),
                const SizedBox(width: 6),
                Switch(
                  value: _pcServerMode,
                  activeColor: WaslTheme.cyan,
                  onChanged: _togglePcServer,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNavRail() {
    final items = [
      (Icons.wifi_tethering_rounded, 'الاتصال والإشعارات'),
      (Icons.tune_rounded, 'النظام والتطبيقات'),
      (Icons.folder_copy_rounded, 'الملفات والسجل'),
    ];
    return GlassCard(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            InkWell(
              onTap: () => setState(() => _selectedSection = i),
              borderRadius: BorderRadius.circular(14),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                decoration: BoxDecoration(
                  color: _selectedSection == i
                      ? WaslTheme.cyan.withOpacity(0.16)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _selectedSection == i
                        ? WaslTheme.cyan.withOpacity(0.5)
                        : Colors.transparent,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      items[i].$1,
                      size: 19,
                      color: _selectedSection == i
                          ? WaslTheme.cyan
                          : Colors.white60,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        items[i].$2,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: _selectedSection == i
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: _selectedSection == i
                              ? Colors.white
                              : Colors.white70,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
          ],
          const Spacer(),
          // أزرار تنقل سريعة دائمة بالأسفل
          const Divider(color: Colors.white10),
          const SizedBox(height: 6),
          _quickMiniAction(Icons.home_rounded, 'خروج للرئيسية',
              () => _engine.sendCommand(WaslProtocol.cmdPhoneGlobalAction, {'action': 'home'})),
          const SizedBox(height: 6),
          _quickMiniAction(Icons.arrow_back_rounded, 'زر الرجوع',
              () => _engine.sendCommand(WaslProtocol.cmdPhoneGlobalAction, {'action': 'back'})),
          const SizedBox(height: 6),
          _quickMiniAction(Icons.notifications_active_rounded, 'رنّة تنبيه',
              () => _engine.sendCommand(WaslProtocol.cmdPhoneRingAlert, {'duration': 1800}),
              color: WaslTheme.gold),
        ],
      ),
    );
  }

  Widget _quickMiniAction(IconData icon, String label, VoidCallback onTap,
      {Color color = WaslTheme.cyan}) {
    return InkWell(
      onTap: _isConnected ? onTap : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: color.withOpacity(_isConnected ? 0.12 : 0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: color.withOpacity(_isConnected ? 0.35 : 0.1)),
        ),
        child: Row(
          children: [
            Icon(icon,
                size: 16, color: _isConnected ? color : Colors.white24),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  color: _isConnected ? Colors.white : Colors.white38,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveWorkspace() {
    switch (_selectedSection) {
      case 0:
        return ListView(
          key: const ValueKey('tab0'),
          children: [
            _buildConnectionCard(),
            const SizedBox(height: 12),
            _buildNotificationCard(),
          ],
        );
      case 1:
        return ListView(
          key: const ValueKey('tab1'),
          children: [
            _buildDeepSystemCard(),
            const SizedBox(height: 12),
            _buildAppsCard(),
          ],
        );
      default:
        return ListView(
          key: const ValueKey('tab2'),
          children: [
            _buildFileTransferCard(),
            const SizedBox(height: 12),
            _buildLogsCard(),
          ],
        );
    }
  }

  Widget _buildConnectionCard() {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.link_rounded, color: WaslTheme.cyan, size: 20),
              const SizedBox(width: 8),
              const Text('الربط المحلي الآمن',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              const Spacer(),
              StatusPill(
                icon: _isConnected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked,
                label: _isConnected ? 'متصل الآن' : 'غير متصل',
                color: _isConnected ? WaslTheme.emerald : WaslTheme.rose,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_pcServerMode)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: WaslTheme.indigo.withOpacity(0.14),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: WaslTheme.indigo.withOpacity(0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('الكمبيوتر جاهز لاستقبال تحكم الهاتف',
                      style: TextStyle(
                          fontWeight: FontWeight.bold, color: WaslTheme.gold)),
                  const SizedBox(height: 6),
                  Text(
                      'عنوان IP الكمبيوتر: ${_localIps.isEmpty ? "غير متصل بشبكة" : _localIps.join("  |  ")}'),
                  const SizedBox(height: 4),
                  Text('رمز الربط (PIN): ${_engine.pinCode}',
                      style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 3,
                          color: WaslTheme.cyan)),
                ],
              ),
            )
          else ...[
            // اختصارات عناوين نقطة الاتصال والأجهزة المكتشفة
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.wifi_tethering, size: 15),
                  label: const Text('نقطة اتصال أندرويد (192.168.43.1)',
                      style: TextStyle(fontSize: 11)),
                  onPressed: () =>
                      setState(() => _ipCtrl.text = '192.168.43.1'),
                ),
                for (final d in _devices)
                  ActionChip(
                    avatar: const Icon(Icons.smartphone_rounded,
                        size: 15, color: WaslTheme.emerald),
                    label: Text('${d.name} (${d.ip})',
                        style: const TextStyle(fontSize: 11)),
                    onPressed: () => setState(() => _ipCtrl.text = d.ip),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _ipCtrl,
                    decoration: const InputDecoration(
                        labelText: 'عنوان IP الهاتف', isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _pinCtrl,
                    decoration: const InputDecoration(
                        labelText: 'رمز PIN', isDense: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _connectToPhone,
                    icon: const Icon(Icons.bolt_rounded, size: 18),
                    label: Text(_isConnected ? 'إعادة الربط' : 'اتصال بالهاتف'),
                  ),
                ),
                if (_isConnected) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => _engine.disconnectClient(),
                    icon: const Icon(Icons.link_off_rounded,
                        size: 16, color: WaslTheme.rose),
                    label: const Text('فصل'),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildNotificationCard() {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.notifications_active_rounded,
                  color: WaslTheme.gold, size: 20),
              SizedBox(width: 8),
              Text('إرسال إشعارات وتنبيهات فورية للهاتف',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notifTitleCtrl,
            decoration: const InputDecoration(
                labelText: 'عنوان الإشعار', isDense: true),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _notifBodyCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
                labelText: 'نص الرسالة التي ستظهر على شاشة الهاتف',
                isDense: true),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Checkbox(
                value: _urgentNotif,
                activeColor: WaslTheme.gold,
                onChanged: (v) => setState(() => _urgentNotif = v ?? true),
              ),
              const Text('إشعار عاجل يظهر أعلى الشاشة مع صوت واهتزاز',
                  style: TextStyle(fontSize: 12.5)),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed:
                      _isConnected ? () => _sendPhoneNotification() : null,
                  icon: const Icon(Icons.send_rounded, size: 16),
                  label: const Text('إرسال الإشعار الآن'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _isConnected
                    ? () {
                        _engine.sendCommand(
                            WaslProtocol.cmdPhoneRingAlert, {'duration': 2200});
                        _toast('تم إرسال رنّة تنبيه للهاتف');
                      }
                    : null,
                icon: const Icon(Icons.ring_volume_rounded,
                    size: 16, color: WaslTheme.gold),
                label: const Text('رنّة تنبيه'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text('رسائل سريعة بضغطة واحدة:',
              style: TextStyle(fontSize: 11.5, color: Colors.white60)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _presetBtn('أمي، أحتاج الهاتف قليلاً',
                  'أمي، أحتاج الهاتف لدقيقة من فضلك'),
              _presetBtn('أرجو الانتباه',
                  'تنبيه سريع من الكمبيوتر، يرجى مراجعة الرسالة'),
              _presetBtn('وقت إغلاق الهاتف',
                  'يرجى وضع الهاتف جانباً الآن'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _presetBtn(String label, String body) {
    return OutlinedButton(
      onPressed: _isConnected
          ? () => _sendPhoneNotification(
                presetTitle: 'رسالة من أحمد',
                presetBody: body,
                urgent: true,
              )
          : null,
      child: Text(label, style: const TextStyle(fontSize: 11.5)),
    );
  }

  Widget _buildDeepSystemCard() {
    void act(String a) =>
        _engine.sendCommand(WaslProtocol.cmdPhoneGlobalAction, {'action': a});
    void vol(String d) =>
        _engine.sendCommand(WaslProtocol.cmdPhoneVolume, {'direction': d});
    void ringer(String m) =>
        _engine.sendCommand(WaslProtocol.cmdPhoneRingerMode, {'mode': m});

    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.developer_board_rounded,
                  color: WaslTheme.indigo, size: 20),
              SizedBox(width: 8),
              Text('أوامر النظام العميقة للهاتف',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _sysTile(Icons.home_rounded, 'الرئيسية', () => act('home')),
              _sysTile(Icons.arrow_back_rounded, 'رجوع', () => act('back')),
              _sysTile(Icons.view_carousel_rounded, 'التطبيقات الأخيرة',
                  () => act('recents')),
              _sysTile(Icons.notifications_none_rounded, 'شريط الإشعارات',
                  () => act('notifications')),
              _sysTile(Icons.settings_outlined, 'الإعدادات السريعة',
                  () => act('quick_settings')),
              _sysTile(Icons.lock_rounded, 'قفل الشاشة',
                  () => act('lock_screen'),
                  color: WaslTheme.rose),
              _sysTile(
                _torchOn ? Icons.flashlight_on_rounded : Icons.flashlight_off_rounded,
                _torchOn ? 'إطفاء الكشاف' : 'تشغيل الكشاف',
                () {
                  setState(() => _torchOn = !_torchOn);
                  _engine.sendCommand(
                      WaslProtocol.cmdPhoneTorch, {'enable': _torchOn});
                },
                color: WaslTheme.gold,
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text('الصوت ووضع الرنين:',
              style: TextStyle(fontSize: 12, color: Colors.white60)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _sysTile(Icons.volume_up_rounded, 'رفع الصوت', () => vol('up')),
              _sysTile(
                  Icons.volume_down_rounded, 'خفض الصوت', () => vol('down')),
              _sysTile(Icons.volume_off_rounded, 'كتم', () => vol('mute')),
              _sysTile(Icons.notifications_active_outlined, 'رنين عادي',
                  () => ringer('normal'),
                  color: WaslTheme.emerald),
              _sysTile(Icons.vibration_rounded, 'اهتزاز',
                  () => ringer('vibrate'),
                  color: WaslTheme.indigo),
              _sysTile(Icons.do_not_disturb_on_outlined, 'صامت',
                  () => ringer('silent'),
                  color: WaslTheme.rose),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _phoneInputCtrl,
                  decoration: const InputDecoration(
                    labelText: 'كتابة نص مباشر في الهاتف أو نسخه للحافظة',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'كتابة مباشرة في الحقل المفتوح',
                onPressed: _isConnected
                    ? () {
                        if (_phoneInputCtrl.text.isEmpty) return;
                        _engine.sendCommand(WaslProtocol.cmdPhoneInputText,
                            {'text': _phoneInputCtrl.text});
                        _phoneInputCtrl.clear();
                      }
                    : null,
                icon: const Icon(Icons.keyboard_return_rounded,
                    color: WaslTheme.cyan),
              ),
              IconButton(
                tooltip: 'نسخ إلى حافظة الهاتف',
                onPressed: _isConnected
                    ? () {
                        if (_phoneInputCtrl.text.isEmpty) return;
                        _engine.sendCommand(WaslProtocol.cmdPhoneClipboard,
                            {'text': _phoneInputCtrl.text});
                        _toast('تم النسخ لحافظة الهاتف');
                        _phoneInputCtrl.clear();
                      }
                    : null,
                icon: const Icon(Icons.content_copy_rounded,
                    color: WaslTheme.gold),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sysTile(IconData icon, String label, VoidCallback onTap,
      {Color color = WaslTheme.cyan}) {
    return InkWell(
      onTap: _isConnected ? onTap : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: color.withOpacity(_isConnected ? 0.13 : 0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: color.withOpacity(_isConnected ? 0.38 : 0.1)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: _isConnected ? color : Colors.white24),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    fontSize: 12,
                    color: _isConnected ? Colors.white : Colors.white38)),
          ],
        ),
      ),
    );
  }

  Widget _buildAppsCard() {
    final q = _appSearchCtrl.text.trim().toLowerCase();
    final filtered = _phoneApps.where((app) {
      final name = (app['name'] ?? '').toLowerCase();
      final pkg = (app['package'] ?? '').toLowerCase();
      return q.isEmpty || name.contains(q) || pkg.contains(q);
    }).toList();

    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.apps_rounded, color: WaslTheme.gold, size: 20),
              const SizedBox(width: 8),
              Text('تطبيقات الهاتف (${_phoneApps.length})',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 15)),
              const Spacer(),
              IconButton(
                tooltip: 'تحديث قائمة التطبيقات',
                onPressed: _isConnected
                    ? () => _engine.sendCommand(WaslProtocol.cmdPhoneListApps)
                    : null,
                icon: const Icon(Icons.refresh_rounded, size: 18),
              ),
            ],
          ),
          TextField(
            controller: _appSearchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'ابحث باسم التطبيق لفتحه على الهاتف...',
              prefixIcon: Icon(Icons.search_rounded, size: 18),
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 230,
            child: filtered.isEmpty
                ? const Center(
                    child: Text('اتصل بالهاتف لعرض تطبيقاته وفتحها عن بُعد',
                        style: TextStyle(fontSize: 12, color: Colors.white54)))
                : ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) =>
                        const Divider(height: 1, color: Colors.white10),
                    itemBuilder: (_, i) {
                      final app = filtered[i];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          radius: 15,
                          backgroundColor: WaslTheme.cyan.withOpacity(0.15),
                          child: Text(
                            (app['name'] ?? '?').substring(0, 1).toUpperCase(),
                            style: const TextStyle(
                                fontSize: 12, color: WaslTheme.cyan),
                          ),
                        ),
                        title: Text(app['name'] ?? '',
                            style: const TextStyle(fontSize: 13)),
                        subtitle: Text(app['package'] ?? '',
                            style: const TextStyle(
                                fontSize: 10, color: Colors.white38)),
                        trailing: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            minimumSize: Size.zero,
                          ),
                          onPressed: () => _engine.sendCommand(
                            WaslProtocol.cmdPhoneLaunchApp,
                            {'package': app['package']},
                          ),
                          child: const Text('فتح', style: TextStyle(fontSize: 11)),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFileTransferCard() {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.drive_file_move_rounded,
                  color: WaslTheme.emerald, size: 20),
              SizedBox(width: 8),
              Text('إرسال ملف سريع للهاتف (عبر الشبكة المحلية)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _filePathCtrl,
            decoration: const InputDecoration(
              labelText: 'الصق مسار الملف على الكمبيوتر (مثلاً C:\\Users\\...\\photo.jpg)',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            onPressed: _isConnected ? _sendLocalFileToPhone : null,
            icon: const Icon(Icons.upload_file_rounded, size: 18),
            label: const Text('إرسال الملف إلى مجلد التنزيلات في الهاتف'),
          ),
        ],
      ),
    );
  }

  Widget _buildLogsCard() {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.terminal_rounded,
                  color: WaslTheme.cyan, size: 18),
              const SizedBox(width: 8),
              const Text('سجل الشبكة والأحداث',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              const Spacer(),
              TextButton(
                onPressed: () => setState(() => _logs.clear()),
                child: const Text('مسح'),
              ),
            ],
          ),
          SizedBox(
            height: 220,
            child: ListView.builder(
              itemCount: _logs.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  _logs[i],
                  style: const TextStyle(fontSize: 11.5, color: Colors.white70),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// لوحة عرض شاشة الهاتف بدقة نسبة عرض إلى ارتفاع حقيقية (1:1) لإصلاح أي انحراف في اللمس
  Widget _buildPhoneScreenPanel() {
    return GlassCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.smartphone_rounded,
                  color: WaslTheme.cyan, size: 19),
              const SizedBox(width: 6),
              const Expanded(
                child: Text('شاشة الهاتف التفاعلية',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              ),
              if (_phoneFrame != null)
                IconButton(
                  tooltip: 'حفظ اللقطة على الكمبيوتر',
                  onPressed: () async {
                    final saved = await _win.saveScreenshotToDisk(_phoneFrame!);
                    if (saved != null) _toast('تم الحفظ في: $saved');
                  },
                  icon: const Icon(Icons.save_alt_rounded,
                      size: 18, color: WaslTheme.emerald),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isConnected
                      ? () => _engine.sendCommand(
                          WaslProtocol.cmdPhoneScreenshot,
                          {'quality': _streamQuality.round()})
                      : null,
                  icon: const Icon(Icons.camera_alt_outlined, size: 16),
                  label: const Text('لقطة صامتة'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor:
                        _isStreaming ? WaslTheme.rose : WaslTheme.indigo,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _isConnected ? _toggleLiveStream : null,
                  icon: Icon(
                      _isStreaming
                          ? Icons.stop_circle_outlined
                          : Icons.live_tv_rounded,
                      size: 16),
                  label: Text(_isStreaming ? 'إيقاف البث' : 'بث مباشر'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text('${_streamFps.round()} FPS',
                  style: const TextStyle(fontSize: 11, color: Colors.white60)),
              Expanded(
                child: Slider(
                  value: _streamFps,
                  min: 1,
                  max: 12,
                  divisions: 11,
                  onChanged: (v) => setState(() => _streamFps = v),
                ),
              ),
              Text('جودة ${_streamQuality.round()}%',
                  style: const TextStyle(fontSize: 11, color: Colors.white60)),
              Expanded(
                child: Slider(
                  value: _streamQuality,
                  min: 25,
                  max: 80,
                  divisions: 11,
                  onChanged: (v) => setState(() => _streamQuality = v),
                ),
              ),
            ],
          ),
          Expanded(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF040710),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: WaslTheme.borderSubtle),
              ),
              child: _phoneFrame == null
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.phonelink_rounded,
                              size: 52, color: Colors.white24),
                          SizedBox(height: 10),
                          Text(
                            'اضغط "لقطة صامتة" أو "بث مباشر"\nالنقر = لمس • الضغط المطوّل = لمس مطوّل • السحب = تمرير',
                            style:
                                TextStyle(color: Colors.white54, fontSize: 12),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    )
                  : Center(
                      child: AspectRatio(
                        aspectRatio: _phoneAspectRatio,
                        child: LayoutBuilder(
                          builder: (ctx, constraints) {
                            final w = constraints.maxWidth;
                            final h = constraints.maxHeight;
                            return GestureDetector(
                              onTapUp: (d) {
                                if (!_isConnected) return;
                                final nx = (d.localPosition.dx / w).clamp(0.0, 1.0);
                                final ny = (d.localPosition.dy / h).clamp(0.0, 1.0);
                                _showTouchRipple(d.localPosition);
                                _engine.sendCommand(
                                    WaslProtocol.cmdPhoneTap, {'x': nx, 'y': ny});
                              },
                              onLongPressStart: (d) {
                                if (!_isConnected) return;
                                final nx = (d.localPosition.dx / w).clamp(0.0, 1.0);
                                final ny = (d.localPosition.dy / h).clamp(0.0, 1.0);
                                _showTouchRipple(d.localPosition);
                                _engine.sendCommand(
                                    WaslProtocol.cmdPhoneLongPress,
                                    {'x': nx, 'y': ny});
                              },
                              onPanStart: (d) => _swipeStart = d.localPosition,
                              onPanUpdate: (d) => _swipeLast = d.localPosition,
                              onPanEnd: (_) {
                                if (_isConnected &&
                                    _swipeStart != null &&
                                    _swipeLast != null) {
                                  final x1 = (_swipeStart!.dx / w).clamp(0.0, 1.0);
                                  final y1 = (_swipeStart!.dy / h).clamp(0.0, 1.0);
                                  final x2 = (_swipeLast!.dx / w).clamp(0.0, 1.0);
                                  final y2 = (_swipeLast!.dy / h).clamp(0.0, 1.0);
                                  if ((x2 - x1).abs() > 0.03 ||
                                      (y2 - y1).abs() > 0.03) {
                                    _showTouchRipple(_swipeLast!);
                                    _engine.sendCommand(
                                        WaslProtocol.cmdPhoneSwipe, {
                                      'x1': x1,
                                      'y1': y1,
                                      'x2': x2,
                                      'y2': y2,
                                    });
                                  }
                                }
                                _swipeStart = null;
                                _swipeLast = null;
                              },
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: Image.memory(
                                      _phoneFrame!,
                                      gaplessPlayback: true,
                                      fit: BoxFit.fill,
                                    ),
                                  ),
                                  if (_touchFeedbackPos != null)
                                    Positioned(
                                      left: _touchFeedbackPos!.dx - 16,
                                      top: _touchFeedbackPos!.dy - 16,
                                      child: IgnorePointer(
                                        child: Container(
                                          width: 32,
                                          height: 32,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color:
                                                WaslTheme.cyan.withOpacity(0.35),
                                            border: Border.all(
                                                color: WaslTheme.cyan, width: 2),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          // أزرار تمرير سريعة أسفل شاشة الهاتف
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _miniSwipeBtn(Icons.arrow_upward_rounded, 'تمرير لأعلى',
                  () => _engine.sendCommand(WaslProtocol.cmdPhoneSwipe, {'x1': 0.5, 'y1': 0.72, 'x2': 0.5, 'y2': 0.25})),
              _miniSwipeBtn(Icons.arrow_downward_rounded, 'تمرير لأسفل',
                  () => _engine.sendCommand(WaslProtocol.cmdPhoneSwipe, {'x1': 0.5, 'y1': 0.28, 'x2': 0.5, 'y2': 0.75})),
              _miniSwipeBtn(Icons.swipe_left_rounded, 'يمين',
                  () => _engine.sendCommand(WaslProtocol.cmdPhoneSwipe, {'x1': 0.2, 'y1': 0.5, 'x2': 0.8, 'y2': 0.5})),
              _miniSwipeBtn(Icons.swipe_right_rounded, 'يسار',
                  () => _engine.sendCommand(WaslProtocol.cmdPhoneSwipe, {'x1': 0.8, 'y1': 0.5, 'x2': 0.2, 'y2': 0.5})),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniSwipeBtn(IconData icon, String tip, VoidCallback onTap) {
    return IconButton(
      tooltip: tip,
      onPressed: _isConnected ? onTap : null,
      icon: Icon(icon,
          size: 19, color: _isConnected ? WaslTheme.cyan : Colors.white24),
    );
  }
}
