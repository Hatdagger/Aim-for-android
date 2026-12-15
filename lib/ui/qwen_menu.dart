import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/history.dart';
import '../app/qwen_commands.dart';
import '../oscar/bytes.dart';
import 'retro.dart';
import 'qwen_lora_screen.dart';
import 'qwen_screens.dart';
import 'retro_text_field.dart';

/// The Qwen menu: every command the Qwen AIM bridge understands, as buttons
/// and pickers, so you never have to remember or type /commands.
///
/// It talks to Qwen the normal way: it sends the command as an IM (you see it
/// in the chat, like typing it) and, for pickers, reads Qwen's answer.
class QwenMenu {
  final BuildContext context;
  final QwenLink app;
  final String screenName;
  QwenMenu(this.context, this.app, this.screenName);

  /// The menu for [screenName], talking through the app's IM connection.
  factory QwenMenu.of(BuildContext context, AppState app, String screenName) =>
      QwenMenu(context, AppQwenLink(app), screenName);

  String get _name => app.displayName(screenName);
  String get buddyName => _name;

  /// Opens the menu. Commands run after it closes.
  Future<void> open() async {
    final action = await showRetroDialog<Future<void> Function()>(context,
        title: 'Qwen Commands - $_name', builder: (ctx) => _MenuBody(menu: this, dialog: ctx));
    if (action != null && context.mounted) await action();
  }

  // ------------------------------------------------------------------ sending

  void _send(String command) => app.send(screenName, command);

