import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../app/history.dart';
import '../oscar/bytes.dart';
import 'qwen_lora_screen.dart';
import 'qwen_menu.dart';
import 'retro.dart';

/// Tap screens for Qwen's settings: pictures, references, installs and voice.
/// They read the state with a quiet "/app ..." question (QwenLauncher 2.14.0+),
/// and every change is the normal /command, sent as an IM so Qwen's answer
/// shows in the chat like before.
class QwenScreens {
  final QwenMenu menu;
  QwenScreens(this.menu);

  BuildContext get context => menu.context;
  void send(String command) => menu.sendCommand(command);

  Future<void> _open(String title, Widget body) =>
      showRetroDialog<void>(context, title: '$title - ${menu.buddyName}', builder: (_) => body);

  Future<void> pictures() async {
    final d = await menu.askApp('pictures');
    if (d == null || !context.mounted) return;
    if (d['installed'] != true) {
      final ok = await confirm(context, 'Picture Maker',
          'The picture maker isn\'t installed on the PC yet. Install it now? (6-13 GB; Qwen tells you how it goes.)',
          yes: 'Install');
      if (ok) send('/install images');
      return;
    }
    await _open('Picture Settings', _PicturesBody(screens: this, data: d));
  }

  Future<void> references() async {
    final d = await menu.askApp('refs sheet');
    if (d == null || !context.mounted) return;
    await _open('References', _RefsBody(screens: this, data: d));
  }

  Future<void> installs() async {
    final d = await menu.askApp('installs');
    if (d == null || !context.mounted) return;
    await _open('Installs and Updates', _InstallsBody(screens: this, data: d));
  }

  Future<void> voice() async {
    final d = await menu.askApp('voice');
    if (d == null || !context.mounted) return;
    if (d['installed'] != true) {
      final ok = await confirm(context, 'Voice',
          'Voice isn\'t installed on the PC yet. Install it now? (about 4 GB: Qwen can then listen to voice notes '
          'and answer out loud.)',
          yes: 'Install');
      if (ok) send('/install voice');
      return;
    }
    await _open('Voice', _VoiceBody(screens: this, data: d));
  }

  /// Asks before an install, then sends it.
  Future<bool> install(BuildContext ctx, String label, String size, String command) async {
    final ok = await confirm(ctx, 'Install', 'Download $label to the PC ($size)? Qwen tells you how it goes, and '
        'you can keep chatting meanwhile.', yes: 'Install');
    if (ok) send(command);
    return ok;
  }
}

// ---------------------------------------------------------------- small pieces

Widget _title(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 3),
      child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
    );

Widget _hint(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 3),
      child: Text(t, style: const TextStyle(fontSize: 11, color: Color(0xFF404040))),
    );

/// A row of buttons where the chosen one stays pushed in.
Widget _choices(List<(String, String)> options, String selected, void Function(String) pick) => Wrap(
      spacing: 3,
      runSpacing: 3,
      children: [
        for (final (value, label) in options)
          RetroButton(
            minWidth: 0,
            minHeight: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            selected: value == selected,
            semanticLabel: label,
            onPressed: () => pick(value),
            child: Text(label, style: const TextStyle(fontSize: 13)),
          ),
      ],
    );

Widget _small(String label, VoidCallback? onPressed, {IconData? icon}) => RetroButton(
      minWidth: 0,
      minHeight: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      onPressed: onPressed,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 16), const SizedBox(width: 4)],
        Flexible(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
      ]),
    );

/// A slider that reports once, when you let go.
class RetroValueSlider extends StatefulWidget {
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String label;
  final String Function(double) format;
  final ValueChanged<double> onDone;
  const RetroValueSlider(
      {super.key,
      required this.value,
      required this.min,
      required this.max,
      required this.divisions,
      required this.label,
      required this.format,
      required this.onDone});

  @override
  State<RetroValueSlider> createState() => _RetroValueSliderState();
}

