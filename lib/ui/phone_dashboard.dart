import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/network_engine.dart';
import '../core/protocol.dart';
import '../platform/android_bridge.dart';
import 'theme.dart';

/// تطبيق الأندرويد الأصلي المطوّر (WaslLink Pro v2.0)
class PhoneDashboard extends StatefulWidget {
  const PhoneDashboard({super.key});

  @override
  State<PhoneDashboard> createState() => _PhoneDashboardState();
}

class _PhoneDashboardState extends State<PhoneDashboard> {
  late final WaslNetworkEngine _engine;

  final TextEditingController _pcIpCtrl = TextEditingController();
  final TextEditingController _pcPinCtrl = TextEditingController();
  final TextEditingController _pcTextCtrl = TextEditingController();

  List<String> _localIps = [];
  List<DiscoveredDevice> _devices = [];
  Map<String, dynamic> _perms = {};
  final List<String> _receivedFiles = [];
  Uint8List? _pcScreen;
  String? _incomingFileName;

  int _tabIndex = 0;
  bool _serverActive = false;
  bool _connectedToPc = false;
  double _touchSensitivity = 1.8;
  StreamSubscription<Uint8List>? _frameSub;

  @override
  void initState() {
    super.initState();
    _engine = WaslNetworkEngine(deviceName: 'هاتف أندرويد', deviceRole: 'phone');
    _engine.onCommand = _handleCommandFromPc;
    _engine.onFrame = _handleFrameFromPc;

    _engine.discoveredDevices.listen((list) {
      if (mounted) setState(() => _devices = list);
    });
    _engine.connectionState.listen((connected) {
      if (mounted) {
        setState(() {
          if (_engine.isConnectedAsClient) {
            _connectedToPc = connected;
          }
        });
      }
    });

    _frameSub = AndroidBridge.liveFrames.listen((jpegBytes) {
      _engine.sendFrame(WaslProtocol.framePhoneLive, jpegBytes);
    });

    _refreshState();
  }

  Future<void> _refreshState() async {
    final ips = await _engine.getLocalIps();
    final perms = await AndroidBridge.checkPermissions();
    await _engine.startDiscovery(advertiseSelf: _serverActive);
    if (mounted) {
      setState(() {
        _localIps = ips;
        _perms = perms;
      });
    }
  }

  Future<void> _toggleHostServer(bool enable) async {
    if (enable) {
      await _engine.disconnectClient();
      await _engine.startServer();
    } else {
      await AndroidBridge.stopLiveStream();
      await _engine.stopServer();
    }
    await _refreshState();
    if (mounted) setState(() => _serverActive = enable);
  }

