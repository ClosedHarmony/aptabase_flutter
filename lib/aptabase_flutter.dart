/// The Flutter SDK for Aptabase, a privacy-first and
/// simple analytics platform for apps.
library;

import "dart:async";
import "dart:convert";
import "dart:developer" as developer;

import "package:aptabase_flutter/storage_manager_shared_prefs.dart";
import "package:aptabase_flutter/sys_info.dart";
import "package:crypto/crypto.dart";
import "package:flutter/foundation.dart";
import "package:flutter/widgets.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:http/http.dart" as http;

import "package:aptabase_flutter/init_options.dart";
import "package:aptabase_flutter/random_string.dart";
import "package:aptabase_flutter/rasp.dart";
import "package:aptabase_flutter/storage_manager.dart";

export "package:aptabase_flutter/init_options.dart";
export "package:aptabase_flutter/rasp.dart";

enum _SendResult { disabled, success, discard, tryAgain }

/// A 50/50 assignment for the current account or anonymous installation.
final class Experiment {
  Experiment._(this._name, this.variant, this._generation);

  final String _name;
  final int _generation;
  final String variant;

  /// Call when the assigned experience is visible, including the control.
  Future<void> recordExposure() async {
    if (_generation != Aptabase._flagGeneration || !Aptabase._enabled) return;
    final sdk = Aptabase.instance;
    sdk._evalSessionId();
    final seen = Aptabase._exposures;
    if (seen.length >= 50 || !seen.add(_name)) return;
    await sdk._track("ab_${_name}_$variant", null, false);
  }
}

/// Aptabase Client for Flutter
///
/// Initialize the client with `Aptabase.init(appKey)` and then
/// use `Aptabase.instance.trackEvent(eventName, props)` to record events.
class Aptabase {
  Aptabase._();

  static const _sdkVersion = "aptabase_flutter@0.6.1-dev.1";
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
  static var _enabled = false;
  static int _consentGeneration = 0;
  static Future<void>? _startup;
  static bool _ready = false;

  /// True after successful startup, including when consent is denied.
  static bool get isInitialized => _ready;
  static bool get trackingEnabled => _ready && _enabled;
  // A sign-out or withdrawal invalidates requests even if the user returns.
  static int _flagGeneration = 0;
  static final _exposures = <String>{};

  static void _invalidateFlags() {
    _flagGeneration++;
    _exposures.clear();
  }

  static var _userId = "";
  static final _userProperties = <String, Object>{};
  static Map<String, dynamic>? _savedProperties;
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
  static String? _lastScreen;
  static bool _hidden = false;
  static final _pendingVisibility = <Future<void>>{};

  static final instance = Aptabase._();

  /// Runtime application self-protection, see [AptabaseRasp].
  static AptabaseRasp get rasp => AptabaseRasp.instance;

  /// Initializes the Aptabase SDK with the given appKey.
  static Future<void> init(
    String appKey, [
    InitOptions opts = const InitOptions(),
    StorageManager? storage,
    http.Client? client,
  ]) async {
    final startup = _startup;
    if (startup != null) return startup;
    final parts = appKey.split("-");
    if (parts.length != 3 ||
        parts.first != "A" ||
        parts.last.trim().isEmpty ||
        !_hosts.containsKey(parts[1])) {
      _logError("Invalid Aptabase App Key. Tracking disabled.");
      return;
    }
    final url = _getApiUrl(parts[1], opts);
    if (url == null) return;
    return _startup = _initialize(appKey, opts, storage, client, url)
        .catchError((Object error, StackTrace stack) {
      _enabled = false;
      _dispose();
      _logError("Aptabase startup failed. Tracking disabled.", null, stack);
    });
  }

  static Future<void> _initialize(String appKey, InitOptions opts,
      StorageManager? storage, http.Client? client, Uri url) async {
    _appKey = appKey;
    _initOptions = opts;
    _apiUrl = url;

    _logDebug("API URL is defined: $_apiUrl");

    _storage = storage ?? StorageManagerSharedPrefs();
    _http = client ?? http.Client();

    await _storage.init();
    await _loadInstallationId();
    final saved = await _storage.getMetadata("user_properties");
    if (saved != null) {
      try {
        final decoded = jsonDecode(saved);
        if (decoded is Map<String, dynamic>) _savedProperties = decoded;
      } on FormatException {
        await _storage.removeMetadata("user_properties");
      }
      if (_savedProperties?["owner"] == "") _restoreProperties();
    }
    _logDebug("Storage initialized");

    _firstOpenRecorded =
        await _storage.getMetadata("first_open_recorded") == "true";
    _consentRecorded = await _storage.getMetadata("consent_recorded") == "true";
    _enabled = opts.initialConsent ??
        await _storage.getMetadata("consent") != "denied";
    if (opts.autoCollectLifecycleEvents) {
      _listener = AppLifecycleListener(
        onHide: () => _visibilityChanged(true),
        onShow: () => _visibilityChanged(false),
      );
    }

    await _tick("init");
    if (opts.initialConsent == true) await instance._ensureLifecycleEvents();
    _startTimer();

    _ready = true;
    rasp.consentChanged(_enabled);
    _logInfo("Aptabase initialized!");
  }

