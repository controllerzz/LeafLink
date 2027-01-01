part of 'session.dart';

/// This sidecar contains only the exact session keys hidden for one car.
/// Keep it outside runs/, so the regular history loader never treats it as
/// a measurement. All callers pass IDs validated by VehicleId.
extension _TrendStorage on LocalLog {
  File _trendFile(String id) => File('${directory.path}/trend-hidden.$id.json');

  Future<Set<String>> _loadTrendKeys(String id) async {
    final file = _trendFile(id);
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return {};
    if (type == FileSystemEntityType.file) {
      final data = jsonDecode(await file.readAsString());
      if (data case {'schema': 1, 'vin': String vin, 'hidden': List keys}
          when vin == id && keys.every((key) => key is String)) {
        return keys.cast<String>().toSet();
      }
    }
    throw const FormatException('Invalid trend visibility data');
  }

  // Called inside LocalLog._queue. Never touch the previous file until the
  // complete new set has been flushed. Restoring needs only one unlink.
  Future<void> _saveTrendKeys(String id, Set<String> keys) async {
    final file = _trendFile(id);
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw FileSystemException('Invalid trend file', file.path);
    }
    if (keys.isEmpty) {
      if (type == FileSystemEntityType.file) await file.delete();
      return;
    }
    final tmp = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await tmp.create(exclusive: true);
    try {
      await tmp.writeAsString(
        jsonEncode({'schema': 1, 'vin': id, 'hidden': keys.toList()}),
        flush: true,
      );
      await tmp.rename(file.path);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }
}
