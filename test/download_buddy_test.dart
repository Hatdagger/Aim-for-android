import 'dart:async';

import 'package:aim_for_android/app/download_buddy.dart';
import 'package:aim_for_android/app/input_mode.dart';
import 'package:aim_for_android/app/settings.dart';
import 'package:aim_for_android/ui/retro.dart';
import 'package:aim_for_android/oscar/aim_html.dart';
import 'package:aim_for_android/ui/downloads_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'download_buddy_samples.dart';

class FakeLink implements DownloadLink {
  final sent = <String>[];
  final ctl = StreamController<(String, String)>.broadcast();
  bool online = true;
  @override
  String displayName(String sn) => sn;
  @override
  bool isOnline(String sn) => online;
  @override
  void sendHidden(String sn, String text) => sent.add(text);
  @override
  Stream<(String, String)> get replies => ctl.stream;
  final filesSent = <String>[];
  @override
  Future<String?> pickAndSendFile(BuildContext context, String sn) async {
    filesSent.add(sn);
    return 'DownloadBuddy-1.4.0.zip';
  }

  void reply(List<String> parts) {
    for (final p in parts) {
      ctl.add(('dlbuddy', p));
    }
  }
}

DlSnapshot _snap() {
  final a = DlAssembler();
  Map<String, dynamic>? out;
  for (final p in snapshotParts) {
    out = a.add(parseDlPart(p)!) ?? out;
  }
  return DlSnapshot.fromJson(out!);
}