  /// Sends [command] and waits for the first IM from Qwen that [match]es,
  /// plus any IMs that continue a list split into pieces. Shows "Asking
  /// Qwen…" with Cancel meanwhile. null when cancelled or Qwen didn't answer.
  Future<List<String>?> ask(String command, bool Function(String) match,
      {Duration timeout = const Duration(seconds: 120), bool Function(String)? continues}) async {
    if (!app.isOnline(screenName)) {
      await showRetroMessage(context, 'Qwen', '$_name is offline, so it can\'t answer right now. '
          'Start Qwen Launcher on the PC (or wait for it to sign on) and try again.');
      return null;
    }
    final key = normalizeSn(screenName);
    final done = Completer<List<String>?>();
    final got = <String>[];
    Timer? settle;
    void finish() {
      if (!done.isCompleted) done.complete(List.of(got));
    }

    final sub = app.incoming.listen((e) {
      if (e.$1 != key || e.$2.system) return;
      final text = e.$2.text;
      if (got.isEmpty) {
        if (!match(text)) return;
        got.add(text);
      } else if ((continues ?? isListContinuation)(text)) {
        got.add(text);
      } else {
        return;
      }
      settle?.cancel();
      settle = Timer(const Duration(milliseconds: 1500), finish);   // long lists come in pieces
    });
    final giveUp = Timer(timeout, () {
      if (!done.isCompleted) done.complete(null);
    });
    _send(command);
    var waiting = true;
    final ctx = context;
    final dialog = showRetroDialog<void>(ctx, title: 'Qwen', builder: (c) {
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Text('Asking $_name…\n\nIf Qwen is in the middle of a reply, it answers when that is done.'),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: RetroButton(autofocus: true, onPressed: () => Navigator.of(c).pop(), child: const Text('Cancel')),
        ),
      ]);
    });
    unawaited(dialog.then((_) {
      waiting = false;
      if (!done.isCompleted) done.complete(const <String>[]);   // cancelled
    }));
    final result = await done.future;
    unawaited(sub.cancel());
    settle?.cancel();
    giveUp.cancel();
    if (waiting && ctx.mounted) Navigator.of(ctx, rootNavigator: true).pop();
    if (result == null && ctx.mounted) {
      await showRetroMessage(ctx, 'Qwen', '$_name didn\'t answer in time. If it\'s busy with a long reply, '
          'tap Stop reply in this menu or try again when it\'s done.');
      return null;
    }
    return (result == null || result.isEmpty) ? null : result;
  }

  /// Asks the bridge for a screen's state ("/app pictures" ...), quietly: neither the question nor the
  /// answer shows in the chat. null when it didn't answer (or is too old to know /app; then it says so).
  /// [quiet]: no "Asking…" box (for refreshing a screen that's already open).
  Future<Map<String, dynamic>?> askApp(String what, {bool quiet = false, Duration timeout = const Duration(seconds: 40)}) async {
    if (!app.isOnline(screenName)) {
      if (!quiet) {
        await showRetroMessage(context, 'Qwen', '$_name is offline, so it can\'t answer right now. '
            'Start Qwen Launcher on the PC (or wait for it to sign on) and try again.');
      }
      return null;
    }
    final kind = what.split(' ').first;
    final key = normalizeSn(screenName);
    final done = Completer<Object?>();
    final parts = <int, String>{};
    final sub = app.incoming.listen((e) {
      if (e.$1 != key || e.$2.system || done.isCompleted) return;
      final text = e.$2.text;
      if (isUnknownCommand(text, 'app')) {
        done.complete('old');
        return;
      }
      final p = parseAppPart(text);
      if (p == null || (p.kind != kind && p.kind != 'error')) return;
      parts[p.index] = p.data;
      if (parts.length == p.count) {
        try {
          done.complete(jsonDecode([for (var i = 1; i <= p.count; i++) parts[i] ?? ''].join()));
        } catch (_) {
          done.complete(null);
        }
      }
    });
    final giveUp = Timer(timeout, () {
      if (!done.isCompleted) done.complete(null);
    });
    app.sendQuiet(screenName, '/app $what');
    var waiting = !quiet;
    final ctx = context;
    if (!quiet) {
      unawaited(showRetroDialog<void>(ctx, title: 'Qwen', builder: (c) {
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.all(10), child: Text('Asking $_name…')),
          Align(
            alignment: Alignment.centerRight,
            child: RetroButton(autofocus: true, onPressed: () => Navigator.of(c).pop(), child: const Text('Cancel')),
          ),
        ]);
      }).then((_) {
        waiting = false;
        if (!done.isCompleted) done.complete('cancel');
      }));
    }
    final r = await done.future;
    unawaited(sub.cancel());
    giveUp.cancel();
    if (waiting && ctx.mounted) Navigator.of(ctx, rootNavigator: true).pop();
    if (r == 'cancel') return null;
    if (r == 'old') {
      if (!quiet && ctx.mounted) {
        await showRetroMessage(ctx, 'Update Qwen Launcher', 'This screen needs Qwen Launcher 2.14.0 or newer on the PC. '
            'Send File it the new QwenLauncher zip, then tap Install update in this menu.');
      }
      return null;
    }
    if (r is! Map<String, dynamic>) {
      if (!quiet && ctx.mounted) {
        await showRetroMessage(ctx, 'Qwen', '$_name didn\'t answer in time. Try again in a moment.');
      }
      return null;
    }
    if (r['error'] != null) {
      if (!quiet && ctx.mounted) await showRetroMessage(ctx, 'Qwen', 'Qwen couldn\'t answer: ${r['error']}');
      return null;
    }
    return r;
  }

  Future<QwenList?> _chats() async {
    final r = await ask('/chats', (t) => parseChats(t) != null);
    return r == null ? null : parseChats(r.first, r.sublist(1));
  }

  Future<QwenList?> _folders() async {
    final r = await ask('/folders', (t) => parseFolders(t) != null);
    return r == null ? null : parseFolders(r.first, r.sublist(1));
  }

  // ------------------------------------------------------------------ flows

  Future<void> switchChat() async {
    final list = await _chats();
    if (list == null || !context.mounted) return;
    if (list.items.isEmpty) {
      return showRetroMessage(context, 'Switch Chat', 'There are no chats in ${list.folder} yet. '
          'Use New chat, or Switch folder to look in another folder.');
    }
    final pick = await pickOne(context, 'Chats in ${list.folder}', list.items,
        footer: list.more > 0 ? '${list.more} older chats aren\'t listed.' : null);
    if (pick != null) _send('/open ${pick.number}');
  }

  Future<void> deleteChats() async {
    final list = await _chats();
    if (list == null || !context.mounted) return;
    if (list.items.isEmpty) {
      return showRetroMessage(context, 'Delete Chats', 'There are no chats in ${list.folder}.');
    }
    final picked = await pickMany(context, 'Delete chats in ${list.folder}', list.items, verb: 'Delete');
    if (picked == null || picked.isEmpty || !context.mounted) return;
    final names = picked.take(8).map((i) => '• ${i.name}').join('\n') +
        (picked.length > 8 ? '\n…and ${picked.length - 8} more' : '');
    final ok = await confirm(context, 'Delete Chats',
        'Delete ${picked.length == 1 ? 'this chat' : 'these ${picked.length} chats'} on the PC? This can\'t be undone.\n\n$names',
        yes: 'Delete');
    if (!ok || !context.mounted) return;
    await _deleteWithYes('/delete ${numberList(picked.map((i) => i.number))}');
  }

  /// The bridge asks "Reply yes to delete"; you already said yes here.
  Future<void> _deleteWithYes(String command) async {
    final r = await ask(command, (t) => asksForYes(t) || t.startsWith('Deleted') || t.startsWith('No ') ||
        t.startsWith('There\'s no') || t.contains(' is the only folder'));
    if (r != null && asksForYes(r.first)) _send('yes');
  }

  Future<void> newChat() async {
    final title = await askText(context, 'New Chat', 'Title (optional)', allowEmpty: true);
    if (title != null) _send(title.isEmpty ? '/new' : '/new $title');
  }

  Future<void> renameChat() async {
    final title = await askText(context, 'Rename Chat', 'New title for the open chat');
    if (title != null) _send('/rename $title');
  }

  Future<void> moveChat() async {
    final list = await _folders();
    if (list == null || !context.mounted) return;
    final pick = await pickOne(context, 'Move the open chat to…', list.items);
    if (pick != null) _send('/move ${pick.number}');
  }

  Future<void> switchFolder() async {
    final list = await _folders();
    if (list == null || !context.mounted) return;
    final pick = await pickOne(context, 'Folders', list.items);
    if (pick != null) _send('/folder ${pick.number}');
  }

  Future<void> newFolder() async {
    final name = await askText(context, 'New Folder', 'Folder name (for example Zelda recomp)');
    if (name != null) _send('/newfolder $name');
  }

  Future<void> deleteFolder() async {
    final list = await _folders();
    if (list == null || !context.mounted) return;
    if (list.items.length < 2) {
      return showRetroMessage(context, 'Delete Folder', 'That\'s the only folder, so it has to stay.');
    }
    final f = await pickOne(context, 'Delete which folder?', list.items);
    if (f == null || !context.mounted) return;
    final hasChats = !f.detail.startsWith('0 ');
    var command = '/delfolder ${f.number}';
    if (hasChats) {
      final keep = await choose(context, 'Delete ${f.name}', '${f.name} has ${f.detail}. What should happen to them?',
          ['Move them to another folder', 'Delete them too']);
      if (keep == null || !context.mounted) return;
      if (keep == 0) {
        final others = list.items.where((x) => x.number != f.number).toList();
        final dest = await pickOne(context, 'Move the chats to…', others);
        if (dest == null || !context.mounted) return;
        command = '/delfolder ${f.number} move ${dest.number}';
      } else {
        final ok = await confirm(context, 'Delete ${f.name}',
            'Delete ${f.name} and its ${f.detail} on the PC? This can\'t be undone.', yes: 'Delete');
        if (!ok || !context.mounted) return;
      }
    }
    await _deleteWithYes(command);
  }

  Future<void> folderNotes() async {
    final r = await ask('/notes', (t) => parseNotes(t) != null);
    if (r == null || !context.mounted) return;
    final (folder, notes) = parseNotes(r.first)!;
    final text = await askText(context, 'Notes for $folder',
        'Standing instructions Qwen follows in every chat in this folder', initial: notes, allowEmpty: true, lines: 6);
    if (text == null || text == notes) return;
    _send(text.isEmpty ? '/notes clear' : '/notes $text');
  }

  Future<void> pickModel() async {
    final r = await ask('/model', (t) => parseModels(t) != null);
    if (r == null || !context.mounted) return;
    final (current, models) = parseModels(r.first)!;
    if (models.isEmpty) {
      return showRetroMessage(context, 'Model', 'Qwen is running $current. No other models are installed '
          '(Qwen Launcher on the PC downloads more).');
    }
    final items = [
      for (var i = 0; i < models.length; i++) QwenItem(i + 1, models[i], here: models[i] == current),
    ];
    final pick = await pickOne(context, 'Model', items);
    if (pick != null && !pick.here) _send('/model ${pick.number}');
  }

  Future<void> webSearch() async {
    final q = await askText(context, 'Search the Web', 'What should Qwen look up?');
    if (q != null) _send('/web $q');
  }

  Future<void> commit() async {
    final msg = await askText(context, 'Commit Changes', 'Commit message (optional)', allowEmpty: true);
    if (msg != null) _send(msg.isEmpty ? '/commit' : '/commit $msg');
  }

  Future<void> confirmThen(String title, String question, String command, {String yes = 'OK'}) async {
    if (await confirm(context, title, question, yes: yes)) _send(command);
  }

  Future<void> chooseThen(String title, String question, Map<String, String> options) async {
    final keys = options.keys.toList();
    final i = await choose(context, title, question, keys);
    if (i != null) _send(options[keys[i]]!);
  }

  Future<void> updateFromLink() async {
    final link = await askText(context, 'Update from a Link', 'Link to a QwenLauncher zip or update file');
    if (link != null) _send('/update $link');
  }

  Future<void> sendCommand(String command) async => _send(command);

  /// The LoRA screen: switches and strength sliders instead of /lora commands.
  Future<void> loras() => LoraScreen(this).open();
}

