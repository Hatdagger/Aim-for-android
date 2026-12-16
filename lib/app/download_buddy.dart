import 'dart:convert';

/// The Download Buddy (an AIM buddy on the Jellyfin PC that downloads links
/// and rips discs) talks to the Downloads screen in small machine IMs:
///
///     DLBuddyApp <kind> <i>/<n> <part of one JSON object>
///
/// The screen asks with "/app downloads" (a snapshot of the queue) and
/// "/app do <command>" (the same plain words you could type, like
/// "retry 3 4" or a link); the buddy answers with a "note" and a fresh
/// "downloads" snapshot. These IMs never show in the chat.
const dlAppPrefix = 'DLBuddyApp';

final _partRe = RegExp(r'^DLBuddyApp (\w+) (\d+)/(\d+) ([\s\S]*)$');

bool isDownloadAppReply(String text) => _partRe.hasMatch(text.trim());

/// The buddy's profile says "Download Buddy" (see dlbuddy/buddy.py PROFILE).
bool looksLikeDownloadBuddyProfile(String profileText) => profileText.contains('Download Buddy');

class DlPart {
  final String kind;
  final int index;
  final int count;
  final String chunk;
  const DlPart(this.kind, this.index, this.count, this.chunk);
}

DlPart? parseDlPart(String text) {
  final m = _partRe.firstMatch(text.trim());
  if (m == null) return null;
  return DlPart(m.group(1)!, int.parse(m.group(2)!), int.parse(m.group(3)!), m.group(4)!);
}

/// Puts the pieces of each answer back together.
class DlAssembler {
  final _parts = <String, List<String?>>{};

  /// The whole JSON object once its last piece is in, else null.
  Map<String, dynamic>? add(DlPart p) {
    if (p.count < 1 || p.index < 1 || p.index > p.count) return null;
    var list = _parts[p.kind];
    if (list == null || list.length != p.count || p.index == 1) {
      list = List<String?>.filled(p.count, null);
      _parts[p.kind] = list;
    }
    list[p.index - 1] = p.chunk;
    if (list.any((c) => c == null)) return null;
    _parts.remove(p.kind);
    try {
      final v = jsonDecode(list.join());
      return v is Map<String, dynamic> ? v : null;
    } on FormatException {
      return null;
    }
  }
}

class DlJob {
  final int id;
  final String title;
  final String state; // waiting | downloading | approval | done | failed | cancelled
  final int progress;
  final String speed;
  final String eta;
  final String where;
  final String from;
  final String error;
  final int tries;
  final bool stuck;
  const DlJob(this.id, this.title, this.state,
      {this.progress = 0,
      this.speed = '',
      this.eta = '',
      this.where = '',
      this.from = '',
      this.error = '',
      this.tries = 0,
      this.stuck = false});

  factory DlJob.fromJson(Map<String, dynamic> j) => DlJob(
        (j['id'] as num?)?.toInt() ?? 0,
        '${j['title'] ?? ''}',
        '${j['state'] ?? ''}',
        progress: (j['progress'] as num?)?.toInt() ?? 0,
        speed: '${j['speed'] ?? ''}',
        eta: '${j['eta'] ?? ''}',
        where: '${j['where'] ?? ''}',
        from: '${j['from'] ?? ''}',
        error: '${j['error'] ?? ''}',
        tries: (j['tries'] as num?)?.toInt() ?? 0,
        stuck: j['stuck'] == true,
      );

  bool get active => state == 'downloading' || state == 'waiting' || state == 'approval';
  bool get failed => state == 'failed' || state == 'cancelled';
  bool get done => state == 'done';

  /// One line under the title: what it's doing, or what went wrong.
  String get statusText {
    switch (state) {
      case 'downloading':
        return [
          'Downloading $progress%',
          if (speed.isNotEmpty) speed,
          if (eta.isNotEmpty) '$eta left',
        ].join(' · ');
      case 'waiting':
        return tries > 0 ? 'Waiting to try again (try ${tries + 1})${error.isEmpty ? '' : ': $error'}' : 'Waiting';
      case 'approval':
        return 'Needs your OK (from $from)';
      case 'done':
        return where.isEmpty ? 'Done' : 'Done: $where';
      case 'failed':
        return error.isEmpty ? 'Failed' : 'Failed: $error';
      case 'cancelled':
        return 'Cancelled';
    }
    return state;
  }
}

/// The buddy's own version, and an update it has been sent (owners only; empty from an older buddy).
class DlUpdate {
  final String version;
  final String ready; // a newer version waiting to be installed
  final String installing; // being built right now
  final String back; // the previous version it can go back to
  const DlUpdate({this.version = '', this.ready = '', this.installing = '', this.back = ''});

  factory DlUpdate.fromJson(Map? j) => DlUpdate(
        version: '${j?['version'] ?? ''}',
        ready: '${j?['ready'] ?? ''}',
        installing: '${j?['installing'] ?? ''}',
        back: '${j?['back'] ?? ''}',
      );

  bool get known => version.isNotEmpty;
}

class DlSnapshot {
  final bool owner;
  final bool paused;
  final Map<String, int> counts;
  final List<DlJob> jobs;
  final int more;
  final String outside;
  final String disc;
  final String drop;
  final DlUpdate update;
  const DlSnapshot(
      {this.owner = false,
      this.paused = false,
      this.counts = const {},
      this.jobs = const [],
      this.more = 0,
      this.outside = '',
      this.disc = '',
      this.drop = '',
      this.update = const DlUpdate()});

  factory DlSnapshot.fromJson(Map<String, dynamic> j) => DlSnapshot(
        owner: j['owner'] == true,
        paused: j['paused'] == true,
        counts: {
          for (final e in ((j['counts'] as Map?) ?? const {}).entries) '${e.key}': (e.value as num?)?.toInt() ?? 0
        },
        jobs: [for (final x in (j['jobs'] as List? ?? const [])) if (x is Map<String, dynamic>) DlJob.fromJson(x)],
        more: (j['more'] as num?)?.toInt() ?? 0,
        outside: '${j['outside'] ?? ''}',
        disc: '${j['disc'] ?? ''}',
        drop: '${j['drop'] ?? ''}',
        update: DlUpdate.fromJson(j['update'] as Map?),
      );

  bool get busy => update.installing.isNotEmpty || jobs.any((j) => j.state == 'downloading' || (j.state == 'waiting' && !paused));

  String get summary {
    int c(String k) => counts[k] ?? 0;
    final parts = <String>[
      if (c('downloading') > 0) '${c('downloading')} downloading',
      if (c('waiting') > 0) '${c('waiting')} waiting',
      if (c('approval') > 0) '${c('approval')} need your OK',
      if (c('failed') > 0) '${c('failed')} failed',
      if (c('done') > 0) '${c('done')} done',
    ];
    final s = parts.isEmpty ? 'Nothing in the queue' : parts.join(' · ');
    return paused ? 'Paused · $s' : s;
  }
}

/// Which rows a filter button shows (and "Select all" picks).
enum DlFilter { all, active, failed, stuck, done }

bool dlMatches(DlJob j, DlFilter f) => switch (f) {
      DlFilter.all => true,
      DlFilter.active => j.active,
      DlFilter.failed => j.failed,
      DlFilter.stuck => j.stuck,
      DlFilter.done => j.done,
    };

/// "/app do retry 3 4 7" etc.
String dlCommand(String verb, Iterable<int> ids) => '/app do $verb ${(ids.toList()..sort()).join(' ')}';
