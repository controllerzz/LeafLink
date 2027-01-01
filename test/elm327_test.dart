import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/elm327.dart';

void main() {
  final scripts = jsonDecode(
    File('test/fixtures/elm327.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  Future<_Fixture> open(
    String name, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final script = (scripts[name] as List)
        .map((reply) => (reply as List?)?.cast<String>())
        .toList();
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final fixture = _Fixture(server, script, timeout);
    addTearDown(fixture.close);
    return fixture;
  }

  test('connect identifies the adapter and reads its supply voltage', () async {
    final fixture = await open('normal');
    final report = await fixture.client.connect();
    expect(report.identity, 'ELM327 v1.5');
    expect(report.voltage, 12.6);
    expect(fixture.requests, 'ATI\rATRV\r');
  });

  test('handles echoed commands and a fragmented TCP response', () async {
    final fixture = await open('fragmentedEcho');
    final report = await fixture.client.connect();
    expect(report.identity, 'ELM327 v2.1');
    expect(report.voltage, 12.8);
    expect(fixture.requests, 'ATI\rATRV\r');
  });

  test('an unsupported ATRV still returns an identified adapter', () async {
    final fixture = await open('unsupportedVoltage');
    final report = await fixture.client.connect();
    expect(report.identity, 'ELM327 v1.5');
    expect(report.voltage, isNull);
    expect(fixture.requests, 'ATI\rATRV\r');
  });

  test('a partial reply without a prompt times out', () async {
    final fixture = await open(
      'missingPrompt',
      timeout: const Duration(milliseconds: 500),
    );
    await expectLater(fixture.client.connect(), _throwsElm(ElmError.timedOut));
    expect(fixture.requests, 'ATI\r');
  });

  test('an unknown device receives no follow-up commands', () async {
    final fixture = await open('unknownDevice');
    await expectLater(
      fixture.client.connect(),
      _throwsElm(ElmError.unrecognizedAdapter),
    );
    expect(fixture.requests, 'ATI\r');
  });

  test('disconnect cancels an outstanding voltage read', () async {
    final fixture = await open('cancelRead');
    await fixture.client.connect();
    final pending = expectLater(
      fixture.client.readVoltage(),
      _throwsElm(ElmError.disconnected),
    );
    // Wait for the actual request instead of guessing when the client sent it.
    await fixture.waitForRequest(3);
    await fixture.client.disconnect();
    await pending;
    expect(fixture.requests, 'ATI\rATRV\rATRV\r');
  });

  test('a peer closing the socket aborts a pending read', () async {
    final fixture = await open('peerDisconnect');
    await fixture.client.connect();
    await expectLater(
      fixture.client.readVoltage(),
      _throwsElm(ElmError.disconnected),
    );
    expect(fixture.requests, 'ATI\rATRV\rATRV\r');
  });

  test('repeated reads use the same TCP connection', () async {
    final fixture = await open('repeatedVoltage');
    expect((await fixture.client.connect()).voltage, 12.6);
    expect(await fixture.client.readVoltage(), 12.7);
    expect(await fixture.client.readVoltage(), 13.1);
    expect(fixture.connectionCount, 1);
    expect(fixture.requests, 'ATI\rATRV\rATRV\rATRV\r');
  });

  test('a second connect does not interrupt the active connection', () async {
    final fixture = await open('repeatedVoltage');
    await fixture.client.connect();
    await expectLater(fixture.client.connect(), _throwsElm(ElmError.busy));
    expect(await fixture.client.readVoltage(), 12.7);
    expect(fixture.connectionCount, 1);
    expect(fixture.requests, 'ATI\rATRV\rATRV\r');
  });
}

Matcher _throwsElm(ElmError code) =>
    throwsA(isA<ElmException>().having((e) => e.code, 'code', code));

// Each fixture owns its own loopback listener. A script entry is a sequence
// of writes, an empty list leaves the request pending, and null closes TCP.
class _Fixture {
  _Fixture(this._server, this._script, Duration timeout)
    : client = ElmClient(
        host: InternetAddress.loopbackIPv4.address,
        port: _server.port,
        timeout: timeout,
      ),
      _received = List.generate(_script.length, (_) => Completer<void>()) {
    _server.listen((socket) {
      _peers.add(socket);
      unawaited(_serve(socket));
    });
  }

  final ServerSocket _server;
  final List<List<String>?> _script;
  final List<Completer<void>> _received;
  final List<Socket> _peers = [];
  final StringBuffer _requests = StringBuffer();
  final ElmClient client;
  int _next = 0;

  String get requests => _requests.toString();
  int get connectionCount => _peers.length;

  Future<void> waitForRequest(int number) =>
      _received[number - 1].future.timeout(const Duration(seconds: 2));

  Future<void> _serve(Socket socket) async {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
      await for (final chunk in socket) {
        for (final byte in chunk) {
          _requests.writeCharCode(byte);
          if (byte != 13) continue;
          if (_next >= _script.length) return;
          _received[_next].complete();
          final reply = _script[_next++];
          if (reply == null) return;
          for (var i = 0; i < reply.length; i++) {
            if (i > 0) {
              await Future<void>.delayed(const Duration(milliseconds: 15));
            }
            socket.add(ascii.encode(reply[i]));
            await socket.flush();
          }
        }
      }
    } on SocketException {
      // The client may abort a request or close the connection on timeout.
    } finally {
      socket.destroy();
    }
  }

  Future<void> close() async {
    try {
      await client.disconnect();
    } finally {
      await _server.close();
      for (final peer in _peers) {
        peer.destroy();
      }
    }
  }
}