/// What the menu needs from the app: sending IMs and hearing the answers.
abstract class QwenLink {
  String displayName(String screenName);
  bool isOnline(String screenName);
  void send(String screenName, String text);

  /// Sends without showing it in the chat (the app's own /app questions).
  void sendQuiet(String screenName, String text);

  /// IMs from buddies as (normalized screen name, line).
  Stream<(String, ChatLine)> get incoming;
}

class AppQwenLink implements QwenLink {
  final AppState app;
  AppQwenLink(this.app);
  @override
  String displayName(String sn) => app.conversationFor(sn).displayName;
  @override
  bool isOnline(String sn) => app.isBuddyOnline(sn);
  @override
  void send(String sn, String text) => app.send(sn, text);
  @override
  void sendQuiet(String sn, String text) => app.sendQuiet(sn, text);
  @override
  Stream<(String, ChatLine)> get incoming => app.incomingLines;
}

// -------------------------------------------------------------------- menu body

class _Entry {
  final IconData icon;
  final String label;
  final Future<void> Function() run;
  const _Entry(this.icon, this.label, this.run);
}

class _MenuBody extends StatelessWidget {
  final QwenMenu menu;
  final BuildContext dialog;
  const _MenuBody({required this.menu, required this.dialog});

  @override
  Widget build(BuildContext context) {
    final m = menu;
    Future<void> Function() cmd(String c) => () => m.sendCommand(c);
    final sections = <(String, List<_Entry>)>[
      ('Chats', [
        _Entry(Icons.forum_outlined, 'Switch chat…', m.switchChat),
        _Entry(Icons.add_comment_outlined, 'New chat…', m.newChat),
        _Entry(Icons.drive_file_rename_outline, 'Rename chat…', m.renameChat),
        _Entry(Icons.drive_file_move_outline, 'Move to folder…', m.moveChat),
        _Entry(Icons.delete_outline, 'Delete chats…', m.deleteChats),
        _Entry(Icons.place_outlined, 'Where am I?', cmd('/where')),
        _Entry(Icons.history, 'Last messages', cmd('/last 4')),
      ]),
      ('Folders', [
        _Entry(Icons.folder_open, 'Switch folder…', m.switchFolder),
        _Entry(Icons.create_new_folder_outlined, 'New folder…', m.newFolder),
        _Entry(Icons.folder_delete_outlined, 'Delete folder…', m.deleteFolder),
        _Entry(Icons.sticky_note_2_outlined, 'Folder notes…', m.folderNotes),
      ]),
      ('This reply', [
        _Entry(Icons.stop_circle_outlined, 'Stop reply', cmd('/stop')),
        _Entry(Icons.replay, 'Try again', cmd('/redo')),
        _Entry(Icons.description_outlined, 'Code as files', cmd('/file')),
      ]),
      ('Ask', [
        _Entry(Icons.travel_explore, 'Search the web…', m.webSearch),
        _Entry(Icons.memory, 'Model…', m.pickModel),
        _Entry(Icons.build_outlined, 'Tools here', cmd('/tools')),
        _Entry(Icons.terminal, 'Project', cmd('/project')),
      ]),
      ('Changes Qwen prepared', [
        _Entry(Icons.difference_outlined, 'See changes', cmd('/diff')),
        _Entry(Icons.check_circle_outline, 'Commit…', m.commit),
        _Entry(Icons.cancel_outlined, 'Discard…',
            () => m.confirmThen('Discard Changes', 'Drop the changes Qwen prepared?', '/discard', yes: 'Discard')),
      ]),
      ('Pictures', [
        _Entry(Icons.settings_outlined, 'Picture settings…', () => QwenScreens(m).pictures()),
        _Entry(Icons.tune, 'LoRAs…', m.loras),
        _Entry(Icons.collections_outlined, 'References…', () => QwenScreens(m).references()),
        _Entry(Icons.layers_clear_outlined, 'Clear references', cmd('/ref clear')),
        _Entry(Icons.filter_none, 'Versions…', () => m.chooseThen('Versions per Picture',
            'How many versions of each picture?', {'1': '/images count 1', '2': '/images count 2',
              '3': '/images count 3', '4': '/images count 4'})),
        _Entry(Icons.back_hand_outlined, 'Fix hands/faces…', () => m.chooseThen('Fix Hands and Faces',
            'Find hands and faces in new pictures and redraw them? (Slower, but fewer odd fingers.)',
            {'On': '/images fix on', 'Off': '/images fix off'})),
        _Entry(Icons.restart_alt, 'Restart maker', cmd('/images restart')),
        _Entry(Icons.image_outlined, 'Maker status', cmd('/images')),
      ]),
      ('Voice', [
        _Entry(Icons.record_voice_over_outlined, 'Voice settings…', () => QwenScreens(m).voice()),
      ]),
      ('Files', [
        _Entry(Icons.swap_vert, 'Transfers', cmd('/transfers')),
        _Entry(Icons.refresh, 'Resend files', cmd('/resend')),
        _Entry(Icons.public, 'Away from home…', () => m.chooseThen('Files Away from Home',
            'Let Qwen\'s files reach your phone when you\'re not on your home Wi-Fi?',
            {'On': '/transfers internet on', 'Off': '/transfers internet off'})),
      ]),
      ('Memory', [
        _Entry(Icons.data_usage, 'How much it holds', cmd('/context')),
        _Entry(Icons.fit_screen_outlined, 'Fit to GPU', cmd('/context fit')),
        _Entry(Icons.summarize_outlined, 'Summary', cmd('/summary')),
        _Entry(Icons.auto_delete_outlined, 'Forget summary…', () => m.confirmThen('Forget Summary',
            'Forget the summary of the older part of this chat?', '/summary clear', yes: 'Forget')),
      ]),
      ('Qwen Launcher on the PC', [
        _Entry(Icons.download_for_offline_outlined, 'Installs and updates…', () => QwenScreens(m).installs()),
        _Entry(Icons.system_update_alt, 'Check for update', cmd('/update')),
        _Entry(Icons.download_done, 'Install update…', () => m.confirmThen('Install Update',
            'Install the new version on the PC? Qwen is gone for a few minutes while it restarts.', '/update now',
            yes: 'Install')),
        _Entry(Icons.link, 'Update from link…', m.updateFromLink),
        _Entry(Icons.undo, 'Go back a version…', () => m.confirmThen('Go Back a Version',
            'Return to the version before the last update?', '/update back', yes: 'Go back')),
        _Entry(Icons.help_outline, 'All commands', cmd('/help')),
      ]),
    ];
    final maxH = MediaQuery.sizeOf(context).height * 0.72;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Sunken(
          color: Retro.face,
          padding: const EdgeInsets.all(4),
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (title, entries) in sections) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 6, 2, 3),
                  child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                ),
                LayoutBuilder(builder: (ctx, box) {
                  final w = (box.maxWidth - 6) / 2;   // two buttons a row, like a classic toolbar sheet
                  return Wrap(spacing: 3, runSpacing: 3, children: [
                    for (final (i, e) in entries.indexed)
                      SizedBox(
                        width: w,
                        child: RetroButton(
                          autofocus: title == 'Chats' && i == 0,
                          minWidth: 0,
                          minHeight: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                          semanticLabel: e.label,
                          onPressed: () => Navigator.of(dialog).pop(e.run),
                          child: Row(children: [
                            Icon(e.icon, size: 18),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(e.label,
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                            ),
                          ]),
                        ),
                      ),
                  ]);
                }),
              ],
            ]),
          ),
        ),
      ),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(
          child: Text('Buttons send the command to ${menu._name} as an IM.',
              style: const TextStyle(fontSize: 11, color: Retro.shadow)),
        ),
        RetroButton(onPressed: () => Navigator.of(dialog).pop(), child: const Text('Close')),
      ]),
    ]);
  }
}

