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

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
