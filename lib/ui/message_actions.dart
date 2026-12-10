import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/history.dart';
import 'retro.dart';

/// Wraps a message bubble so a long press (or right click) opens a small menu:
/// Copy message, Select text…, Copy whole conversation.
class MessageMenuTarget extends StatelessWidget {
  final ChatLine line;
  final List<ChatLine> Function() conversation;
  final Widget child;
  const MessageMenuTarget({super.key, required this.line, required this.conversation, required this.child});

  @override
  Widget build(BuildContext context) {
    if (line.text.isEmpty) return child;
    void open() => showMessageMenu(context, line, conversation());
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () {
        HapticFeedback.selectionClick();
        open();
      },
      onSecondaryTap: open,
      child: child,
    );
  }
}

String _lineAsText(BuildContext context, ChatLine l) {
  final time = TimeOfDay.fromDateTime(l.time).format(context);
  return '${l.from} ($time): ${l.text}';
}

Future<void> copyText(BuildContext context, String text, String what) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text('$what copied'), duration: const Duration(milliseconds: 1500)));
}

Future<void> showMessageMenu(BuildContext context, ChatLine line, List<ChatLine> all) async {
  final choice = await showRetroDialog<String>(context, title: 'Message from ${line.from}', builder: (ctx) {
    Widget button(String id, IconData icon, String label, {bool autofocus = false}) => Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: RetroButton(
            autofocus: autofocus,
            onPressed: () => Navigator.pop(ctx, id),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 18),
              const SizedBox(width: 6),
              Text(label),
            ]),
          ),
        );
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.all(6),
        child: Text(line.text, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
      ),
      button('copy', Icons.content_copy, 'Copy message', autofocus: true),
      button('select', Icons.text_fields, 'Select text…'),
      button('all', Icons.copy_all, 'Copy whole conversation'),
      RetroButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
    ]);
  });
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case 'copy':
      await copyText(context, line.text, 'Message');
    case 'select':
      await showSelectText(context, line);
    case 'all':
      final text = all.where((l) => !l.system && l.text.isNotEmpty).map((l) => _lineAsText(context, l)).join('\n');
      await copyText(context, text, 'Conversation');
  }
}

/// The message in a big box where any part of it can be selected and copied.
Future<void> showSelectText(BuildContext context, ChatLine line) {
  return showRetroDialog<void>(context, title: 'Select text', builder: (ctx) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(
        padding: EdgeInsets.only(bottom: 6),
        child: Text('Press and hold a word, then drag the handles. Tap Copy in the bar that pops up.',
            style: TextStyle(fontSize: 12)),
      ),
      Flexible(
        child: Sunken(
          padding: const EdgeInsets.all(8),
          color: Colors.white,
          child: SingleChildScrollView(
            child: SelectableText(
              line.text,
              style: const TextStyle(fontSize: 18, color: Colors.black),
              // A readable highlight (the app's navy would hide black text).
              selectionColor: const Color(0x663399FF),
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: RetroButton(
            onPressed: () async {
              await copyText(ctx, line.text, 'Message');
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Copy all'),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(child: RetroButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done'))),
      ]),
    ]);
  });
}

/// "Newest ↓" button that shows up once you've scrolled back a little way.
class JumpToNewest extends StatelessWidget {
  final ScrollController scroll;
  const JumpToNewest({super.key, required this.scroll});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: scroll,
        builder: (ctx, _) {
          final show = scroll.hasClients && scroll.position.pixels > 300;
          if (!show) return const SizedBox.shrink();
          return Positioned(
            right: 8,
            bottom: 8,
            child: RetroButton(
              minWidth: 0,
              minHeight: 32,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              semanticLabel: 'Jump to newest message',
              onPressed: () => scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
              child: const Row(mainAxisSize: MainAxisSize.min, children: [
                Text('Newest', style: TextStyle(fontSize: 12)),
                Icon(Icons.arrow_downward, size: 16),
              ]),
            ),
          );
        },
      );
}