class _RetroValueSliderState extends State<RetroValueSlider> {
  late double v = widget.value;

  @override
  void didUpdateWidget(RetroValueSlider old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) v = widget.value;
  }

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Expanded(
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: Retro.navy,
            inactiveTrackColor: Colors.white,
            thumbColor: Retro.face,
            overlayColor: Retro.navy.withValues(alpha: 0.12),
            trackHeight: 3,
          ),
          child: Slider(
            value: v.clamp(widget.min, widget.max),
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            semanticFormatterCallback: (x) => '${widget.label} ${widget.format(x)}',
            onChanged: (x) => setState(() => v = x),
            onChangeEnd: (x) {
              if ((x - widget.value).abs() > 0.0001) widget.onDone(x);
            },
          ),
        ),
      ),
      SizedBox(width: 40, child: Text(widget.format(v), style: const TextStyle(fontSize: 12))),
    ]);
  }
}

String _num(double v) {
  final s = v.toStringAsFixed(2);
  return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

Widget _scrollBody(BuildContext context, List<Widget> children, List<Widget> buttons) {
  return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.66),
      child: Sunken(
        color: Retro.face,
        padding: const EdgeInsets.all(6),
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      ),
    ),
    const SizedBox(height: 6),
    Wrap(alignment: WrapAlignment.end, spacing: 6, runSpacing: 4, children: [
      ...buttons,
      RetroButton(isDefault: true, onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
    ]),
  ]);
}

// ---------------------------------------------------------------- picture settings

const _familyOrder = ['flux', 'zimage', 'sdxl', 'sd15'];
const _familyInstall = {
  'flux': ('Flux (FLUX.1 dev)', '17-30 GB', '/install images flux'),
  'zimage': ('Z-Image Turbo', '20 GB', '/install images zimage'),
  'sdxl': ('SDXL (Juggernaut XL)', '7 GB', '/install images sdxl'),
};
const _familyAbout = {
  'flux': 'slower, follows prompts closely, best hands and text',
  'zimage': 'quick, photo-real',
  'sdxl': 'good all-round, many LoRAs',
  'sd15': 'old and fast, small pictures',
};

class _PicturesBody extends StatefulWidget {
  final QwenScreens screens;
  final Map<String, dynamic> data;
  const _PicturesBody({required this.screens, required this.data});

  @override
  State<_PicturesBody> createState() => _PicturesBodyState();
}

class _PicturesBodyState extends State<_PicturesBody> {
  late final Map<String, dynamic> d = Map.of(widget.data);

  void _set(String key, Object value, String command) {
    setState(() => d[key] = value);
    widget.screens.send(command);
  }

  String get _fix {
    final f = '${d['fix'] ?? 'both'}';
    return f == 'on' ? 'both' : f;
  }

