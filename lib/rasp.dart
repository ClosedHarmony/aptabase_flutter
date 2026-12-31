/// RASP inside the Aptabase SDK.
///
/// One call starts the on-device detection engine and turns every detection into an
/// Aptabase event, so threat, hook, root and integrity signals sit next to the analytics
/// they belong to — same session id, same device id, same consent gate.
///
/// ```dart
/// await Aptabase.init('A-XXXXXXXX');
/// await Aptabase.rasp.start(config);
/// Aptabase.rasp.events.listen((e) => debugPrint(e.threat.name));
/// ```
///
/// Each detection is tracked as `rasp_<threat>` with flat string properties (`reason`,
/// `severity`, `stage`). Raw details remain local. Forwarding goes through
/// [Aptabase.instance.trackEvent], so nothing leaves the device before consent is granted;
/// detection itself is local and keeps running regardless.
library;

import "dart:async";

import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:flutter/foundation.dart";
import "package:tsinbei_rasp/tsinbei_rasp.dart";
import "package:universal_io/io.dart" show Platform;

export "package:tsinbei_rasp/tsinbei_rasp.dart"
    show
        RaspConfig,
        AndroidConfig,
        IOSConfig,
        DesktopConfig,
        RaspHealth,
        RaspSeverity,
        RaspEvent,
        Threat;

class AptabaseRasp {
  /// Creates a facade over the detection [engine]. [events], [start] and [track] are the
  /// seams the tests replace; production code uses [instance].
  @visibleForTesting
  AptabaseRasp({
    Rasp? engine,
    Stream<RaspEvent>? events,
    Future<void> Function(RaspConfig config)? start,
    Future<void> Function(String name, Map<String, dynamic> props)? track,
  })  : _engine = engine ?? Rasp.instance,
        _events = events,
        _start = start,
        _track = track ?? _defaultTrack;

  static final AptabaseRasp instance = AptabaseRasp();

  static Future<void> _defaultTrack(String name, Map<String, dynamic> props) =>
      Aptabase.instance.trackEvent(name, props);

  final Rasp _engine;
  final Stream<RaspEvent>? _events;
  final Future<void> Function(RaspConfig config)? _start;
  final Future<void> Function(String name, Map<String, dynamic> props) _track;

  StreamSubscription<RaspEvent>? _subscription;
  StreamSubscription<RaspHealth>? _healthSubscription;
  bool _running = false;
  int _generation = 0;
  RaspHealth get health => _engine.health;
  String get adapter => _engine.adapter;

  /// Send proofs directly to the host verifier, outside the analytics queue.
  Future<T> attestAndroid<T>({
    required Future<Uint8List> Function() issueChallenge,
    required Future<T> Function(List<Uint8List> chain) verifyOnServer,
  }) =>
      _engine.attestAndroid(
          issueChallenge: issueChallenge, verifyOnServer: verifyOnServer);

  Future<T> attestApple<T>({
    String? keyId,
    required Future<Uint8List> Function() issueChallenge,
    required Future<T> Function(String keyId, Uint8List proof) verifyOnServer,
  }) =>
      _engine.attestApple(
          keyId: keyId,
          issueChallenge: issueChallenge,
          verifyOnServer: verifyOnServer);
  bool get isFresh => _engine.isFresh;
  /// Local report count including degraded scans. Does not imply a clean scan.
  int get scanReports => _engine.scanReports;
  DateTime? get lastCompletedAt => _engine.lastCompletedAt;
  Stream<RaspHealth> get healthChanges => _engine.healthChanges;
  final Map<String, DateTime> _lastSent = {};
  Duration _repeatInterval = const Duration(minutes: 30);

  /// `true` once [start] succeeded on this platform.
  bool get isRunning => _running;

  /// Every detection, whether or not it was forwarded to Aptabase.
  Stream<RaspEvent> get events => (_events ?? _engine.events);

