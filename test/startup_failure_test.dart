import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("invalid configuration leaves analytics inactive", () async {
    SharedPreferences.setMockInitialValues({});
    await Aptabase.init("invalid");
    await Aptabase.init("A-SH-example");
    await Aptabase.init("A-SH-example", const InitOptions(host: "relative"));
    expect(Aptabase.isInitialized, isFalse);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    await Aptabase.instance.trackEvent("open");
    await Aptabase.instance.flush();
    expect(await Aptabase.instance.getFeatureFlags(), isEmpty);
  });

  test("unreadable consent leaves queued data untouched and SDK inert",
      () async {
    const queued = '{"eventName":"old"}';
    SharedPreferences.setMockInitialValues({
      "aptabase_123_event": queued,
      "aptabase_metadata_consent": 7,
    });
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response("[]", 200);
    });
    await Aptabase.init("A-DEV-example", const InitOptions(), null, client);
    expect(Aptabase.isInitialized, isFalse);
    final sdk = Aptabase.instance;
    await sdk.setConsent(true);
    await sdk.setUserId("account");
    await sdk.setUserProperty("plan", "free");
    await sdk.logScreenView("/home");
    await sdk.trackEvent("open");
    await sdk.flush();
    expect(await sdk.getFeatureFlags(), isEmpty);
    await sdk.resetAnalyticsData();
    expect(requests, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString("aptabase_123_event"), queued);
    expect(prefs.get("aptabase_metadata_consent"), 7);
  });
}