// -------------------------------------------------------------------- small dialogs

/// A list to pick one entry from. The entry Qwen marked "<- here" is shown.
Future<QwenItem?> pickOne(BuildContext context, String title, List<QwenItem> items, {String? footer}) {
  return showRetroDialog<QwenItem>(context, title: title, builder: (ctx) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.6),
        child: Sunken(
          child: ListView(shrinkWrap: true, children: [
            for (final (i, it) in items.indexed)
              RetroListTile(
                autofocus: i == 0,
                onTap: () => Navigator.of(ctx).pop(it),
                child: _itemRow(it),
              ),
          ]),
        ),
      ),
      if (footer != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(footer, style: const TextStyle(fontSize: 12))),
      const SizedBox(height: 6),
      Align(
        alignment: Alignment.centerRight,
        child: RetroButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
      ),
    ]);
  });
}

Widget _itemRow(QwenItem it, {Widget? leading}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Row(children: [
        if (leading != null) ...[leading, const SizedBox(width: 8)],
        Expanded(
          child: Text(it.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: it.here ? FontWeight.bold : FontWeight.normal)),
        ),
        if (it.here) const Text('open now  ', style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic)),
        if (it.detail.isNotEmpty) Text(it.detail, style: const TextStyle(fontSize: 11)),
      ]),
    );

