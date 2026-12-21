import "dart:convert";

import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:aptabase_flutter/storage_manager.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:shared_preferences/shared_preferences.dart";

class _MemoryStorage extends StorageManager {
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
  http.BaseRequest? request;
  String? body;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    this.request = request;
    body = await request.finalize().bytesToString();
    return http.StreamedResponse(Stream<List<int>>.empty(), 202);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("uses the SDK queue, consent, identity and Aptabase protocol", () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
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

    await Aptabase.instance.setEnabled(false);
  });
}
