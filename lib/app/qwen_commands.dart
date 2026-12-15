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

// ------------------------------------------------------------------ LoRAs

/// One LoRA from a /lora reply ("1. mech-armor (Flux) ON 0.8 · words: robot").
class QwenLora {
  final int number;
  final String name;

  /// The picture model it's made for, as the bridge labels it: Flux, SDXL, Z-Image, SD 1.5.
  final String model;
  final bool on;
  final double strength;
  final String words;
  const QwenLora(this.number, this.name, this.model, {this.on = false, this.strength = 1.0, this.words = ''});

  /// What /lora on|off|strength|remove expect: the name, or the number when
  /// the name is only digits (the bridge would read it as a number).
  String get ref => RegExp(r'^\d+$').hasMatch(name) ? '$number' : name;
}

/// A parsed /lora reply.
class QwenLoras {
  /// The picture model in use now ("FLUX.1 dev"), '' when unknown or none.
  final String pictureModel;
  final List<QwenLora> items;
  const QwenLoras(this.pictureModel, this.items);

  /// [pictureModel] in the same words as [QwenLora.model].
  String get currentModel => loraModelLabel(pictureModel);
}

/// The bridge says "FLUX.1 dev" / "Z-Image Turbo" for the picture model but
/// "Flux" / "Z-Image" for what a LoRA is made for.
String loraModelLabel(String pictureModel) {
  final p = pictureModel.toLowerCase();
  if (p.contains('flux')) return 'Flux';
  if (p.contains('z-image') || p.contains('zimage')) return 'Z-Image';
  if (p.contains('sdxl') || p.contains('xl')) return 'SDXL';
  if (p.contains('1.5')) return 'SD 1.5';
  return pictureModel == 'none' || pictureModel == '?' ? '' : pictureModel;
}

/// The /images word that switches to the picture model a LoRA label names.
String? imagesSwitchFor(String model) => const {
      'Flux': 'flux',
      'SDXL': 'sdxl',
      'Z-Image': 'zimage',
      'SD 1.5': 'sd15',
    }[model];

final _loraHead = RegExp(r'^\s*LoRAs on the PC \(picture model now: (.+?)\):\s*$', multiLine: true);
final _loraNone = RegExp(r'^\s*No LoRAs yet\.', multiLine: true);
final _loraLine = RegExp(r'^\s*(\d+)\.\s+(\S+)\s+\(([^)]*)\)\s+(?:ON\s+(-?[\d.]+(?:e-?\d+)?)|off)(?:\s+·\s+words:\s*(.*?))?\s*$');

/// Reads a /lora reply. [extra] are follow-up IMs when a long list was split.
QwenLoras? parseLoras(String text, [List<String> extra = const []]) {
  final t = _clean(text);
  if (_loraNone.hasMatch(t)) return const QwenLoras('', []);
  final head = _loraHead.firstMatch(t);
  if (head == null) return null;
  final items = <QwenLora>[];
  for (final part in [t.substring(head.end), ...extra.map(_clean)]) {
    for (final raw in part.split('\n')) {
      final m = _loraLine.firstMatch(raw);
      if (m == null) continue;
      items.add(QwenLora(int.parse(m.group(1)!), m.group(2)!, m.group(3)!.trim(),
          on: m.group(4) != null,
          strength: double.tryParse(m.group(4) ?? '') ?? 1.0,
          words: (m.group(5) ?? '').trim()));
    }
  }
  if (items.isEmpty) {
    // A LoRA line the bridge wrote in a shape we don't know: show nothing rather than a wrong list.
    if (RegExp(r'^\s*\d+\.\s', multiLine: true).hasMatch(t.substring(head.end))) return null;
  }
  final model = head.group(1)!.trim();
  return QwenLoras(model == 'none' ? '' : model, items);
}

/// True when a split-up /lora list continues in this IM.
bool isLoraContinuation(String text) {
  final lines = _clean(text).split('\n').where((l) => l.trim().isNotEmpty).toList();
  return lines.isNotEmpty &&
      lines.every((l) => _loraLine.hasMatch(l) || l.trim().startsWith('/') || l.trim().startsWith('Only LoRAs made'));
}

