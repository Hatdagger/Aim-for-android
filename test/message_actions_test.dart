import 'package:aim_for_android/app/history.dart';
import 'package:aim_for_android/ui/message_actions.dart';
import 'package:aim_for_android/ui/retro.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('long press on a message offers Copy, and copies the text', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    final line = ChatLine('buddy', 'hello there friend', DateTime(2026, 12, 10, 9, 30), mine: false);
    await tester.pumpWidget(MaterialApp(
      theme: Retro.theme(),
      home: Scaffold(
        body: MessageMenuTarget(line: line, conversation: () => [line], child: Text(line.text)),
      ),
    ));
    await tester.longPress(find.text('hello there friend'));
    await tester.pumpAndSettle();
    expect(find.text('Copy message'), findsOneWidget);
    expect(find.text('Select text…'), findsOneWidget);
    await tester.tap(find.text('Copy message'));
    await tester.pumpAndSettle();
    expect(copied, 'hello there friend');
    expect(find.text('Message copied'), findsOneWidget);
  });

  testWidgets('Select text shows the message as selectable text', (tester) async {
    final line = ChatLine('buddy', 'pick some of these words', DateTime(2026, 12, 10), mine: false);
    await tester.pumpWidget(MaterialApp(
      theme: Retro.theme(),
      home: Scaffold(
        body: MessageMenuTarget(line: line, conversation: () => [line], child: Text(line.text)),
      ),
    ));
    await tester.longPress(find.text('pick some of these words'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select text…'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsOneWidget);
  });

  testWidgets('a reversed message list opens on the newest message', (tester) async {
    final scroll = ScrollController();
    final lines = List.generate(200, (i) => 'message $i');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(fit: StackFit.expand, children: [
          ListView.builder(
            controller: scroll,
            reverse: true,
            itemCount: lines.length,
            itemBuilder: (_, i) => SizedBox(height: 40, child: Text(lines[lines.length - 1 - i])),
          ),
          JumpToNewest(scroll: scroll),
        ]),
      ),
    ));
    expect(find.text('message 199'), findsOneWidget);
    expect(find.text('message 0'), findsNothing);
    expect(find.text('Newest'), findsNothing);
    scroll.jumpTo(2000);
    await tester.pump();
    expect(find.text('Newest'), findsOneWidget);
    await tester.tap(find.text('Newest'));
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    expect(find.text('message 199'), findsOneWidget);
  });
}
