import 'package:flutter/material.dart';

import '../app/qwen_commands.dart';
import 'qwen_menu.dart';
import 'retro.dart';

/// LoRAs on the PC as switches and strength sliders, grouped by the picture
/// model they're made for, plus Civitai search and download. Every change is
/// sent to Qwen as the matching /lora command, so it also shows in the chat.
class LoraScreen {
  final QwenMenu menu;
  LoraScreen(this.menu);

  BuildContext get context => menu.context;

  Future<QwenLoras?> _load() async {
    final r = await menu.ask('/lora', (t) => parseLoras(t) != null, continues: isLoraContinuation);
    return r == null ? null : parseLoras(r.first, r.sublist(1));
  }

  Future<void> open() async {
    final list = await _load();
    if (list == null || !context.mounted) return;
    await showRetroDialog<void>(context, title: 'LoRAs - ${menu.buddyName}', builder: (ctx) => _LoraBody(screen: this, list: list));
  }

  void send(String command) => menu.sendCommand(command);

  /// Search Civitai, pick one, and have the PC download it.
  /// True when a download was started.
  Future<bool> findAndAdd(BuildContext ctx, String currentModel) async {
    final q = await askText(ctx, 'Find LoRAs on Civitai', 'What kind of LoRA? (for example: pixel art, mech, watercolor)');
    if (q == null || !ctx.mounted) return false;
    final r = await menu.ask('/lora find $q', isLoraFindAnswer);
    if (r == null || !ctx.mounted) return false;
    final found = parseLoraFind(r.first);
    if (found == null) {
      await showRetroMessage(ctx, 'Find LoRAs', r.first);
      return false;
    }
    final (exact, hits) = found;
    if (hits.isEmpty) {
      await showRetroMessage(ctx, 'Find LoRAs', 'Nothing came back for "$q".');
      return false;
    }
    final items = [
      for (final h in hits)
        QwenItem(h.number, h.title,
            detail: '${h.model.isEmpty ? h.base : h.model}${h.forCurrentModel ? ' ✓' : ''} · ${h.downloads}'),
    ];
    final pick = await pickOne(ctx, exact ? 'LoRAs for "$q"' : 'Closest to "$q"', items,
        footer: '✓ = works with your picture model now (${currentModel.isEmpty ? '?' : currentModel}). '
            'The number after it is how many people downloaded it.');
    if (pick == null || !ctx.mounted) return false;
    final hit = hits.firstWhere((h) => h.number == pick.number);
    final other = !hit.forCurrentModel && hit.model.isNotEmpty;
    final ok = await confirm(
        ctx,
        'Download LoRA',
        'Download "${hit.title}" to the PC?'
            '${other ? '\n\nIt\'s made for ${hit.model}, so it only works after you switch the picture model to ${hit.model}.' : '\n\nIt\'s switched on for new pictures once it\'s downloaded.'}',
        yes: 'Download');
    if (!ok || !ctx.mounted) return false;
    send('/lora add ${hit.number}');
    await showRetroMessage(ctx, 'Downloading',
        '${menu.buddyName} is downloading it and will IM you when it\'s done. Open LoRAs again then to see it.');
    return true;
  }
}

class _LoraBody extends StatefulWidget {
  final LoraScreen screen;
  final QwenLoras list;
  const _LoraBody({required this.screen, required this.list});

  @override
  State<_LoraBody> createState() => _LoraBodyState();
}

class _LoraBodyState extends State<_LoraBody> {
  late List<QwenLora> items = List.of(widget.list.items);
  late final String current = widget.list.currentModel;

  void _set(QwenLora l, {bool? on, double? strength}) {
    final i = items.indexWhere((x) => x.number == l.number);
    if (i < 0) return;
    setState(() => items[i] = QwenLora(l.number, l.name, l.model,
        on: on ?? l.on, strength: strength ?? l.strength, words: l.words));
  }

  void _toggle(QwenLora l) {
    final on = !l.on;
    _set(l, on: on);
    widget.screen.send(on ? '/lora on ${l.ref} ${_fmt(l.strength)}' : '/lora off ${l.ref}');
  }

  void _strength(QwenLora l, double v) {
    _set(l, strength: v);
    widget.screen.send(l.on ? '/lora on ${l.ref} ${_fmt(v)}' : '/lora strength ${l.ref} ${_fmt(v)}');
  }

  Future<void> _remove(QwenLora l) async {
    final ok = await confirm(context, 'Remove LoRA', 'Delete ${l.name} from the PC? You can download it again later.',
        yes: 'Remove');
    if (!ok || !mounted) return;
    widget.screen.send('/lora remove ${l.ref}');
    setState(() {
      items = [
        for (final x in items)
          if (x.number < l.number)
            x
          else if (x.number > l.number)
            QwenLora(x.number - 1, x.name, x.model, on: x.on, strength: x.strength, words: x.words),
      ];
    });
  }

