import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/config_store.dart';
import 'ui/pc_dashboard.dart';
import 'ui/phone_dashboard.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final defaultName = Platform.isWindows
      ? (Platform.environment['COMPUTERNAME'] ?? 'كمبيوتر أحمد')
      : 'هاتف الأندرويد';
  final cfg = await WaslConfigStore.load(defaultName: defaultName);
  runApp(WaslLinkInfinityApp(initialConfig: cfg));
}

class WaslLinkInfinityApp extends StatefulWidget {
  final WaslConfigStore initialConfig;
  const WaslLinkInfinityApp({super.key, required this.initialConfig});

  @override
  State<WaslLinkInfinityApp> createState() => _WaslLinkInfinityAppState();
}

class _WaslLinkInfinityAppState extends State<WaslLinkInfinityApp> {
  late WaslConfigStore _cfg;

  @override
  void initState() {
    super.initState();
    _cfg = widget.initialConfig;
  }

  void _refreshTheme() => setState(() {});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'وصل لينك إنفينيتي — WaslLink v5.0',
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
        child: Platform.isAndroid
            ? PhoneDashboard(config: _cfg, onConfigChanged: _refreshTheme)
            : PcDashboard(config: _cfg, onConfigChanged: _refreshTheme),
      ),
    );
  }
}