  static void _visibilityChanged(bool hidden) {
    if (_hidden == hidden) return;
    _hidden = hidden;
    if (!_enabled) return;
    final pending =
        _recordAutomaticEvent(hidden ? "app_background" : "app_foreground")
            .catchError((Object error, StackTrace stack) {
      _logError("Lifecycle event failed", error, stack);
    });
    _pendingVisibility.add(pending);
    unawaited(pending.whenComplete(() {
      _pendingVisibility.remove(pending);
    }));
  }

  /// Enables or disables product analytics collection.
  ///
  /// Disabling collection also removes events that were waiting for upload.
  Future<void> setEnabled(bool enabled) async {
    await setConsent(enabled);
  }

  Future<void> setConsent(bool granted) async {
    if (!_ready) return;
    if (!granted) _invalidateFlags();
    if (_enabled != granted) {
      _consentGeneration++;
      rasp.consentChanged(granted);
    }
    _enabled = granted;
    final state = granted ? "granted" : "denied";
    final changed =
        !_consentRecorded || await _storage.getMetadata("consent") != state;
    await _storage.setMetadata("consent", state);
    if (changed) {
      await _recordConsentEvent(granted);
      _consentRecorded = true;
      await _storage.setMetadata("consent_recorded", "true");
    }
    if (!granted) {
      _lastScreen = null;
      _savedProperties = null;
      _userProperties.clear();
      await _storage.removeMetadata("user_properties");
      await _storage.clear();
      _retryAttempts = 0;
      _nextRetryAt = DateTime.fromMillisecondsSinceEpoch(0);
    } else {
      await _ensureLifecycleEvents();
      await _tick("enabled");
    }
  }

  /// Associates subsequent events with an opaque application account id.
  Future<void> setUserId(String? userId, {bool recordTransition = true}) async {
    if (!_ready) return;
    final next = _safeAccount(userId) ?? "";
    if (next == _userId && _savedProperties == null) return;
    final emit = recordTransition &&
        _enabled &&
        _initOptions.autoCollectAuthEvents &&
        next != _userId;
    // Snapshot the outgoing identity before changing it, without delaying the switch on I/O.
    final logout =
        emit && _userId.isNotEmpty ? _track("logout", null, true) : null;
    if (next != _userId) _invalidateFlags();
    _userId = next;
    _lastScreen = null;
    _userProperties.clear();
    _restoreProperties();
    final save = _saveProperties();
    await Future.wait([
      save,
      if (logout != null) logout,
      if (emit && next.isNotEmpty) _track("login", null, true, after: logout),
    ]);
  }

  static void _restoreProperties() {
    final saved = _savedProperties;
    _savedProperties = null;
    final values = saved?["values"];
    if (saved?["owner"] != _userId || values is! Map<String, dynamic>) return;
    for (final entry in values.entries.take(25)) {
      final key = _normalizeKey(entry.key);
      final value = _normalizeValue(entry.value);
      if (key != null && value != null && !_isSensitiveKey(key)) {
        _userProperties[key] = value;
      }
    }
  }

  static Future<void> _saveProperties() {
    _savedProperties = null;
    if (_userProperties.isEmpty) {
      return _storage.removeMetadata("user_properties");
    }
    return _storage.setMetadata("user_properties",
        jsonEncode({"owner": _userId, "values": _userProperties}));
  }

  Future<void> setUserProperty(String name, Object? value) async {
    if (!_ready || !_enabled) return;
    final key = _normalizeKey(name);
    final normalized = _normalizeValue(value);
    if (key != null &&
        normalized != null &&
        !_isSensitiveKey(key) &&
        (_userProperties.containsKey(key) || _userProperties.length < 25)) {
      _userProperties[key] = normalized;
      await _saveProperties();
    }
  }

  Future<void> removeUserProperty(String name) async {
    if (!_ready) return;
    final key = _normalizeKey(name);
    if (key != null && _userProperties.remove(key) != null) {
      await _saveProperties();
    }
  }

