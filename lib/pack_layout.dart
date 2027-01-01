import 'dart:ui';

/// Top view, vehicle nose up. Numbering follows the LBC in the EVB
/// module diagram, not a row-major order. Rectangles are schematic.
/// See ZE1-LAYOUT.md for sources and qualifications.
class PackModule {
  const PackModule(this.id, this.start, this.count, this.box, {this.deck});
  final int id, start, count;
  final Rect box;
  final String? deck;
  int get end => start + count - 1;
  bool contains(int group) => group >= start && group <= end;

  // The number maps to a module. Stripes within that module are a
  // diagram of the measured series groups, not physical pouch locations.
  Rect stripe(int n) {
    final area = box.deflate(5);
    return Rect.fromLTWH(
      area.left,
      area.top + n * area.height / count,
      area.width,
      area.height / count,
    );
  }
}

class PackLayout {
  PackLayout._(this.kwh, this.modules, this.sensors);
  final int kwh;
  final List<PackModule> modules;
  final Map<int, int> sensors;
  PackModule moduleFor(int group) =>
      modules.singleWhere((m) => m.contains(group));
  PackModule module(int id) => modules.singleWhere((m) => m.id == id);
  static PackLayout? forCapacity(int? kwh) => switch (kwh) {
    62 => large,
    40 => standard,
    _ => null,
  };
  static final large = PackLayout._(62, _large(), const {
    1: 7,
    2: 9,
    3: 3,
    4: 8,
  });
  static final standard = PackLayout._(40, _standard(), const {
    1: 6,
    2: 14,
    4: 18,
  });

  static List<PackModule> _large() {
    const rows = [
      [15, 16, 1, 2],
      [14, 13, 4, 3],
      [11, 12, 5, 6],
      [10, 9, 8, 7],
    ];
    const count = [7, 7, 4, 4, 4, 4, 9, 9, 9, 9, 4, 4, 4, 4, 7, 7];
    const y = [530.0, 720.0, 872.0, 1020.0, 1230.0];
    final modules = <PackModule>[];
    for (final (row, ids) in rows.indexed) {
      for (final (col, id) in ids.indexed) {
        final start =
            1 + count.take(id - 1).fold<int>(0, (n, item) => n + item);
        final left = 258 + col * 126.0 + (col >= 2 ? 12 : 0);
        modules.add(
          PackModule(
            id,
            start,
            count[id - 1],
            Rect.fromLTWH(left, y[row], 118, y[row + 1] - y[row] - 10),
          ),
        );
      }
    }
    return modules;
  }

  static List<PackModule> _standard() {
    final modules = <PackModule>[];
    void add(int id, double x, double y, double w, double h, [String? deck]) {
      modules.add(
        PackModule(
          id,
          (id - 1) * 4 + 1,
          4,
          Rect.fromLTWH(x, y, w, h),
          deck: deck,
        ),
      );
    }

    // Top and bottom layers are unfolded into two horizontal strips.
    for (final (i, pair) in const [
      [17, 16],
      [18, 15],
      [20, 21],
      [19, 22],
    ].indexed) {
      final x = i < 2 ? 260.0 : 542.0;
      final y = 524.0 + 146 * (i % 2);
      add(pair[0], x, y, 222, 68, 'верх');
      add(pair[1], x, y + 70, 222, 68, 'низ');
    }
    add(13, 260, 816, 222, 95);
    add(24, 542, 816, 222, 95);
    add(14, 260, 918, 222, 95);
    add(23, 542, 918, 222, 95);
    for (var i = 0; i < 12; i++) {
      add(12 - i, 251.0 + i * 44, 1030, 39, 190);
    }
    return modules;
  }

  int? hit(Offset p) {
    for (final m in modules) {
      if (m.box.inflate(2).contains(p)) {
        final index = ((p.dy - m.box.top) / m.box.height * m.count)
            .floor()
            .clamp(0, m.count - 1);
        return m.start + index;
      }
    }
    return null;
  }
}
