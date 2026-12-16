import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_state.dart';
import '../app/download_buddy.dart';
import '../oscar/bytes.dart';
import 'file_transfer_ui.dart';
import 'retro.dart';
import 'retro_text_field.dart';

/// What the Downloads screen needs from the app (tests use a fake).
abstract class DownloadLink {
  String displayName(String screenName);
  bool isOnline(String screenName);

  /// Sends without showing it in the chat.
  void sendHidden(String screenName, String text);

  /// The buddy's machine answers, as (normalized screen name, text).
  Stream<(String, String)> get replies;

  /// Lets the user pick a file and sends it to the buddy (Send File). Returns its name, or null.
  Future<String?> pickAndSendFile(BuildContext context, String screenName);
}

class AppDownloadLink implements DownloadLink {
  final AppState app;
  AppDownloadLink(this.app);
  @override
  String displayName(String sn) => app.conversationFor(sn).displayName;
  @override
  bool isOnline(String sn) => app.isBuddyOnline(sn);
  @override
  void sendHidden(String sn, String text) => app.sendHidden(sn, text);
  @override
  Stream<(String, String)> get replies => app.downloadReplies;
  @override
  Future<String?> pickAndSendFile(BuildContext context, String sn) async {
    final files = await pickFilesToSend(context, displayName(sn));
    if (files == null) return null;
    unawaited(app.sendFiles(sn, files));
    return files.first.$2;
  }
}

/// The Download Buddy's queue as a screen: progress, add links, and buttons
/// to retry, cancel, remove or approve many items at once.
class DownloadsScreen extends StatefulWidget {
  final DownloadLink link;
  final String screenName;

  /// How often to refresh while something is downloading.
  final Duration refreshEvery;
  const DownloadsScreen(
      {super.key, required this.link, required this.screenName, this.refreshEvery = const Duration(seconds: 10)});

  static Future<void> open(BuildContext context, AppState app, String screenName) =>
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => DownloadsScreen(link: AppDownloadLink(app), screenName: screenName)));

  @override
  State<DownloadsScreen> createState() => DownloadsScreenState();
}

const _kinds = [('', 'Sort by itself'), ('movie', 'Movie'), ('show', 'TV show'), ('music', 'Music'), ('video', 'Video')];

class DownloadsScreenState extends State<DownloadsScreen> {
  final _assembler = DlAssembler();
  final _linkCtl = TextEditingController();
  StreamSubscription<(String, String)>? _sub;
  Timer? _timer;
  DlSnapshot? snap;
  String note = '';
  bool waiting = false;
  DlFilter filter = DlFilter.all;
  final selected = <int>{};
  String kind = '';
  bool _askedLately = false;

  String get _name => widget.link.displayName(widget.screenName);

