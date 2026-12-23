// iPhone benzeticisi denemesi icin en kucuk Xtream paneli (yalniz dart:io):  dart tool/mini_panel.dart 9100
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> a) async {
  final ts = File('test/media/kisa.ts').readAsBytesSync(), mp4 = File('test/media/kisa.mp4').readAsBytesSync(); var open = 0;
  final s = await HttpServer.bind('0.0.0.0', int.parse(a.first)); print('hazir'); // ignore: avoid_print
  s.listen((q) async {
    final p = q.uri.path, r = q.response; void json(Object o) { r.headers.contentType = ContentType.json; r.write(jsonEncode(o)); r.close(); }
    try {
      if (p == '/acik') return json(open);
      // Benzeticide baska uygulamayi one alir / bizimkini geri getirir.
      if (p == '/arkaplan' || p == '/one') { final k = await Process.run('xcrun', ['simctl', 'launch', 'booted', p == '/one' ? 'com.azd.iptv' : 'com.apple.Preferences']); return json('${k.exitCode} ${k.stderr}'); }
      if (p == '/player_api.php') {
        return json(switch (q.uri.queryParameters['action']) {
          null => {'user_info': {'username': 'azad', 'auth': 1, 'status': 'Active', 'max_connections': '1', 'active_cons': 0, 'exp_date': '${DateTime.now().add(const Duration(days: 40)).millisecondsSinceEpoch ~/ 1000}'}, 'server_info': {'timezone': 'UTC'}},
          'get_live_categories' => [{'category_id': '1', 'category_name': 'Ulusal'}], 'get_live_streams' => [for (final i in [1, 2]) {'num': i, 'name': 'Kanal $i', 'stream_id': i, 'category_id': '1'}],
          'get_vod_categories' => [{'category_id': '2', 'category_name': 'Film'}], 'get_vod_streams' => [{'num': 1, 'name': 'Film 1', 'stream_id': 9, 'category_id': '2', 'container_extension': 'mp4'}], _ => <Object>[] });
      }
      if (p.startsWith('/live/') && p.endsWith('.ts')) {
        r.headers..contentType = ContentType('video', 'mp2t')..chunkedTransferEncoding = false..persistentConnection = false; final k = await r.detachSocket(); var end = false; open++; k.listen((_) {}, onDone: () => end = true, onError: (_) => end = true); k.done.catchError((_) => end = true);
        final t = Stopwatch()..start(); var sent = 0; try { while (!end) { final want = ((t.elapsedMilliseconds / 1000 + 4) * ts.length / 14).round(); while (sent < want) { final i = sent % ts.length, j = i + 9400 > ts.length ? ts.length : i + 9400; k.add(ts.sublist(i, j)); sent += j - i; } await k.flush(); await Future.delayed(const Duration(milliseconds: 60)); } } catch (_) {} open--; k.destroy(); return;
      }
      if (p.startsWith('/movie/')) { final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(q.headers.value('range') ?? ''), x = int.parse(m?[1] ?? '0'), y = int.tryParse(m?[2] ?? '') ?? mp4.length - 1; r.statusCode = m == null ? 200 : 206; r.headers..contentType = ContentType('video', 'mp4')..set('Accept-Ranges', 'bytes'); if (m != null) r.headers.set('Content-Range', 'bytes $x-$y/${mp4.length}'); r.contentLength = y - x + 1; r.add(mp4.sublist(x, y + 1)); await r.close(); return; }
      r.statusCode = 404; await r.close();
    } catch (_) {}
  });
}
