import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/elm327.dart';

void main() {
  const pending = '760037F1978\r>';
  const list = '760100B5902AF400200\r76021010AA61A080000\r>';

  for (final (scenario, chunks) in [
    ('coalesced prompts', ['760 03 7F 19 78 00 00 00 00\r>$pending$list']),
    (
      'fragmented replies',
      [
        pending,
        '760037F',
        '1978\r',
        '>',
        '760100B5902AF400200\r',
        '76021010AA61A080000\r>',
      ],
    ),
  ]) {
    test(
      'TCP waits through repeated NRC 78 and decodes DTCs ($scenario)',
      () async {
        final elm = await _TcpElm.open(chunks);
        final result = await elm.read('1902FF');
        expect(result.bytes, [
          0x59,
          0x02,
          0xaf,
          0x40,
          0x02,
          0x00,
          0x01,
          0x0a,
          0xa6,
          0x1a,
          0x08,
        ]);
        await elm.checkNextRead();
      },
    );
  }

  test(
    'TCP returns the final NRC after 78 and keeps the channel usable',
    () async {
      final elm = await _TcpElm.open([pending, '760037F1931\r>']);
      final result = await elm.read('1902FF');
      expect(result.bytes, isNull);
      expect(result.status, startsWith('отрицательный ответ 7F 19 31'));
      await elm.checkNextRead();
    },
  );
}

class _TcpElm {
  _TcpElm(this._server, this._dtcChunks)
    : _client = ElmClient(
        host: InternetAddress.loopbackIPv4.address,
        port: _server.port,
        timeout: const Duration(seconds: 2),
      );

  final ServerSocket _server;
  final ElmClient _client;
  final List<String> _dtcChunks;
  final _peers = <Socket>[];
  final _requests = <String>[];

  static Future<_TcpElm> open(List<String> chunks) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final elm = _TcpElm(server, chunks);
    addTearDown(elm._close);
    server.listen((peer) {
      elm._peers.add(peer);
      unawaited(elm._serve(peer));
    });
    await elm._client.connect();
    return elm;
  }

  Future<({List<int>? bytes, String status})> read(String request) =>
      _client.exchangeEcu(
        EcuCommand.read('740', '760', request),
        stillActive: () => true,
      );

  Future<void> checkNextRead() async {
    expect((await read('22F187')).bytes, [0x62, 0xf1, 0x87, 0xab]);
    expect(_peers, hasLength(1));
    expect(_requests, ['1902FF', '22F187']);
  }

  Future<void> _serve(Socket peer) async {
    final line = StringBuffer();
    try {
      peer.setOption(SocketOption.tcpNoDelay, true);
      await for (final bytes in peer) {
        for (final byte in bytes) {
          if (byte != 13) {
            line.writeCharCode(byte);
            continue;
          }
          final command = line.toString();
          line.clear();
          if (!command.startsWith('AT')) _requests.add(command);
          final chunks = switch (command) {
            'ATI' => ['ELM327 v1.5\r>'],
            'ATRV' => ['12.8V\r>'],
            '1902FF' => _dtcChunks,
            '22F187' => ['7600462F187AB\r>'],
            _ => [command.startsWith('AT') ? 'OK\r>' : '?\r>'],
          };
          for (var i = 0; i < chunks.length; i++) {
            if (i > 0) {
              await Future<void>.delayed(const Duration(milliseconds: 15));
            }
            peer.write(chunks[i]);
            await peer.flush();
          }
        }
      }
    } on SocketException {
      // The client may close while a response is still in flight.
    } finally {
      peer.destroy();
    }
  }

  Future<void> _close() async {
    await _client.disconnect();
    await _server.close();
    for (final peer in _peers) {
      peer.destroy();
    }
  }
}
