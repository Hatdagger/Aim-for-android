import 'package:aim_for_android/ui/retro.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('lists have no Android stretch or glow (it could stick as a gray film)', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(MaterialApp(
        theme: Retro.theme(),
        scrollBehavior: const RetroScrollBehavior(),
        home: Scaffold(
          body: ListView(reverse: true, children: [for (var i = 0; i < 40; i++) Text('line $i')]),
        ),
      ));
      expect(find.byType(StretchingOverscrollIndicator), findsNothing);
      expect(find.byType(GlowingOverscrollIndicator), findsNothing);
      // Pulling past the end still leaves the list where it was.
      await tester.drag(find.text('line 0'), const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(find.text('line 0'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
