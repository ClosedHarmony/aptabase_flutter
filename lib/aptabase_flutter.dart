/// The Flutter SDK for Aptabase, a privacy-first and
/// simple analytics platform for apps.
library;

import "dart:async";
import "dart:convert";
import "dart:developer" as developer;

import "package:aptabase_flutter/storage_manager_shared_prefs.dart";
import "package:aptabase_flutter/sys_info.dart";
import "package:flutter/foundation.dart";
import "package:flutter/widgets.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:http/http.dart" as http;

import "package:aptabase_flutter/init_options.dart";
import "package:aptabase_flutter/random_string.dart";
import "package:aptabase_flutter/storage_manager.dart";

export "package:aptabase_flutter/init_options.dart";

enum _SendResult { disabled, success, discard, tryAgain }

/// Aptabase Client for Flutter
///
/// Initialize the client with `Aptabase.init(appKey)` and then
/// use `Aptabase.instance.trackEvent(eventName, props)` to record events.
class Aptabase {
  Aptabase._();

  static const _sdkVersion = "aptabase_flutter@0.5.0";
  static const _sessionTimeout = Duration(hours: 1);

  static const Map<String, String> _hosts = {
    "EU": "https://eu.aptabase.com",
    "US": "https://us.aptabase.com",
    "DEV": "http://localhost:3000",
    "SH": "",
  };

  static http.Client _http = http.Client();

  static late final String _appKey;
  static late final InitOptions _initOptions;
  static late final Uri? _apiUrl;
  static var _sessionId = _newSessionId();
  static var _lastTouchTs = DateTime.now().toUtc();
  static String? _trackedSessionId;
  static Timer? _timer;
  static var _isTimerRunning = false;
  static var _enabled = true;
  static var _userId = "";
  static var _installationId = "";
  static var _retryAttempts = 0;
  static var _nextRetryAt = DateTime.fromMillisecondsSinceEpoch(0);
  static late final StorageManager _storage;
  static AppLifecycleListener? _listener;

  static final instance = Aptabase._();

  /// Initializes the Aptabase SDK with the given appKey.
  static Future<void> init(
    String appKey, [
    InitOptions opts = const InitOptions(),
    StorageManager? storage,
    http.Client? client,
  ]) async {
    final parts = appKey.split("-");
    assert(
      parts.length == 3,
      "The Aptabase App Key has the pattern A-REG-0000000000",
    );
    assert(
      _hosts.containsKey(parts[1]),
      "The region part must be one of: ${_hosts.keys.join(" ")}",
    );

    if (parts.length != 3 || _hosts[parts[1]] == null) {
      _logError(
        "The Aptabase App Key '$appKey' is invalid. "
        "Tracking will be disabled.",
      );

      return;
    }

    _appKey = appKey;
    _initOptions = opts;

    final region = parts[1];
    _apiUrl = _getApiUrl(region, opts);

    if (_apiUrl == null) return;

    _logDebug("API URL is defined: $_apiUrl");

    _storage = storage ?? StorageManagerSharedPrefs();
    _http = client ?? http.Client();

    await _storage.init();
    await _loadInstallationId();
    _logDebug("Storage initialized");

    _listener = AppLifecycleListener(
      onInactive: () => _tick("lifecycle onInactive"),
      onResume: _startTimer,
    );

    await _tick("init");
    _startTimer();

    _logInfo("Aptabase initilized!");
  }

