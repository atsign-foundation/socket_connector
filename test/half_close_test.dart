import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:socket_connector/socket_connector.dart';
import 'package:test/test.dart';

/// Covers [SocketConnector.halfCloseTimeout]: a side which ends what it sends
/// still receives what the far side sends afterwards.
void main() {
  const Duration halfClose = Duration(seconds: 30);

  group('A client which half-closes after its request', () {
    for (final int delayMs in [0, 50, 300]) {
      test('receives a reply sent ${delayMs}ms later', () async {
        final server = await _replyServer(Duration(milliseconds: delayMs));
        addTearDown(server.close);
        final connector = await SocketConnector.serverToSocket(
          addressB: InternetAddress.loopbackIPv4,
          portB: server.port,
          halfCloseTimeout: halfClose,
        );
        addTearDown(connector.close);

        expect(await _request(connector.sideAPort!), 'reply to ping');
      });
    }

    test('loses the reply when halfCloseTimeout is zero, the default',
        () async {
      final server = await _replyServer(const Duration(milliseconds: 50));
      addTearDown(server.close);
      final connector = await SocketConnector.serverToSocket(
        addressB: InternetAddress.loopbackIPv4,
        portB: server.port,
      );
      addTearDown(connector.close);

      expect(connector.halfCloseTimeout, Duration.zero);
      expect(await _request(connector.sideAPort!), '');
    });

    test('receives the reply through serverToServer, from either side',
        () async {
      for (final bool clientIsA in [true, false]) {
        final connector = await SocketConnector.serverToServer(
          addressA: InternetAddress.loopbackIPv4,
          addressB: InternetAddress.loopbackIPv4,
          halfCloseTimeout: halfClose,
        );
        addTearDown(connector.close);
        final int clientPort =
            clientIsA ? connector.sideAPort! : connector.sideBPort!;
        final int serverPort =
            clientIsA ? connector.sideBPort! : connector.sideAPort!;

        // The "server" here dials in, as a NoPorts daemon does to a relay.
        final Socket service =
            await Socket.connect(InternetAddress.loopbackIPv4, serverPort);
        unawaited(utf8.decoder.bind(service).join().then((request) async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          service.write('reply to ${request.trim()}');
          await service.close();
        }));

        expect(await _request(clientPort), 'reply to ping',
            reason: 'client on side ${clientIsA ? 'A' : 'B'}');
      }
    });

    test('receives the reply through two connectors in a row', () async {
      final server = await _replyServer(const Duration(milliseconds: 50));
      addTearDown(server.close);
      final second = await SocketConnector.serverToSocket(
        addressB: InternetAddress.loopbackIPv4,
        portB: server.port,
        halfCloseTimeout: halfClose,
      );
      addTearDown(second.close);
      final first = await SocketConnector.serverToSocket(
        addressB: InternetAddress.loopbackIPv4,
        portB: second.sideAPort!,
        halfCloseTimeout: halfClose,
      );
      addTearDown(first.close);

      expect(await _request(first.sideAPort!), 'reply to ping');
    });

    test('receives the reply through a DataTransformer each way', () async {
      final server = await _replyServer(const Duration(milliseconds: 50));
      addTearDown(server.close);
      final connector = await SocketConnector.serverToSocket(
        addressB: InternetAddress.loopbackIPv4,
        portB: server.port,
        transformAtoB: _upperCase,
        transformBtoA: _upperCase,
        halfCloseTimeout: halfClose,
      );
      addTearDown(connector.close);

      expect(await _request(connector.sideAPort!), 'REPLY TO PING');
    });

    test('receives the reply through a ChunkTransformer each way', () async {
      final server = await _replyServer(const Duration(milliseconds: 50));
      addTearDown(server.close);
      final List<_UpperCaseChunks> transformers = [];
      final connector = await SocketConnector.serverToSocket(
        addressB: InternetAddress.loopbackIPv4,
        portB: server.port,
        halfCloseTimeout: halfClose,
        beforeJoining: (Side sideA, Side sideB) {
          for (final Side side in [sideA, sideB]) {
            transformers.add(side.chunkTransformer = _UpperCaseChunks());
          }
        },
      );
      addTearDown(connector.close);
      final Future<Connection> ended = connector.connectionClosedStream.first;

      expect(await _request(connector.sideAPort!), 'REPLY TO PING');
      await ended.timeout(const Duration(seconds: 5));
      expect(transformers.map((t) => t.disposed), [1, 1]);
    });

    test('receives a reply larger than the backpressure mark, intact',
        () async {
      final int original = SocketConnector.bufferHighWaterMark;
      SocketConnector.bufferHighWaterMark = 64 * 1024;
      addTearDown(() => SocketConnector.bufferHighWaterMark = original);

      final Uint8List reply = _bytes(3 * 1024 * 1024, seed: 7);
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((Socket socket) async {
        await socket.drain<void>();
        socket.add(reply);
        await socket.close();
      });
      final connector = await SocketConnector.serverToSocket(
        addressB: InternetAddress.loopbackIPv4,
        portB: server.port,
        halfCloseTimeout: halfClose,
      );
      addTearDown(connector.close);

      final Socket client = await Socket.connect(
          InternetAddress.loopbackIPv4, connector.sideAPort!);
      client.writeln('ping');
      await client.close();
      final BytesBuilder received = BytesBuilder(copy: false);
      await client.forEach(received.add).timeout(const Duration(seconds: 30));
      client.destroy();

      expect(received.length, reply.length);
      expect(_sameBytes(received.takeBytes(), reply), isTrue);
    });

    test('has a request larger than the backpressure mark delivered whole',
        () async {
      final int original = SocketConnector.bufferHighWaterMark;
      SocketConnector.bufferHighWaterMark = 64 * 1024;
      addTearDown(() => SocketConnector.bufferHighWaterMark = original);

      final Uint8List request = _bytes(3 * 1024 * 1024, seed: 11);
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((Socket socket) async {
        final BytesBuilder got = BytesBuilder(copy: false);
        await socket.forEach(got.add);
        final bool same = _sameBytes(got.takeBytes(), request);
        socket.write(same ? 'whole' : 'damaged');
        await socket.close();
      });
      final connector = await SocketConnector.serverToSocket(
        addressB: InternetAddress.loopbackIPv4,
        portB: server.port,
        halfCloseTimeout: halfClose,
      );
      addTearDown(connector.close);

      final Socket client = await Socket.connect(
          InternetAddress.loopbackIPv4, connector.sideAPort!);
      client.add(request);
      await client.close();
      final String reply = await utf8.decoder
          .bind(client)
          .join()
          .timeout(const Duration(seconds: 30));
      client.destroy();

      expect(reply, 'whole');
    });

    test('has the whole request delivered to a slow far side', () async {
      final int original = SocketConnector.bufferHighWaterMark;
      // The connector takes the whole request at once, so its end arrives
      // while most of it is still queued toward the far side.
      SocketConnector.bufferHighWaterMark = 1 << 30;
      addTearDown(() => SocketConnector.bufferHighWaterMark = original);

      final Uint8List request = _bytes(32 * 1024 * 1024, seed: 13);
      final Completer<int> received = Completer<int>();
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((Socket socket) {
        int got = 0;
        final StreamSubscription<Uint8List> sub = socket.listen(
            (Uint8List data) => got += data.length,
            onError: received.completeError);
        sub.onDone(() {
          received.complete(got);
          socket.destroy();
        });
        // Takes nothing until well after halfCloseTimeout.
        sub.pause(Future<void>.delayed(const Duration(seconds: 1)));
      });
      final connector = await SocketConnector.serverToSocket(
        addressB: InternetAddress.loopbackIPv4,
        portB: server.port,
        halfCloseTimeout: const Duration(milliseconds: 300),
      );
      addTearDown(connector.close);

      final Socket client = await Socket.connect(
          InternetAddress.loopbackIPv4, connector.sideAPort!);
      addTearDown(client.destroy);
      client.listen((_) {}, onError: (Object _) {});
      client.add(request);
      await client.close();

      expect(await received.future.timeout(const Duration(seconds: 30)),
          request.length);
    });
  });

  group('A half-closed connection', () {
    test('is reported closed, and the connector closes, once both sides end',
        () async {
      final server = await _replyServer(const Duration(milliseconds: 50));
      addTearDown(server.close);
      final connector = await SocketConnector.serverToSocket(
        addressB: InternetAddress.loopbackIPv4,
        portB: server.port,
        timeout: const Duration(milliseconds: 100),
        halfCloseTimeout: halfClose,
      );
      addTearDown(connector.close);
      final Future<Connection> ended = connector.connectionClosedStream.first;

      expect(await _request(connector.sideAPort!), 'reply to ping');

      final Connection c = await ended.timeout(const Duration(seconds: 5));
      expect(c.sideA.closedAt, isNotNull);
      expect(c.sideB.closedAt, isNotNull);
      expect(c.sideA.readEnded, isTrue);
      expect(c.sideB.writeEnded, isTrue);
      await connector.done.timeout(const Duration(seconds: 5));
      expect(connector.connections, isEmpty);
    });

    test('stays open while the far side is still sending', () async {
      final connector = await SocketConnector.serverToServer(
        addressA: InternetAddress.loopbackIPv4,
        addressB: InternetAddress.loopbackIPv4,
        halfCloseTimeout: const Duration(milliseconds: 400),
      );
      addTearDown(connector.close);
      final Socket a = await Socket.connect(
          InternetAddress.loopbackIPv4, connector.sideAPort!);
      final Socket b = await Socket.connect(
          InternetAddress.loopbackIPv4, connector.sideBPort!);
      addTearDown(a.destroy);
      addTearDown(b.destroy);
      final StringBuffer rcvdA = StringBuffer();
      final Completer<void> aDone = Completer<void>();
      utf8.decoder.bind(a).listen(rcvdA.write, onDone: aDone.complete);
      final Completer<void> bSawEnd = Completer<void>();
      b.listen((_) {}, onDone: bSawEnd.complete);

      await a.close();
      await bSawEnd.future.timeout(const Duration(seconds: 5));

      // B goes on sending for well over halfCloseTimeout, never idle for
      // as long as it.
      for (int i = 0; i < 8; i++) {
        b.write('$i');
        await b.flush();
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      expect(connector.connections, hasLength(1));
      await b.close();
      await aDone.future.timeout(const Duration(seconds: 5));

      expect(rcvdA.toString(), '01234567');
    });

    test('closes once nothing has been relayed for halfCloseTimeout', () async {
      final connector = await SocketConnector.serverToServer(
        addressA: InternetAddress.loopbackIPv4,
        addressB: InternetAddress.loopbackIPv4,
        halfCloseTimeout: const Duration(milliseconds: 300),
      );
      addTearDown(connector.close);
      final Future<Connection> ended = connector.connectionClosedStream.first;
      final Socket a = await Socket.connect(
          InternetAddress.loopbackIPv4, connector.sideAPort!);
      final Socket b = await Socket.connect(
          InternetAddress.loopbackIPv4, connector.sideBPort!);
      addTearDown(a.destroy);
      addTearDown(b.destroy);
      final Completer<void> aDone = Completer<void>();
      a.listen((_) {}, onDone: aDone.complete);
      // B neither sends nor ends in answer to A's end.
      b.listen((_) {});

      final Stopwatch watch = Stopwatch()..start();
      await a.close();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(connector.connections, hasLength(1),
          reason: 'open before the timeout');

      await ended.timeout(const Duration(seconds: 5));
      await aDone.future.timeout(const Duration(seconds: 5));
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(290));
      expect(watch.elapsedMilliseconds, lessThan(2000));
      expect(connector.connections, isEmpty);
    });

    test('closes at once when the side still open fails', () async {
      final connector = await SocketConnector.serverToServer(
        addressA: InternetAddress.loopbackIPv4,
        addressB: InternetAddress.loopbackIPv4,
        halfCloseTimeout: halfClose,
      );
      addTearDown(connector.close);
      final Future<Connection> ended = connector.connectionClosedStream.first;
      final Socket a = await Socket.connect(
          InternetAddress.loopbackIPv4, connector.sideAPort!);
      final Socket b = await Socket.connect(
          InternetAddress.loopbackIPv4, connector.sideBPort!);
      addTearDown(a.destroy);
      final Completer<void> aDone = Completer<void>();
      a.listen((_) {}, onDone: aDone.complete, onError: (Object _) {});
      final Completer<void> bSawEnd = Completer<void>();
      b.listen((_) {}, onDone: bSawEnd.complete, onError: (Object _) {});

      await a.close();
      await bSawEnd.future.timeout(const Duration(seconds: 5));
      // A reset, not an orderly end.
      b.setOption(SocketOption.tcpNoDelay, true);
      b.setRawOption(_lingerZero());
      b.destroy();

      await ended.timeout(const Duration(seconds: 5));
      await aDone.future.timeout(const Duration(seconds: 5));
    });

    test('is closed by close()', () async {
      final connector = await SocketConnector.serverToServer(
        addressA: InternetAddress.loopbackIPv4,
        addressB: InternetAddress.loopbackIPv4,
        halfCloseTimeout: halfClose,
      );
      final Future<Connection> ended = connector.connectionClosedStream.first;
      final Socket a = await Socket.connect(
          InternetAddress.loopbackIPv4, connector.sideAPort!);
      final Socket b = await Socket.connect(
          InternetAddress.loopbackIPv4, connector.sideBPort!);
      addTearDown(a.destroy);
      addTearDown(b.destroy);
      a.listen((_) {}, onError: (Object _) {});
      final Completer<void> bSawEnd = Completer<void>();
      b.listen((_) {}, onDone: bSawEnd.complete, onError: (Object _) {});
      await a.close();
      await bSawEnd.future.timeout(const Duration(seconds: 5));

      connector.close();

      await ended.timeout(const Duration(seconds: 5));
      await connector.connectionClosedStream.drain<void>();
    });
  });

  test('A negative halfCloseTimeout is refused', () {
    expect(
      () => SocketConnector(halfCloseTimeout: const Duration(seconds: -1)),
      throwsArgumentError,
    );
  });

  test('A halfCloseTimeout over two minutes is refused', () {
    expect(SocketConnector.maxHalfCloseTimeout, const Duration(minutes: 2));
    expect(
      () => SocketConnector(
          halfCloseTimeout: const Duration(minutes: 2, milliseconds: 1)),
      throwsA(isA<ArgumentError>().having((e) => e.message, 'message',
          contains('must be at most'))),
    );
    // The control: two minutes exactly is accepted.
    SocketConnector(halfCloseTimeout: SocketConnector.maxHalfCloseTimeout)
        .close();
  });
}