  @override
  void initState() {
    super.initState();
    final key = normalizeSn(widget.screenName);
    _sub = widget.link.replies.listen((e) {
      if (e.$1 != key) return;
      final part = parseDlPart(e.$2);
      if (part == null) return;
      final data = _assembler.add(part);
      if (data == null || !mounted) return;
      if (part.kind == 'downloads') {
        setState(() {
          snap = DlSnapshot.fromJson(data);
          waiting = false;
          final ids = {for (final j in snap!.jobs) j.id};
          selected.removeWhere((id) => !ids.contains(id));
        });
      } else if (part.kind == 'note') {
        final text = '${data['text'] ?? ''}';
        setState(() => note = text);
        if (data['confirm'] == true) unawaited(_confirmBig(text));
      }
    });
    refresh();
    _timer = Timer.periodic(widget.refreshEvery, (_) {
      final s = snap;
      // Ask again only while something is moving, and not right after we asked anyway.
      if (s != null && s.busy && !_askedLately && mounted) refresh();
      _askedLately = false;
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _timer?.cancel();
    _linkCtl.dispose();
    super.dispose();
  }

  void _send(String text) {
    _askedLately = true;
    widget.link.sendHidden(widget.screenName, text);
  }

  void refresh() {
    if (!widget.link.isOnline(widget.screenName)) {
      setState(() => note = '$_name is offline. Start Download Buddy on the PC, then tap Refresh.');
      return;
    }
    setState(() => waiting = true);
    _send('/app downloads');
  }

  void run(String command, {bool clearSelection = true}) {
    setState(() {
      waiting = true;
      note = '';
      if (clearSelection) selected.clear();
    });
    _send('/app do $command');
  }

  void act(String verb) {
    if (selected.isEmpty) return;
    run(dlCommand(verb, selected).substring('/app do '.length));
  }

  void addLink() {
    final text = _linkCtl.text.trim();
    if (text.isEmpty) return;
    _linkCtl.clear();
    run(kind.isEmpty ? text : '$kind $text', clearSelection: false);
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text?.trim() ?? '';
    if (t.isNotEmpty) setState(() => _linkCtl.text = t);
  }

  Future<void> _confirmBig(String text) async {
    final yes = await showRetroDialog<bool>(context,
        title: 'Lots of files',
        builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.all(8), child: Text(text)),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                RetroButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('No')),
                const SizedBox(width: 6),
                RetroButton(isDefault: true, onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Get them all')),
              ]),
            ]));
    if (!mounted) return;
    run(yes == true ? 'yes' : 'no', clearSelection: false);
  }

  List<DlJob> get shown => [for (final j in snap?.jobs ?? const <DlJob>[]) if (dlMatches(j, filter)) j];

  void selectAllShown() => setState(() => selected
    ..clear()
    ..addAll(shown.map((j) => j.id)));

  void pick(DlFilter f, {bool select = false}) => setState(() {
        filter = f;
        if (select) {
          selected
            ..clear()
            ..addAll(shown.map((j) => j.id));
        }
      });

  // ------------------------------------------------------------------ layout

  @override
  Widget build(BuildContext context) {
    final s = snap;
    return Scaffold(
      body: SafeArea(
        child: Desktop(
          maxWidth: 620,
          child: RetroWindow(
            title: 'Downloads - $_name',
            onClose: () => Navigator.of(context).pop(),
            titleActions: [
              Padding(
                padding: const EdgeInsets.only(left: 2),
                child: RetroButton(
                  onPressed: refresh,
                  padding: EdgeInsets.zero,
                  minWidth: 26,
                  minHeight: 22,
                  semanticLabel: 'Refresh',
                  child: const Icon(Icons.refresh, size: 16),
                ),
              ),
              const SizedBox(width: 2),
            ],
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _status(s),
              const SizedBox(height: 6),
              _addRow(),
              const SizedBox(height: 6),
              _filters(s),
              const SizedBox(height: 4),
              Expanded(child: _list(s)),
              const SizedBox(height: 4),
              if (selected.isNotEmpty) _selectionBar(s) else _bottomBar(s),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _status(DlSnapshot? s) {
    final lines = <Widget>[
      Row(children: [
        Expanded(
          child: Text(s == null ? (waiting ? 'Asking $_name…' : 'No answer yet') : s.summary,
              style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
        if (waiting) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
      ]),
      if (s != null && s.disc.isNotEmpty) Text('Disc: ${s.disc}', style: const TextStyle(fontSize: 12)),
      if (s != null && s.outside.isNotEmpty)
        SelectableText('Jellyfin away from home: ${s.outside}', style: const TextStyle(fontSize: 12)),
      if (s != null && s.owner && s.update.known) _updateBox(s.update),
      if (note.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(top: 4),
          padding: const EdgeInsets.all(6),
          color: const Color(0xFFFFFFE1),
          child: Text(note, style: const TextStyle(fontSize: 13)),
        ),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: lines);
  }

  /// Updating the buddy itself: send the new zip from the phone, then Install.
  Widget _updateBox(DlUpdate u) {
    if (u.installing.isNotEmpty) {
      return Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.all(6),
        color: const Color(0xFFE1ECFF),
        child: Text('Installing Download Buddy ${u.installing}. It restarts by itself in a few minutes; '
            'downloads carry on afterwards.', style: const TextStyle(fontSize: 13)),
      );
    }
    if (u.ready.isNotEmpty) {
      return Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.all(6),
        color: const Color(0xFFE1ECFF),
        child: Row(children: [
          Expanded(
            child: Text('Download Buddy ${u.ready} is ready (it\'s on ${u.version}).',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
          ),
          _smallButton('Install', () => run('update now'), isDefault: true),
        ]),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Wrap(spacing: 4, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('Download Buddy ${u.version}', style: const TextStyle(fontSize: 12)),
        _smallButton('Send update…', sendUpdate),
        if (u.back.isNotEmpty) _smallButton('Go back to ${u.back}', () => goBack(u.back)),
      ]),
    );
  }

  Future<void> sendUpdate() async {
    final ok = await showRetroDialog<bool>(context,
        title: 'Update Download Buddy',
        builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Pick the new DownloadBuddy zip (for example DownloadBuddy-1.4.0.zip). It goes to the '
                      'PC by Send File, then an Install button shows up here.')),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                RetroButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
                const SizedBox(width: 6),
                RetroButton(isDefault: true, onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Pick zip')),
              ]),
            ]));
    if (ok != true || !mounted) return;
    final name = await widget.link.pickAndSendFile(context, widget.screenName);
    if (name == null || !mounted) return;
    setState(() => note = 'Sending $name to $_name…');
  }

  Future<void> goBack(String version) async {
    final yes = await showRetroDialog<bool>(context,
        title: 'Go back',
        builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text('Go back to Download Buddy $version? It restarts by itself.')),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                RetroButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('No')),
                const SizedBox(width: 6),
                RetroButton(isDefault: true, onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Go back')),
              ]),
            ]));
    if (yes == true && mounted) run('update back');
  }

  Widget _addRow() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: RetroTextField(
            controller: _linkCtl,
            hint: 'Paste links (YouTube, archive.org…)',
            onSubmitted: (_) => addLink(),
          ),
        ),
        const SizedBox(width: 4),
        RetroButton(minWidth: 0, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            semanticLabel: 'Paste', onPressed: _paste, child: const Icon(Icons.content_paste, size: 18)),
        const SizedBox(width: 4),
        RetroButton(minWidth: 56, isDefault: true, onPressed: addLink, child: const Text('Add')),
      ]),
      const SizedBox(height: 4),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          const Text('Save as: ', style: TextStyle(fontSize: 12)),
          for (final k in _kinds)
            Padding(
              padding: const EdgeInsets.only(right: 3),
              child: RetroButton(
                minWidth: 0,
                minHeight: 30,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                selected: kind == k.$1,
                onPressed: () => setState(() => kind = k.$1),
                child: Text(k.$2, style: const TextStyle(fontSize: 12)),
              ),
            ),
        ]),
      ),
    ]);
  }

  Widget _filters(DlSnapshot? s) {
    int n(DlFilter f) => (s?.jobs ?? const <DlJob>[]).where((j) => dlMatches(j, f)).length;
    Widget b(DlFilter f, String label) => Padding(
          padding: const EdgeInsets.only(right: 3),
          child: RetroButton(
            minWidth: 0,
            minHeight: 30,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            selected: filter == f,
            onPressed: () => pick(f),
            child: Text('$label (${n(f)})', style: const TextStyle(fontSize: 12)),
          ),
        );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        b(DlFilter.all, 'All'),
        b(DlFilter.active, 'Active'),
        b(DlFilter.failed, 'Failed'),
        b(DlFilter.stuck, 'Stuck'),
        b(DlFilter.done, 'Done'),
      ]),
    );
  }

  Widget _list(DlSnapshot? s) {
    final rows = shown;
    return Sunken(
      child: rows.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(s == null ? '' : (filter == DlFilter.all ? 'Nothing in the queue. Paste a link above.' : 'Nothing here.'),
                    textAlign: TextAlign.center),
              ),
            )
          : ListView.separated(
              itemCount: rows.length + ((s?.more ?? 0) > 0 ? 1 : 0),
              separatorBuilder: (_, __) => const Divider(height: 1, color: Retro.face),
              itemBuilder: (_, i) {
                if (i >= rows.length) {
                  return Padding(padding: const EdgeInsets.all(8), child: Text('…and ${s!.more} more waiting.'));
                }
                return _row(rows[i]);
              },
            ),
    );
  }

  Widget _row(DlJob j) {
    final on = selected.contains(j.id);
    final color = j.failed
        ? const Color(0xFFAA0000)
        : j.stuck
            ? const Color(0xFF996600)
            : Colors.black87;
    return RetroListTile(
      onTap: () => setState(() => on ? selected.remove(j.id) : selected.add(j.id)),
      child: Container(
        color: on ? const Color(0xFFD8E4F8) : null,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            key: ValueKey('dl-check-${j.id}'),
            width: 20,
            height: 20,
            margin: const EdgeInsets.only(top: 2, right: 6),
            decoration: bevel(sunken: true, color: Colors.white),
            alignment: Alignment.center,
            child: on ? const Icon(Icons.check, size: 16, color: Colors.black) : null,
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('#${j.id}  ${j.title}', maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              if (j.state == 'downloading')
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Container(
                    height: 12,
                    decoration: bevel(sunken: true, color: Colors.white),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: (j.progress.clamp(0, 100)) / 100,
                      child: Container(color: Retro.navy),
                    ),
                  ),
                ),
              Text(j.statusText, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: color)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _smallButton(String label, VoidCallback? onPressed, {bool isDefault = false}) => Padding(
        padding: const EdgeInsets.only(right: 3),
        child: RetroButton(
          minWidth: 0,
          minHeight: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          isDefault: isDefault,
          onPressed: onPressed,
          child: Text(label, style: const TextStyle(fontSize: 13)),
        ),
      );

  Widget _selectionBar(DlSnapshot? s) {
    final owner = s?.owner ?? false;
    final picked = [for (final j in s?.jobs ?? const <DlJob>[]) if (selected.contains(j.id)) j];
    final anyApproval = picked.any((j) => j.state == 'approval');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text('${selected.length} selected', style: const TextStyle(fontWeight: FontWeight.bold))),
        _smallButton('All shown', selectAllShown),
        _smallButton('None', () => setState(selected.clear)),
      ]),
      const SizedBox(height: 4),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          _smallButton('Retry', () => act('retry'), isDefault: true),
          _smallButton('Cancel', () => act('cancel')),
          _smallButton('Remove', () => act('remove')),
          if (owner && anyApproval) _smallButton('OK', () => act('ok')),
          if (owner && anyApproval) _smallButton('Refuse', () => act('no')),
        ]),
      ),
    ]);
  }

  Widget _bottomBar(DlSnapshot? s) {
    final owner = s?.owner ?? false;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        _smallButton('Select failed', () => pick(DlFilter.failed, select: true)),
        _smallButton('Select stuck', () => pick(DlFilter.stuck, select: true)),
        if (owner) _smallButton(s?.paused == true ? 'Resume' : 'Pause', () => run(s?.paused == true ? 'resume' : 'pause')),
        if (owner) _smallButton('Sort Drop folder', () => run('sort')),
        _smallButton('Clear done', () => run('clear')),
      ]),
    );
  }
}
