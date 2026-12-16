import 'dart:convert';
import 'dart:io';

import 'package:aim_for_android/oscar/client.dart';
import 'package:aim_for_android/oscar/session.dart';
import 'package:flutter_test/flutter_test.dart';

/// A server that accepts and resets at once (what an AIM server does to too many
/// quick sign-ons). The failed write must not escape as an uncaught error, which
/// made the live-server tests fail at random in CI.
void main() {
  final python = Platform.isWindows ? null : (Process.runSync('which', ['python3']).exitCode == 0 ? 'python3' : null);

  test('a server that resets during sign-on is just "can\'t reach"', () async {
    final py = await Process.start(python!, ['-c', '''
import socket, struct
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 0)); s.listen(50)
print(s.getsockname()[1], flush=True)
while True:
    c, _ = s.accept()
    c.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
    c.close()
''']);
    addTearDown(py.kill);
    final port = int.parse((await py.stdout.transform(utf8.decoder).first).trim());
    final c = AimClient(
        server: ServerConfig.parse('127.0.0.1:$port'),
        screenName: 'dave',
        password: 'x',
        useUpnp: false,
        backoff: const [Duration(milliseconds: 100)]);
    c.start();
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(c.isOnline, isFalse);
    expect(c.lastMessage, isNotNull);
    await c.dispose();
  }, skip: python == null ? 'needs python3 for the resetting server' : false);
}