/// A server which reads each request to its end, waits [delay], replies
/// `reply to <request>` and closes.
Future<ServerSocket> _replyServer(Duration delay) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((Socket socket) async {
    final String request = await utf8.decoder.bind(socket).join();
    await Future<void>.delayed(delay);
    socket.write('reply to ${request.trim()}');
    await socket.close();
  });
  return server;
}

/// Sends `ping`, shuts down the write half of the socket, and returns
/// everything then received.
Future<String> _request(int port) async {
  final Socket socket =
      await Socket.connect(InternetAddress.loopbackIPv4, port);
  socket.writeln('ping');
  await socket.close();
  try {
    return await utf8.decoder
        .bind(socket)
        .join()
        .timeout(const Duration(seconds: 10));
  } finally {
    socket.destroy();
  }
}

Stream<List<int>> _upperCase(Stream<List<int>> source) =>
    source.map((List<int> data) => _toUpper(data));

List<int> _toUpper(List<int> data) => [
      for (final int b in data) (b >= 0x61 && b <= 0x7a) ? b - 0x20 : b,
    ];

class _UpperCaseChunks implements ChunkTransformer {
  int disposed = 0;

  @override
  List<int> transform(List<int> data) => _toUpper(data);

  @override
  void dispose() => disposed++;
}

Uint8List _bytes(int length, {required int seed}) {
  final Uint8List bytes = Uint8List(length);
  int x = seed;
  for (int i = 0; i < length; i++) {
    x = (x * 1103515245 + 12345) & 0x7fffffff;
    bytes[i] = x >> 16;
  }
  return bytes;
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// SO_LINGER with a zero timeout, so that destroy() sends a reset.
RawSocketOption _lingerZero() {
  final Uint8List value = Uint8List(8);
  value.buffer.asByteData()
    ..setInt32(0, 1, Endian.host)
    ..setInt32(4, 0, Endian.host);
  final bool mac = Platform.isMacOS || Platform.isIOS;
  return RawSocketOption(mac ? 0xffff : 1, mac ? 0x0080 : 13, value);
}