/// The bridge won't change LoRAs because "remote setup" is off on the PC.
bool loraChangesBlocked(String text) => text.contains('over AIM is switched off');

/// One Civitai search hit from /lora find.
class QwenLoraHit {
  final int number;
  final String title;

  /// Civitai's base model ("Flux.1 D", "Pony"...).
  final String base;

  /// Our picture model label for it (Flux, SDXL...), from the group header.
  final String model;
  final bool forCurrentModel;
  final String downloads;
  final String url;
  const QwenLoraHit(this.number, this.title, this.base, this.model,
      {this.forCurrentModel = false, this.downloads = '', this.url = ''});
}

final _findHead = RegExp(r"^\s*(?:Civitai LoRAs for .+:|Nothing on Civitai has all of .+ in its name; closest:)\s*$",
    multiLine: true);
final _findGroup = RegExp(r'^\s*For (.+?) \((your picture model now|switch with .+)\):\s*$');
final _findLine = RegExp(r'^\s*(\d+)\.\s+(.+)\s+\(([^(),]+),\s+([\d,.]+) downloads\)\s+(\S+)\s*$');

/// Reads a /lora find reply: (true when every word matched, hits), or null.
(bool, List<QwenLoraHit>)? parseLoraFind(String text) {
  final t = _clean(text);
  final head = _findHead.firstMatch(t);
  if (head == null) return null;
  final exact = !head.group(0)!.contains('closest');
  final hits = <QwenLoraHit>[];
  var model = '';
  var current = false;
  for (final raw in t.substring(head.end).split('\n')) {
    final g = _findGroup.firstMatch(raw);
    if (g != null) {
      model = g.group(1)!.trim();
      current = g.group(2)!.startsWith('your');
      continue;
    }
    final m = _findLine.firstMatch(raw);
    if (m != null) {
      hits.add(QwenLoraHit(int.parse(m.group(1)!), m.group(2)!.trim(), m.group(3)!.trim(), model,
          forCurrentModel: current, downloads: m.group(4)!, url: m.group(5)!));
    }
  }
  return (exact, hits);
}

/// Other answers /lora find can get (nothing found, Civitai trouble).
bool isLoraFindAnswer(String text) =>
    parseLoraFind(text) != null ||
    text.startsWith('No LoRAs on Civitai') ||
    text.startsWith('Civitai search didn') ||
    loraChangesBlocked(text);

// ------------------------------------------------------------------ app screens (QwenLauncher 2.14.0+)

/// One piece of a "/app <what>" answer: `QwenApp <what> <i>/<n> <json part>`.
/// The pieces joined in order are one JSON object. The app hides these IMs.
class QwenAppPart {
  final String kind;
  final int index;
  final int count;
  final String data;
  const QwenAppPart(this.kind, this.index, this.count, this.data);
}

final _appPart = RegExp(r'^QwenApp (\S+) (\d+)/(\d+) ([\s\S]*)$');

/// Reads one QwenApp IM, or null when [text] isn't one.
QwenAppPart? parseAppPart(String text) {
  final m = _appPart.firstMatch(text.trim());
  if (m == null) return null;
  final i = int.parse(m.group(2)!), n = int.parse(m.group(3)!);
  if (i < 1 || n < 1 || i > n) return null;
  return QwenAppPart(m.group(1)!, i, n, m.group(4)!);
}

/// True for the bridge's hidden answers to the app.
bool isAppReply(String text) => text.startsWith('QwenApp ');

/// The bridge is older than 2.14.0 and doesn't know /app or /pic.
bool isUnknownCommand(String text, String command) => text.startsWith("I don't know /$command.");

/// Received files the app asked for (reference previews), kept out of the chat.
bool isAppFile(String name) => RegExp(r'^qwen-refs-\d+\.jpg$', caseSensitive: false).hasMatch(name);
