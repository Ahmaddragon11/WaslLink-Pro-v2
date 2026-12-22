import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wasllink/main.dart';

void main() {
  testWidgets('WaslLink app renders', (WidgetTester tester) async {
    await tester.pumpWidget(const WaslLinkApp());
    await tester.pump();

    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
