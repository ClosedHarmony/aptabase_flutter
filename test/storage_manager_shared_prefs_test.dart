import "package:aptabase_flutter/storage_manager_shared_prefs.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  test("loads only Aptabase string events from shared preferences", () async {
    SharedPreferences.setMockInitialValues({
      "flutter.analytics_enabled": true,
      "aptabase_1": "event-one",
      "aptabase_2": 2,
      "aptabase_installation_id": "install",
      "aptabase_metadata_first_open_recorded": "true",
    });

    final storage = StorageManagerSharedPrefs();
    await storage.init();

    final items = (await storage.getItems(10)).toList();

    expect(items, hasLength(1));
    expect(items.single.key, "aptabase_1");
    expect(items.single.value, "event-one");
    await storage.clear();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString("aptabase_installation_id"), "install");
    expect(await storage.getMetadata("first_open_recorded"), "true");
  });
}
