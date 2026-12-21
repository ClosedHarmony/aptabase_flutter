import "dart:convert";

import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:aptabase_flutter/storage_manager_shared_prefs.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      "private values stay out of retries and account transitions keep their own identity",
      () async {
    SharedPreferences.setMockInitialValues({
      "aptabase_123_event": jsonEncode({
        "eventName": "old",
        "accountId": "old@example.test",
        "props": {"label": "Cookie: sample", "count": 1},
        "userProperties": {"group": "13812345678"}
      }),
    });
    final events = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      events.addAll(
          (jsonDecode(request.body) as List).cast<Map<String, dynamic>>());
      return http.Response("", 202);
    });
    final sdk = Aptabase.instance;
    await Aptabase.init(
        "A-DEV-example",
        const InitOptions(
            autoCollectLifecycleEvents: false, autoCollectAuthEvents: true),
        StorageManagerSharedPrefs(),
        client);
    expect(events.single, {
      "eventName": "old",
      "props": {"count": 1},
      "userProperties": {}
    });
    events.clear();
    await sdk.setUserId("a");
    await sdk.setUserId("a");
    await sdk.trackEvent("login");
    await sdk.setUserProperty("group", "blue");
    final values = <String, Object>{
      "label": "contact a@example.test",
      "note": "+86 138 1234 5678",
      "ref": 2024301234567,
      "number": 13812345678,
      "header": "Bearer sample",
      "data": "Cookie: sid=sample",
      "query": "?access_token=sample",
      "id": "eyJabc.def.ghi"
    };
    await sdk.setDefaultEventParameters(values);
    for (final entry in values.entries) {
      await sdk.setUserProperty(entry.key, entry.value);
    }
    await sdk
        .trackEvent("search", {...values, "count": 12, "account_id": "other"});
    expect(events.last["props"], {"account_id": "a", "count": 12});
    await sdk.setUserId("b");
    await sdk.setUserId(null);
    await sdk.trackEvent("logout");
    await sdk.setUserId("restored", recordTransition: false);
    expect(events.map((e) => e["eventName"]),
        ["login", "search", "logout", "login", "logout"]);
    expect(events.map((e) => e["accountId"]), ["a", "a", "a", "b", "b"]);
    expect(events[2]["userProperties"], {"group": "blue"});
    expect(events[3]["userProperties"], isEmpty);
    expect(events[3]["props"], {"account_id": "b"});
    expect(events.map((e) => e["installationId"]).toSet(), hasLength(1));
    for (final e in events.where((e) => e["eventName"] != "search")) {
      expect(e["source"], "automatic");
      expect(e["eventVersion"], 1);
    }
  });
}
