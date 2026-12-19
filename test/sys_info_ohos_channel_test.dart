import "package:aptabase_flutter/sys_info.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("OpenHarmony channel returns platform metadata", () async {
    const channel = MethodChannel("aptabase_flutter/ohos_system_info");
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      channel,
      (call) async => <String, String>{
        "osName": "OpenHarmony",
        "osVersion": "5.0.0",
        "appVersion": "1.2.3",
        "buildNumber": "42",
        "locale": "zh-CN",
      },
    );

    final info = await SystemInfo.getOhosInfoForTesting();

    expect(info.osName, "OpenHarmony");
    expect(info.osVersion, "5.0.0");
    expect(info.appVersion, "1.2.3");
    expect(info.buildNumber, "42");
    expect(info.locale, "zh-CN");

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
}
