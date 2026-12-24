import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:azd_iptv/core/cast.dart';
import 'package:azd_iptv/core/library.dart';
import 'package:azd_iptv/core/relay.dart';
import 'package:azd_iptv/core/ts.dart';
import 'package:flutter_test/flutter_test.dart';
import '../tool/fake_cast.dart';

final media = File('test/media/kisa.ts').readAsBytesSync();

/// Kucuk yayin sunucusu: canli TS (gercek zamandan hizli), kopan yayin, HLS ve MP4 yerine duz dosya.
class Panel {
  late HttpServer s; final hits = <String>[]; int open = 0, most = 0; String get url => 'http://127.0.0.1:${s.port}';
  Future<void> start() async { s = await HttpServer.bind('127.0.0.1', 0); s.listen((q) => _h(q).catchError((_) {})); }
  Future<void> _h(HttpRequest q) async {
    final p = q.uri.path, r = q.response; hits.add('$p ${q.headers.value('user-agent')}');
    if (p == '/yok.ts') { r.statusCode = 404; return r.close(); }
    if (p.startsWith('/canli') || p == '/kopan.ts') {
      open++; if (open > most) most = open; r.headers..contentType = ContentType('video', 'mp2t')..chunkedTransferEncoding = false..persistentConnection = false; final k = await r.detachSocket(); var ended = false; k.listen((_) {}, onDone: () => ended = true, onError: (_) => ended = true); unawaited(k.done.then((_) => ended = true, onError: (_) => ended = true));
      try { for (var n = 0; !ended; n++) { for (var i = 0; i < media.length && !ended; i += 7001) { if (p == '/kopan.ts' && i > media.length * .7) { await k.close(); return; } k.add(media.sublist(i, i + 7001 > media.length ? media.length : i + 7001)); await k.flush(); await Future.delayed(const Duration(milliseconds: 90)); } } } finally { open--; k.destroy(); }
      return;
    }
    if (p == '/ana.m3u8') { r.headers.contentType = ContentType.parse('application/vnd.apple.mpegurl'); r.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100\ndusuk.m3u8\n#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=900000\nalt/liste.m3u8\n'); return r.close(); }
    if (p == '/alt/liste.m3u8') { r.headers.contentType = ContentType.parse('application/vnd.apple.mpegurl'); r.write('#EXTM3U\n#EXT-X-TARGETDURATION:14\n#EXT-X-MEDIA-SEQUENCE:7\n#EXTINF:14,\nbir.ts?x=1\n#EXT-X-ENDLIST\n'); return r.close(); }
    if (p == '/alt/bir.ts') { r.add(media); return r.close(); }
    if (p == '/film.mp4') { final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(q.headers.value('range') ?? ''); final a = int.parse(m?[1] ?? '0'); r.statusCode = m == null ? 200 : 206; r.headers.contentType = ContentType.parse('video/mp4'); if (m != null) r.headers.set('Content-Range', 'bytes $a-${media.length - 1}/${media.length}'); r.add(media.sublist(a)); return r.close(); }
    r.statusCode = 404; await r.close();
  }
}

Future<(int, Uint8List, HttpHeaders)> get(String u, {Map<String, String> h = const {}}) async { final c = HttpClient(), q = await c.getUrl(Uri.parse(u)); h.forEach(q.headers.set); final r = await q.close(); final b = BytesBuilder(); await for (final x in r) { b.add(x); } c.close(); return (r.statusCode, b.takeBytes(), r.headers); }
Future<bool> until(bool Function() f, [int secs = 20]) async { final e = DateTime.now().add(Duration(seconds: secs)); while (!f() && DateTime.now().isBefore(e)) { await Future.delayed(const Duration(milliseconds: 50)); } return f(); }

/// Kayit bastan sona tek bozuk kare olmadan cozulmeli.
/// [joins]: kopan baglantinin eklendigi yerde sayacin ve zaman damgasinin atlamasi olagan; cozme hatasi degil.
Future<void> clean(File f, {bool joins = false}) async { if ((await Process.run('which', ['ffmpeg'])).exitCode != 0) return; final r = await Process.run('ffmpeg', ['-v', 'error', if (!joins) '-xerror', '-i', f.path, '-f', 'null', '-']); expect('${r.stderr}'.split('\n').where((l) => l.isNotEmpty && !(joins && (l.contains('corrupt input packet') || l.contains('monotonically')))), isEmpty); }

void main() {
  late Panel p; late Relay relay; late Directory tmp;
  setUp(() async { p = Panel(); await p.start(); relay = Relay(); await relay.ensure(); tmp = await Directory.systemTemp.createTemp('azd'); });
  tearDown(() async { for (final h in relay.hubs.values.toList()) { h.close(); } await p.s.close(force: true); await tmp.delete(recursive: true); });
  LiveHub hub(String path, [List<String> alt = const []]) => relay.hub(path, 'Kanal', [for (final x in [path, ...alt]) Src('${p.url}$x', const {'User-Agent': 'AZD/9'})]);

  test('TS kesici: rastgele boyda gelen veriyi anahtar karelerden boler, veri kaybetmez', () {
    for (final step in [1, 13, 188, 1000, 65536]) {
      final out = <Seg>[]; final c = TsCutter(out.add); if (step == 1) { c.add(media.sublist(0, 60000)); }
      for (var i = step == 1 ? 60000 : 0; i < media.length; i += step) { c.add(Uint8List.sublistView(media, i, i + step > media.length ? media.length : i + step)); } c.finish();
      expect(out.length, inInclusiveRange(3, 4), reason: 'adim $step'); expect(out.fold(0.0, (a, b) => a + b.secs), closeTo(14, .2)); expect(out.every((s) => s.bytes.length % 188 == 0 && s.bytes[0] == 0x47 && s.bytes[1] & 0x1f == 0 && s.bytes[2] == 0), true);
      expect(out.fold(0, (a, b) => a + b.bytes.length) - out.length * 376, closeTo(media.length, 188 * 30), reason: 'ilk PAT/PMT disinda kayip olmamali');
    }
    final junk = TsCutter((_) {})..add(Uint8List(100000)); expect(junk.notTs, true);
  });

  test('TS kesici: nerede kesilirse kesilsin yarim kare birakmaz', () async {
    for (final cut in [90001, 123457, 200003, 251111]) { final out = BytesBuilder(), c = TsCutter((s) => out.add(s.bytes))..add(media.sublist(0, cut))..finish(); expect(c.tail, isEmpty); final f = File('${tmp.path}/$cut.ts')..writeAsBytesSync(out.takeBytes()); await clean(f); }
  });

  test('tek baglanti: izleme + kayit + HLS ayni anda; panel tek istek gorur', () async {
    final lib = Library()..dir = tmp, rec = Recorder(lib, relay), h = hub('/canli.ts'); await rec.start(h, key: 'live:1', title: 'TRT 1 / Haber: "Özel"');
    final c = HttpClient(), raw = await (await c.getUrl(Uri.parse(relay.hubUrl(h)))).close(); var n = 0; final sub = raw.listen((b) => n += b.length);
    final (code, list, head) = await get(relay.hubUrl(h, hls: true)); expect(code, 200); expect(head.value('access-control-allow-origin'), '*'); final t = utf8.decode(list); expect(t, contains('#EXTINF:'));
    final seg = t.split('\n').firstWhere((l) => l.endsWith('.ts')); final (c2, b2, _) = await get(Uri.parse(relay.hubUrl(h, hls: true)).resolve(seg).toString()); expect((c2, b2[0], b2.length % 188), (200, 0x47, 0));
    expect(await until(() => rec.secs > 6), true); final s = (await rec.stop())!; await sub.cancel(); c.close(force: true);
    expect(p.most, 1); expect(p.hits, hasLength(1)); expect(p.hits.first, contains('AZD/9')); expect(n, greaterThan(100000));
    expect(s.file, isNot(matches(RegExp(r'[/:"]')))); final f = lib.file(s); expect(await f.length(), s.bytes); expect(s.secs, greaterThan(5)); expect(lib.items.single.bytes, s.bytes);
    // dizinden uretilen liste: araliklar dosyayi bosluksuz kaplar
    final pl = recordingPlaylist(await File('${f.path}.idx').readAsString(), 'x.ts'); var at = 0; for (final m in RegExp(r'BYTERANGE:(\d+)@(\d+)').allMatches(pl)) { expect(int.parse(m[2]!), at); at += int.parse(m[1]!); } expect(at, s.bytes);
    await clean(f);
  });

  test('izleyen gidince ve kayit bitince sunucu baglantisi birakilir', () async {
    final lib = Library()..dir = tmp, rec = Recorder(lib, relay), h = hub('/canli.ts'); await rec.start(h, key: 'k', title: 'A'); final c = HttpClient(), raw = await (await c.getUrl(Uri.parse(relay.hubUrl(h)))).close(); final sub = raw.listen((_) {}, onError: (_) {}); expect(await until(() => rec.secs > 3), true);
    await sub.cancel(); c.close(force: true); await Future.delayed(const Duration(seconds: 4)); expect(p.open, 1, reason: 'kayit suruyor'); await rec.stop(); expect(await until(() => p.open == 0 && relay.hubs.isEmpty, 25), true);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('kopan yayin: yeniden baglanir, kayit surer, kopukluk isaretlenir', () async {
    final lib = Library()..dir = tmp, rec = Recorder(lib, relay), h = hub('/kopan.ts'); await rec.start(h, key: 'k', title: 'Kopan'); expect(await until(() => p.hits.length >= 3), true); expect(await until(() => rec.secs > 16), true); final s = (await rec.stop())!; expect(await File('${lib.file(s).path}.idx').readAsString(), matches(RegExp(r' 1\n'))); await clean(lib.file(s), joins: true); expect(h.error, null);
  });

  test('ilk adres 404 ise digeri denenir; HLS ana listeden en yuksek kalite secilir', () async {
    final h = hub('/yok.ts', ['/ana.m3u8']); expect(await until(() => h.segs.length >= 3), true); expect(p.hits.map((e) => e.split(' ').first), containsAllInOrder(['/yok.ts', '/ana.m3u8', '/alt/liste.m3u8', '/alt/bir.ts']));
  });

  test('kapali kanal kayit birakmaz ve neden soyler', () async {
    final lib = Library()..dir = tmp, rec = Recorder(lib, relay), h = relay.hub('x', 'X', [Src('${p.url}/yok.ts')]); await rec.start(h, key: 'x', title: 'X'); expect(await until(() => !rec.on, 45), true); expect(rec.error, isNotNull); expect(await until(() => lib.items.isEmpty && tmp.listSync().every((e) => e.path.endsWith('kitaplik.json')), 15), true, reason: 'bos kayit silinmeli: ${tmp.listSync()}'); // silme, durmanin hemen ardindan biter
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('aktarici: anahtarsiz istek reddedilir, Range ve HLS adresleri dogru', () async {
    final u = relay.passUrl(Src('${p.url}/film.mp4', const {'User-Agent': 'AZD/9'}), 'mp4'); final (c, b, h) = await get(u, h: {'Range': 'bytes=1000-'}); expect((c, b.length, h.value('content-range')), (206, media.length - 1000, 'bytes 1000-${media.length - 1}/${media.length}'));
    expect((await get(u.replaceFirst(RegExp(r'(?<=\d/)[^/]{24}'), 'a' * 24))).$1, 403);
    final m = relay.passUrl(Src('${p.url}/ana.m3u8'), 'm3u8'), t = utf8.decode((await get(m)).$2), v = Uri.parse(m).resolve(t.trim().split('\n').last).toString(), t2 = utf8.decode((await get(v)).$2); expect(t2, isNot(contains('bir.ts'))); final (c3, b3, _) = await get(Uri.parse(v).resolve(t2.split('\n').firstWhere((l) => l.isNotEmpty && !l.startsWith('#'))).toString()); expect((c3, b3.length), (200, media.length));
    final f = File('${tmp.path}/a.mp4')..writeAsBytesSync(media); final fu = relay.fileUrl(f); expect((await get(fu, h: {'Range': 'bytes=-500'})).$2, media.sublist(media.length - 500)); expect((await get(fu, h: {'Range': 'bytes=99999999-'})).$1, 416);
  });

  test('Chromecast: baglan, canli yayini yansit, denetle, kes', () async {
    final tv = await FakeCast.start(), cast = Cast(); addTearDown(tv.stop); await cast.connect(CastDevice(id: 'a', name: 'Salon TV', host: '127.0.0.1', port: tv.port)); expect(cast.state, CastState.connected);
    final h = hub('/canli.ts'); await cast.load(CastMedia(url: relay.hubUrl(h, hls: true), type: 'application/x-mpegURL', title: 'TRT 1', live: true)); expect(tv.problem, ''); expect(tv.media!['streamType'], 'LIVE'); expect(cast.playing, true); expect(tv.body.length, greaterThan(100000)); expect(p.most, 1);
    var end = 0; cast.onFinished = () => end++; await cast.load(CastMedia(url: '${p.url}/film.mp4', type: 'video/mp4', title: 'Film', start: 42)); expect(cast.position, closeTo(42, 1)); expect(cast.duration, 634.5);
    cast.toggle(); expect(await until(() => tv.playerState == 'PAUSED'), true); cast.seek(100); expect(await until(() => tv.pos == 100), true); cast.setVolume(.2); expect(await until(() => tv.volume == .2), true);
    await expectLater(cast.load(CastMedia(url: '${p.url}/yok.ts', type: 'video/mp4', title: 'x')), throwsA(isA<CastException>())); expect(cast.error, contains('oynatamadı'));
    await cast.load(CastMedia(url: '${p.url}/film.mp4', type: 'video/mp4', title: 'Film')); tv.finish(); expect(await until(() => end == 1), true); await cast.disconnect(); expect(tv.launched, false);
    await expectLater(cast.connect(CastDevice(id: 'b', name: 'Yok', host: '127.0.0.1', port: 1)), throwsA(isA<CastException>())); expect(cast.state, CastState.off);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
