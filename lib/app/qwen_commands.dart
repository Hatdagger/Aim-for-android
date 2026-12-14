/// Understanding the Qwen AIM bridge: which buddies are Qwen, and reading the
/// lists it sends back (/chats, /folders, /model, /notes) so the Qwen menu can
/// show them as pickers instead of making you type names and numbers.
///
/// The bridge answers in plain text meant for people. These parsers follow
/// that text (bridge 2.3.0 / QwenLauncher), and are kept forgiving so small
/// wording changes don't break the menu.
library;

/// One numbered entry from a /chats or /folders reply.
class QwenItem {
  /// The number the bridge gave it (what /open, /folder, /delete expect).
  final int number;
  final String name;

  /// "3h ago" for chats, "5 chats" for folders.
  final String detail;

  /// The bridge marked it "<- here" (the open chat or current folder).
  final bool here;

  const QwenItem(this.number, this.name, {this.detail = '', this.here = false});

  @override
  String toString() => '$number. $name${detail.isEmpty ? '' : ' ($detail)'}${here ? ' <- here' : ''}';
}

/// A parsed /chats or /folders reply.
class QwenList {
  /// For chats: the folder they are in. For folders: ''.
  final String folder;
  final List<QwenItem> items;

  /// Chats beyond the first 25 the bridge didn't list.
  final int more;
  const QwenList(this.folder, this.items, {this.more = 0});
}

final _here = RegExp(r'\s*<-\s*here\s*$');
final _chatsHead = RegExp(r'^\s*Chats in (.+?):\s*$', multiLine: true);
final _noChats = RegExp(r'^\s*No chats in (.+?) yet\.?\s*$', multiLine: true);
final _chatLine = RegExp(r'^\s*(\d+)\.\s+(.+?)\s+·\s+(.+?)\s*$');
final _folderLine = RegExp(r'^\s*(\d+)\.\s+(.+?)\s+\((\d+)\)\s*$');
final _numbered = RegExp(r'^\s*\d+\.\s+\S');
final _more = RegExp(r'^\s*\(\+(\d+) older\)\s*$', multiLine: true);

/// Words only the Qwen bridge says, used to notice a buddy is Qwen even when
/// its screen name doesn't say so.
final _signatures = [
  RegExp(r'^Chats \(shared with the QwenIM', multiLine: true),
  RegExp(r'^Chats in .+:\n1\. .+ · ', multiLine: true),
  RegExp(r'^Folders:\n1\. .+ \(\d+\)', multiLine: true),
  RegExp(r"My brain \(Qwen on the PC\)"),
  RegExp(r"I don't know /\w+\. /help lists the commands\."),
  RegExp(r"I'm running .+ on the PC\."),
];

/// True when [text] is something the Qwen bridge sends (help, chat lists...).
bool looksLikeQwenReply(String text) {
  final t = text.replaceAll('\r\n', '\n');
  return _signatures.any((r) => r.hasMatch(t));
}

/// The Qwen bridge's buddy profile ("Qwen: a local AI buddy running on my PC.
/// ... Type /help for commands."), so Qwen buddies with any screen name are found.
bool looksLikeQwenProfile(String text) {
  final t = text.toLowerCase();
  return t.contains('local ai buddy') || (t.contains('qwen') && t.contains('/help'));
}

/// Screen names that are Qwen unless you say otherwise (Qwen, QwenUnfiltered...).
bool qwenByName(String screenName) => screenName.toLowerCase().replaceAll(' ', '').contains('qwen');

String _clean(String s) => s.replaceAll('\r\n', '\n').replaceAll(' ', ' ');

