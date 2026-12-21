import "package:aptabase_flutter/storage_manager.dart";
import "package:shared_preferences/shared_preferences.dart";

class StorageManagerSharedPrefs extends StorageManager {
  static final _eventKey = RegExp(r"^aptabase_[0-9]+(?:_|$)");
  static const _metadataKeyPrefix = "aptabase_metadata_";

  final _events = <String, String>{};
  final SharedPreferences? _preferences;

  StorageManagerSharedPrefs([this._preferences]);

  Future<SharedPreferences> _getPreferences() async {
    return _preferences ?? SharedPreferences.getInstance();
  }

  @override
  Future<void> init() async {
    final sharedPrefs = await _getPreferences();
    final keys = sharedPrefs.getKeys();
    for (final key in keys) {
      if (!_eventKey.hasMatch(key)) continue;

      final value = sharedPrefs.get(key);
      if (value is String) _events[key] = value;
    }

    return super.init();
  }

  @override
  Future<void> addEvent(String key, String event) async {
    _events[key] = event;

    final sharedPrefs = await _getPreferences();
    await sharedPrefs.setString(key, event);
  }

  @override
  Future<void> deleteEvents(Set<String> keys) async {
    _events.removeWhere((k, _) => keys.contains(k));

    final sharedPrefs = await _getPreferences();
    for (final key in keys) {
      await sharedPrefs.remove(key);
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
      await sharedPrefs.remove(key);
    }
  }

  @override
  Future<String?> getMetadata(String key) async {
    final preferences = await _getPreferences();
    return preferences.getString("$_metadataKeyPrefix$key");
  }

  @override
  Future<void> setMetadata(String key, String value) async {
    final preferences = await _getPreferences();
    await preferences.setString("$_metadataKeyPrefix$key", value);
  }

  @override
  Future<void> removeMetadata(String key) async {
    final preferences = await _getPreferences();
    await preferences.remove("$_metadataKeyPrefix$key");
  }
}