void main() {
  group('contract', () {
    test('parts join into the snapshot', () {
      final s = _snap();
      expect(s.owner, isTrue);
      expect(s.jobs.length, 17);
      expect(s.jobs[3].title, 'Slow one <&> "quotes"');
      expect(s.jobs[3].stuck, isTrue);
      expect(s.jobs[4].where, 'YouTube › Cat Channel');
      expect(s.outside, 'https://mymovies.duckdns.org');
      expect(s.update.known, isFalse, reason: 'older buddies send no update info');
      expect(s.summary, '1 downloading · 13 waiting · 2 failed · 1 done');
      expect(s.busy, isTrue);
    });

    test('the same parts survive the trip through AIM HTML', () {
      final a = DlAssembler();
      Map<String, dynamic>? out;
      for (final h in snapshotHtml) {
        final text = messageText(h);
        expect(isDownloadAppReply(text), isTrue);
        out = a.add(parseDlPart(text)!) ?? out;
      }
      expect(DlSnapshot.fromJson(out!).jobs[3].title, 'Slow one <&> "quotes"');
    });

    test('incomplete or broken answers give nothing', () {
      final a = DlAssembler();
      expect(a.add(parseDlPart(snapshotParts.first)!), isNull);
      expect(a.add(const DlPart('downloads', 2, 2, 'not json')), isNull);
      expect(parseDlPart('hello'), isNull);
      expect(isDownloadAppReply('DLBuddyApp note 1/1 {"api":1}'), isTrue);
      expect(isDownloadAppReply('Done: Movies › Alien'), isFalse);
    });

    test('status lines and filters', () {
      final s = _snap();
      expect(s.jobs[0].statusText, 'Downloading 42% · 3.1MiB/s · 02:10 left');
      expect(s.jobs[1].statusText, 'Failed: [youtube] x: Incomplete YouTube ID x');
      expect(s.jobs[3].statusText, 'Waiting to try again (try 3): timed out');
      expect([for (final j in s.jobs) if (dlMatches(j, DlFilter.failed)) j.id], [2, 3]);
      expect([for (final j in s.jobs) if (dlMatches(j, DlFilter.stuck)) j.id], [4]);
      expect(dlCommand('remove', {3, 2}), '/app do remove 2 3');
      expect(looksLikeDownloadBuddyProfile('Download Buddy\nSend me links'), isTrue);
    });
  });

  group('screen', () {
    Future<void> show(WidgetTester t, FakeLink link) async {
      SharedPreferences.setMockInitialValues({});
      final settings = AppSettings();
      await t.runAsync(settings.load);
      await t.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(ChangeNotifierProvider(
          create: (_) => InputMode(settings),
          child: MaterialApp(
              theme: Retro.theme(),
              home: DownloadsScreen(link: link, screenName: 'DLBuddy', refreshEvery: const Duration(seconds: 10)))));
    }

    Future<FakeLink> open(WidgetTester t) async {
      final link = FakeLink();
      await show(t, link);
      expect(link.sent, ['/app downloads']);
      link.reply(snapshotParts);
      await t.pump();
      return link;
    }

    Future<void> tap(WidgetTester t, String label) async {
      await t.ensureVisible(find.text(label));
      await t.pump();
      await t.tap(find.text(label));
      await t.pump();
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
    }

    testWidgets('shows the queue and removes the failed ones in one go', (t) async {
      final link = await open(t);
      expect(find.text('1 downloading · 13 waiting · 2 failed · 1 done'), findsOneWidget);
      expect(find.textContaining('Night of the Living Dead'), findsOneWidget);
      await tap(t, 'Select failed');
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.text('Failed (2)'), findsOneWidget);
      await tap(t, 'Remove');
      expect(link.sent.last, '/app do remove 2 3');
      expect(find.text('2 selected'), findsNothing);
      await close(t);
    });

    testWidgets('select stuck, then retry', (t) async {
      final link = await open(t);
      await tap(t, 'Select stuck');
      expect(find.text('1 selected'), findsOneWidget);
      await tap(t, 'Retry');
      expect(link.sent.last, '/app do retry 4');
      await close(t);
    });

    testWidgets('tap rows to pick several, then cancel', (t) async {
      final link = await open(t);
      await t.tap(find.textContaining('#1  Night'));
      await t.tap(find.textContaining('#5  My Cat'));
      await t.pump();
      expect(find.text('2 selected'), findsOneWidget);
      await tap(t, 'Cancel');
      expect(link.sent.last, '/app do cancel 1 5');
      await close(t);
    });

    testWidgets('add a link as a movie', (t) async {
      final link = await open(t);
      await t.enterText(find.byType(TextField), 'https://archive.org/details/night');
      await tap(t, 'Movie');
      await tap(t, 'Add');
      expect(link.sent.last, '/app do movie https://archive.org/details/night');
      await close(t);
    });

    testWidgets('a big batch asks first', (t) async {
      final link = await open(t);
      link.reply(confirmNote);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Lots of files'), findsOneWidget);
      await t.tap(find.text('Get them all'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(link.sent.last, '/app do yes');
      await close(t);
    });

    testWidgets('owner buttons and refresh while busy', (t) async {
      final link = await open(t);
      await tap(t, 'Pause');
      expect(link.sent.last, '/app do pause');
      await tap(t, 'Sort Drop folder');
      expect(link.sent.last, '/app do sort');
      final n = link.sent.length;
      await t.pump(const Duration(seconds: 11));
      expect(link.sent.length, n, reason: 'just asked: no refresh yet');
      await t.pump(const Duration(seconds: 10));
      expect(link.sent.length, n + 1);
      expect(link.sent.last, '/app downloads');
      await close(t);
    });

    testWidgets('update: send the zip, then Install, or go back', (t) async {
      final link = FakeLink();
      await show(t, link);
      link.reply(updateIdleParts);
      await t.pump();
      expect(find.text('Download Buddy 1.3.0'), findsOneWidget);
      await tap(t, 'Send update…');
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(find.text('Pick zip'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(link.filesSent, ['DLBuddy']);
      expect(find.textContaining('Sending DownloadBuddy-1.4.0.zip'), findsOneWidget);
      // the buddy got it: an Install button shows up
      link.reply(updateReadyParts);
      await t.pump();
      await t.pump();
      expect(find.textContaining('1.4.0 is ready'), findsOneWidget);
      await tap(t, 'Install');
      expect(link.sent.last, '/app do update now');
      link.reply(updateInstallingParts);
      await t.pump();
      expect(find.textContaining('Installing Download Buddy 1.4.0'), findsOneWidget);
      // while it installs the screen keeps asking, to see it come back
      final n = link.sent.length;
      await t.pump(const Duration(seconds: 21));
      expect(link.sent.length, greaterThan(n));
      // going back asks first
      link.reply(updateIdleParts);
      await t.pump();
      await tap(t, 'Go back to 1.2.0');
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(find.text('Go back').last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(link.sent.last, '/app do update back');
      await close(t);
    });

    testWidgets('offline buddy says so', (t) async {
      final link = FakeLink()..online = false;
      await show(t, link);
      await t.pump();
      expect(find.textContaining('is offline'), findsOneWidget);
      expect(link.sent, isEmpty);
      await close(t);
    });
  });
}
