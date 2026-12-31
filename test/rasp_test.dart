import "dart:async";

import "package:aptabase_flutter/rasp.dart";
import "package:flutter_test/flutter_test.dart";
import "package:tsinbei_rasp/tsinbei_rasp.dart";

void main() {
  RaspEvent event(String reason, {Map<String, String> details = const {}}) =>
      RaspEvent(
        threat: Threat.debug,
        severity: RaspSeverity.critical,
        reason: reason,
        details: details,
        timestampMs: 1,
        stage: "fast",
      );

  test("forwards every detection as rasp_<threat> with flat properties",
      () async {
    final sent = <String>[];
    final controller = StreamController<RaspEvent>();
    final rasp = AptabaseRasp(
      events: controller.stream,
      start: (_) async {},
      track: (name, props) async => sent.add("$name $props"),
    );
    await rasp.start(RaspConfig());
    controller.add(event("tracer_pid", details: {"tracerPid": "42"}));
    await controller.close();
    await Future<void>.delayed(Duration.zero);

    expect(sent, hasLength(1));
    expect(sent.single, startsWith("rasp_debug "));
    expect(sent.single, contains("reason: tracer_pid"));
    expect(sent.single, contains("severity: critical"));
    expect(sent.single, isNot(contains("tracerPid")));
    expect(sent.single, contains("source: client"));
  });

  test(
      "subscribes before synchronous findings and cleans up after startup failure",
      () async {
    final controller = StreamController<RaspEvent>.broadcast(sync: true);
    final sent = <String>[];
    final rasp = AptabaseRasp(
        events: controller.stream,
        start: (_) async {
          controller.add(event("initial"));
          throw StateError("startup failed");
        },
        track: (name, _) async => sent.add(name));
    await expectLater(rasp.start(RaspConfig()), throwsStateError);
    expect(sent, ["rasp_debug"]);
    expect(controller.hasListener, isFalse);
    expect(rasp.isRunning, isFalse);
    await controller.close();
  });

  test("throttles repeated findings but always sends the first one", () async {
    final sent = <String>[];
    final controller = StreamController<RaspEvent>();
    final rasp = AptabaseRasp(
      events: controller.stream,
      start: (_) async {},
      track: (name, _) async => sent.add(name),
    );
    await rasp.start(RaspConfig(), repeatInterval: const Duration(hours: 1));
    controller
      ..add(event("tracer_pid"))
      ..add(event("tracer_pid"))
      ..add(event("frida_port_open"));
    await Future<void>.delayed(Duration.zero);
    expect(sent, ["rasp_debug", "rasp_debug"]);
    await controller.close();
  });

  test("start is a no-op on platforms without an engine", () async {
    final rasp = AptabaseRasp(
      events: const Stream.empty(),
      start: (_) async => throw UnsupportedPlatformException(message: "nope"),
      track: (_, __) async => fail("must not track"),
    );
    await rasp.start(RaspConfig());
    expect(rasp.isRunning, isFalse);
  });
}
