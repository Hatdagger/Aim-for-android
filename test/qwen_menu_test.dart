import 'dart:async';

import 'package:aim_for_android/app/app_state.dart';
import 'package:aim_for_android/app/history.dart';
import 'package:aim_for_android/app/input_mode.dart';
import 'package:aim_for_android/app/qwen_commands.dart';
import 'package:aim_for_android/app/settings.dart';
import 'package:aim_for_android/oscar/aim_html.dart';
import 'package:aim_for_android/ui/qwen_menu.dart';
import 'package:aim_for_android/ui/retro.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'qwen_bridge_samples.dart';

String said(String key) => messageText(bridgeHtml[key]!);

/// Stands in for the app and the bridge: records what the menu sends and answers it.
class FakeQwen implements QwenLink {
  final sent = <String>[];
  final replies = <String, List<String>>{};   // command -> IMs (HTML) the bridge answers with
  final _in = StreamController<(String, ChatLine)>.broadcast();

  @override
  String displayName(String sn) => sn;
  @override
  bool isOnline(String sn) => true;
  @override
  Stream<(String, ChatLine)> get incoming => _in.stream;
  @override
  void send(String to, String text) {
    sent.add(text);
    for (final html in replies[text] ?? const <String>[]) {
      scheduleMicrotask(() => _in.add(('qwen', ChatLine('Qwen', messageText(html), DateTime.now(), mine: false))));
    }
  }
}

