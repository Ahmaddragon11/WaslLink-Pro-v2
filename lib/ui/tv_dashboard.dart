import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/config_store.dart';
import '../core/file_transfer_manager.dart';
import '../core/network_engine.dart';
import '../core/protocol.dart';
import '../platform/android_bridge.dart';
import 'qr_widget.dart';
import 'theme.dart';

class TvDashboard extends StatefulWidget {
  final WaslConfigStore config;
  final VoidCallback onConfigChanged;

  const TvDashboard({
    super.key,
    required this.config,
    required this.onConfigChanged,
  });

  @override
  State<TvDashboard> createState() => _TvDashboardState();
}

class _TvDashboardState extends State<TvDashboard> {
  late WaslNetworkEngine _engine;
  late WaslFileTransferManager _transfers;

  List<String> _ips = [];
  List<WaslSession> _peers = [];
  List<TransferTask> _tasks = [];
  List<Map<String, dynamic>> _receivedFiles = [];
  Map<String, dynamic> _perms = {};
  Uint8List? _mirrorFrame;
  String _mirrorSource = '';
  String _lastAction = 'جاهز لاستقبال التحكم والملفات من الهاتف والكمبيوتر';
  String? _pendingFileName;
  StreamSubscription? _peersSub;
  StreamSubscription? _tasksSub;
  StreamSubscription? _frameSub;
  StreamSubscription? _nativeSub;
  bool _streaming = false;

