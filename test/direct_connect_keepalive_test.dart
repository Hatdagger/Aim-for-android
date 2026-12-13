import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:aim_for_android/oscar/odc.dart';
import 'package:flutter_test/flutter_test.dart';

/// A connected pair of sockets on this device.
Future<(Socket, Socket)> _pair() async {
  final ss = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final accepted = ss.first;
  final a = await Socket.connect(InternetAddress.loopbackIPv4, ss.port);
  final b = await accepted;
  await ss.close();
  return (a, b);
}

void main() {
  final cookie = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);

  test('an idle Direct Connect sends keep-alives (the current typing state)', () async {
    final (a, b) = await _pair();
    final sender = OdcConnection(a, cookie, 'Alice');
    final receiver = OdcConnection(b, cookie, 'Bob');
    final typing = <int>[];
    receiver.frames.listen((f) {
      if (f.isTyping) typing.add(f.typingState);
    });
    sender.sendTyping(2);
    sender.startKeepAlive(every: const Duration(milliseconds: 200), stall: const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(typing.length, greaterThanOrEqualTo(3));
    expect(typing.every((s) => s == 2), isTrue);
    await sender.close();
    await receiver.close();
  });

  test('a picture that stops arriving closes the connection', () async {
    final (a, b) = await _pair();
    final receiver = OdcConnection(b, cookie, 'Bob');
    receiver.frames.listen((_) {});
    receiver.startKeepAlive(every: const Duration(seconds: 30), stall: const Duration(milliseconds: 300));
    // A frame that says 100 KB are coming, then only a few bytes.
    final whole = OdcFrame(cookie: cookie, screenName: 'Alice', payload: Uint8List(100 * 1024)).encode();
    a.add(whole.sublist(0, OdcFrame.headerLength + 50));
    await a.flush();
    final why = await receiver.done.timeout(const Duration(seconds: 3));
    expect(why, 'picture stopped arriving');
    a.destroy();
  });

  test('a quiet but healthy connection is not closed', () async {
    final (a, b) = await _pair();
    final receiver = OdcConnection(b, cookie, 'Bob');
    receiver.frames.listen((_) {});
    receiver.startKeepAlive(every: const Duration(seconds: 30), stall: const Duration(milliseconds: 200));
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(receiver.isClosed, isFalse);
    await receiver.close();
    a.destroy();
  });

  test('a send that cannot get out in time closes the connection and throws', () async {
    final (a, b) = await _pair();
    // The far side never reads, so the bytes pile up and can't leave.
    final sub = b.listen((_) {});
    sub.pause();
    final sender = OdcConnection(a, cookie, 'Alice');
    final big = Uint8List(64 * 1024 * 1024);
    await expectLater(
      sender.sendMessage('', images: [OdcImage(1, big, name: 'big.jpg')], timeout: const Duration(milliseconds: 500)),
      throwsA(isA<TimeoutException>()),
    );
    expect(sender.isClosed, isTrue);
    expect(await sender.done, 'send timed out');
    await sub.cancel();
    b.destroy();
  });

  test('send timeout grows with the size', () {
    expect(OdcConnection.sendTimeoutFor(0), const Duration(seconds: 20));
    expect(OdcConnection.sendTimeoutFor(1536 * 1024).inSeconds, 20 + 96);
  });
}
