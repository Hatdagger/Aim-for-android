import 'dart:async';

import 'package:aim_for_android/app/app_state.dart';
import 'package:aim_for_android/app/history.dart';
import 'package:aim_for_android/app/input_mode.dart';
import 'package:aim_for_android/app/qwen_commands.dart';
import 'package:aim_for_android/app/settings.dart';
import 'package:aim_for_android/oscar/aim_html.dart';
import 'package:aim_for_android/ui/qwen_menu.dart';
import 'package:aim_for_android/ui/qwen_screens.dart';
import 'package:aim_for_android/ui/retro.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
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
  final quiet = <String>[];
  @override
  void sendQuiet(String to, String text) {
    quiet.add(text);
    for (final html in replies[text] ?? const <String>[]) {
      scheduleMicrotask(() => _in.add(('qwen', ChatLine('Qwen', messageText(html), DateTime.now(), mine: false))));
    }
  }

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


    test('/lora', () {
      final l = parseLoras(messageText(bridgeLora['list']![0]))!;
      expect(l.pictureModel, 'FLUX.1 dev');
      expect(l.currentModel, 'Flux');
      expect(l.items.map((x) => x.name), ['mech-armor', 'watercolor', 'pixel-art-xl', '1990']);
      expect(l.items[0].on, isTrue);
      expect(l.items[0].strength, 0.8);
      expect(l.items[0].words, 'mecharmor, robot');
      expect(l.items[1].on, isFalse);
      expect(l.items[2].model, 'SDXL');
      expect(l.items[2].strength, 1.2);
      expect(l.items[3].model, 'Z-Image');
      expect(l.items[0].ref, 'mech-armor');
      expect(l.items[3].ref, '4');   // a name that's only digits goes by number
      expect(parseLoras(messageText(bridgeLora['empty']![0]))!.items, isEmpty);
      expect(parseLoras(said('chats')), isNull);
    });

    test('a long /lora list split over IMs', () {
      final parts = bridgeLora['long']!.map(messageText).toList();
      expect(parts.length, greaterThan(1));
      expect(parts.skip(1).every(isLoraContinuation), isTrue);
      final l = parseLoras(parts[0], parts.sublist(1))!;
      expect(l.items.length, 24);
      expect(l.currentModel, 'SDXL');
    });

    test('/lora find', () {
      final (exact, hits) = parseLoraFind(messageText(bridgeLora['find']![0]))!;
      expect(exact, isTrue);
      expect(hits.length, 2);
      expect(hits[0].title, 'Mech Armor Flux');
      expect(hits[0].model, 'Flux');
      expect(hits[0].forCurrentModel, isTrue);
      expect(hits[0].downloads, '12,345');
      expect(hits[1].title, 'Gundam style · XL');
      expect(hits[1].base, 'Pony');
      expect(hits[1].model, 'SDXL');
      expect(hits[1].forCurrentModel, isFalse);
      expect(isLoraFindAnswer('Civitai search didn\'t work: timeout'), isTrue);
      expect(isLoraFindAnswer('hello'), isFalse);
    });


    test('/app answers in pieces', () {
      final parts = bridgeApp['installs']!.map(messageText).toList();
      expect(parts.length, greaterThan(1));
      final ps = parts.map(parseAppPart).toList();
      expect(ps.every((p) => p != null && p.kind == 'installs'), isTrue);
      expect(ps.first!.count, parts.length);
      expect(isAppReply(parts.first), isTrue);
      expect(isAppFile('qwen-refs-1765833600.jpg'), isTrue);
      expect(isAppFile('Qwen_00001_.png'), isFalse);
      expect(isUnknownCommand(messageText(bridgeApp['unknown']![0]), 'app'), isTrue);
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
      SharedPreferences.setMockInitialValues({});
      final settings = AppSettings();
      await tester.runAsync(settings.load);
      await tester.binding.setSurfaceSize(const Size(360, 780));
      await tester.pumpWidget(ChangeNotifierProvider(create: (_) => InputMode(settings), child: MaterialApp(
        theme: Retro.theme(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(onPressed: () => QwenMenu(ctx, app, 'Qwen').open(), child: const Text('menu')),
            ),
          ),
        ),
      )));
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


    Future<void> openLoras(WidgetTester tester) async {
      await openMenu(tester);
      app.replies['/lora'] = bridgeLora['list']!;
      await tapMenu(tester, 'LoRAs…');
      await waitForQwen(tester);
    }

    testWidgets('LoRAs: grouped by picture model, tap to switch on and off', (tester) async {
      await openLoras(tester);
      expect(find.text('Flux (picture model now)'), findsOneWidget);
      expect(find.text('For SDXL'), findsOneWidget);
      expect(find.text('Use SDXL'), findsOneWidget);
      await tester.tap(find.text('watercolor'));
      await tester.pump();
      await tester.tap(find.text('mech-armor'));
      await tester.pump();
      expect(app.sent, ['/lora', '/lora on watercolor 1', '/lora off mech-armor']);
      await tester.tap(find.text('All off'));
      await tester.pump();
      expect(app.sent.last, '/lora off all');
    });

    testWidgets('LoRAs: dragging the slider sends one strength change', (tester) async {
      await openLoras(tester);
      final slider = find.byType(Slider).first;
      await tester.drag(slider, const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(app.sent, ['/lora', '/lora on mech-armor 0']);
    });

    testWidgets('LoRAs: remove asks first', (tester) async {
      await openLoras(tester);
      await tester.tap(find.byTooltip('Remove watercolor'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(app.sent, ['/lora', '/lora remove watercolor']);
      expect(find.text('watercolor'), findsNothing);
      await tester.ensureVisible(find.text('1990'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1990'));   // renumbered: now 3
      await tester.pump();
      expect(app.sent.last, '/lora on 3 1');
    });

    testWidgets('LoRAs: find on Civitai and download', (tester) async {
      await openLoras(tester);
      app.replies['/lora find mech'] = bridgeLora['find']!;
      await tester.tap(find.text('Find LoRAs…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'mech');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();   // the text box closes before its controller is let go
      await waitForQwen(tester);
      expect(find.text('Mech Armor Flux'), findsOneWidget);
      await tester.tap(find.text('Gundam style · XL'));
      await tester.pumpAndSettle();
      expect(find.textContaining('only works after you switch'), findsOneWidget);
      await tester.tap(find.text('Download'));
      await tester.pumpAndSettle();
      expect(app.sent, ['/lora', '/lora find mech', '/lora add 2']);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Find LoRAs…'), findsNothing);   // the LoRA screen closed
    });


    testWidgets('Picture settings: read quietly, change by tapping', (tester) async {
      await openMenu(tester);
      app.replies['/app pictures'] = bridgeApp['pictures']!;
      await tapMenu(tester, 'Picture settings…');
      await waitForQwen(tester);
      expect(app.quiet, ['/app pictures']);
      expect(app.sent, isEmpty);
      expect(find.textContaining('FLUX.1 dev', findRichText: true), findsOneWidget);
      expect(find.textContaining('SDXL', findRichText: true), findsOneWidget);
      expect(find.textContaining('Get Z-Image Turbo'), findsOneWidget);
      expect(find.text('On'), findsOneWidget);   // fast drafts, only shown for Flux
      await tester.tap(find.textContaining('SDXL', findRichText: true));
      await tester.pump();
      expect(find.textContaining('Install the clean-up'), findsOneWidget);   // not on the PC yet
      await tester.ensureVisible(find.text('3'));
      await tester.tap(find.text('3'));
      await tester.pump();
      expect(app.sent, ['/images sdxl', '/images count 3']);
    });

    testWidgets('Installs: pieces joined, progress shown, install asks first', (tester) async {
      await openMenu(tester);
      app.replies['/app installs'] = bridgeApp['installs']!;
      await tapMenu(tester, 'Installs and updates…');
      await waitForQwen(tester);
      expect(find.textContaining('2.14.1 is ready'), findsOneWidget);
      expect(find.text('Video (Wan 2.2 5B)'), findsWidgets);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      final install = find.text('Install');
      expect(install, findsWidgets);
      await tester.ensureVisible(install.first);
      await tester.tap(install.first);
      await tester.pumpAndSettle();
      expect(find.textContaining('to the PC ('), findsOneWidget);
      await tester.tap(find.text('Install').last);
      await tester.pump(const Duration(seconds: 7));   // the screen polls while downloads run
      await tester.pump(const Duration(seconds: 1));
      expect(app.sent.single, startsWith('/install '));
      expect(app.quiet.length, greaterThan(1));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets('Voice: pick when to talk and the voice', (tester) async {
      await openMenu(tester);
      app.replies['/app voice'] = bridgeApp['voice']!;
      await tapMenu(tester, 'Voice settings…');
      await waitForQwen(tester);
      await tester.tap(find.text('Always'));
      await tester.pump();
      await tester.tap(find.text('British woman'));
      await tester.pump();
      expect(app.sent, ['/voice on', '/voice bf_emma']);
    });

    testWidgets('References: clear and use one of yours', (tester) async {
      await openMenu(tester);
      app.replies['/app refs sheet'] = bridgeApp['refs']!;
      await tapMenu(tester, 'References…');
      await waitForQwen(tester);
      expect(find.text('1. mira.png'), findsOneWidget);
      await tester.tap(find.text('Clear references'));
      await tester.pump();
      expect(find.text('1. mira.png'), findsNothing);
      await tester.tap(find.text('Mira'));
      await tester.pumpAndSettle();
      expect(app.sent, ['/ref clear', '/ref use Mira']);
    });

    testWidgets('An older Qwen Launcher says to update', (tester) async {
      await openMenu(tester);
      app.replies['/app voice'] = bridgeApp['unknown']!;
      await tapMenu(tester, 'Voice settings…');
      await waitForQwen(tester);
      expect(find.textContaining('needs Qwen Launcher 2.14.0'), findsOneWidget);
    });

    testWidgets('Buttons under a picture', (tester) async {
      app = FakeQwen();
      await tester.pumpWidget(MaterialApp(
        theme: Retro.theme(),
        home: Scaffold(
          body: Builder(builder: (ctx) => QwenPictureButtons(menu: QwenMenu(ctx, app, 'Qwen'), fileName: 'Qwen_00007_.png')),
        ),
      ));
      await tester.tap(find.text('Full quality'));
      await tester.tap(find.text('3D'));
      await tester.tap(find.text('Use as reference'));
      await tester.pump();
      expect(app.sent, ['/pic redo Qwen_00007_.png', '/pic 3d Qwen_00007_.png', '/pic ref Qwen_00007_.png']);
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
