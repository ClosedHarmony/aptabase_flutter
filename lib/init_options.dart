const _kDefaultTickDuration = Duration(seconds: 30);
const _kMaxBatchLength = 50;

/// Additional options for initializing the Aptabase SDK.
class InitOptions {
  const InitOptions({
    this.host,
    this.tickDuration = _kDefaultTickDuration,
    this.batchLength = _kMaxBatchLength,
    this.printDebugMessages = false,
    this.autoCollectLifecycleEvents = true,
    this.autoCollectAuthEvents = false,
    this.initialConsent,
  }) : assert(batchLength <= _kMaxBatchLength, "Maximum is $_kMaxBatchLength");

  final String? host;
  final Duration tickDuration;
  final int batchLength;
  final bool printDebugMessages;
  final bool autoCollectLifecycleEvents;
  final bool autoCollectAuthEvents;
  final bool? initialConsent;
}