  /// Starts detection and forwarding.
  ///
  /// Check [health] before relying on a scan. Unsupported or failed engine
  /// starts leave [isRunning] false and preserve the engine's diagnostic state.
  /// [repeatInterval] throttles a finding whose (threat, severity, reason) key was already
  /// sent within that window; the first occurrence is always sent. Pass [Duration.zero] to
  /// forward every periodic re-report. Unsupported platforms remain inactive.
  Future<void> start(
    RaspConfig config, {
    Duration repeatInterval = const Duration(minutes: 30),
  }) async {
    final stopping = stop();
    final generation = _generation;
    await stopping;
    if (generation != _generation) return;
    _repeatInterval = repeatInterval;
    try {
      _started = true;
      consentChanged(!identical(this, instance) || Aptabase.trackingEnabled);
      await (_start ?? _engine.start)(config);
      if (generation != _generation) return;
      if (health == RaspHealth.failed || health == RaspHealth.unsupported) {
        await stop();
        return;
      }
      _running = true;
    } on UnsupportedPlatformException catch (e) {
      if (generation == _generation) await stop();
      debugPrint(
          "AptabaseRasp: detection unavailable on this platform: ${e.message}");
      return;
    } on Object {
      if (generation == _generation) await stop();
      rethrow;
    }
  }

  /// Stops forwarding. Detection itself keeps running until [stopEngine] is set, because
  /// the freeRASP-style [attachListener] callbacks may still be in use.
  Future<void> stop({bool stopEngine = false}) async {
    ++_generation;
    _started = false;
    _running = false;
    final events = _subscription;
    final states = _healthSubscription;
    _subscription = null;
    _healthSubscription = null;
    _lastSent.clear();
    if (stopEngine) _engine.stop();
    await Future.wait([
      if (events != null) events.cancel(),
      if (states != null) states.cancel()
    ]);
  }

  /// Legacy freeRASP-style callbacks, attached to the same engine.
  void attachListener(ThreatCallback callback) =>
      _engine.attachListener(callback);

  Future<void> _sendHealth(RaspHealth state) async {
    try {
      await _track("security_engine_health", {
        "state": state.name,
        "source": "client",
        "platform": kIsWeb ? "web" : Platform.operatingSystem,
        "adapter": _engine.adapter,
        "fresh": _engine.isFresh ? "yes" : "no",
      });
    } on Object {
      debugPrint("AptabaseRasp: health event unavailable");
    }
  }

  bool _started = false;

  /// Reattach only for new events after a change in analytics consent.
  void consentChanged(bool granted) {
    _lastSent.clear();
    unawaited(_healthSubscription?.cancel());
    unawaited(_subscription?.cancel());
    _subscription = null;
    _healthSubscription = null;
    if (!granted || !_started) return;
    if (_start == null) _healthSubscription = healthChanges.listen(_sendHealth);
    _subscription = (_events ?? _engine.liveEvents).listen(_onEvent,
        onError: (Object _) => _sendHealth(RaspHealth.failed));
  }

  Future<void> _onEvent(RaspEvent event) async {
    if (identical(this, instance) && !Aptabase.trackingEnabled) return;
    final key = "${event.threat.name}|${event.severity.name}|${event.reason}";
    final now = DateTime.now();
    if (_repeatInterval > Duration.zero) {
      final last = _lastSent[key];
      if (last != null &&
          !now.isBefore(last) &&
          now.difference(last) < _repeatInterval) {
        return;
      }
      if (_lastSent.length >= 256) _lastSent.remove(_lastSent.keys.first);
      _lastSent[key] = now;
    }
    try {
      await _track(event.eventName, {
        "reason": RegExp(r"^[a-zA-Z0-9_]{1,80}$").hasMatch(event.reason)
            ? event.reason
            : "other",
        "severity": event.severity.name,
        "stage": const {"fast", "critical", "postponed"}.contains(event.stage)
            ? event.stage
            : "other",
        "source": "client",
      });
    } on Object {
      if (_lastSent[key] == now) _lastSent.remove(key);
      debugPrint("AptabaseRasp: finding could not be queued");
    }
  }
}