  @override
  Widget build(BuildContext context) {
    final names = Map<String, dynamic>.from(d['names'] as Map? ?? const {});
    final have = List<String>.from(d['families'] as List? ?? const []);
    final fam = '${d['family'] ?? ''}';
    final videos = List<String>.from(d['videos'] as List? ?? const []);
    final missing = [for (final f in _familyOrder) if (!have.contains(f) && _familyInstall.containsKey(f)) f];
    return _scrollBody(context, [
      _title('Picture model'),
      for (final f in _familyOrder)
        if (have.contains(f))
          RetroListTile(
            onTap: f == fam ? null : () => _set('family', f, '/images $f'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Row(children: [
                Icon(f == fam ? Icons.radio_button_checked : Icons.radio_button_unchecked, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: '${names[f] ?? f}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    TextSpan(text: '  ${_familyAbout[f] ?? ''}', style: const TextStyle(fontSize: 11)),
                  ])),
                ),
              ]),
            ),
          ),
      if (missing.isNotEmpty)
        Wrap(spacing: 4, runSpacing: 4, children: [
          for (final f in missing)
            _small('Get ${_familyInstall[f]!.$1}…', () async {
              final (label, size, cmd) = _familyInstall[f]!;
              await widget.screens.install(context, label, size, cmd);
            }, icon: Icons.download),
        ]),
      if (fam == 'flux') ...[
        _title('Fast drafts (Flux)'),
        _hint('8 quick steps, no clean-up. Tap Full quality under a picture you like to redo it properly.'),
        if (d['fast_installed'] == true)
          _choices([('on', 'On'), ('off', 'Off')], d['fast'] == true ? 'on' : 'off',
              (v) => _set('fast', v == 'on', '/images fast $v'))
        else
          _small('Install fast drafts (0.7 GB)…',
              () => widget.screens.install(context, 'Flux fast drafts', '0.7 GB', '/install images fast'),
              icon: Icons.download),
      ],
      _title('Fix hands and faces'),
      _hint('Finds hands and faces in each picture and redraws them (adds 10-40 s).'),
      if (d['fix_installed'] == true)
        _choices([('off', 'Off'), ('hands', 'Hands'), ('faces', 'Faces'), ('both', 'Both')], _fix,
            (v) => _set('fix', v, '/images fix ${v == 'both' ? 'on' : v}'))
      else
        _small('Install the clean-up (1 GB)…',
            () => widget.screens.install(context, 'the hand and face clean-up', '1 GB', '/install images fix'),
            icon: Icons.download),
      if (fam == 'sd15') ...[
        _title('Detail pass (SD 1.5)'),
        _choices([('auto', 'Auto'), ('on', 'On'), ('off', 'Off')], '${d['detail'] ?? 'auto'}',
            (v) => _set('detail', v, '/images detail $v')),
      ],
      _title('Versions of each picture'),
      _choices([for (var i = 1; i <= 4; i++) ('$i', '$i')], '${d['count'] ?? 1}',
          (v) => _set('count', int.parse(v), '/images count $v')),
      _title('Reference pictures'),
      _choices([('like', 'Look like it'), ('edit', 'Change it')], '${d['ref_mode'] ?? 'like'}',
          (v) => _set('ref_mode', v, '/ref $v')),
      _hint('How closely to follow the reference:'),
      RetroValueSlider(
        value: (d['ref_strength'] as num?)?.toDouble() ?? 0.6,
        min: 0.1,
        max: 1,
        divisions: 18,
        label: 'Reference strength',
        format: _num,
        onDone: (v) => _set('ref_strength', v, '/ref strength ${_num(v)}'),
      ),
      if (videos.isNotEmpty) ...[
        _title('Video'),
        if (videos.length > 1)
          _choices([('wan5b', 'Wan 5B (quicker)'), ('wan14b', 'Wan 14B (smoother)')], '${d['video']}',
              (v) => _set('video', v, '/video ${v == 'wan14b' ? '14b' : '5b'}')),
        _hint('Clip length (seconds):'),
        _choices([for (var i = 1; i <= 5; i++) ('$i', '$i')], '${d['video_seconds'] ?? 5}',
            (v) => _set('video_seconds', int.parse(v), '/video seconds $v')),
      ],
    ], [
      RetroButton(
          onPressed: () {
            Navigator.of(context).pop();
            unawaited(LoraScreen(widget.screens.menu).open());
          },
          child: const Text('LoRAs…')),
      RetroButton(
          onPressed: () {
            Navigator.of(context).pop();
            unawaited(widget.screens.references());
          },
          child: const Text('References…')),
    ]);
  }
}

// ---------------------------------------------------------------- references

class _RefsBody extends StatefulWidget {
  final QwenScreens screens;
  final Map<String, dynamic> data;
  const _RefsBody({required this.screens, required this.data});

  @override
  State<_RefsBody> createState() => _RefsBodyState();
}