  Future<void> setDefaultEventParameters(
      Map<String, Object?> parameters) async {
    if (!_ready) return;
    for (final entry in parameters.entries) {
      final key = _normalizeKey(entry.key);
      final value = _normalizeValue(entry.value);
      if (key != null && value != null && !_isSensitiveKey(key)) {
        _defaultEventParameters[key] = value;
      }
    }
  }

  Future<void> resetAnalyticsData() async {
    if (!_ready) return;
    _invalidateFlags();
    _userId = "";
    _userProperties.clear();
    await _storage.clear();
    await _saveProperties();
    _defaultEventParameters.clear();
    _sessionId = _newSessionId();
    _trackedSessionId = null;
    _firstOpenRecorded = false;
    _consentRecorded = false;
    _lifecycleEventsStarted = false;
    _lastScreen = null;
    await _storage.removeMetadata("app_release");
    await _storage.removeMetadata("first_open_recorded");
    await _storage.removeMetadata("consent_recorded");
  }

  /// Flushes one batch immediately when collection is enabled.
  Future<void> flush() async {
    if (!_ready) return;
    await Future.wait(_pendingVisibility.toList());
    await _tick("manual");
  }

  /// Returns the feature flags that apply to this installation and account.
  ///
  /// Flags are read on demand and are never queued or cached. Nothing is sent
  /// while consent is denied. Throws when the server rejects the identity or
  /// cannot be reached; keep application defaults for missing keys.
  Future<Map<String, String>> getFeatureFlags() async {
    if (!_ready) return const {};
    final apiUrl = _apiUrl;
    if (!_enabled || apiUrl == null) return const {};
    final generation = _flagGeneration;
    final request = http.Request("POST", apiUrl.resolve("feature-flags"))
      ..headers.addAll({
        "App-Key": _appKey,
        "Content-Type": "application/json; charset=UTF-8",
        if (!kIsWeb) "User-Agent": _sdkVersion,
      })
      ..body = jsonEncode({
        "installationId": _installationId,
        if (_userId.isNotEmpty) "accountId": _userId,
        "environment": kReleaseMode ? "production" : "development",
      });
    final response = await _http.send(request);
    if (response.statusCode != 200) {
      _logError(
        "Feature flags failed with status code ${response.statusCode}.",
      );
      throw Exception(
        "Feature flags request failed with status ${response.statusCode}.",
      );
    }
    final body = await response.stream.bytesToString();
    if (generation != _flagGeneration) return const {};
    final flags = jsonDecode(body) as List;
    return {
      for (final flag in flags) flag["key"] as String: flag["value"] as String,
    };
  }

  /// Resolves an enabled `ab_<name>` flag. Fetching alone never logs exposure.
  Future<Experiment?> getExperiment(String name) async {
    if (!RegExp(r"^[a-z][a-z0-9_]{0,31}$").hasMatch(name) ||
        _isSensitiveKey(name) ||
        _isPrivate(name)) {
      throw ArgumentError("Use a short, non-personal experiment name.");
    }
    final generation = _flagGeneration;
    final flags = await getFeatureFlags();
    if (generation != _flagGeneration || flags["ab_$name"] != "enabled") {
      return null;
    }
    final identity = _userId.isEmpty ? _installationId : _userId;
    final bucket = sha256.convert(utf8.encode("$_appKey:$name:$identity"));
    return Experiment._(
        name, bucket.bytes.first < 128 ? "control" : "test", generation);
  }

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