  void _allOff() {
    setState(() => items = [for (final x in items) QwenLora(x.number, x.name, x.model, strength: x.strength, words: x.words)]);
    widget.screen.send('/lora off all');
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<QwenLora>>{};
    for (final l in items) {
      groups.putIfAbsent(l.model, () => []).add(l);
    }
    final order = groups.keys.toList()..sort((a, b) => a == current ? -1 : b == current ? 1 : a.compareTo(b));
    final maxH = MediaQuery.sizeOf(context).height * 0.6;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 2, 6),
        child: Text('Picture model now: ${widget.list.pictureModel.isEmpty ? 'none' : widget.list.pictureModel}. '
            'Only LoRAs made for it are used.', style: const TextStyle(fontSize: 12)),
      ),
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Sunken(
          color: Retro.face,
          padding: const EdgeInsets.all(4),
          child: items.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('No LoRAs on the PC yet. Tap Find LoRAs to get some from Civitai.'))
              : SingleChildScrollView(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final model in order) ...[
                      _groupHeader(model),
                      for (final l in groups[model]!) _row(l, model == current),
                    ],
                  ]),
                ),
        ),
      ),
      const SizedBox(height: 6),
      Wrap(alignment: WrapAlignment.end, spacing: 6, runSpacing: 4, children: [
        RetroButton(
          onPressed: () async {
            final started = await widget.screen.findAndAdd(context, current);
            if (started && context.mounted) Navigator.of(context).pop();
          },
          child: const Text('Find LoRAs…'),
        ),
        RetroButton(onPressed: items.any((x) => x.on) ? _allOff : null, child: const Text('All off')),
        RetroButton(
          onPressed: () => widget.screen.send('/ref clear'),
          child: const Text('Clear references'),
        ),
        RetroButton(isDefault: true, onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
      ]),
    ]);
  }

  Widget _groupHeader(String model) {
    final now = model == current;
    final sw = imagesSwitchFor(model);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, 2),
      child: Row(children: [
        Expanded(
          child: Text(now ? '$model (picture model now)' : 'For $model',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        ),
        if (!now && sw != null)
          RetroButton(
            minWidth: 0,
            minHeight: 28,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            onPressed: () {
              widget.screen.send('/images $sw');
              Navigator.of(context).pop();
            },
            child: Text('Use $model', style: const TextStyle(fontSize: 12)),
          ),
      ]),
    );
  }

  Widget _row(QwenLora l, bool usable) {
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(2, 2, 2, 0),
      decoration: bevel(color: Retro.face),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Semantics(
              toggled: l.on,
              label: '${l.name} ${l.on ? 'on' : 'off'}',
              child: RetroCheckbox(value: l.on, onChanged: (_) => _toggle(l), label: l.name),
            ),
          ),
          IconButton(
            tooltip: 'Remove ${l.name}',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.delete_outline, size: 20),
            onPressed: () => _remove(l),
          ),
        ]),
        if (l.words.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 30),
            child: Text('Words: ${l.words}', style: const TextStyle(fontSize: 11), maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        Row(children: [
          const SizedBox(width: 26),
          const Text('Strength', style: TextStyle(fontSize: 12)),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: l.on && usable ? Retro.navy : Retro.shadow,
                inactiveTrackColor: Colors.white,
                thumbColor: Retro.face,
                overlayColor: Retro.navy.withValues(alpha: 0.12),
                trackHeight: 3,
              ),
              child: _StrengthSlider(
                key: ValueKey('strength-${l.name}'),
                value: l.strength,
                label: l.name,
                onDone: (v) => _strength(l, v),
              ),
            ),
          ),
        ]),
      ]),
    );
  }
}

/// A slider that only reports when you let go, so one drag is one command.
class _StrengthSlider extends StatefulWidget {
  final double value;
  final String label;
  final ValueChanged<double> onDone;
  const _StrengthSlider({super.key, required this.value, required this.label, required this.onDone});

  @override
  State<_StrengthSlider> createState() => _StrengthSliderState();
}

class _StrengthSliderState extends State<_StrengthSlider> {
  late double v = widget.value;

  @override
  void didUpdateWidget(_StrengthSlider old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) v = widget.value;
  }

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Expanded(child: Slider(
      value: v.clamp(0.0, 2.0),
      min: 0,
      max: 2,
      divisions: 40,
      semanticFormatterCallback: (x) => '${widget.label} strength ${_fmt(x)}',
      onChanged: (x) => setState(() => v = x),
      onChangeEnd: (x) {
        if ((x - widget.value).abs() > 0.001) widget.onDone(x);
      },
    )),
      SizedBox(width: 34, child: Text(_fmt(v), style: const TextStyle(fontSize: 12))),
    ]);
  }
}

String _fmt(double v) {
  final s = v.toStringAsFixed(2);
  return s.contains('.') ? s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '') : s;
}
