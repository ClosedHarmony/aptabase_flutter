import "package:aptabase_flutter/storage_manager.dart";

import "package:hive_ce_flutter/hive_flutter.dart";

class StorageManagerHive implements StorageManager {
  late final Box<String> _box;
  late final Box<String> _metadata;

  @override
  Future<void> init() async {
    await Hive.initFlutter();

    _box = await Hive.openBox<String>("aptabase_events_v2");
    _metadata = await Hive.openBox<String>("aptabase_metadata");
  }

  @override
  Future<void> deleteEvents(Iterable<String> keys) async {
    await _box.deleteAll(keys);
  }

  @override
  Future<Iterable<MapEntry<String, String>>> getItems(int length) async {
    return _box.keys
        .take(length)
        .map((key) => MapEntry(key as String, _box.get(key)!));
  }

  @override
  Future<void> addEvent(String key, String value) async {
    await _box.put(key, value);
  }

  @override
  Future<void> clear() async {
    await _box.clear();
  }

  @override
  Future<String?> getMetadata(String key) async => _metadata.get(key);

  @override
  Future<void> setMetadata(String key, String value) =>
      _metadata.put(key, value);

  @override
  Future<void> removeMetadata(String key) => _metadata.delete(key);
}