      // Snapshot keys before awaiting HTTP so a new event cannot be removed
      // with an earlier acknowledgement. v0 accepts at most 25 events.
      final items =
          (await _storage.getItems(_initOptions.batchLength.clamp(1, 25)))
              .toList(growable: false);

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
      _exposures.clear();
      _sessionId = _newSessionId();
      _logDebug("New session ID was generated: $_sessionId");
    }

    _lastTouchTs = now;
    return _sessionId;
  }

  static final _systemInfo = SystemInfo.get();

  Future<Map<String, dynamic>> _systemProps() async {
    final sysInfo = await _systemInfo;

    return {
      "isDebug": !kReleaseMode,
      "installationId": _installationId,
      "osName": sysInfo.osName,
      "platform": kIsWeb ? "web" : sysInfo.osName.toLowerCase(),
      "osVersion": sysInfo.osVersion,
      "locale": sysInfo.locale,
      "appVersion": sysInfo.appVersion,
      "appBuildNumber": sysInfo.buildNumber,
      "sdkVersion": _sdkVersion,
    };
  }

  /// Pass a stable route template, without path values or query parameters.
  Future<void> logScreenView(String screenName,
      {bool automatic = false}) async {
    if (!_ready) return;
    final name = screenName.split(RegExp(r"[?#]")).first.trim();
    if (name.isEmpty || !_enabled || _lastScreen == name) return;
    if (automatic && !_initOptions.autoCollectLifecycleEvents) return;
    _lastScreen = name;
    await _track("screen_view", {"screen_name": name}, automatic);
  }

  /// Records an event with the given name and optional properties.
  Future<void> trackEvent(
    String eventName, [
    Map<String, dynamic>? props,
  ]) async {
    if (!_ready || !_enabled) return;
    final name = eventName.trim();
    // Consent belongs to setConsent, independently of lifecycle collection.
    if (name == "consent_changed") return;
    if (_initOptions.autoCollectAuthEvents &&
        (name == "login" || name == "logout")) {
      return;
    }
    if (name == "screen_view" && props?["screen_name"] is String) {
      final screen =
          (props!["screen_name"] as String).split(RegExp(r"[?#]")).first.trim();
      if (!_enabled || screen.isEmpty || screen == _lastScreen) return;
      _lastScreen = screen;
      props = {...props, "screen_name": screen};
    }
    if (_initOptions.autoCollectLifecycleEvents &&
        const {
          "app_open",
          "first_open",
          "app_update",
          "session_start",
          "app_background",
          "app_foreground"
        }.contains(name)) {
      return;
    }
    await _track(name, props, false);
  }

  /// Uploads a handled or uncaught error to Aptabase's beta error-reporting
  /// endpoint. Error reports follow analytics consent and are sent separately
  /// from the event queue because they have a different server contract.
  ///
  /// The SDK sends the error message and stack trace as diagnostic data. The
  /// Aptabase server applies a second PII sanitization pass before persistence.
  Future<void> recordError(
    Object error,
    StackTrace? stack, {
    bool fatal = false,
    String? reason,
  }) async {
    if (!_ready || !_enabled || _appKey.isEmpty || _apiUrl == null) return;
    try {
      final info = await _systemInfo;
      final errorUrl = _apiUrl!.replace(path: "/api/v0/error");
      final response = await _http.post(
        errorUrl,
        headers: {
          "App-Key": _appKey,
          "Content-Type": "application/json; charset=UTF-8",
          if (!kIsWeb) "User-Agent": _sdkVersion,
        },
        body: jsonEncode({
          "errorMessage": error.toString(),
          "errorType": error.runtimeType.toString(),
          "stackTrace": [
            if (reason != null && reason.trim().isNotEmpty) reason.trim(),
            if (stack != null) stack.toString(),
          ].join("\n"),
          "timestamp": DateTime.now().toUtc().toIso8601String(),
          "platform": kIsWeb ? "web" : info.osName,
          "osName": info.osName,
          "osVersion": info.osVersion,
          "appVersion": info.appVersion,
          "sdkVersion": _sdkVersion,
          "sessionId": _evalSessionId(),
          "severity": fatal ? "fatal" : "error",
          "kind": fatal ? "crash" : "handled",
          "isDebug": !kReleaseMode,
        }),
      );
      if (response.statusCode >= 300) {
        _logError("Error report failed with status ${response.statusCode}");
      }
    } on Exception catch (e, s) {
      _logError("Error report exception: $e", e, s);
    }
  }

  Future<void> _track(
      String normalizedName, Map<String, dynamic>? props, bool automatic,
      {Future<void>? after}) async {
    if (!_enabled || _appKey.isEmpty || _apiUrl == null) {
      _logInfo("Tracking is disabled!");

      return;
    }

    if (!RegExp(r"^[A-Za-z][A-Za-z0-9_.-]{0,59}$").hasMatch(normalizedName) ||
        normalizedName.toLowerCase().startsWith("luotopia_")) {
      _logError("Invalid event name");
      return;
    }
    final consent = _consentGeneration;
    final security = normalizedName.startsWith("rasp_") ||
        normalizedName == "security_engine_health";
    final account = _userId.isEmpty ? null : _userId;
    final properties = Map.of(_userProperties);
    final parameters = security
        ? _filterProperties(props ?? {}, 50)
        : _redactProps({..._defaultEventParameters, ...?props});
    if (after != null) await after;
    if (!_enabled || consent != _consentGeneration) return;
    await _ensureLifecycleEvents();
    if (!_enabled || consent != _consentGeneration) return;
    final sessionId = _evalSessionId();
    final systemProps = await _systemProps();
    if (!_enabled || consent != _consentGeneration) return;
    if (_initOptions.autoCollectLifecycleEvents &&
        _trackedSessionId != sessionId) {
      _trackedSessionId = sessionId;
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
          "accountId": account,
          "source": "automatic",
          "consentState": _enabled ? "granted" : "denied",
          "systemProps": systemProps,
          "props": <String, Object>{},
          "userProperties": properties,
        }),
      );
    }
    if (!_enabled || consent != _consentGeneration) return;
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
        "accountId": security ? null : account,
        "source": automatic ? "automatic" : _eventSource,
        "consentState": _enabled ? "granted" : "denied",
        "systemProps": systemProps,
        "props": parameters,
        "userProperties": security ? <String, Object>{} : properties,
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
    final account = _userId.isEmpty ? null : _userId;
    final properties = Map.of(_userProperties);
    final parameters = _redactProps({..._defaultEventParameters, ...?props});
    final systemProps = await instance._systemProps();
    if (!_enabled) return;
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
        "accountId": account,
        "source": "automatic",
        "consentState": _enabled ? "granted" : "denied",
        "systemProps": systemProps,
        "props": parameters,
        "userProperties": properties,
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
    final info = await _systemInfo;
    final release = "${info.appVersion}+${info.buildNumber}";
    final previous = await _storage.getMetadata("app_release");
    if (release != "+" && _enabled) {
      if (previous != null && previous != release) {
        await _recordAutomaticEvent(
            "app_update", {"previous_release": previous});
      }
      await _storage.setMetadata("app_release", release);
    }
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
        body: jsonEncode(
            events.map(_sanitizeQueuedEvent).toList(growable: false)),
      );

      _logDebug("Sending ${events.length} events");

      if (response.statusCode >= 300) {
        final body = response.body;

        _logError(
          "TrackEvent failed with status code "
          "${response.statusCode}. Response: $body",
        );

        if (response.statusCode == 429 || response.statusCode >= 500) {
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

  static Map<String, dynamic> _sanitizeQueuedEvent(String raw) {
    final event = jsonDecode(raw) as Map<String, dynamic>;
    final account = event["accountId"];
    if (account != null &&
        (account is! String || _safeAccount(account) == null)) {
      event.remove("accountId");
    }
    for (final field in ["props", "userProperties"]) {
      if (!event.containsKey(field)) continue;
      final values = event[field];
      event[field] = values is Map<String, dynamic>
          ? _filterProperties(values, field == "props" ? 50 : 25)
          : <String, dynamic>{};
    }
    return event;
  }

  static Map<String, dynamic> _redactProps(Map<String, dynamic>? props) =>
      _filterProperties({
        if (_userId.isNotEmpty) "account_id": _userId,
        if (props != null)
          for (final entry in props.entries)
            if (entry.key.trim() != "account_id") entry.key: entry.value,
      }, 50);

  static Map<String, dynamic> _filterProperties(
      Map<String, dynamic> props, int limit) {
    final result = <String, dynamic>{};
    for (final entry in props.entries) {
      if (result.length == limit) break;
      final key = _normalizeKey(entry.key);
      if (key == null || _isSensitiveKey(key) || _isPrivate(entry.value)) {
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

  static final _privateValue = RegExp(
    r"@|(?:^|[^a-z0-9-])(?:(?:\+?86[ -]?)?1[3-9][0-9][ -]?[0-9]{4}[ -]?[0-9]{4}|20[0-9]{9,11}|\+[1-9][0-9]{7,14})(?:$|[^a-z0-9])|\bbearer\s+|\beyJ[\w-]+\.[\w-]+\.[\w-]+|(?:token|cookie|sessionid|password|authorization|学号|用户名)\s*[:=：]",
    caseSensitive: false,
  );

  static bool _isPrivate(Object? value) => value is String
      ? _privateValue.hasMatch(value)
      : value is num &&
          (!value.isFinite || _privateValue.hasMatch(value.toString()));

  static String? _safeAccount(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null ||
        !RegExp(r"^[A-Za-z0-9_.:-]{1,128}$").hasMatch(trimmed) ||
        _isPrivate(trimmed)) {
      return null;
    }
    return trimmed;
  }

  static String? _normalizeKey(String key) {
    final normalized = key.trim();
    if (!RegExp(r"^[A-Za-z][A-Za-z0-9_.-]{0,39}$").hasMatch(normalized)) {
      return null;
    }
    return normalized;
  }

  static Object? _normalizeValue(Object? value) {
    if (_isPrivate(value)) return null;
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
    final url = Uri.tryParse("$normalizedBaseUrl/api/v0/events");
    if (url == null ||
        (url.scheme != "http" && url.scheme != "https") ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment) {
      _logError("Invalid Aptabase host. Tracking disabled.");
      return null;
    }
    return url;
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
