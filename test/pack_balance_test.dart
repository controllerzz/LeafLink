import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/pack_balance.dart';
import 'package:leaf_link/pack_layout.dart';

void main() {
  List<int> pack() => List.filled(96, 3900);

  for (final l in [PackLayout.large, PackLayout.standard]) {
    test('${l.kwh} kWh invalid frames cannot masquerade as balanced packs', () {
      for (final bad in [
        <int>[],
        pack().sublist(0, 95),
        [...pack(), 3900],
        pack()..[32] = 999,
        pack()..[95] = 5001,
        pack()..[0] = 0xffff,
      ]) {
        final b = PackBalance(l, bad);
        expect(b.available, isFalse);
        expect(b.worst, isEmpty);
        expect([
          b.peak,
          b.right,
          b.left,
          b.rear,
          b.front,
          b.spread(1),
          b.deviation(1),
        ], everyElement(isNull));
      }
      final b = PackBalance(l, pack());
      expect(b.available, isTrue);
      expect(b.worst, isEmpty);
      expect([
        b.peak,
        b.right,
        b.left,
        b.rear,
        b.front,
        b.spread(1),
        b.deviation(1),
      ], everyElement(0));
      expect(b.spread(l.modules.length + 1), isNull);
      expect(b.deviation(0), isNull);
    });

    test(
      '${l.kwh} kWh side ranges span module boundaries, peak ties retain MD order',
      () {
        // MD1 and MD2 are both on the right, MD10 on the left.
        final data = pack();
        data[l.module(1).start - 1] = 3880;
        data[l.module(2).end - 1] = 3917;
        data[l.module(10).end - 1] = 3920;
        final b = PackBalance(l, data);
        data.fillRange(0, 96, 3900);
        expect(b.peak, 20);
        expect(b.spread(1), 20);
        expect(b.spread(2), 17);
        expect(b.spread(10), 20);
        expect(b.worst, [1, 10]);
        expect(b.right, 37);
        expect(b.left, 20);
        expect(b.front, l.kwh == 62 ? 37 : 0);
        expect(b.rear, l.kwh == 62 ? 20 : 40);
      },
    );
  }

  test('62 kWh flat shifted modules use all 96 groups as the reference', () {
    final l = PackLayout.large;
    final data = pack();
    // The rear right 9-group MD7 changes the mean by 9 mV.
    final md = l.module(7);
    data.fillRange(md.start - 1, md.end, 3996);
    final b = PackBalance(l, data);
    expect(b.deviation(7), 87);
    expect(b.deviation(1), -9);
    expect(b.peak, 0);
    expect(b.worst, isEmpty);
    expect(b.rear, 96);
    expect(b.right, 96);
    expect(b.front, 0);
    expect(b.left, 0);
  });

  test(
    '40 kWh unfolded decks and the narrow rear row respect the centerline',
    () {
      final l = PackLayout.standard;
      final data = pack();
      void offset(int md, int mv) => data[l.module(md).start - 1] += mv;
      offset(18, -38);
      offset(15, 23);
      offset(24, 35);
      offset(23, -10);
      offset(6, 50);
      offset(7, -15);
      final b = PackBalance(l, data);
      expect(b.worst, [6]);
      expect(b.front, 73);
      expect(b.rear, 65);
      expect(b.left, 61);
      expect(b.right, 60);
    },
  );
}