  @override
  void initState() {
    super.initState();
    _engine = WaslNetworkEngine(config: widget.config, deviceRole: 'tv');
    _transfers = WaslFileTransferManager(
      engine: _engine,
      onReceivedCompleted: _loadReceivedFiles,
    );
    // ربط صحيح 100% مع توقيع WaslNetworkEngine (msg, session) و (kind, bytes, session)
    _engine.onCommand = (msg, session) => _handleCommand(session, msg);
    _engine.onFrame = (kind, bytes, session) => _handleBinaryFrame(session, kind, bytes);

    _peersSub = _engine.connectedPeersStream.listen((p) {
      if (mounted) setState(() => _peers = p);
    });
    _tasksSub = _transfers.tasksStream.listen((t) {
      if (mounted) setState(() => _tasks = t);
    });
    _frameSub = AndroidBridge.liveFrames.listen((bytes) {
      if (_streaming) {
        for (final s in _engine.connectedPeers) {
          s.sendFrame(WaslProtocol.frameTvLive, bytes);
        }
      }
    });
    _nativeSub = AndroidBridge.nativeEvents.listen((ev) {
      final type = ev['event']?.toString() ?? '';
      if (type == 'screen_capture_state') {
        _refreshPerms();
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
    await _loadReceivedFiles();
    if (mounted) {
      setState(() {
        _ips = ips;
        _perms = perms;
      });
    }
  }

  Future<void> _refreshPerms() async {
    final perms = await AndroidBridge.checkPermissions();
    if (mounted) setState(() => _perms = perms);
  }

  Future<void> _loadReceivedFiles() async {
    final list = await AndroidBridge.listReceivedFiles();
    if (mounted) setState(() => _receivedFiles = list);
  }

  @override
  void dispose() {
    _peersSub?.cancel();
    _tasksSub?.cancel();
    _frameSub?.cancel();
    _nativeSub?.cancel();
    _transfers.dispose();
    _engine.dispose();
    super.dispose();
  }

  Future<void> _handleCommand(WaslSession session, Map<String, dynamic> msg) async {
    if (await _transfers.handleJson(session, msg)) return;

    final type = msg['type']?.toString() ?? '';
    switch (type) {
      case WaslProtocol.cmdTvRemoteKey:
        final key = msg['key']?.toString() ?? '';
        final ok = await AndroidBridge.tvRemoteKey(key);
        if (mounted) {
          setState(() => _lastAction = 'أمر ريموت: $key ${ok ? "✓" : "(فعّل إمكانية الوصول)"}');
        }
        session.sendJson(WaslProtocol.cmdAck, {'cmd': type, 'key': key, 'ok': ok});
        break;
      case WaslProtocol.cmdPhoneGlobalAction:
        await AndroidBridge.performGlobalAction(msg['action']?.toString() ?? 'home');
        break;
      case WaslProtocol.cmdPhoneInputText:
        await AndroidBridge.inputText(msg['text']?.toString() ?? '');
        if (mounted) setState(() => _lastAction = 'كتابة نص على التلفاز');
        break;
      case WaslProtocol.cmdTvOpenUrl:
      case WaslProtocol.cmdPhoneOpenUrl:
        final url = msg['url']?.toString() ?? '';
        if (url.isNotEmpty) await AndroidBridge.openUrl(url);
        if (mounted) setState(() => _lastAction = 'فتح رابط: $url');
        break;
      case WaslProtocol.cmdTvNotify:
      case WaslProtocol.cmdPhoneNotify:
        await AndroidBridge.showNotification(
          title: msg['title']?.toString() ?? 'وصل لينك',
          body: msg['body']?.toString() ?? '',
          urgent: msg['urgent'] == true,
        );
        break;
      case WaslProtocol.cmdPhoneFullBanner:
        await AndroidBridge.showFullScreenBanner(
          title: msg['title']?.toString() ?? 'تنبيه',
          body: msg['body']?.toString() ?? msg['message']?.toString() ?? '',
          withSound: msg['urgent'] == true,
        );
        break;
      case WaslProtocol.cmdPhoneFloatingNote:
      case WaslProtocol.cmdSharedNote:
        await AndroidBridge.showFloatingNote(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdPhoneSpeakTts:
        final text = msg['text']?.toString() ?? '';
        await AndroidBridge.speakText(text, loud: msg['loud'] == true);
        if (mounted) setState(() => _lastAction = 'نطق صوتي: $text');
        break;
      case WaslProtocol.cmdPhoneListApps:
        final apps = await AndroidBridge.listInstalledApps();
        session.sendJson(WaslProtocol.cmdPhoneAppsResponse, {'apps': apps, 'source': 'tv'});
        break;
      case WaslProtocol.cmdPhoneLaunchApp:
        final pkg = msg['packageName']?.toString() ?? '';
        if (pkg.isNotEmpty) {
          await AndroidBridge.launchApp(pkg);
          if (mounted) setState(() => _lastAction = 'تشغيل تطبيق: $pkg');
        }
        break;
      case WaslProtocol.cmdPhoneVolume:
        await AndroidBridge.tvRemoteKey(msg['direction']?.toString() == 'down' ? 'vol_down' : 'vol_up');
        break;
      case WaslProtocol.cmdPhoneSetChannelVolume:
        await AndroidBridge.setVolumeChannel(
          msg['channel']?.toString() ?? 'media',
          (msg['percent'] as num?)?.toInt() ?? 50,
        );
        break;
      case WaslProtocol.cmdTvScreenshot:
      case WaslProtocol.cmdPhoneScreenshot:
        final bytes = await AndroidBridge.captureSingleFrame(silent: true);
        if (bytes != null) {
          session.sendFrame(WaslProtocol.frameTvScreenshot, bytes);
        } else {
          session.sendJson(WaslProtocol.cmdStreamError, {'message': 'فعّل إذن البث على التلفاز أولاً'});
        }
        break;
      case WaslProtocol.cmdTvStreamStart:
      case WaslProtocol.cmdPhoneStreamStart:
        final ok = await AndroidBridge.startLiveStream(
          fps: (msg['fps'] as num?)?.toInt() ?? 4,
          quality: (msg['quality'] as num?)?.toInt() ?? 45,
          maxWidth: (msg['maxWidth'] as num?)?.toInt() ?? 640,
        );
        if (ok) {
          _streaming = true;
          session.sendJson(WaslProtocol.cmdStreamReady);
        } else {
          session.sendJson(WaslProtocol.cmdStreamError, {'message': 'يرجى منح إذن البث على شاشة التلفاز'});
        }
        break;
      case WaslProtocol.cmdTvStreamStop:
      case WaslProtocol.cmdPhoneStreamStop:
        _streaming = false;
        await AndroidBridge.stopLiveStream();
        break;
      case WaslProtocol.cmdTvMirrorClose:
        if (mounted) setState(() => _mirrorFrame = null);
        break;
      case WaslProtocol.cmdClipboardBroadcast:
      case WaslProtocol.cmdPhoneClipboard:
        await AndroidBridge.setClipboard(msg['text']?.toString() ?? '');
        break;
      case WaslProtocol.cmdFileMeta:
        _pendingFileName = msg['name']?.toString() ?? 'file.bin';
        break;
      case WaslProtocol.cmdSilenceAll:
        await AndroidBridge.setVolumeChannel('media', 0);
        break;
      case WaslProtocol.cmdHomeScene:
        if (msg['scene']?.toString() == 'sleep_all') {
          await AndroidBridge.setVolumeChannel('media', 0);
          await AndroidBridge.performGlobalAction('lock');
        }
        break;
    }
  }

  Future<void> _handleBinaryFrame(WaslSession session, int kind, Uint8List bytes) async {
    if (await _transfers.handleFrame(session, kind, bytes)) return;

    if (kind == WaslProtocol.framePcScreenshot ||
        kind == WaslProtocol.framePhoneLive ||
        kind == WaslProtocol.framePhoneScreenshot) {
      if (mounted) {
        setState(() {
          _mirrorFrame = bytes;
          _mirrorSource = session.peerName;
        });
      }
    } else if (kind == WaslProtocol.frameFileToPhone) {
      final name = _pendingFileName ?? 'received_${DateTime.now().millisecondsSinceEpoch}.bin';
      final saved = await AndroidBridge.saveReceivedFile(name, base64Encode(bytes));
      session.sendJson(WaslProtocol.cmdFileSaved, {'name': name, 'path': saved ?? ''});
      await _loadReceivedFiles();
      if (mounted) setState(() => _lastAction = 'تم استلام ملف: $name');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_mirrorFrame != null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(_mirrorFrame!, fit: BoxFit.contain, gaplessPlayback: true),
            Positioned(
              top: 14,
              right: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('بث مباشر من: $_mirrorSource', style: const TextStyle(fontSize: 12)),
                    const SizedBox(width: 10),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => setState(() => _mirrorFrame = null),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    final primaryIp = _ips.isNotEmpty ? _ips.first : 'جاري البحث...';
    final qrUri = WaslQrCodec.buildUri(
      ip: _ips.isNotEmpty ? _ips.first : '0.0.0.0',
      pin: widget.config.fixedPin,
      role: 'tv',
      name: widget.config.deviceName,
    );
    final accOk = _perms['accessibility'] == true;
    final castOk = _perms['screenCapture'] == true;

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.tv_rounded, size: 32, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('وصل لينك ألتيميت — وضع التلفاز v8.0', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                        Text(_lastAction, style: const TextStyle(fontSize: 12.5, color: WaslTheme.textSecondary)),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      widget.config.deviceMode = 'phone';
                      await widget.config.save();
                      widget.onConfigChanged();
                    },
                    icon: const Icon(Icons.smartphone_rounded, size: 16),
                    label: const Text('وضع الهاتف'),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  SizedBox(
                    width: 340,
                    child: WaslCard(
                      child: Column(
                        children: [
                          const SectionHeader(
                            icon: Icons.qr_code_2_rounded,
                            title: 'الاتصال الفوري عبر QR',
                            subtitle: 'امسح الرمز بكاميرا الهاتف للتحكم الفوري بالتلفاز',
                          ),
                          const SizedBox(height: 14),
                          WaslQrBox(data: qrUri, size: 172),
                          const SizedBox(height: 12),
                          Text('عنوان IP: $primaryIp', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          Text(
                            'رمز PIN الثابت: ${widget.config.fixedPin}',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.primary),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 410,
                    child: Column(
                      children: [
                        WaslExpandableCard(
                          icon: Icons.devices_rounded,
                          title: 'الأجهزة المتصلة بالتلفاز',
                          badge: '${_peers.length}',
                          child: _peers.isEmpty
                              ? const Text('بانتظار اتصال الهاتف أو الكمبيوتر...', style: TextStyle(color: WaslTheme.textSecondary))
                              : Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: _peers
                                      .map((p) => StatusDotPill(label: '${p.peerName} (${p.peerRole})', active: true))
                                      .toList(),
                                ),
                        ),
                        const SizedBox(height: 12),
                        WaslExpandableCard(
                          icon: Icons.verified_user_rounded,
                          title: 'صلاحيات التحكم بالتلفاز',
                          subtitle: 'فعّل إمكانية الوصول ليعمل ريموت الأسهم و OK بدقة',
                          child: Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              FilledButton.icon(
                                onPressed: () async {
                                  await AndroidBridge.openAccessibilitySettings();
                                  Future.delayed(const Duration(seconds: 2), _refreshPerms);
                                },
                                icon: Icon(accOk ? Icons.check_circle_rounded : Icons.accessibility_new_rounded, size: 17),
                                label: Text(accOk ? 'إمكانية الوصول مفعّلة ✓' : 'تفعيل إمكانية الوصول (مهم)'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await AndroidBridge.requestScreenCapture();
                                  await _refreshPerms();
                                },
                                icon: Icon(castOk ? Icons.check_circle_rounded : Icons.cast_rounded, size: 17),
                                label: Text(castOk ? 'بث شاشة التلفاز مفعّل ✓' : 'تفعيل بث شاشة التلفاز'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        WaslExpandableCard(
                          icon: Icons.download_done_rounded,
                          title: 'التنزيلات والملفات المستلمة',
                          badge: '${_receivedFiles.length}',
                          initiallyExpanded: _tasks.isNotEmpty || _receivedFiles.isNotEmpty,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ..._tasks.take(4).map((t) => TransferTaskTile(
                                    task: t,
                                    onCancel: () => _transfers.cancelTransfer(t.id),
                                    onOpen: t.savedPath != null ? () => AndroidBridge.openLocalFile(t.savedPath!) : null,
                                  )),
                              if (_receivedFiles.isEmpty)
                                const Text('لا توجد ملفات مستلمة بعد', style: TextStyle(fontSize: 12, color: WaslTheme.textSecondary))
                              else
                                ..._receivedFiles.take(8).map((f) => ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      leading: const Icon(Icons.insert_drive_file_rounded, size: 18),
                                      title: Text('${f['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                                      subtitle: Text(WaslFileTransferManager.formatSize((f['size'] as num?)?.toInt() ?? 0), style: const TextStyle(fontSize: 11)),
                                      trailing: OutlinedButton(
                                        onPressed: () => AndroidBridge.openLocalFile('${f['path'] ?? ''}'),
                                        child: const Text('فتح'),
                                      ),
                                    )),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
