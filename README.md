![Aptabase](https://aptabase.com/og.png)

# aptabase_flutter

[![pub package](https://img.shields.io/pub/v/aptabase_flutter.svg)](https://pub.dev/packages/aptabase_flutter)
[![pub points](https://img.shields.io/pub/points/aptabase_flutter?color=2E8B57&label=pub%20points)](https://pub.dev/packages/aptabase_flutter/score)

Instrument your app with Aptabase, an Open Source, Privacy-First, and Simple Analytics for Mobile, Desktop, and Web Apps.

## Platform Support

| Android | iOS | MacOS | Web | Linux | Windows | OpenHarmony |
| :-----: | :-: | :---: | :-: | :---: | :-----: | :---------: |
|   ✔️    | ✔️  |  ✔️   | ✔️  |  ✔️   |   ✔️    |     ✔️      |

## Install

You can install the SDK by running the following command:

```shell
flutter pub add aptabase_flutter
```

## Android Requirements

If you're targeting Android, you'll need to add the following permissions to your `AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.INTERNET" />
```

## OpenHarmony setup

This fork includes an OpenHarmony plugin module at `ohos/`. Add the fork as the
`aptabase_flutter` dependency in the OpenHarmony Flutter application, then run
the Flutter OpenHarmony plugin generation step used by that application. The
generated `GeneratedPluginRegistrant.ets` must contain `AptabaseFlutterPlugin`
and the application must include the module's generated HAR dependency.

The plugin reads the public OpenHarmony device version, bundle version, build
number, application label, package name, and system locale through the standard
Flutter method-channel registration. It does not request or transmit UDID,
serial number, or other privileged identifiers. HTTPS ingestion, local event
queueing, batching, retries, and the Aptabase `/api/v0/events` protocol remain
the shared Dart implementation.

OpenHarmony builds need an OpenHarmony Flutter engine and compatible OHOS
implementations of `shared_preferences`, `device_info_plus`, and
`package_info_plus` in the consuming application. Aptabase uses its own
metadata channel, so its event protocol does not depend on those optional
metadata implementations. The OHOS module is compiled by the OpenHarmony
toolchain and cannot be validated by the regular Android/iOS Flutter runners.

## Usage

First, you need to get your `App Key` from Aptabase, you can find it in the `Instructions` menu on the left side menu.

On your `main.dart`, import `package:aptabase_flutter/aptabase_flutter.dart` and initialized the SDK.

```diff
void main() async {
+ WidgetsFlutterBinding.ensureInitialized();
+ await Aptabase.init("<YOUR_APP_KEY>"); // 👈 this is where you enter your App Key

  runApp(const MyApp());
}
```

`Note:` You need to change your main function to be `async` and call `WidgetsFlutterBinding.ensureInitialized();` before initializing the SDK.

Await `Aptabase.init` before using `Aptabase.instance`. Check
`Aptabase.isInitialized` for startup success. It stays true when the user
denies consent. Invalid keys or self-hosted URLs leave the SDK inactive and
can be corrected before trying again. Use an absolute HTTP or HTTPS host
without credentials, query or fragment. The first valid configuration wins.
Concurrent calls share startup and cannot override the initial consent.
If storage initialization fails, the host can continue. Tracking and state
changes are ignored and feature flags are empty until the next process start.

Afterward, you can start tracking events with `Aptabase.instance` anywhere in your Dart. Here's an example:

```dart
import 'package:aptabase_flutter/aptabase_flutter.dart';

class _CounterState extends State<Counter> {
  int _counter = 0;

  // Tracking how many times the user has clicked the button, alongside the current counter value
  void _incrementCounter() {
    Aptabase.instance.trackEvent("increment", { "counter": _counter });
    
    setState(() {
      _counter++;
    });
  }
}
```

A few important notes:

1. The SDK will automatically enhance the event with some useful information, like the OS, the app version, and other things.
2. Lifecycle tracking defaults to enabled. Use `trackEvent` for product actions.
3. You do not need to await for the `trackEvent` function, it'll run in the background.
4. Custom properties accept strings, finite numbers and booleans.

## Event envelope

Debug and Profile set `systemProps.isDebug` to true. Release sets it to false.
Use `StorageManagerSharedPrefs.development(preferences)` for developer builds
to isolate queued events, consent and user properties from the original
Release store. The installation ID stays stable. With `initialConsent: true`,
initialization starts configured lifecycle collection without logging a consent
transition. Only `setConsent` (including its alias `setEnabled`) can emit
`consent_changed`. Manual attempts to send this reserved event are ignored.

`trackEvent` trims surrounding whitespace and accepts names matching
`^[A-Za-z][A-Za-z0-9_.-]{0,59}$`. Use lower snake case, for example `course_view`.
The SDK skips invalid names and the reserved `luotopia_` prefix in any case.
The original v0 API still accepts older display labels without envelope fields.

The fork sends the legacy event fields together with a versioned envelope. Each
new event has an `eventId`, `eventVersion`, `source`, `consentState`,
`installationId`, `accountId`, and `systemProps.platform`. `session_start` is
marked with `source: automatic`, while calls to `trackEvent` use
`source: manual`. The server derives `received_at` and uses `eventId` for
bounded duplicate suppression.

`App-Key` is a public client identifier. It routes events to an application and
must not be treated as a secret. The server applies the authoritative size,
shape, and privacy checks because callers can send the ingestion request without
using this SDK.

## Product analytics API

`recordError(error, stack, fatal: ..., reason: ...)` uploads a diagnostic error
to the beta `POST /api/v0/error` endpoint. It follows analytics consent, sends
the current session and platform metadata, and keeps error reporting separate
from the product-event queue. The server performs an additional PII sanitization
pass before storing the message and stack trace. Call it from the host's
uncaught Flutter and platform error handlers. It returns after the request has
been attempted and never throws an upload failure into the host application.

The client exposes `trackEvent`, `logScreenView`, `setUserId`,
`setUserProperty`, `removeUserProperty`, `setConsent`, `flush`,
`resetAnalyticsData`, and `setDefaultEventParameters`.

`getFeatureFlags()` returns the server's feature flags as a
`Map<String, String>`. It sends the installation id and, when signed in, the
opaque account id in a `POST /api/v0/feature-flags` body so the server can
apply audience overrides. Values are not queued or cached: call it when
needed, keep application defaults for missing keys, and catch the thrown
exception when the request fails. Nothing is sent without consent.
If the account changes, consent is withdrawn, or analytics is reset while a
request is in flight, the SDK discards its successful response and returns an
empty map. Fetch again for the new account after consent is granted.

User properties are stored separately from event parameters, are attached to
events created after they are set, and are cleared when the account id changes.
The installation id remains stable across account changes and logout. Sensitive
property names are ignored by the SDK and rejected by the server. The SDK also
filters values before storage and rechecks queued properties before upload.
It excludes strings containing `@`, common mobile and student number formats,
and recognizable credential patterns. These checks can discard legitimate
numbers. Only send approved categories and opaque account IDs. Arbitrary
names and opaque secrets cannot be recognized reliably.

Lifecycle collection is enabled by default through `InitOptions` and can be
disabled with `autoCollectLifecycleEvents: false`. The SDK emits `app_open`,
`first_open`, `app_update`, `app_background`, `app_foreground`, `session_start`, and
`consent_changed` with `source: automatic`. Application code can still record
manual `screen_view`, `login`, and `logout` events through the same event model.

Visibility events follow Flutter's `onHide` and `onShow` callbacks. On Linux
with GTK 3 and Wayland, a compositor can minimize a window without Flutter
reporting a visibility change. In that case the SDK misses the transition.
Switching keyboard focus between visible windows does not count as hiding.

Set `autoCollectAuthEvents: true` independently of lifecycle collection to
let `setUserId` emit login and logout. A switch emits logout for the old
account followed by login for the new account. Repeated IDs and manual
login/logout calls are ignored in this mode. Use `setUserId(id,
recordTransition: false)` for session restoration and consent changes.
The option defaults to false to preserve existing manual event tracking.

Pass the host's consent decision before the first queue flush. Reattach the
opaque account before setting properties. Up to 25 properties persist locally
and are restored for the same account only. Withdrawal clears properties and
queued events. Route callbacks should supply a template without identifiers.
Consecutive reports of the same screen are collapsed across both APIs.

```dart
await Aptabase.init(appKey, InitOptions(host: endpoint, initialConsent: allowed));
await Aptabase.instance.setConsent(allowed);
await Aptabase.instance.setUserId(accountId);
await Aptabase.instance.logScreenView('/courses/:id', automatic: true);
```

Flutter hide/show transitions drive background and foreground events across
mobile, desktop and web. Build or version changes trigger `app_update` on the
next enabled lifecycle start when platform package metadata is available.
For custom storage, implement metadata methods separately from the event queue.

The v0 transport sends up to 25 queued events per request, including when a
larger legacy `batchLength` is configured. HTTP 429, server errors and network
failures retain the batch for exponential backoff. A successful request only
acknowledges the keys included in that request.

## A/B experiments with audience flags

Create the string flag `ab_layout_v1` with value `enabled` through
`POST /api/_flags`. Supply `audienceId` to limit participation to that
audience. Leave the default absent or set it to `disabled`. Use a new name
when the experience changes. Names must match `^[a-z][a-z0-9_]{0,31}$` and
contain no personal information. Flag values are public and cannot grant access.

```dart
final assignment = await Aptabase.instance.getExperiment("layout_v1");
final useNewLayout = assignment?.variant == "test";
// Render the selected layout. In its visibility callback, for both variants:
await assignment?.recordExposure();
```

Resolve once per decision and handle network failures by keeping your default
layout. A missing or disabled flag, or denied consent, yields `null`. A fetch
alone records nothing. The SDK splits the first byte of SHA-256 over UTF-8
`appKey:name:identity` at 128 for a stable 50/50 allocation. Identity is the
account ID when present, otherwise the installation ID. Re-resolve on account
or consent changes. Old assignments can no longer log exposures after either
change or an analytics reset. Exposure deduplication covers up to 50 experiment
names in one continuous identity and consent period per SDK session.

Create two user funnels with steps `ab_layout_v1_control → course_view` and
`ab_layout_v1_test → course_view`. Compare step two for the same UTC interval.
Only conversions in a later second count. Keep login state consistent through
the funnel. Each arm reports distinct identities, with no significance test.
Disable the flag to stop new assignments and discard previously resolved
assignments in your UI. Historical exposure events remain queryable.

## Runtime protection (RASP)

Run `flutter run -d windows --dart-define=RASP_DESKTOP=true` in `example` for the desktop health display. After changing the Git pin, regenerate plugin links with `flutter clean` and `flutter pub get` in the host. Windows CI checks the bundled DLL against the pinned package.

`Aptabase.rasp` starts an on-device detection engine and tracks each distinct
finding as an event, so tamper, hook, root and debugger signals sit next to the
analytics they belong to: same session id, same device id, same consent gate.
The engine is [tsinbei_rasp](https://github.com/ClosedHarmony/tsinbei_rasp),
a RASP SDK with a Rust detection core.

```dart
import 'package:aptabase_flutter/aptabase_flutter.dart';

await Aptabase.init("<YOUR_APP_KEY>", const InitOptions(initialConsent: false));
Aptabase.rasp.healthChanges.listen((health) => debugPrint(health.name));
await Aptabase.rasp.start(
  RaspConfig(
    androidConfig: AndroidConfig(packageName: "...", certificateHashes: ["..."]),
    iosConfig: IOSConfig(appBundleIds: ["..."], appTeamId: "..."),
  ),
);
Aptabase.rasp.events.listen((event) {
  debugPrint("${event.threat.name}: ${event.reason}");
});
```

Each finding is tracked as `rasp_<threat>` with string properties `reason`,
`severity` (`info`, `warning` or `critical`), `stage` and `source=client`.
Details stay local. Set `await Aptabase.instance.setConsent(true)` after the user
opts in. Only future events enter the existing offline queue and retry policy.
The default repeat window is 30 minutes per threat, severity and reason.
`security_engine_health` records state transitions separately from findings.

Security events share session and installation IDs with analytics. They omit account IDs, user properties and default event parameters. `Aptabase.rasp.attestAndroid` and `Aptabase.rasp.attestApple` pass evidence to your own server callback outside analytics consent and delivery. Obtain any required permission before starting these calls. See the [independent verifier](https://github.com/ClosedHarmony/tsinbei_rasp/tree/main/verifier) for challenge handling and validation limits.

安全事件沿用会话和安装标识，不自动附加账号、用户属性或默认事件参数。`Aptabase.rasp.attestAndroid` 和 `Aptabase.rasp.attestApple` 通过宿主回调直接提交证明，不经过分析队列。调用前由宿主处理必要的授权和隐私告知。

Check the [native build matrix](https://github.com/ClosedHarmony/tsinbei_rasp) before packaging.
Web remains unsupported. `Aptabase.rasp.stop()`
stops forwarding; pass `stopEngine: true` to stop detection too.
`attachListener` keeps the freeRASP-style callback API on the same engine.

### 中文接入说明

使用 `Aptabase.init` 初始化，建议显式设置 `initialConsent: false`。用 `Aptabase.rasp.start(config)` 启动本地检测，`health` 查询当前状态，`healthChanges` 订阅变化。用户同意后调用 `Aptabase.instance.setConsent(true)`，仅转发后续事件。原始详情和证书链不进入分析队列。`await Aptabase.rasp.stop(stopEngine: true)` 同时停止转发和检测。服务端授权须独立验证设备证据。

### Live Windows integration test

After `await Aptabase.rasp.start(config)`, check `health` and `isRunning`. On OHOS and desktop, missing native libraries and rejected initialization leave `isRunning` false with `failed` health. Unsupported platforms report `unsupported`. A degraded scan can still deliver findings.

等待 `Aptabase.rasp.start(config)` 后检查 `health` 和 `isRunning`。OHOS 和桌面端缺少原生库或初始化失败时，宿主可继续启动，状态为 `failed`，`isRunning` 为 `false`。未适配的平台返回 `unsupported`。`degraded` 状态下仍可能收到风险事件。

From a local [Aptabase checkout](https://github.com/ClosedHarmony/aptabase), run `./tests/rasp-live.ps1 -FlutterSdk ../aptabase_flutter` in PowerShell 7 with Flutter and Docker Linux containers. The script creates a disposable app on localhost port 3000 and supplies the development key to `test/rasp_live_test.dart`. The test uses an intentionally incorrect executable hash and checks the actual Dashboard response. Package metadata and preferences use Flutter test fixtures.

在 Windows x64 上，从 Aptabase 服务端仓库运行 `./tests/rasp-live.ps1 -FlutterSdk ../aptabase_flutter`。脚本创建隔离服务并分配临时开发密钥。测试使用模拟的应用元数据和偏好存储，通过真实 DLL、HTTP、ClickHouse 和 Dashboard 查询验证错误哈希告警。无需生产密钥。

## Preparing for Submission to Apple App Store

When submitting your app to the Apple App Store, you'll need to fill out the `App Privacy` form. You can find all the answers on our [How to fill out the Apple App Privacy when using Aptabase](https://aptabase.com/docs/apple-app-privacy) guide.

For AI/LLM integration instructions, see [llms.txt](./llms.txt)
