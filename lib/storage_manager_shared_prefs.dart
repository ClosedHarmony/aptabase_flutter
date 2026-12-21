import "package:aptabase_flutter/storage_manager.dart";
import "package:shared_preferences/shared_preferences.dart";

class StorageManagerSharedPrefs extends StorageManager {
  static final _eventKey = RegExp(r"^aptabase_[0-9]+(?:_|$)");
  static const _metadataKeyPrefix = "aptabase_metadata_";

  final _events = <String, String>{};
  final SharedPreferences? _preferences;

  final String _prefix;
  StorageManagerSharedPrefs([this._preferences]) : _prefix = "";

  /// Keep developer events and metadata out of the existing release queue.
  StorageManagerSharedPrefs.development([this._preferences]) : _prefix = "dev_";

  Future<SharedPreferences> _getPreferences() async {
    return _preferences ?? SharedPreferences.getInstance();
  }

  @override
  Future<void> init() async {
    final sharedPrefs = await _getPreferences();
    final keys = sharedPrefs.getKeys();
    for (final storedKey in keys) {
      if (!storedKey.startsWith(_prefix)) continue;
      final key = storedKey.substring(_prefix.length);
      if (!_eventKey.hasMatch(key)) continue;

      final value = sharedPrefs.get(storedKey);
      if (value is String) _events[key] = value;
    }

    return super.init();
  }

  @override
  Future<void> addEvent(String key, String event) async {
    _events[key] = event;

    final sharedPrefs = await _getPreferences();
    await sharedPrefs.setString("$_prefix$key", event);
  }

  @override
  Future<void> deleteEvents(Set<String> keys) async {
    _events.removeWhere((k, _) => keys.contains(k));

    final sharedPrefs = await _getPreferences();
    for (final key in keys) {
      await sharedPrefs.remove("$_prefix$key");
    }
  }

  @override
  Future<Iterable<MapEntry<String, String>>> getItems(int length) async {
    return _events.entries.take(length);
  }

  @override
  Future<void> clear() async {
    final sharedPrefs = await _getPreferences();
    final keys = _events.keys.toList(growable: false);
    _events.clear();
    for (final key in keys) {
      await sharedPrefs.remove("$_prefix$key");
    }
  }

  @override
  Future<String?> getMetadata(String key) async {
    final preferences = await _getPreferences();
    return preferences.getString("$_prefix$_metadataKeyPrefix$key");
  }

  @override
  Future<void> setMetadata(String key, String value) async {
    final preferences = await _getPreferences();
    await preferences.setString("$_prefix$_metadataKeyPrefix$key", value);
  }

  @override
  Future<void> removeMetadata(String key) async {
    final preferences = await _getPreferences();
    await preferences.remove("$_prefix$_metadataKeyPrefix$key");
  }
}
