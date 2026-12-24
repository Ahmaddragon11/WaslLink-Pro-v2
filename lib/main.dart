import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/config_store.dart';
import 'platform/android_bridge.dart';
import 'ui/pc_dashboard.dart';
import 'ui/phone_dashboard.dart';
import 'ui/theme.dart';
import 'ui/tv_dashboard.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  bool isTv = false;
  if (Platform.isAndroid) {
    isTv = await AndroidBridge.isTvDevice();
  }
  final defaultName = Platform.isWindows
      ? (Platform.environment['COMPUTERNAME'] ?? 'الكمبيوتر')
      : (isTv ? 'تلفاز المنزل' : 'هاتف الأندرويد');
  final cfg = await WaslConfigStore.load(defaultName: defaultName);
  runApp(WaslLinkHomeApp(initialConfig: cfg, detectedTv: isTv));
}

class WaslLinkHomeApp extends StatefulWidget {
  final WaslConfigStore initialConfig;
  final bool detectedTv;

  const WaslLinkHomeApp({
    super.key,
    required this.initialConfig,
    required this.detectedTv,
  });

  @override
  State<WaslLinkHomeApp> createState() => _WaslLinkHomeAppState();
}

class _WaslLinkHomeAppState extends State<WaslLinkHomeApp> {
  late WaslConfigStore _cfg;

  @override
  void initState() {
    super.initState();
    _cfg = widget.initialConfig;
  }

  void _refresh() => setState(() {});

  Widget _resolveHome() {
    if (Platform.isWindows) {
      return PcDashboard(config: _cfg, onConfigChanged: _refresh);
    }
    final useTv = _cfg.deviceMode == 'tv' ||
        (_cfg.deviceMode == 'auto' && widget.detectedTv);
    if (useTv) {
      return TvDashboard(config: _cfg, onConfigChanged: _refresh);
    }
    return PhoneDashboard(config: _cfg, onConfigChanged: _refresh);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'وصل لينك ألتيميت — WaslLink Ultimate v8.0',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: WaslTheme.buildTheme(_cfg.accentKey),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: _resolveHome(),
      ),
    );
  }
}