class _RefsBodyState extends State<_RefsBody> {
  late final Map<String, dynamic> d = Map.of(widget.data);
  StreamSubscription<(String, ChatLine)>? _sub;
  Timer? _giveUp;
  String? _sheet; // the preview, once it's on the phone
  bool _waiting = false;
  bool _cleared = false;

  @override
  void initState() {
    super.initState();
    final want = '${d['sheet'] ?? ''}';
    if (want.isEmpty) return;
    _waiting = true;
    final key = normalizeSn(widget.screens.menu.screenName);
    _sub = widget.screens.menu.app.incoming.listen((e) {
      if (e.$1 != key) return;
      for (final f in e.$2.files) {
        final (name, where) = parseFileEntry(f);
        if (name == want && mounted) {
          setState(() {
            _sheet = where;
            _waiting = false;
          });
        }
      }
    });
    _giveUp = Timer(const Duration(seconds: 90), () {
      if (mounted) setState(() => _waiting = false);
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _giveUp?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final refs = _cleared ? const <dynamic>[] : List.from(d['refs'] as List? ?? const []);
    final scene = _cleared ? '' : '${d['scene'] ?? ''}';
    final lib = List<Map>.from(d['library'] as List? ?? const []);
    final sheet = _sheet;
    return _scrollBody(context, [
      _title('In use in this chat'),
      if (refs.isEmpty && scene.isEmpty)
        _hint('None. Send Qwen a picture (or a link to one), tap Use as reference under a picture, or pick one of '
            'yours below.')
      else ...[
        if (sheet != null && !_cleared && File(sheet).existsSync())
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: ClipRect(child: Image.file(File(sheet), fit: BoxFit.contain, height: 140)),
          )
        else if (_waiting && !_cleared)
          _hint('Getting the previews from the PC…')
        else if (!_cleared)
          _hint('(No preview: the PC couldn\'t make one.)'),
        for (final (i, r) in refs.indexed) Text('${i + 1}. $r', style: const TextStyle(fontSize: 13)),
        if (scene.isNotEmpty) Text('Scene: $scene', style: const TextStyle(fontSize: 13)),
      ],
      _title('How references are used'),
      _choices([('like', 'Look like it'), ('edit', 'Change it')], '${d['mode'] ?? 'like'}', (v) {
        setState(() => d['mode'] = v);
        widget.screens.send('/ref $v');
      }),
      RetroValueSlider(
        value: (d['strength'] as num?)?.toDouble() ?? 0.6,
        min: 0.1,
        max: 1,
        divisions: 18,
        label: 'Reference strength',
        format: _num,
        onDone: (v) {
          setState(() => d['strength'] = v);
          widget.screens.send('/ref strength ${_num(v)}');
        },
      ),
      if (lib.isNotEmpty) ...[
        _title('Your reference folders on the PC'),
        for (final e in lib)
          RetroListTile(
            onTap: () {
              widget.screens.send('/ref use ${e['name']}');
              Navigator.of(context).pop();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
              child: Row(children: [
                Icon(e['folder'] == true ? Icons.folder_outlined : Icons.image_outlined, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text('${e['name']}')),
                if (e['folder'] == true) Text('${e['pictures']} pictures', style: const TextStyle(fontSize: 11)),
                const SizedBox(width: 6),
                const Text('Use', style: TextStyle(fontSize: 12, decoration: TextDecoration.underline)),
              ]),
            ),
          ),
      ],
    ], [
      RetroButton(
        onPressed: refs.isEmpty && scene.isEmpty
            ? null
            : () {
                setState(() => _cleared = true);
                widget.screens.send('/ref clear');
              },
        child: const Text('Clear references'),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- installs and updates

class _InstallsBody extends StatefulWidget {
  final QwenScreens screens;
  final Map<String, dynamic> data;
  const _InstallsBody({required this.screens, required this.data});

  @override
  State<_InstallsBody> createState() => _InstallsBodyState();
}

class _InstallsBodyState extends State<_InstallsBody> {
  late Map<String, dynamic> d = widget.data;
  Timer? _poll;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 6), (_) => _refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  List<Map> get _jobs => List<Map>.from(d['jobs'] as List? ?? const []);
  bool get _running => _jobs.any((j) => j['done'] != true);

  /// While something is downloading (or right after asking for an install), keep the bars moving.
  Future<void> _refresh({bool force = false}) async {
    if (_asking || !mounted || (!force && !_running && !_kick)) return;
    _asking = true;
    final n = await widget.screens.menu.askApp('installs', quiet: true);
    _asking = false;
    if (n != null && mounted) {
      setState(() {
        d = n;
        if (_running) _kick = false;
      });
    }
  }

  bool _kick = false;

  Future<void> _install(Map item) async {
    final ok = await widget.screens.install(context, '${item['label']}', '${item['size']}', '${item['command']}');
    if (ok && mounted) setState(() => _kick = true);
  }

  @override
  Widget build(BuildContext context) {
    final items = List<Map>.from(d['items'] as List? ?? const []);
    final update = '${d['update'] ?? ''}';
    final remote = d['remote'] != false;
    return _scrollBody(context, [
      _title('Qwen Launcher ${d['version'] ?? ''}'),
      if (update.isNotEmpty)
        Row(children: [
          Expanded(child: Text('Version $update is ready to install.', style: const TextStyle(fontSize: 13))),
          _small('Update now…', () async {
            final ok = await confirm(context, 'Install Update',
                'Install $update on the PC? Qwen is gone for a few minutes while it restarts.', yes: 'Install');
            if (ok) {
              widget.screens.send('/update now');
              if (context.mounted) Navigator.of(context).pop();
            }
          }, icon: Icons.system_update_alt),
        ])
      else
        Row(children: [
          const Expanded(child: Text('No update waiting.', style: TextStyle(fontSize: 13))),
          _small('Check', () => widget.screens.send('/update'), icon: Icons.refresh),
        ]),
      if (!remote) _hint('Installing over AIM is switched off in the bridge tab on the PC.'),
      if (_jobs.isNotEmpty) ...[
        _title('Downloads'),
        for (final j in _jobs) _job(j),
      ],
      _title('On the PC'),
      for (final it in items)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Icon(it['installed'] == true ? Icons.check_box : Icons.check_box_outline_blank, size: 18),
            const SizedBox(width: 6),
            Expanded(
              child: Text.rich(TextSpan(children: [
                TextSpan(text: '${it['label']}', style: const TextStyle(fontSize: 13)),
                if (it['installed'] != true)
                  TextSpan(text: '  ${it['size']}', style: const TextStyle(fontSize: 11)),
              ])),
            ),
            if (it['installed'] != true) _small('Install', remote ? () => _install(it) : null),
          ]),
        ),
    ], [
      RetroButton(
        onPressed: () async {
          final ok = await confirm(context, 'Restart Qwen',
              'Restart Qwen Launcher on the PC? Qwen is off AIM for about a minute.', yes: 'Restart');
          if (ok) {
            widget.screens.send('/restart');
            if (context.mounted) Navigator.of(context).pop();
          }
        },
        child: const Text('Restart Qwen'),
      ),
      RetroButton(
        onPressed: remote
            ? () => widget.screens.install(context, 'the newest ComfyUI (your models are kept)', 'a few hundred MB',
                '/install images update')
            : null,
        child: const Text('Update pictures'),
      ),
    ]);
  }

  Widget _job(Map j) {
    final pct = (j['percent'] as num?)?.toDouble();
    final failed = j['failed'] == true;
    final done = j['done'] == true;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${j['label']}${done ? (failed ? ' (failed)' : ' (done)') : ''}',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
        if (!done)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Container(
              height: 16,
              decoration: bevel(sunken: true, color: Colors.white),
              padding: const EdgeInsets.all(2),
              child: LinearProgressIndicator(
                value: pct == null ? null : pct / 100,
                color: Retro.navy,
                backgroundColor: Colors.white,
                semanticsLabel: '${j['label']} progress',
              ),
            ),
          ),
        Text('${j['message'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
      ]),
    );
  }
}