/// A list with checkboxes. Returns the ticked entries (null = cancelled).
Future<List<QwenItem>?> pickMany(BuildContext context, String title, List<QwenItem> items, {required String verb}) {
  final ticked = <int>{};
  return showRetroDialog<List<QwenItem>>(context, title: title, builder: (ctx) {
    return StatefulBuilder(builder: (ctx, setState) {
      final all = ticked.length == items.length;
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.55),
          child: Sunken(
            child: ListView(shrinkWrap: true, children: [
              for (final (i, it) in items.indexed)
                RetroListTile(
                  autofocus: i == 0,
                  onTap: () => setState(() => ticked.contains(it.number) ? ticked.remove(it.number) : ticked.add(it.number)),
                  child: _itemRow(it,
                      leading: Container(
                        width: 20,
                        height: 20,
                        decoration: bevel(sunken: true, color: Colors.white),
                        alignment: Alignment.center,
                        child: ticked.contains(it.number) ? const Icon(Icons.check, size: 16, color: Colors.black) : null,
                      )),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(alignment: WrapAlignment.end, spacing: 6, runSpacing: 4, children: [
          RetroButton(
            onPressed: () => setState(() => all ? ticked.clear() : ticked.addAll(items.map((x) => x.number))),
            child: Text(all ? 'Select None' : 'Select All'),
          ),
          RetroButton(
            isDefault: true,
            onPressed: ticked.isEmpty
                ? null
                : () => Navigator.of(ctx).pop(items.where((x) => ticked.contains(x.number)).toList()),
            child: Text(ticked.isEmpty ? verb : '$verb ${ticked.length}'),
          ),
          RetroButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
        ]),
      ]);
    });
  });
}

Future<bool> confirm(BuildContext context, String title, String question, {String yes = 'OK'}) async {
  final r = await showRetroDialog<bool>(context, title: title, builder: (ctx) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.all(8), child: Text(question)),
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        RetroButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(yes)),
        const SizedBox(width: 6),
        RetroButton(autofocus: true, onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
      ]),
    ]);
  });
  return r == true;
}

