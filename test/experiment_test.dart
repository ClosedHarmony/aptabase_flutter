import "dart:convert";

import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:aptabase_flutter/storage_manager_shared_prefs.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test("only displayed, eligible variants produce one exposure per identity",
      () async {
    SharedPreferences.setMockInitialValues({});
    final events = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      if (request.url.path.endsWith("/feature-flags")) {
        return http.Response('[{"key":"ab_layout_v1","value":"enabled"}]', 200);
      }
      events.addAll(
          (jsonDecode(request.body) as List).cast<Map<String, dynamic>>());
      return http.Response("", 202);
    });
    await Aptabase.init(
        "A-SH-example",
        const InitOptions(
            host: "http://localhost:3000",
            autoCollectLifecycleEvents: false,
            initialConsent: true),
        StorageManagerSharedPrefs(),
        client);
    final sdk = Aptabase.instance;
    expect(await sdk.getExperiment("inactive"), isNull);
    await expectLater(sdk.getExperiment("a@example.org"), throwsArgumentError);
    await sdk.setUserId("a");
    final first = (await sdk.getExperiment("layout_v1"))!;
    final again = (await sdk.getExperiment("layout_v1"))!;
    expect(first.variant, "control");
    expect(again.variant, first.variant);
    await sdk.flush();
    expect(events.where((e) => e["eventName"].startsWith("ab_")), isEmpty);
    await Future.wait([first.recordExposure(), again.recordExposure()]);
    await sdk.setUserId("h");
    await first.recordExposure();
    final second = (await sdk.getExperiment("layout_v1"))!;
    expect(second.variant, "test");
    await second.recordExposure();
    await sdk.flush();
    await sdk.setConsent(false);
    expect(await sdk.getExperiment("layout_v1"), isNull);
    await sdk.setConsent(true);
    await second.recordExposure();
    await sdk.flush();
    expect(
        events
            .where((e) => e["eventName"].startsWith("ab_"))
            .map((e) => [e["accountId"], e["eventName"]]),
        [
          ["a", "ab_layout_v1_control"],
          ["h", "ab_layout_v1_test"],
        ]);
  });
}
