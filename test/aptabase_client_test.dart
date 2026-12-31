import "dart:convert";
import "dart:io";

import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:aptabase_flutter/storage_manager.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:package_info_plus/package_info_plus.dart";
import "package:shared_preferences/shared_preferences.dart";

class _MemoryStorage extends StorageManager {
  final metadata = <String, String>{
    "app_release": "1.0+1",
    "first_open_recorded": "true"
  };

  @override
  Future<String?> getMetadata(String key) async => metadata[key];

  @override
  Future<void> setMetadata(String key, String value) async {
    metadata[key] = value;
  }

  @override
  Future<void> removeMetadata(String key) async {
    metadata.remove(key);
  }

  final events = <MapEntry<String, String>>[];

  @override
  Future<void> addEvent(String key, String event) async {
    events.add(MapEntry(key, event));
  }

  @override
  Future<void> deleteEvents(Set<String> keys) async {
    events.removeWhere((entry) => keys.contains(entry.key));
  }

  @override
  Future<Iterable<MapEntry<String, String>>> getItems(int length) async {
    return events.take(length);
  }
}

class _RecordingClient extends http.BaseClient {
  bool offline = false;
  final sent = <Map<String, dynamic>>[];
  final errors = <Map<String, dynamic>>[];
  http.BaseRequest? request;
  String? body;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    this.request = request;
    body = await request.finalize().bytesToString();
    if (offline) return http.StreamedResponse(const Stream.empty(), 429);
    final decoded = jsonDecode(body!);
    if (request.url.path == "/api/v0/error") {
      errors.add((decoded as Map).cast<String, dynamic>());
    } else {
      sent.addAll((decoded as List).cast<Map<String, dynamic>>());
    }
    return http.StreamedResponse(Stream<List<int>>.empty(), 202);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("default RASP forwards a real native finding only with consent",
      () async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
        appName: "Native",
        packageName: "test",
        version: "1.0",
        buildNumber: "1",
        buildSignature: "");
    final client = _RecordingClient();
    final storage = _MemoryStorage();
    await Aptabase.init(
        "A-SH-1234567890",
        const InitOptions(
            host: "https://telemetry.example.test",
            tickDuration: Duration(hours: 1),
            initialConsent: false),
        storage,
        client);
    final config =
        RaspConfig(desktopConfig: DesktopConfig(expectedBinaryHash: "0" * 64));
    addTearDown(() => Aptabase.rasp.stop(stopEngine: true));
    expect(Aptabase.trackingEnabled, isFalse);
    await Aptabase.rasp.start(config);
    expect(Aptabase.rasp.health, RaspHealth.findings);
    expect(storage.events.where((e) => e.value.contains("rasp_appIntegrity")),
        isEmpty);
    await Aptabase.instance.setConsent(true);
    expect(client.sent.where((e) => e["eventName"] == "rasp_appIntegrity"),
        isEmpty,
        reason: "A finding collected before consent must not be replayed");
    await Aptabase.instance.setUserId("account-private");
    await Aptabase.instance.setUserProperty("role", "private");
    await Aptabase.instance.setDefaultEventParameters({"customer": "private"});
    client.offline = true;
    await Aptabase.rasp.start(config);
    await Future<void>.delayed(Duration.zero);
    expect(storage.events.any((e) => e.value.contains("binary_hash_mismatch")),
        isTrue);
    client.offline = false;
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    await Aptabase.instance.flush();
    final finding = client.sent.singleWhere((e) =>
        e["eventName"] == "rasp_appIntegrity" &&
        e["props"]["reason"] == "binary_hash_mismatch");
    expect(finding["props"]["reason"], "binary_hash_mismatch");
    expect(finding["props"].containsKey("actual"), isFalse);
    expect(Aptabase.rasp.adapter, "ffi");
    for (final event in client.sent.where((e) =>
        e["eventName"].toString().startsWith("rasp_") ||
        e["eventName"] == "security_engine_health")) {
      expect(event["accountId"], isNull);
      expect(event["userProperties"], isEmpty);
      expect(event["props"].containsKey("account_id"), isFalse);
      expect(event["props"].containsKey("customer"), isFalse);
      if (event["eventName"] == "security_engine_health") {
        expect(event["props"]["platform"], Platform.operatingSystem);
      }
    }
    expect(
        client.sent.any((e) =>
            e["eventName"] == "security_engine_health" &&
            e["props"]["state"] == "findings"),
        isTrue);
    const output = String.fromEnvironment("RASP_BATCH_FILE");
    if (output.isNotEmpty) {
      final batch = client.sent.where((e) =>
          e["eventName"] == "rasp_appIntegrity" ||
          e["eventName"] == "security_engine_health");
      await File(output).writeAsString(jsonEncode(batch.toList()));
    }
  }, skip: !const bool.fromEnvironment("RASP_NATIVE"));

  test("uses the SDK queue, consent, identity and Aptabase protocol", () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    PackageInfo.setMockInitialValues(
        appName: "Test",
        packageName: "test",
        version: "2.0",
        buildNumber: "2",
        buildSignature: "");
    final storage = _MemoryStorage();
    final client = _RecordingClient();

    await Aptabase.init(
      "A-SH-1234567890",
      const InitOptions(
        host: "https://telemetry.example.test",
        tickDuration: Duration(hours: 1),
      ),
      storage,
      client,
    );
    await Aptabase.instance.setEnabled(true);
    expect(
        client.sent
            .where((e) => e["eventName"] == "app_update")
            .single["props"],
        {"previous_release": "1.0+1"});
    expect(storage.metadata["app_release"], "2.0+2");
    await Aptabase.instance.setUserId("opaque-account-id");
    await Aptabase.instance.setUserProperty("role", "student");
    await Aptabase.instance.setUserProperty("email", "private@example.test");
    await Aptabase.instance.setDefaultEventParameters(<String, Object?>{
      "app_area": "courses",
    });
    await Aptabase.instance.trackEvent("friend_link_opened", <String, dynamic>{
      "link_id": "campus-home",
      "email": "private@example.test",
      "unsupported": <String>["value"],
    });

    expect(client.request?.url.path, "/api/v0/events");
    expect(client.request?.headers["App-Key"], "A-SH-1234567890");
    final events = (jsonDecode(client.body!) as List<dynamic>)
        .cast<Map<String, dynamic>>();
    expect(events, hasLength(2));
    expect(events.first["eventName"], "session_start");
    final event = events.last;
    expect((event["systemProps"] as Map)["installationId"], isNotEmpty);
    expect((event["systemProps"] as Map)["platform"], isNotEmpty);
    expect(event["sessionId"], isNotEmpty);
    expect(event["eventName"], "friend_link_opened");
    expect(event["eventId"], isNotEmpty);
    expect(event["eventVersion"], 1);
    expect(event["source"], "manual");
    expect(event["installationId"], isNotEmpty);
    expect(event["accountId"], "opaque-account-id");
    expect(event["consentState"], "granted");
    expect((event["props"] as Map)["link_id"], "campus-home");
    expect((event["props"] as Map)["account_id"], "opaque-account-id");
    expect((event["props"] as Map)["app_area"], "courses");
    expect((event["userProperties"] as Map)["role"], "student");
    expect((event["userProperties"] as Map).containsKey("email"), isFalse);
    expect((event["props"] as Map).containsKey("email"), isFalse);
    expect((event["props"] as Map).containsKey("unsupported"), isFalse);
    expect(storage.events, isEmpty);

    await Aptabase.instance.recordError(
      StateError("boom"),
      StackTrace.fromString("stack"),
      fatal: true,
      reason: "startup",
    );
    expect(client.request?.url.path, "/api/v0/error");
    expect(client.errors.single["errorMessage"], contains("boom"));
    expect(client.errors.single["errorType"], "StateError");
    expect(client.errors.single["stackTrace"], contains("startup"));
    expect(client.errors.single["severity"], "fatal");
    expect(client.errors.single["kind"], "crash");
    expect(client.errors.single["sessionId"], isNotEmpty);
    expect(client.errors.single["isDebug"], isTrue);

    expect(storage.metadata["user_properties"], contains("student"));
    final pending =
        Aptabase.instance.logScreenView("/home?token=private", automatic: true);
    await Aptabase.instance.setUserId("next-account");
    await pending;
    expect(client.sent.last["accountId"], "opaque-account-id");
    expect(client.sent.last["source"], "automatic");
    expect(client.sent.last["props"]["screen_name"], "/home");
    expect(storage.metadata.containsKey("user_properties"), isFalse);
    await Aptabase.instance.logScreenView("/courses", automatic: true);
    await Aptabase.instance
        .trackEvent("screen_view", {"screen_name": "/courses"});
    expect(client.sent.where((e) => e["eventName"] == "screen_view"),
        hasLength(2));
    expect(client.sent.last["userProperties"], isEmpty);

    await Aptabase.instance.setEnabled(false);
    await Aptabase.instance.logScreenView("/private");
    expect(client.sent.last["consentState"], "denied");
  }, skip: const bool.fromEnvironment("RASP_NATIVE"));
}