// ---------------------------------------------------------------- voice

class _VoiceBody extends StatefulWidget {
  final QwenScreens screens;
  final Map<String, dynamic> data;
  const _VoiceBody({required this.screens, required this.data});

  @override
  State<_VoiceBody> createState() => _VoiceBodyState();
}

class _VoiceBodyState extends State<_VoiceBody> {
  late final Map<String, dynamic> d = Map.of(widget.data);

  @override
  Widget build(BuildContext context) {
    final voices = List<Map>.from(d['voices'] as List? ?? const []);
    return _scrollBody(context, [
      _title('Qwen answers out loud'),
      _choices([('off', 'Never'), ('auto', 'When I send a voice note'), ('on', 'Always')], '${d['replies'] ?? 'auto'}',
          (v) {
        setState(() => d['replies'] = v);
        widget.screens.send('/voice $v');
      }),
      _hint('Hold the Talk button in the IM window to send Qwen a voice note.'),
      _title('Voice'),
      for (final v in voices)
        RetroListTile(
          onTap: () {
            setState(() => d['voice'] = v['id']);
            widget.screens.send('/voice ${v['id']}');
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
            child: Row(children: [
              Icon(v['id'] == d['voice'] ? Icons.radio_button_checked : Icons.radio_button_unchecked, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text('${v['about']}')),
              Text('${v['id']}', style: const TextStyle(fontSize: 11)),
            ]),
          ),
        ),
      _title('Speaking speed'),
      RetroValueSlider(
        value: (d['speed'] as num?)?.toDouble() ?? 1.0,
        min: 0.5,
        max: 2,
        divisions: 30,
        label: 'Speaking speed',
        format: _num,
        onDone: (v) {
          setState(() => d['speed'] = v);
          widget.screens.send('/voice speed ${_num(v)}');
        },
      ),
    ], [
      RetroButton(onPressed: () => widget.screens.send('/say Hi! This is how I sound now.'), child: const Text('Try it')),
    ]);
  }
}

