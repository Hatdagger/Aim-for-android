import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../app/app_state.dart';
import 'retro.dart';

/// Hold to talk: records while your finger is down and sends the voice note
/// to Qwen with Send File when you let go (Qwen writes it out and answers).
class TalkButton extends StatefulWidget {
  final AppState app;
  final String screenName;

  /// Small icon-only button (the one-line header) instead of the button bar's.
  final bool compact;
  const TalkButton({super.key, required this.app, required this.screenName, this.compact = false});

  @override
  State<TalkButton> createState() => _TalkButtonState();
}

class _TalkButtonState extends State<TalkButton> {
  AudioRecorder? _rec;
  bool _down = false;
  bool _recording = false;
  DateTime? _since;
  Timer? _tick;
  String? _path;

  @override
  void dispose() {
    _tick?.cancel();
    final r = _rec;
    if (r != null) unawaited(r.dispose());
    super.dispose();
  }

  Future<void> _start() async {
    _down = true;
    final r = _rec ??= AudioRecorder();
    try {
      if (!await r.hasPermission()) {
        _down = false;
        if (mounted) {
          await showRetroMessage(context, 'Talk', 'AIM needs the microphone to record a voice note. '
              'Allow it in Android Settings > Apps > AIM > Permissions.');
        }
        return;
      }
      if (!_down) return; // let go before we could start
      final dir = await getTemporaryDirectory();
      final now = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      final name = 'voice-note-${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}.m4a';
      _path = '${dir.path}${Platform.pathSeparator}$name';
      await r.start(const RecordConfig(encoder: AudioEncoder.aacLc, sampleRate: 16000, numChannels: 1, bitRate: 64000),
          path: _path!);
      if (!mounted) return;
      setState(() {
        _recording = true;
        _since = DateTime.now();
      });
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (mounted) setState(() {});
      });
      if (!_down) await _stop();
    } catch (e) {
      _down = false;
      if (mounted) await showRetroMessage(context, 'Talk', 'Recording didn\'t start: $e');
    }
  }

  Future<void> _stop() async {
    _down = false;
    if (!_recording) return;
    _tick?.cancel();
    final r = _rec!;
    final since = _since ?? DateTime.now();
    String? path;
    try {
      path = await r.stop();
    } catch (_) {}
    if (mounted) setState(() => _recording = false);
    path ??= _path;
    final long = DateTime.now().difference(since);
    if (path == null || !File(path).existsSync()) return;
    if (long < const Duration(milliseconds: 700)) {
      try {
        File(path).deleteSync();
      } catch (_) {}
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('Hold the Talk button while you speak, then let go to send.')));
      }
      return;
    }
    final name = path.split(Platform.pathSeparator).last;
    await widget.app.sendFiles(widget.screenName, [(path, name)]);
  }

  String get _secs {
    final s = _since == null ? 0 : DateTime.now().difference(_since!).inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final color = _recording ? const Color(0xFFCC0000) : Colors.black;
    final child = widget.compact
        ? Icon(_recording ? Icons.mic : Icons.mic_none, size: 18, color: color)
        : Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(_recording ? Icons.mic : Icons.mic_none, size: 20, color: color),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(_recording ? _secs : 'Talk', maxLines: 1, style: TextStyle(fontSize: 11, color: color)),
            ),
          ]);
    return Semantics(
      label: _recording ? 'Recording, let go to send' : 'Hold to talk to Qwen',
      child: Listener(
        onPointerDown: (_) => _start(),
        onPointerUp: (_) => _stop(),
        onPointerCancel: (_) => _stop(),
        child: RetroButton(
          minWidth: widget.compact ? 34 : 0,
          minHeight: widget.compact ? 32 : 48,
          padding: widget.compact ? const EdgeInsets.all(3) : const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
          selected: _recording,
          onPressed: () {},
          child: child,
        ),
      ),
    );
  }
}
