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
    final startup = Aptabase.init(
        "A-DEV-example",
        const InitOptions(autoCollectLifecycleEvents: false),
        StorageManagerSharedPrefs(),
        client);
    await Aptabase.init(
        "A-DEV-example",
        const InitOptions(initialConsent: true),
        StorageManagerSharedPrefs(),
        client);
    expect(Aptabase.isInitialized, isTrue);
    await startup;
    expect(events, isEmpty);
    await Aptabase.instance.setConsent(false);
    expect(events, isEmpty);
    await Aptabase.instance.setConsent(true);
    await Aptabase.instance.trackEvent(" consent_changed ");
    await Aptabase.instance.setConsent(true);
    expect(events, hasLength(1));
    expect(events.single["source"], "automatic");
    expect(events.single["consentState"], "granted");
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

  test("development and release queues survive each other's flush and reset",
      () async {
    SharedPreferences.setMockInitialValues({});
    final release = StorageManagerSharedPrefs();
    final dev = StorageManagerSharedPrefs.development();
    await release.addEvent("aptabase_1", "prod");
    await release.setMetadata("consent", "denied");
    await dev.addEvent("aptabase_1", "dev");
    await dev.setMetadata("consent", "granted");
    final restarted = StorageManagerSharedPrefs.development();
    await restarted.init();
    expect((await restarted.getItems(25)).single.value, "dev");
    await restarted.clear();
    await restarted.removeMetadata("consent");
    final original = StorageManagerSharedPrefs();
    await original.init();
    expect(await original.getMetadata("consent"), "denied");
    expect((await original.getItems(25)).single.value, "prod");
    await dev.addEvent("aptabase_2", "later");
    await original.deleteEvents({"aptabase_1"});
    final remaining = StorageManagerSharedPrefs.development();
    await remaining.init();
    expect((await remaining.getItems(25)).single.value, "later");
  });
}
