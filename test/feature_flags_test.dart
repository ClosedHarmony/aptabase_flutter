import "dart:convert";

import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:aptabase_flutter/storage_manager_shared_prefs.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("feature flags carry the installation and account over one POST",
      () async {
    SharedPreferences.setMockInitialValues({});
    final requests = <http.Request>[];
    final bodies = <Map<String, dynamic>>[];
    var status = 200;
    final client = MockClient((request) async {
      if (request.url.path.endsWith("/events")) return http.Response("", 202);
      requests.add(request);
      bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
      return http.Response(
          jsonEncode([
            {"key": "theme", "value": "dark"},
            {"key": "perk", "value": "gold"}
          ]),
          status);
    });
    await Aptabase.init(
        "A-SH-example",
        InitOptions(host: "http://localhost:3000", initialConsent: true),
        StorageManagerSharedPrefs(),
        client);
    final sdk = Aptabase.instance;

    expect(await sdk.getFeatureFlags(), {"theme": "dark", "perk": "gold"});
    expect(requests.single.method, "POST");
    expect(requests.single.url.toString(),
        "http://localhost:3000/api/v0/feature-flags");
    expect(requests.single.headers["App-Key"], "A-SH-example");
    final installation = bodies.single["installationId"];
    expect(installation, isNotEmpty);
    expect(bodies.single.containsKey("accountId"), isFalse);

    await sdk.setUserId("opaque-account", recordTransition: false);
    await sdk.getFeatureFlags();
    expect(bodies.last["installationId"], installation);
    expect(bodies.last["accountId"], "opaque-account");

    status = 400;
    await expectLater(sdk.getFeatureFlags(), throwsException);

    await sdk.setConsent(false);
    final before = requests.length;
    expect(await sdk.getFeatureFlags(), isEmpty);
    expect(requests.length, before);
  });
}
