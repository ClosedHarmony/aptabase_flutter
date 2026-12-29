/// RASP inside the Aptabase SDK.
///
/// One call starts the on-device detection engine and turns every detection into an
/// Aptabase event, so threat, hook, root and integrity signals sit next to the analytics
/// they belong to — same session id, same device id, same consent gate.
///
/// ```dart
/// await Aptabase.instance.init('A-XXXXXXXX');
/// await Aptabase.instance.rasp.start(RaspConfig(...));
/// Aptabase.instance.rasp.events.listen((e) => debugPrint('${e.threat.name} ${e.reason}'));
/// ```
///
/// Each detection is tracked as `rasp_<threat>` with flat string properties (`reason`,
/// `severity`, `stage`, plus the finding's `details`). Forwarding goes through
/// [Aptabase.instance.trackEvent], so nothing leaves the device before consent is granted;
/// detection itself is local and keeps running regardless.
library;

import "dart:async";

import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:flutter/foundation.dart";
import "package:tsinbei_rasp/tsinbei_rasp.dart";

class AptabaseRasp {
  /// Creates a facade over the detection [engine]. [events], [start] and [track] are the
  /// seams the tests replace; production code uses [instance].
  @visibleForTesting
  AptabaseRasp({
    Rasp? engine,
    Stream<RaspEvent>? events,
    Future<void> Function(RaspConfig config)? start,
    Future<void> Function(String name, Map<String, dynamic> props)? track,
  })  : _engine = engine,
        _events = events,
        _start = start,
        _track = track ?? _defaultTrack;

  static final AptabaseRasp instance = AptabaseRasp();

  static Future<void> _defaultTrack(String name, Map<String, dynamic> props) =>
      Aptabase.instance.trackEvent(name, props);

  final Rasp? _engine;
  final Stream<RaspEvent>? _events;
  final Future<void> Function(RaspConfig config)? _start;
  final Future<void> Function(String name, Map<String, dynamic> props) _track;

  StreamSubscription<RaspEvent>? _subscription;
  final Map<String, DateTime> _lastSent = {};
  Duration _repeatInterval = const Duration(minutes: 30);

  /// `true` once [start] succeeded on this platform.
  bool get isRunning => _subscription != null;

  /// Every detection, whether or not it was forwarded to Aptabase.
  Stream<RaspEvent> get events => (_events ?? _engine!.events);

  /// Starts detection and forwarding.
  ///
  /// [repeatInterval] throttles a finding whose (threat, reason, details) key was already
  /// sent within that window; the first occurrence is always sent. Pass [Duration.zero] to
  /// forward every periodic re-report. On a platform without a detection engine (web,
  /// HarmonyOS today) this is a no-op that logs once.
  Future<void> start(
    RaspConfig config, {
    Duration repeatInterval = const Duration(minutes: 30),
  }) async {
    if (_subscription != null) await stop();
    _repeatInterval = repeatInterval;
    try {
      await (_start ?? _engine!.start)(config);
    } on UnsupportedPlatformException catch (e) {
      debugPrint("AptabaseRasp: detection unavailable on this platform: ${e.message}");
      return;
    }
    _subscription = events.listen(_onEvent);
  }

  /// Stops forwarding. Detection itself keeps running until [stopEngine] is set, because
  /// the freeRASP-style [attachListener] callbacks may still be in use.
  Future<void> stop({bool stopEngine = false}) async {
    await _subscription?.cancel();
    _subscription = null;
    _lastSent.clear();
    if (stopEngine) _engine?.stop();
  }

  /// Legacy freeRASP-style callbacks, attached to the same engine.
  void attachListener(ThreatCallback callback) => _engine?.attachListener(callback);

  Future<void> _onEvent(RaspEvent event) async {
    if (_repeatInterval > Duration.zero) {
      final key = "${event.threat.name}|${event.reason}|${event.details}";
      final now = DateTime.now();
      final last = _lastSent[key];
      if (last != null && now.difference(last) < _repeatInterval) return;
      _lastSent[key] = now;
    }
    await _track(event.eventName, event.analyticsProperties());
  }
}
