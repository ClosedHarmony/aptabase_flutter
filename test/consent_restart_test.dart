import "dart:convert";

import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:aptabase_flutter/storage_manager_shared_prefs.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test("startup respects denied consent before the first queue flush",
      () async {
    SharedPreferences.setMockInitialValues({
      "aptabase_installation_id": "stable",
      "aptabase_123_event": '{"eventName":"old"}',
      "aptabase_metadata_consent": "denied",
      "aptabase_metadata_consent_recorded": "true",
    });
    final events = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      events.addAll(
          (jsonDecode(request.body) as List).cast<Map<String, dynamic>>());
      return http.Response("", 202);
    });
    await Aptabase.init(
        "A-DEV-example",
        const InitOptions(autoCollectLifecycleEvents: false),
        StorageManagerSharedPrefs(),
        client);
    await Aptabase.instance.setConsent(false);
    expect(events, isEmpty);
    await Aptabase.instance.setConsent(true);
    await Aptabase.instance.logScreenView("/home", automatic: true);
    await Aptabase.instance.trackEvent("open");
    expect(
        events.map((event) => event["eventName"]), ["consent_changed", "open"]);
    expect(events.last["installationId"], "stable");
    await Aptabase.instance.setUserId("account");
    await Aptabase.instance.trackEvent("login");
    expect(events.where((e) => e["eventName"] == "login").single["source"],
        "manual");
    events.clear();
    final boundary = "A.b-0_${'x' * 54}";
    for (final name in [
      "Button Clicked",
      "1start",
      "_start",
      "a/b",
      "课程",
      " Luotopia_reserved",
      "${boundary}x",
      boundary
    ]) {
      await Aptabase.instance.trackEvent(name);
    }
    expect(events.single["eventName"], boundary);
  });
}
