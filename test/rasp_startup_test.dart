import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:flutter/foundation.dart";
import "package:flutter/widgets.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  const native = bool.fromEnvironment("RASP_NATIVE");
  testWidgets(
      kIsWeb
          ? "web has no native engine"
          : native
              ? "Rust rejects invalid port"
              : "missing native library", (tester) async {
    final rasp = Aptabase.rasp;
    addTearDown(() => rasp.stop(stopEngine: true));
    final states = <RaspHealth>[];
    final subscription = rasp.healthChanges.listen(states.add);
    addTearDown(subscription.cancel);
    await rasp.start(RaspConfig(
        desktopConfig:
            const DesktopConfig(extraHookPorts: native ? [65536] : [])));
    await tester
        .pumpWidget(const Text("Ready", textDirection: TextDirection.ltr));
    expect(find.text("Ready"), findsOneWidget);
    const expected = kIsWeb ? RaspHealth.unsupported : RaspHealth.failed;
    expect(states, [RaspHealth.scanning, expected]);
    expect(rasp.health, expected);
    expect(rasp.isRunning, isFalse);
    expect(rasp.scanReports, 0);
    expect(rasp.isFresh, isFalse);
    expect(rasp.lastCompletedAt, isNull);
  }, skip: !kIsWeb && !native && !const bool.fromEnvironment("RASP_MISSING"));
}
