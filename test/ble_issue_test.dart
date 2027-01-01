import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/adapter_link.dart';
import 'package:leaf_link/elm327.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('leaflink/ble');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> emit(String method, Object args) async {
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, args)),
      null,
    );
  }

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('BLE link issues pass only known sources and numeric status before a disconnect', () async {
    final events = <String>[];
    final port = BlePort('private-id', onIssue: events.add);
    addTearDown(port.close);
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    await port.open((_) {}, () => events.add('disconnect'));
    await emit('linkIssue', {'kind': 'cb', 'code': 6, 'id': 'private-id'});
    await emit('linkIssue', {
      'kind': 'gatt',
      'code': 133,
      'message': 'sensitive',
    });
    await emit('linkIssue', {'kind': 'gatt', 'code': 'text'});
    await emit('linkIssue', {'kind': 'unknown', 'code': 0});
    await emit('disconnected', 'sensitive');
    port.close();
    await emit('linkIssue', {'kind': 'cb', 'code': 9});
    expect(events, [
      'CoreBluetooth, код 6',
      'Android GATT, код 133',
      'disconnect',
    ]);
  });

  test(
    'BLE write timeout retains the error type and omits the native description',
    () async {
      final events = <String>[];
      final port = BlePort('private-id', onIssue: events.add);
      addTearDown(port.close);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'write') {
          throw PlatformException(code: 'timeout', message: 'sensitive');
        }
        return null;
      });
      await port.open((_) {}, () {});
      await expectLater(
        port.write('ATI\r'.codeUnits),
        throwsA(
          isA<ElmException>().having((e) => e.code, 'code', ElmError.timedOut),
        ),
      );
      expect(events, ['Истекло время подтверждения отправки по BLE']);
    },
  );
}
