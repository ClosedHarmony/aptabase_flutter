import "dart:convert";

import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:aptabase_flutter/storage_manager_shared_prefs.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test("v0 backpressure keeps the entire offline queue", () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageManagerSharedPrefs();
    await Future.wait(List.generate(26,
        (i) => storage.addEvent("aptabase_$i", jsonEncode({"eventId": "$i"}))));
    final sizes = <int>[];
    final client = MockClient((request) async {
      sizes.add((jsonDecode(request.body) as List).length);
      return http.Response("", 429);
    });
    await Aptabase.init(
        "A-DEV-queue", const InitOptions(batchLength: 50), storage, client);
    expect(sizes, [25]);
    expect(await storage.getItems(50), hasLength(26));
  });
}