  /// Enables or disables product analytics collection.
  ///
  /// Disabling collection also removes events that were waiting for upload.
  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    if (!enabled) {
      await _storage.clear();
      _retryAttempts = 0;
      _nextRetryAt = DateTime.fromMillisecondsSinceEpoch(0);
    } else {
      await _tick("enabled");
    }
  }

  /// Associates subsequent events with an opaque application account id.
  Future<void> setUserId(String? userId) async {
    _userId = _redactString(userId) ?? "";
  }

  /// Flushes one batch immediately when collection is enabled.
  Future<void> flush() => _tick("manual");

  static void _dispose() {
    _timer?.cancel();
    _timer = null;
    _isTimerRunning = false;

    _listener?.dispose();
    _listener = null;
  }

  static void _startTimer() {
    _timer ??= Timer.periodic(
      _initOptions.tickDuration,
      (_) async => _tick("timer"),
    );
  }

  static Future<void> _tick(String reason) async {
    _logDebug("Checking events ($reason)");

    if (_isTimerRunning) {
      _logDebug("Already running, avoid duplication");
      return;
    }

    try {
      _isTimerRunning = true;

      if (!_enabled || DateTime.now().toUtc().isBefore(_nextRetryAt)) return;

      final items = await _storage.getItems(_initOptions.batchLength);

      if (items.isEmpty) return;

      final events = items.map((e) => e.value).toList();
      final result = await _send(events);

      switch (result) {
        case _SendResult.disabled:
          _dispose();

        case _SendResult.tryAgain:
          break;

        case _SendResult.success:
        case _SendResult.discard:
          await _storage.deleteEvents(items.map((e) => e.key).toSet());
          _retryAttempts = 0;
          _nextRetryAt = DateTime.fromMillisecondsSinceEpoch(0);
      }
    } catch (e, s) {
      _logError("Error on send events: $e", e, s);
    } finally {
      _isTimerRunning = false;
    }
  }

  static Future<void> _loadInstallationId() async {
    final preferences = await SharedPreferences.getInstance();
    _installationId = preferences.getString("aptabase_installation_id") ?? "";
    if (_installationId.isEmpty) {
      _installationId = _newSessionId();
      await preferences.setString("aptabase_installation_id", _installationId);
    }
  }

  /// Returns the session id for the current session.
  /// If the session is too old, a new session id is generated.
  String _evalSessionId() {
    final now = DateTime.now().toUtc();
    final elapsed = now.difference(_lastTouchTs);
    if (elapsed > _sessionTimeout) {
      _sessionId = _newSessionId();
      _logDebug("New session ID was generated: $_sessionId");
    }

    _lastTouchTs = now;
    return _sessionId;
  }

  Future<Map<String, dynamic>> _systemProps() async {
    final sysInfo = await SystemInfo.get();

    return {
      "isDebug": kDebugMode,
      "installationId": _installationId,
      "osName": sysInfo.osName,
      "osVersion": sysInfo.osVersion,
      "locale": sysInfo.locale,
      "appVersion": sysInfo.appVersion,
      "appBuildNumber": sysInfo.buildNumber,
      "sdkVersion": _sdkVersion,
    };
  }

  /// Records an event with the given name and optional properties.
  Future<void> trackEvent(
    String eventName, [
    Map<String, dynamic>? props,
  ]) async {
    if (!_enabled || _appKey.isEmpty || _apiUrl == null) {
      _logInfo("Tracking is disabled!");

      return;
    }

    final normalizedName = eventName.trim();
    if (!RegExp(r"^[A-Za-z][A-Za-z0-9_.-]{0,63}$").hasMatch(normalizedName)) {
      _logError("Invalid event name: $eventName");
      return;
    }

    final sessionId = _evalSessionId();
    final systemProps = await _systemProps();
    if (_trackedSessionId != sessionId) {
      final sessionStartTime = DateTime.now().toUtc();
      await _storage.addEvent(
        "aptabase_${sessionStartTime.microsecondsSinceEpoch}_session_start",
        json.encode({
          "timestamp": sessionStartTime.toIso8601String(),
          "sessionId": sessionId,
          "eventName": "session_start",
          "systemProps": systemProps,
          "props": _redactProps(null),
        }),
      );
      _trackedSessionId = sessionId;
    }
    final time = DateTime.now().toUtc();
    await _storage.addEvent(
      "aptabase_${time.microsecondsSinceEpoch}_$normalizedName",
      json.encode({
        "timestamp": time.toIso8601String(),
        "sessionId": sessionId,
        "eventName": normalizedName,
        "systemProps": systemProps,
        "props": _redactProps(props),
      }),
    );
    await _tick("trackEvent");
  }

  static Future<_SendResult> _send(List<String> events) async {
    try {
      final apiUrl = _apiUrl;
      if (apiUrl == null) {
        _logInfo("Tracking is disabled!");

        return _SendResult.disabled;
      }

      final response = await _http.post(
        apiUrl,
        headers: {
          "App-Key": _appKey,
          "Content-Type": "application/json; charset=UTF-8",
          if (!kIsWeb) "User-Agent": _sdkVersion,
        },
        body: jsonEncode(events.map(jsonDecode).toList(growable: false)),
      );

      _logDebug("Sending ${events.length} events");

      if (response.statusCode >= 300) {
        final body = response.body;

        _logError(
          "TrackEvent failed with status code "
          "${response.statusCode}. Response: $body",
        );

        if (response.statusCode >= 500) {
          _scheduleRetry();
          return _SendResult.tryAgain;
        }
        return _SendResult.discard;
      }

      _logDebug("Sent successfully");

      return _SendResult.success;
    } on Exception catch (e, s) {
      _logError("TrackEvent Exception: $e", e, s);

      _scheduleRetry();
      return _SendResult.tryAgain;
    }
  }

  static void _scheduleRetry() {
    _retryAttempts += 1;
    final exponent = _retryAttempts.clamp(0, 8).toInt();
    _nextRetryAt = DateTime.now().toUtc().add(
          Duration(seconds: (1 << exponent).clamp(1, 256)),
        );
  }

  static Map<String, dynamic> _redactProps(Map<String, dynamic>? props) {
    final result = <String, dynamic>{
      if (_userId.isNotEmpty) "account_id": _userId,
    };
    if (props == null) return result;
    for (final entry in props.entries) {
      final key = entry.key.trim();
      if (!RegExp(r"^[A-Za-z][A-Za-z0-9_.-]{0,63}$").hasMatch(key) ||
          _isSensitiveKey(key)) {
        continue;
      }
      final value = entry.value;
      if (value is String && value.trim().isNotEmpty) {
        result[key] =
            value.trim().substring(0, value.trim().length.clamp(0, 256));
      } else if (value is num || value is bool) {
        result[key] = value;
      }
    }
    return result;
  }

  static bool _isSensitiveKey(String key) => RegExp(
        r"(password|passwd|secret|token|cookie|authorization|api[_-]?key|email|phone|student|user[_-]?name)",
        caseSensitive: false,
      ).hasMatch(key);

  static String? _redactString(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final trimmed = value.trim();
    return trimmed.substring(0, trimmed.length.clamp(0, 256));
  }

  /// Returns the API URL for the given region.
  static Uri? _getApiUrl(String region, InitOptions opts) {
    var baseUrl = _hosts[region];

    if (region == "SH") {
      if (opts.host != null) {
        baseUrl = opts.host;
      } else {
        _logError(
          "Host parameter must be defined when using Self-Hosted App Key. "
          "Tracking will be disabled.",
        );
        return null;
      }
    }

    final normalizedBaseUrl = baseUrl!.replaceFirst(RegExp(r"/+$"), "");
    return Uri.parse("$normalizedBaseUrl/api/v0/events");
  }

  @visibleForTesting
  static Uri? getApiUrlForTesting(String region, InitOptions opts) {
    return _getApiUrl(region, opts);
  }

  /// Returns a new session id.
  static String _newSessionId() => RandomString.randomize();

  static void _logError(String msg, [Object? error, StackTrace? stackTrace]) {
    developer.log(
      msg,
      name: "Aptabase",
      level: 1000,
      error: error,
      stackTrace: stackTrace,
    );
  }

  static void _logInfo(String msg) {
    developer.log(
      msg,
      name: "Aptabase",
      level: 800,
    );
  }

  static void _logDebug(String msg) {
    if (!_initOptions.printDebugMessages) return;

    developer.log(
      msg,
      name: "Aptabase",
      level: 500,
    );
  }
}
