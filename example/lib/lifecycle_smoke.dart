import 'dart:convert';
import 'dart:io';

import 'package:aptabase_flutter/aptabase_flutter.dart';
import 'package:aptabase_flutter/storage_manager.dart';
import 'package:flutter/widgets.dart';

// Native smoke test. Only event names and their source/version leave the SDK
// through the local receiver. No analytics server or production key is used.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final log = Platform.isIOS
      ? '${Directory.systemTemp.path}/analytics.log'
      : Platform.environment['APTABASE_SMOKE_LOG'];
  if (Platform.isIOS) await File(log!).writeAsString('receiver ready\n');
  final names = ValueNotifier<List<String>>([]);
  server.listen((request) async {
    if (request.method != 'POST' || request.uri.path != '/api/v0/events') {
      request.response.statusCode = 404;
    } else {
      final rows = jsonDecode(await utf8.decoder.bind(request).join()) as List;
      for (final row in rows) {
        final line =
            '${row["eventName"]} ${row["source"]} ${row["eventVersion"]}';
        names.value = [...names.value, line];
        if (log != null) {
          await File(log).writeAsString('$line\n', mode: FileMode.append);
        }
      }
      request.response.statusCode = 202;
    }
    await request.response.close();
  });
  await Aptabase.init(
      'A-SH-smoke',
      InitOptions(
        host: 'http://127.0.0.1:${server.port}',
        initialConsent: true,
      ),
      _SmokeQueue());
  await Aptabase.instance.setConsent(true);
  await Aptabase.instance.trackEvent('smoke_ready');
  runApp(Directionality(
      textDirection: TextDirection.ltr,
      child: SafeArea(
          child: ValueListenableBuilder(
        valueListenable: names,
        builder: (context, rows, child) => Text(rows.join('\n')),
      ))));
}

class _SmokeQueue extends StorageManager {
  final _rows = <String, String>{};

  @override
  Future<void> addEvent(String key, String event) async {
    _rows[key] = event;
  }

  @override
  Future<void> deleteEvents(Set<String> keys) async {
    keys.forEach(_rows.remove);
  }

  @override
  Future<Iterable<MapEntry<String, String>>> getItems(int length) async =>
      _rows.entries.take(length);
}
