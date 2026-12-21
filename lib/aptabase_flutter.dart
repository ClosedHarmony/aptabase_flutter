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
  static final _userProperties = <String, Object>{};
  static final _defaultEventParameters = <String, Object>{};
  static const _eventVersion = 1;
  static const _eventSource = "manual";
  static var _installationId = "";
  static var _retryAttempts = 0;
  static var _nextRetryAt = DateTime.fromMillisecondsSinceEpoch(0);
  static late final StorageManager _storage;
  static AppLifecycleListener? _listener;
  static var _firstOpenRecorded = false;
  static var _consentRecorded = false;
  static var _lifecycleEventsStarted = false;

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

    _firstOpenRecorded =
        await _storage.getMetadata("first_open_recorded") == "true";
    _consentRecorded = await _storage.getMetadata("consent_recorded") == "true";
    _listener = AppLifecycleListener(
      onInactive: () => unawaited(_recordAutomaticEvent("app_background")),
      onResume: () {
        _startTimer();
        unawaited(_recordAutomaticEvent("app_foreground"));
      },
    );

    await _tick("init");
    _startTimer();

    _logInfo("Aptabase initilized!");
  }

  /// Enables or disables product analytics collection.
  ///
  /// Disabling collection also removes events that were waiting for upload.
  Future<void> setEnabled(bool enabled) async {
    await setConsent(enabled);
  }

  Future<void> setConsent(bool granted) async {
    final changed = !_consentRecorded || _enabled != granted;
    _enabled = granted;
    if (changed) {
      await _recordConsentEvent(granted);
      _consentRecorded = true;
      await _storage.setMetadata("consent_recorded", "true");
    }
    if (!granted) {
      await _storage.clear();
      _retryAttempts = 0;
      _nextRetryAt = DateTime.fromMillisecondsSinceEpoch(0);
    } else {
      await _ensureLifecycleEvents();
      await _tick("enabled");
    }
  }

  /// Associates subsequent events with an opaque application account id.
  Future<void> setUserId(String? userId) async {
    final next = _redactString(userId) ?? "";
    if (next == _userId) return;
    _userId = next;
    _userProperties.clear();
  }

  Future<void> setUserProperty(String name, Object? value) async {
    final key = _normalizeKey(name);
    final normalized = _normalizeValue(value);
    if (key != null && normalized != null && !_isSensitiveKey(key)) {
      _userProperties[key] = normalized;
    }
  }

  Future<void> removeUserProperty(String name) async {
    final key = _normalizeKey(name);
    if (key != null) _userProperties.remove(key);
  }

  Future<void> setDefaultEventParameters(
      Map<String, Object?> parameters) async {
    for (final entry in parameters.entries) {
      final key = _normalizeKey(entry.key);
      final value = _normalizeValue(entry.value);
      if (key != null && value != null && !_isSensitiveKey(key)) {
        _defaultEventParameters[key] = value;
      }
    }
  }

  Future<void> resetAnalyticsData() async {
    await _storage.clear();
    _userId = "";
    _userProperties.clear();
    _defaultEventParameters.clear();
    _sessionId = _newSessionId();
    _trackedSessionId = null;
    _firstOpenRecorded = false;
    _consentRecorded = false;
    _lifecycleEventsStarted = false;
    await _storage.removeMetadata("first_open_recorded");
    await _storage.removeMetadata("consent_recorded");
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
      "platform": sysInfo.osName.toLowerCase(),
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

    await _ensureLifecycleEvents();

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
          "eventId": _newEventId(),
          "eventVersion": _eventVersion,
          "timestamp": sessionStartTime.toIso8601String(),
          "sessionId": sessionId,
          "eventName": "session_start",
          "installationId": _installationId,
          "accountId": _userId.isEmpty ? null : _userId,
          "source": "automatic",
          "consentState": _enabled ? "granted" : "denied",
          "systemProps": systemProps,
          "props": _redactProps(null),
          "userProperties": _userProperties,
        }),
      );
      _trackedSessionId = sessionId;
    }
    final time = DateTime.now().toUtc();
    final eventId = _newEventId();
    await _storage.addEvent(
      "aptabase_${time.microsecondsSinceEpoch}_$eventId",
      json.encode({
        "eventId": eventId,
        "eventVersion": _eventVersion,
        "timestamp": time.toIso8601String(),
        "sessionId": sessionId,
        "eventName": normalizedName,
        "installationId": _installationId,
        "accountId": _userId.isEmpty ? null : _userId,
        "source": _eventSource,
        "consentState": _enabled ? "granted" : "denied",
        "systemProps": systemProps,
        "props": _redactProps({
          ..._defaultEventParameters,
          if (props != null) ...props,
        }),
        "userProperties": _userProperties,
      }),
    );
    await _tick("trackEvent");
  }

  static Future<void> _recordAutomaticEvent(
    String name, [
    Map<String, Object>? props,
  ]) async {
    if (!_enabled || !_initOptions.autoCollectLifecycleEvents) return;
    final time = DateTime.now().toUtc();
    final eventId = _newEventId();
    final systemProps = await instance._systemProps();
    final key = "aptabase_${time.microsecondsSinceEpoch}_$eventId";
    await _storage.addEvent(
      key,
      json.encode({
        "eventId": eventId,
        "eventVersion": _eventVersion,
        "timestamp": time.toIso8601String(),
        "sessionId": instance._evalSessionId(),
        "eventName": name,
        "installationId": _installationId,
        "accountId": _userId.isEmpty ? null : _userId,
        "source": "automatic",
        "consentState": _enabled ? "granted" : "denied",
        "systemProps": systemProps,
        "props": _redactProps(props),
        "userProperties": _userProperties,
      }),
    );
    await _tick("automatic:$name");
  }

  static Future<void> _recordConsentEvent(bool granted) async {
    if (_appKey.isEmpty || _apiUrl == null) return;
    final time = DateTime.now().toUtc();
    final eventId = _newEventId();
    final systemProps = await instance._systemProps();
    final key = "aptabase_${time.microsecondsSinceEpoch}_$eventId";
    await _storage.addEvent(
      key,
      json.encode({
        "eventId": eventId,
        "eventVersion": _eventVersion,
        "timestamp": time.toIso8601String(),
        "sessionId": instance._evalSessionId(),
        "eventName": "consent_changed",
        "installationId": _installationId,
        "accountId": _userId.isEmpty ? null : _userId,
        "source": "automatic",
        "consentState": granted ? "granted" : "denied",
        "systemProps": systemProps,
        "props": {"consent_state": granted ? "granted" : "denied"},
        "userProperties": <String, Object>{},
      }),
    );
    final result = await _send(<String>[
      json.encode({
        "eventId": eventId,
        "eventVersion": _eventVersion,
        "timestamp": time.toIso8601String(),
        "sessionId": instance._evalSessionId(),
        "eventName": "consent_changed",
        "installationId": _installationId,
        "accountId": _userId.isEmpty ? null : _userId,
        "source": "automatic",
        "consentState": granted ? "granted" : "denied",
        "systemProps": systemProps,
        "props": {"consent_state": granted ? "granted" : "denied"},
        "userProperties": <String, Object>{},
      })
    ]);
    if (result == _SendResult.success || result == _SendResult.discard) {
      await _storage.deleteEvents(<String>{key});
    }
  }

  Future<void> _ensureLifecycleEvents() async {
    if (_lifecycleEventsStarted ||
        !_enabled ||
        !_initOptions.autoCollectLifecycleEvents) {
      return;
    }
    _lifecycleEventsStarted = true;
    await _recordAutomaticEvent("app_open");
    if (!_firstOpenRecorded) {
      await _recordAutomaticEvent("first_open");
      _firstOpenRecorded = true;
      await _storage.setMetadata("first_open_recorded", "true");
    }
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

  static String? _normalizeKey(String key) {
    final normalized = key.trim();
    if (!RegExp(r"^[A-Za-z][A-Za-z0-9_.-]{0,39}$").hasMatch(normalized)) {
      return null;
    }
    return normalized;
  }

  static Object? _normalizeValue(Object? value) {
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.substring(0, trimmed.length.clamp(0, 100));
    }
    if (value is num || value is bool) return value;
    return null;
  }

  static String _newEventId() => _newSessionId();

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
