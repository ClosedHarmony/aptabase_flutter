# example

The counter example uses Hive with separate event and metadata boxes. The
example uses `aptabase_events_v2` for string payloads keyed by SDK event key.
It leaves the old sample box untouched. The default SDK storage is unchanged.

## Windows lifecycle check

Run from the example directory in an interactive Windows desktop session.

```powershell
flutter pub get
flutter build windows --debug --target lib/lifecycle_smoke.dart
pwsh -File ./test_windows_lifecycle.ps1
```

The test starts a separate example window, minimizes and restores it, and
requires one automatic background event followed by one automatic foreground
event. A loopback HTTP receiver and an in-memory queue keep the test off the
production ingestion path. Rebuild with `--target lib/main.dart` to return to
the counter example.

## Android emulator lifecycle check

Use a clean Android emulator and a temporary Flutter host. The generated host
uses the installed Flutter toolchain's current Gradle configuration. Run from
`example` and substitute the serial of your own test emulator.

```powershell
$sdk = (Resolve-Path ..).Path
$probe = Join-Path $env:TEMP 'apt_lifecycle_probe'
flutter create --platforms android --org cn.luotopia.qa --no-pub $probe
Copy-Item lib/lifecycle_smoke.dart "$probe/lib/lifecycle_smoke.dart"
Push-Location $probe
flutter pub add "aptabase_flutter:{path: '$sdk'}"
Add-Content android/gradle.properties "`nkotlin.incremental=false`norg.gradle.workers.max=2"
flutter build apk --debug -t lib/lifecycle_smoke.dart
Pop-Location
pwsh -File ./test_android_lifecycle.ps1 -Serial emulator-5582 -Apk "$probe/build/app/outputs/flutter-apk/app-debug.apk"
```

If Gradle cannot reach the artifact server and all dependencies are cached,
build from the temporary host's `android` directory with the Android Studio JDK
and `./gradlew.bat --offline :app:assembleDebug '-Ptarget=lib/lifecycle_smoke.dart' '-Ptarget-platform=android-x64'`
for an x86-64 emulator.

The script installs only the temporary probe, sends Home, reopens the activity
and checks the loopback receiver's visible event list through UI Automator.
It removes the probe on exit. Use a dedicated emulator with no private data.

## Apple lifecycle checks

Run the `Apple lifecycle smoke` workflow on a disposable macOS runner. The
iOS job launches an unsigned Simulator build, switches to Settings and returns
to the same process. The macOS job hides and shows the example using AppKit.
Both require a loopback `smoke_ready` event before changing visibility and
compare the received sequence with one automatic background/foreground pair.
The native example writes event names, sources and versions to the file named
by `APTABASE_SMOKE_LOG` on macOS and `tmp/analytics.log` inside the Simulator
app container on iOS. No device signing or production key is required.

The Safari job uses SafariDriver and a local web build. Enabling remote
automation changes the runner's settings. Use a disposable runner for this
job. The receiver listens only on loopback.

## Linux desktop lifecycle check

Use an X11 session with a window manager and `xdotool`. For a headless host,
install Xvfb, xauth and Openbox. Run from the example directory.

```sh
flutter pub get
flutter build linux --debug --target lib/lifecycle_smoke.dart
xvfb-run -a bash -c 'openbox & bash test_linux_lifecycle.sh'
```

The test minimizes and restores the native GTK window and compares the events
received over loopback in arrival order. It does not synthesize Flutter states.

## Web tab lifecycle check

Run from `example` with Python 3, Playwright for Python (tested with 1.63.0)
and Chromium installed by Playwright. To use a local Chrome installation,
set `CHROME_PATH` to its executable path for the test process.

```sh
flutter pub get
flutter build web --no-web-resources-cdn --target lib/web_lifecycle_smoke.dart
python test_web_lifecycle.py
```

The script uses a temporary browser profile and a loopback receiver. It
switches between two open Chrome tabs, waiting for browser visibility and
Flutter lifecycle state to agree before switching back. It expects two ordered
pairs of automatic version 1 events, silence during withdrawal, and exactly
one additional pair after restoring consent.
With collection disabled it still requires a manual event and expects no
visibility events. Rebuild with `--target lib/main.dart` before publishing the
counter example.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
