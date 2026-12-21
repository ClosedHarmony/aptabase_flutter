abstract class StorageManager {
  Future<void> init() async {}

  Future<Iterable<MapEntry<String, String>>> getItems(int length);

  Future<void> addEvent(String key, String event);

  Future<void> deleteEvents(Set<String> keys);

  Future<void> clear() async {}

  Future<String?> getMetadata(String key) async => null;

  Future<void> setMetadata(String key, String value) async {}

  Future<void> removeMetadata(String key) async {}
}
