import 'dart:io';

import 'package:flutter/material.dart';

import 'ui/pc_dashboard.dart';
import 'ui/phone_dashboard.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WaslLinkApp());
}

class WaslLinkApp extends StatelessWidget {
  const WaslLinkApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'وصل لينك برو — WaslLink Pro',
      debugShowCheckedModeBanner: false,
      theme: WaslTheme.buildDarkTheme(),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: Platform.isWindows ? const PcDashboard() : const PhoneDashboard(),
    );
  }
}