  Future<void> _handleCommandFromPc(
      Map<String, dynamic> msg, WaslSession session) async {
    final type = msg['type'] as String? ?? '';
    switch (type) {
      case WaslProtocol.cmdStatus:
        final st = await AndroidBridge.getDeviceStatus();
        session.sendJson(WaslProtocol.cmdStatusResponse, st);
        break;
      case WaslProtocol.cmdPhoneNotify:
        await AndroidBridge.showNotification(
          title: msg['title']?.toString() ?? 'إشعار من الكمبيوتر',
          body: msg['body']?.toString() ?? '',
          urgent: msg['urgent'] == true,
        );
        session.sendJson(WaslProtocol.cmdAck, {'for': type});
        break;
      case WaslProtocol.cmdPhoneRingAlert:
        await AndroidBridge.playRingAlert(
          durationMs: (msg['duration'] as num? ?? 1800).toInt(),
        );
        break;
      case WaslProtocol.cmdPhoneGlobalAction:
        await AndroidBridge.performGlobalAction(
            msg['action']?.toString() ?? 'home');
        break;
      case WaslProtocol.cmdPhoneTap:
        await AndroidBridge.injectTap(
          (msg['x'] as num? ?? 0.5).toDouble(),
          (msg['y'] as num? ?? 0.5).toDouble(),
        );
        break;
      case WaslProtocol.cmdPhoneLongPress:
        await AndroidBridge.injectLongPress(
          (msg['x'] as num? ?? 0.5).toDouble(),
          (msg['y'] as num? ?? 0.5).toDouble(),
        );
        break;
      case WaslProtocol.cmdPhoneSwipe:
        await AndroidBridge.injectSwipe(
          (msg['x1'] as num? ?? 0.5).toDouble(),
          (msg['y1'] as num? ?? 0.7).toDouble(),
          (msg['x2'] as num? ?? 0.5).toDouble(),
          (msg['y2'] as num? ?? 0.3).toDouble(),
        );
        break;
      case WaslProtocol.cmdPhoneInputText:
        await AndroidBridge.inputText(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneListApps:
        final apps = await AndroidBridge.listInstalledApps();
        session.sendJson(WaslProtocol.cmdPhoneAppsResponse, {'apps': apps});
        break;
      case WaslProtocol.cmdPhoneLaunchApp:
        await AndroidBridge.launchApp(msg['package']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneVolume:
        await AndroidBridge.adjustVolume(msg['direction']?.toString() ?? 'up');
        break;
      case WaslProtocol.cmdPhoneRingerMode:
        await AndroidBridge.setRingerMode(
            msg['mode']?.toString() ?? 'normal');
        break;
      case WaslProtocol.cmdPhoneTorch:
        await AndroidBridge.toggleTorch(msg['enable'] == true);
        break;
      case WaslProtocol.cmdPhoneClipboard:
        await AndroidBridge.copyToClipboard(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneScreenshot:
        final q = (msg['quality'] as num? ?? 55).toInt();
        final jpg = await AndroidBridge.takeSilentScreenshot(quality: q);
        if (jpg != null) {
          session.sendFrame(WaslProtocol.framePhoneScreenshot, jpg);
        }
        break;
      case WaslProtocol.cmdPhoneStreamStart:
        await AndroidBridge.startLiveStream(
          fps: (msg['fps'] as num? ?? 6).toInt(),
          quality: (msg['quality'] as num? ?? 45).toInt(),
        );
        break;
      case WaslProtocol.cmdPhoneStreamStop:
        await AndroidBridge.stopLiveStream();
        break;
      case WaslProtocol.cmdFileMeta:
        _incomingFileName = msg['name']?.toString() ?? 'file.bin';
        break;
    }
  }

  Future<void> _handleFrameFromPc(
      int frameKind, Uint8List payload, WaslSession session) async {
    if (frameKind == WaslProtocol.framePcScreenshot && mounted) {
      setState(() => _pcScreen = payload);
    } else if (frameKind == WaslProtocol.frameFileTransfer) {
      final name = _incomingFileName ??
          'wasllink_${DateTime.now().millisecondsSinceEpoch}.bin';
      final saved = await AndroidBridge.saveReceivedFile(name, payload);
      if (saved != null) {
        session.sendJson(WaslProtocol.cmdFileSaved, {'path': saved});
        if (mounted) {
          setState(() => _receivedFiles.insert(0, '$name ← $saved'));
        }
      }
      _incomingFileName = null;
    }
  }

  @override
  void dispose() {
    _frameSub?.cancel();
    AndroidBridge.stopLiveStream();
    _engine.dispose();
    _pcIpCtrl.dispose();
    _pcPinCtrl.dispose();
    _pcTextCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: LiquidBackdrop(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                            colors: [WaslTheme.cyan, WaslTheme.indigo]),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(Icons.hub_rounded,
                          color: WaslTheme.bgDeep, size: 20),
                    ),
                    const SizedBox(width: 10),
                    const Text('وصل لينك برو',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                    const Spacer(),
                    StatusPill(
                      icon: _engine.hasConnectedPeer
                          ? Icons.link_rounded
                          : Icons.wifi_tethering_off_rounded,
                      label: _engine.hasConnectedPeer ? 'متصل' : 'جاهز',
                      color: _engine.hasConnectedPeer
                          ? WaslTheme.emerald
                          : WaslTheme.cyan,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: IndexedStack(
                  index: _tabIndex,
                  children: [
                    _buildHostTab(),
                    _buildControlPcTab(),
                    _buildPcScreenAndFilesTab(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xE6080E1F),
        indicatorColor: WaslTheme.cyan.withOpacity(0.22),
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.phonelink_setup_rounded),
              label: 'الربط والصلاحيات'),
          NavigationDestination(
              icon: Icon(Icons.touch_app_rounded), label: 'تحكم بالكمبيوتر'),
          NavigationDestination(
              icon: Icon(Icons.desktop_windows_rounded),
              label: 'الشاشة والملفات'),
        ],
      ),
    );
  }

  Widget _buildHostTab() {
    final accOk = _perms['accessibility'] == true;
    final capOk = _perms['screen_capture'] == true;
    final notifOk = _perms['notifications'] == true;

    return RefreshIndicator(
      onRefresh: _refreshState,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.security_rounded, color: WaslTheme.cyan),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('السماح للكمبيوتر بالتحكم بالهاتف',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 14.5)),
                    ),
                    Switch(
                      value: _serverActive,
                      activeColor: WaslTheme.cyan,
                      onChanged: _toggleHostServer,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'عنوان IP الهاتف: ${_localIps.isEmpty ? "شغّل Wi-Fi أو نقطة الاتصال" : _localIps.join(" / ")}',
                  style: const TextStyle(fontSize: 12.5, color: Colors.white70),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('رمز الربط (PIN): ',
                        style: TextStyle(fontSize: 13)),
                    Text(
                      _engine.pinCode,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: WaslTheme.gold,
                        letterSpacing: 3,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => setState(() => _engine.regeneratePin()),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('صلاحيات التحكم العميق (تُفعّل مرة واحدة)',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5)),
                const SizedBox(height: 10),
                _permRow('خدمة إمكانية الوصول (التنقل واللمس والقفل)', accOk,
                    () => AndroidBridge.openAccessibilitySettings()),
                const Divider(color: Colors.white10),
                _permRow('التقاط الشاشة (اللقطة الصامتة والبث المباشر)', capOk,
                    () async {
                  await AndroidBridge.requestScreenCapture();
                  await _refreshState();
                }),
                const Divider(color: Colors.white10),
                _permRow('الإشعارات الفورية والتنبيهات', notifOk, () async {
                  await AndroidBridge.requestNotificationPermission();
                  await _refreshState();
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _permRow(String title, bool ok, VoidCallback onTap) {
    return Row(
      children: [
        Icon(ok ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
            color: ok ? WaslTheme.emerald : WaslTheme.gold, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(title, style: const TextStyle(fontSize: 12.5))),
        TextButton(onPressed: onTap, child: Text(ok ? 'مُفعّل' : 'تفعيل')),
      ],
    );
  }

  Widget _buildControlPcTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('الاتصال بالكمبيوتر',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5)),
              const SizedBox(height: 8),
              if (_devices.any((d) => d.role == 'pc'))
                Wrap(
                  spacing: 6,
                  children: _devices
                      .where((d) => d.role == 'pc')
                      .map((d) => ActionChip(
                            label: Text('${d.name} (${d.ip})'),
                            onPressed: () =>
                                setState(() => _pcIpCtrl.text = d.ip),
                          ))
                      .toList(),
                ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _pcIpCtrl,
                      decoration: const InputDecoration(
                          labelText: 'IP الكمبيوتر', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _pcPinCtrl,
                      decoration: const InputDecoration(
                          labelText: 'PIN', isDense: true),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () async {
                    if (_serverActive) await _toggleHostServer(false);
                    final ok = await _engine.connectToPeer(
                      ip: _pcIpCtrl.text.trim(),
                      pin: _pcPinCtrl.text.trim(),
                    );
                    if (mounted) setState(() => _connectedToPc = ok);
                  },
                  icon: const Icon(Icons.bolt_rounded),
                  label: Text(
                      _connectedToPc ? 'متصل بالكمبيوتر' : 'اتصال بالكمبيوتر'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('لوحة لمس الفأرة',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const Spacer(),
                  Text('الحساسية: ${_touchSensitivity.toStringAsFixed(1)}x',
                      style:
                          const TextStyle(fontSize: 11, color: Colors.white60)),
                ],
              ),
              Slider(
                value: _touchSensitivity,
                min: 0.8,
                max: 3.5,
                onChanged: (v) => setState(() => _touchSensitivity = v),
              ),
              GestureDetector(
                onPanUpdate: (d) {
                  if (!_connectedToPc) return;
                  _engine.sendCommand(WaslProtocol.cmdPcMouseMove, {
                    'dx': (d.delta.dx * _touchSensitivity).round(),
                    'dy': (d.delta.dy * _touchSensitivity).round(),
                  });
                },
                onTap: () {
                  if (!_connectedToPc) return;
                  _engine.sendCommand(
                      WaslProtocol.cmdPcMouseClick, {'button': 'left'});
                },
                onDoubleTap: () {
                  if (!_connectedToPc) return;
                  _engine.sendCommand(
                      WaslProtocol.cmdPcMouseClick, {'button': 'double'});
                },
                child: Container(
                  height: 155,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: const Color(0xFF060B18),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: WaslTheme.borderGlass),
                  ),
                  child: const Center(
                    child: Text(
                      'حرّك إصبعك لتحريك الفأرة • نقرة = أيسر • نقرتان = فتح',
                      style: TextStyle(color: Colors.white54, fontSize: 11.5),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _connectedToPc
                          ? () => _engine.sendCommand(
                              WaslProtocol.cmdPcMouseClick, {'button': 'left'})
                          : null,
                      child: const Text('أيسر'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _connectedToPc
                          ? () => _engine.sendCommand(
                              WaslProtocol.cmdPcMouseClick, {'button': 'right'})
                          : null,
                      child: const Text('أيمن'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    onPressed: _connectedToPc
                        ? () => _engine.sendCommand(
                            WaslProtocol.cmdPcMouseScroll, {'delta': 180})
                        : null,
                    icon: const Icon(Icons.keyboard_arrow_up_rounded),
                  ),
                  IconButton(
                    onPressed: _connectedToPc
                        ? () => _engine.sendCommand(
                            WaslProtocol.cmdPcMouseScroll, {'delta': -180})
                        : null,
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('الوسائط والاختصارات والطاقة',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _btn('صوت +', () => _engine.sendCommand(WaslProtocol.cmdPcMedia, {'action': 'vol_up'})),
                  _btn('صوت -', () => _engine.sendCommand(WaslProtocol.cmdPcMedia, {'action': 'vol_down'})),
                  _btn('كتم', () => _engine.sendCommand(WaslProtocol.cmdPcMedia, {'action': 'vol_mute'})),
                  _btn('تشغيل/إيقاف', () => _engine.sendCommand(WaslProtocol.cmdPcMedia, {'action': 'play_pause'})),
                  _btn('ملء الشاشة', () => _engine.sendCommand(WaslProtocol.cmdPcKeyPress, {'key': 'fullscreen'})),
                  _btn('سطح المكتب', () => _engine.sendCommand(WaslProtocol.cmdPcKeyPress, {'key': 'win_d'})),
                  _btn('تبديل نافذة', () => _engine.sendCommand(WaslProtocol.cmdPcKeyPress, {'key': 'alt_tab'})),
                  _btn('قفل الكمبيوتر', () => _engine.sendCommand(WaslProtocol.cmdPcPower, {'action': 'lock'})),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _pcTextCtrl,
                      decoration: const InputDecoration(
                          labelText: 'كتابة نص على الكمبيوتر', isDense: true),
                    ),
                  ),
                  IconButton(
                    onPressed: _connectedToPc
                        ? () {
                            if (_pcTextCtrl.text.isEmpty) return;
                            _engine.sendCommand(WaslProtocol.cmdPcText,
                                {'text': _pcTextCtrl.text});
                            _pcTextCtrl.clear();
                          }
                        : null,
                    icon: const Icon(Icons.send_rounded, color: WaslTheme.cyan),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPcScreenAndFilesTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('معاينة شاشة الكمبيوتر',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const Spacer(),
                  ElevatedButton.icon(
                    onPressed: _connectedToPc
                        ? () =>
                            _engine.sendCommand(WaslProtocol.cmdPcScreenshot)
                        : null,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('تحديث اللقطة'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                height: 220,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: const Color(0xFF050812),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: WaslTheme.borderSubtle),
                ),
                child: _pcScreen == null
                    ? const Center(
                        child: Text('اضغط "تحديث اللقطة" لعرض شاشة الكمبيوتر',
                            style: TextStyle(
                                color: Colors.white54, fontSize: 12)))
                    : InteractiveViewer(
                        maxScale: 4,
                        child: Image.memory(_pcScreen!, fit: BoxFit.contain),
                      ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('الملفات المستلمة من الكمبيوتر',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              if (_receivedFiles.isEmpty)
                const Text('لم يتم استلام ملفات بعد (تُحفظ تلقائياً في التنزيلات)',
                    style: TextStyle(fontSize: 12, color: Colors.white54))
              else
                for (final f in _receivedFiles)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text('• $f',
                        style: const TextStyle(
                            fontSize: 12, color: WaslTheme.emerald)),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _btn(String label, VoidCallback onTap) {
    return OutlinedButton(
      onPressed: _connectedToPc ? onTap : null,
      child: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }
}