/// Buttons for a few choices; returns the index picked.
Future<int?> choose(BuildContext context, String title, String question, List<String> options) {
  return showRetroDialog<int>(context, title: title, builder: (ctx) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.all(8), child: Text(question)),
      for (final (i, o) in options.indexed) ...[
        RetroButton(autofocus: i == 0, onPressed: () => Navigator.of(ctx).pop(i), child: Text(o)),
        const SizedBox(height: 4),
      ],
      RetroButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
    ]);
  });
}

/// A text box dialog. null = cancelled.
Future<String?> askText(BuildContext context, String title, String prompt,
    {String initial = '', bool allowEmpty = false, int lines = 1}) {
  final c = TextEditingController(text: initial);
  return showRetroDialog<String>(context, title: title, builder: (ctx) {
    void ok() {
      final t = c.text.trim();
      if (t.isEmpty && !allowEmpty) return;
      Navigator.of(ctx).pop(t);
    }

    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(2, 2, 2, 6), child: Text(prompt)),
      RetroTextField(
        controller: c,
        hint: prompt,
        autofocus: true,
        minLines: lines,
        maxLines: lines == 1 ? 1 : lines + 4,
        enterSubmits: lines == 1,
        onSubmitted: (_) => ok(),
      ),
      const SizedBox(height: 6),
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        RetroButton(isDefault: true, onPressed: ok, child: const Text('OK')),
        const SizedBox(width: 6),
        RetroButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
      ]),
    ]);
  }).whenComplete(() => Future.delayed(const Duration(milliseconds: 400), c.dispose));
}