/// Reads a /chats reply. [extra] are follow-up IMs when a long list was split.
QwenList? parseChats(String text, [List<String> extra = const []]) {
  final t = _clean(text);
  final empty = _noChats.firstMatch(t);
  if (empty != null) return QwenList(empty.group(1)!.trim(), const []);
  final head = _chatsHead.firstMatch(t);
  if (head == null) return null;
  final items = <QwenItem>[];
  var more = 0;
  for (final part in [t.substring(head.end), ...extra.map(_clean)]) {
    for (final raw in part.split('\n')) {
      final here = _here.hasMatch(raw);
      final line = raw.replaceFirst(_here, '');
      final m = _chatLine.firstMatch(line);
      if (m != null) {
        items.add(QwenItem(int.parse(m.group(1)!), m.group(2)!.trim(), detail: m.group(3)!.trim(), here: here));
      }
    }
    final mm = _more.firstMatch(part);
    if (mm != null) more = int.parse(mm.group(1)!);
  }
  return QwenList(head.group(1)!.trim(), items, more: more);
}

/// Reads a /folders reply.
QwenList? parseFolders(String text, [List<String> extra = const []]) {
  final t = _clean(text);
  final start = RegExp(r'^\s*Folders:\s*$', multiLine: true).firstMatch(t);
  if (start == null) return null;
  final items = <QwenItem>[];
  for (final part in [t.substring(start.end), ...extra.map(_clean)]) {
    for (final raw in part.split('\n')) {
      final here = _here.hasMatch(raw);
      final m = _folderLine.firstMatch(raw.replaceFirst(_here, ''));
      if (m != null) {
        final n = int.parse(m.group(3)!);
        items.add(QwenItem(int.parse(m.group(1)!), m.group(2)!.trim(),
            detail: '$n chat${n == 1 ? '' : 's'}', here: here));
      }
    }
  }
  return items.isEmpty ? null : QwenList('', items);
}

/// True when a split-up list continues in this IM (it's only numbered lines).
bool isListContinuation(String text) {
  final lines = _clean(text).split('\n').where((l) => l.trim().isNotEmpty).toList();
  return lines.isNotEmpty &&
      lines.every((l) => _numbered.hasMatch(l) || _more.hasMatch(l) || l.trim().startsWith('/'));
}

/// Reads a /model reply: (the model running now, the installed models in order).
(String, List<String>)? parseModels(String text) {
  final t = _clean(text);
  final cur = RegExp(r"I'm running (.+?) on the PC\.").firstMatch(t);
  if (cur == null) return null;
  final inst = RegExp(r'^\s*Installed:\s*(.+)$', multiLine: true).firstMatch(t);
  final models = <String>[];
  if (inst != null) {
    for (final m in RegExp(r'(\d+)\.\s+([^,]+?)(?=,\s*\d+\.\s|$)').allMatches(inst.group(1)!.trim())) {
      models.add(m.group(2)!.trim());
    }
  }
  return (cur.group(1)!.trim(), models);
}

/// Reads a /notes reply: (folder, its standing instructions; '' when none).
(String, String)? parseNotes(String text) {
  final t = _clean(text);
  final m = RegExp(r'^\s*Standing instructions for (.+?):\n([\s\S]*?)\n\s*\n/notes', multiLine: true).firstMatch(t);
  if (m == null) return null;
  final notes = m.group(2)!.trim();
  return (m.group(1)!.trim(), notes == '(none)' ? '' : notes);
}

/// The bridge wants a "yes" before deleting.
bool asksForYes(String text) => RegExp(r'Reply yes\b', caseSensitive: false).hasMatch(text);

/// "1,3,4-6" style list for /delete from picked chat numbers.
String numberList(Iterable<int> numbers) {
  final n = numbers.toSet().toList()..sort();
  final out = <String>[];
  var i = 0;
  while (i < n.length) {
    var j = i;
    while (j + 1 < n.length && n[j + 1] == n[j] + 1) {
      j++;
    }
    out.add(j - i >= 2 ? '${n[i]}-${n[j]}' : n.sublist(i, j + 1).join(','));
    i = j + 1;
  }
  return out.join(',');
}