void main() {
  group('reading what the bridge says', () {
    test('/chats', () {
      final l = parseChats(said('chats'))!;
      expect(l.folder, 'Zelda recomp');
      expect(l.items.map((i) => i.number), [1, 2, 3]);
      expect(l.items[0].name, 'Fix the <audio> mixer');
      expect(l.items[0].here, isTrue);
      expect(l.items[0].detail, '5m ago');
      expect(l.items[1].name, 'Symbols & stuff');
      expect(l.items[1].here, isFalse);
      expect(l.items[2].name, '1. weird title');
    });

    test('an empty folder', () {
      final l = parseChats(said('nochats'))!;
      expect(l.folder, 'Just chatting');
      expect(l.items, isEmpty);
    });

    test('a long /chats list split over two IMs', () {
      final parts = bridgeLongChats.map(messageText).toList();
      expect(parts.length, 2);
      expect(isListContinuation(parts[1]), isTrue);
      final l = parseChats(parts[0], parts.sublist(1))!;
      expect(l.items.length, 25);
      expect(l.items.last.number, 25);
      expect(l.more, 7);
    });

    test('/folders', () {
      final l = parseFolders(said('folders'))!;
      expect(l.items.map((i) => i.name), ['General', 'Zelda recomp', 'Just chatting']);
      expect(l.items[1].here, isTrue);
      expect(l.items[0].detail, '4 chats');
      expect(l.items[2].detail, '0 chats');
    });

    test('/model', () {
      final (cur, models) = parseModels(said('model'))!;
      expect(cur, 'qwen3.5:9b');
      expect(models, ['qwen3.5:9b', 'qwen2.5-coder:7b', 'huihui_ai/qwen3.5-abliterated:9b']);
    });

    test('/notes', () {
      expect(parseNotes(said('notes')), ('Zelda recomp', 'Use MIPS names.\nBe brief.'));
      expect(parseNotes(said('notesnone')), ('General', ''));
    });

    test('delete asks for yes', () {
      expect(asksForYes(said('del')), isTrue);
      expect(asksForYes(said('chats')), isFalse);
    });

    test('number lists for /delete', () {
      expect(numberList([3, 1]), '1,3');
      expect(numberList([1, 2, 3, 4, 7]), '1-4,7');
      expect(numberList([5, 6]), '5,6');
    });

    test('spotting Qwen', () {
      expect(qwenByName('QwenUnfiltered'), isTrue);
      expect(qwenByName('Truck'), isFalse);
      expect(looksLikeQwenReply(said('chats')), isTrue);
      expect(looksLikeQwenReply(said('folders')), isTrue);
      expect(looksLikeQwenReply(said('model')), isTrue);
      expect(looksLikeQwenReply('Folders:\nnot really'), isFalse);
      expect(looksLikeQwenReply('hey whats up'), isFalse);
      // The bridge's own profiles (qwen_aim/config.py DEFAULT_PROFILE and CHAT_PROFILE).
      expect(looksLikeQwenProfile(htmlToText('Qwen: a local AI buddy running on my PC.<BR>IM me anything. Type /help for commands.')), isTrue);
      expect(looksLikeQwenProfile(htmlToText('QwenUnfiltered: an uncensored local AI buddy running on my PC.<BR>Type /help for commands.')), isTrue);
      expect(looksLikeQwenProfile('I like trucks and skating'), isFalse);
    });
  });

  group('the Qwen menu', () {
    late FakeQwen app;

    /// Lets the fake bridge answer and the list settle (long lists come in pieces).
    Future<void> waitForQwen(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 600));
      }
      await tester.pumpAndSettle();
    }

    Future<void> tapMenu(WidgetTester tester, String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
    }

    Future<void> openMenu(WidgetTester tester) async {
      app = FakeQwen();
      await tester.binding.setSurfaceSize(const Size(360, 780));
      await tester.pumpWidget(MaterialApp(
        theme: Retro.theme(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(onPressed: () => QwenMenu(ctx, app, 'Qwen').open(), child: const Text('menu')),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('menu'));
      await tester.pumpAndSettle();
    }

    testWidgets('Switch chat lists the chats and opens the one picked', (tester) async {
      await openMenu(tester);
      app.replies['/chats'] = [bridgeHtml['chats']!];
      await tapMenu(tester, 'Switch chat…');
      await waitForQwen(tester);
      expect(find.text('Symbols & stuff'), findsOneWidget);
      expect(find.text('open now  '), findsOneWidget);
      await tester.tap(find.text('Symbols & stuff'));
      await tester.pumpAndSettle();
      expect(app.sent, ['/chats', '/open 2']);
    });

    testWidgets('Delete chats: pick several, confirm, and the yes is sent for you', (tester) async {
      await openMenu(tester);
      app.replies['/chats'] = [bridgeHtml['chats']!];
      app.replies['/delete 1,3'] = [bridgeHtml['del']!];
      await tapMenu(tester, 'Delete chats…');
      await waitForQwen(tester);
      await tester.tap(find.text('Fix the <audio> mixer'));
      await tester.tap(find.text('1. weird title'));
      await tester.pump();
      await tester.tap(find.text('Delete 2'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Delete these 2 chats on the PC?'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await waitForQwen(tester);
      expect(app.sent, ['/chats', '/delete 1,3', 'yes']);
    });

    testWidgets('Delete folder can move its chats to another folder', (tester) async {
      await openMenu(tester);
      app.replies['/folders'] = [bridgeHtml['folders']!];
      app.replies['/delfolder 2 move 1'] = [bridgeHtml['del']!];
      await tapMenu(tester, 'Delete folder…');
      await waitForQwen(tester);
      await tester.tap(find.text('Zelda recomp'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move them to another folder'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('General'));
      await waitForQwen(tester);
      expect(app.sent, ['/folders', '/delfolder 2 move 1', 'yes']);
    });

    testWidgets('Model picker switches by number', (tester) async {
      await openMenu(tester);
      app.replies['/model'] = [bridgeHtml['model']!];
      await tapMenu(tester, 'Model…');
      await waitForQwen(tester);
      await tester.tap(find.text('qwen2.5-coder:7b'));
      await tester.pumpAndSettle();
      expect(app.sent, ['/model', '/model 2']);
    });

    testWidgets('plain buttons send their command', (tester) async {
      await openMenu(tester);
      await tapMenu(tester, 'Stop reply');
      await tester.pumpAndSettle();
      expect(app.sent, ['/stop']);
    });

    testWidgets('Cancel while waiting sends nothing more', (tester) async {
      await openMenu(tester);
      await tapMenu(tester, 'Switch folder…');   // no reply set up: Qwen stays quiet
      await tester.pumpAndSettle();
      expect(find.textContaining('Asking Qwen'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(app.sent, ['/folders']);
      expect(find.textContaining('Asking Qwen'), findsNothing);
    });

    test('Qwen buddies: by name, by what they say, or by your choice', () async {
      SharedPreferences.setMockInitialValues({});
      final s = AppSettings();
      await s.load();
      final a = AppState(s, InputMode(s));
      expect(a.isQwenBuddy('QwenUnfiltered'), isTrue);
      expect(a.isQwenBuddy('Truck'), isFalse);
      s.setQwenMenuFor('Truck', true);
      expect(a.isQwenBuddy('truck'), isTrue);
      s.setQwenMenuFor('Qwen Unfiltered', false);
      expect(a.isQwenBuddy('QwenUnfiltered'), isFalse);
    });
  });
}
