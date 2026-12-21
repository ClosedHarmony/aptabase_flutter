import 'dart:js_interop';

import 'package:aptabase_flutter/aptabase_flutter.dart';
import 'package:flutter/widgets.dart';

@JS('window.flushProbe')
external set flushProbe(JSFunction callback);

@JS('window.probeState')
external set probeState(JSFunction callback);

@JS('window.probeConsent')
external set probeConsent(JSFunction callback);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final uri = Uri.base;
  if (uri.host != '127.0.0.1') throw StateError('Use the local test server');
  await Aptabase.init(
    'A-SH-smoke',
    InitOptions(
      host: uri.origin,
      initialConsent: true,
      tickDuration: const Duration(seconds: 1),
      autoCollectLifecycleEvents: !uri.queryParameters.containsKey('manual'),
    ),
  );
  await Aptabase.instance.setConsent(true);
  runApp(const SizedBox.shrink());
  await WidgetsBinding.instance.endOfFrame;
  probeState = (() => WidgetsBinding.instance.lifecycleState?.name.toJS).toJS;
  flushProbe = (() => Aptabase.instance.flush().toJS).toJS;
  probeConsent =
      ((bool granted) => Aptabase.instance.setConsent(granted).toJS).toJS;
  await Aptabase.instance.trackEvent('smoke_ready');
}
