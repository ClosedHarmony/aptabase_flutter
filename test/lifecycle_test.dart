import "dart:convert";
import "dart:ui";

import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:aptabase_flutter/storage_manager_shared_prefs.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  test(
      "desktop and mobile visibility transitions respect withdrawal and resume",
      () async {
    SharedPreferences.setMockInitialValues({});
    final names = <String>[];
    final client = MockClient((request) async {
      for (final event in jsonDecode(request.body) as List) {
        names.add(event["eventName"] as String);
      }
      return http.Response("", 202);
    });
    await Aptabase.init("A-DEV-example", const InitOptions(),
        StorageManagerSharedPrefs(), client);
    final sdk = Aptabase.instance;
    await sdk.setConsent(true);
    Future<void> cycle({required bool pause}) async {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        if (pause) ...[AppLifecycleState.paused, AppLifecycleState.hidden],
        AppLifecycleState.inactive,
        AppLifecycleState.resumed
      ]) {
        binding.handleAppLifecycleStateChanged(state);
        await Future<void>.delayed(Duration.zero);
      }
      await sdk.flush();
    }

    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await cycle(pause: false);
    await sdk.trackEvent("app_background");
    await sdk.setConsent(false);
    await cycle(pause: true);
    await sdk.setConsent(true);
    await cycle(pause: true);
    expect(names.where((n) => n == "app_open"), hasLength(1));
    expect(names.where((n) => n == "first_open"), hasLength(1));
    expect(names.where((n) => n == "app_background" || n == "app_foreground"), [
      "app_background",
      "app_foreground",
      "app_background",
      "app_foreground"
    ]);
  });
}
