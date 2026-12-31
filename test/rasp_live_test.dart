import "dart:io";

import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/io_client.dart";
import "package:package_info_plus/package_info_plus.dart";
import "package:shared_preferences/shared_preferences.dart";

// Use the real loopback HTTP stack instead of Flutter's widget-test HTTP stub.
class _Loopback extends HttpOverrides {}

void main() {
  const keyFile = String.fromEnvironment("RASP_LIVE_KEY");
  TestWidgetsFlutterBinding.ensureInitialized();
  test("deliver the native finding to the isolated development API", () async {
    final key = (await File(keyFile).readAsString()).trim();
    expect(key, matches(RegExp(r"^A-DEV-[0-9]{10}$")));
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
        appName: "RaspLive",
        packageName: "org.example.live",
        version: "1.0",
        buildNumber: "1",
        buildSignature: "");
    final http = _Loopback().createHttpClient(null)
      ..findProxy = (_) => "DIRECT";
    final client = IOClient(http);
    addTearDown(client.close);
    await Aptabase.init(
        key,
        const InitOptions(
            initialConsent: true,
            autoCollectLifecycleEvents: false,
            tickDuration: Duration(seconds: 1)),
        null,
        client);
    addTearDown(() => Aptabase.rasp.stop(stopEngine: true));
    // The native ABI takes u16 ports. Reject the first configuration, then
    // recover in the same analytics session without resetting the SDK.
    await Aptabase.rasp.start(RaspConfig(
        desktopConfig: const DesktopConfig(extraHookPorts: [65536])));
    expect(Aptabase.rasp.health, RaspHealth.failed);
    expect(Aptabase.rasp.isRunning, isFalse);
    await Aptabase.rasp.start(
        RaspConfig(desktopConfig: DesktopConfig(expectedBinaryHash: "0" * 64)));
    expect(Aptabase.rasp.health, RaspHealth.findings);
    expect(Aptabase.rasp.isRunning, isTrue);
    expect(Aptabase.rasp.scanReports, 1);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    await Aptabase.instance.flush();
    final result = File.fromUri(File(keyFile).uri.resolve("result.json"));
    while (!await result.exists()) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    expect(await result.readAsString(), contains("binary_hash_mismatch"));
  }, skip: keyFile.isEmpty, timeout: const Timeout(Duration(seconds: 90)));
}