// ---------------------------------------------------------------- buttons under Qwen's pictures

/// Full quality · Animate · 3D · Use as reference, under a picture Qwen sent.
class QwenPictureButtons extends StatelessWidget {
  final QwenMenu menu;
  final String fileName;
  const QwenPictureButtons({super.key, required this.menu, required this.fileName});

  @override
  Widget build(BuildContext context) {
    Widget b(IconData icon, String label, Future<void> Function() run) => Padding(
          padding: const EdgeInsets.only(right: 3, top: 3),
          child: RetroButton(
            minWidth: 0,
            minHeight: 30,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            semanticLabel: '$label: $fileName',
            onPressed: run,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 15),
              const SizedBox(width: 3),
              Text(label, style: const TextStyle(fontSize: 11)),
            ]),
          ),
        );
    return Wrap(children: [
      b(Icons.high_quality_outlined, 'Full quality', () async => menu.sendCommand('/pic redo $fileName')),
      b(Icons.movie_outlined, 'Animate', () async {
        final words = await askText(context, 'Animate', 'How should it move? (optional, e.g. she turns and smiles)',
            allowEmpty: true);
        if (words == null) return;
        menu.sendCommand(words.isEmpty ? '/pic video $fileName' : '/pic video $fileName | $words');
      }),
      b(Icons.view_in_ar_outlined, '3D', () async => menu.sendCommand('/pic 3d $fileName')),
      b(Icons.collections_outlined, 'Use as reference', () async => menu.sendCommand('/pic ref $fileName')),
    ]);
  }
}
