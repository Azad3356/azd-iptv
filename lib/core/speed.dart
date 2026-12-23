import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

class SpeedResult { double down = 0, up = 0; int ping = 0, jitter = 0; }

/// Hiz olcumu. Genel internet icin Cloudflare'in acik olcum adresi, yayin sunucusu icin kendi video dosyasi kullanilir.
class SpeedTest {
  static String host = Platform.environment['AZD_SPEED'] ?? 'https://speed.cloudflare.com';
  bool _stop = false; final _open = <HttpClient>{}; void cancel() { _stop = true; for (final c in _open.toList()) { c.close(force: true); } }
  HttpClient _c() { final c = HttpClient()..connectionTimeout = const Duration(seconds: 8)..autoUncompress = false; _open.add(c); return c; }

  Future<(int, int)> ping(Uri u, {Map<String, String> headers = const {}, int n = 8}) async {
    final c = _c(), l = <int>[];
    try { for (var i = 0; i <= n && !_stop; i++) { final w = Stopwatch()..start(), q = await c.getUrl(u); headers.forEach(q.headers.set); final r = await q.close().timeout(const Duration(seconds: 6)); final t = w.elapsedMilliseconds; await r.drain<void>(); if (i > 0) l.add(t); } } finally { c.close(force: true); _open.remove(c); }
    if (l.isEmpty) throw const SocketException('ping'); final s = [...l]..sort(); var j = 0; for (var i = 1; i < l.length; i++) { j += (l[i] - l[i - 1]).abs(); } return (s[s.length ~/ 2], l.length < 2 ? 0 : (j / (l.length - 1)).round());
  }

  /// [lines] es zamanli baglantiyla [secs] saniye indirir; ilk %25'i (isinma) saymaz. Mbps doner.
  Future<double> down(Uri Function() url, {Map<String, String> headers = const {}, int lines = 4, int secs = 8, void Function(double)? on}) => _run(secs, lines, on, (c, add, dead) async {
        while (!dead()) { final q = await c.getUrl(url()); headers.forEach(q.headers.set); final r = await q.close().timeout(const Duration(seconds: 10)); if (r.statusCode >= 400) { await r.drain<void>(); throw HttpException('${r.statusCode}'); } await for (final b in r) { add(b.length); if (dead()) break; } }
      });
  Future<double> up(Uri url, {int lines = 3, int secs = 7, void Function(double)? on}) { final b = Uint8List(64 << 10); final r = Random(7); for (var i = 0; i < b.length; i++) { b[i] = r.nextInt(256); }
    return _run(secs, lines, on, (c, add, dead) async { while (!dead()) { final q = await c.postUrl(url); q.contentLength = 4 << 20; q.headers.contentType = ContentType.binary; await q.addStream(() async* { for (var i = 0; i < 64; i++) { yield b; add(b.length); } }()); await (await q.close()).drain<void>(); } }); }

  Future<double> _run(int secs, int lines, void Function(double)? on, Future<void> Function(HttpClient, void Function(int), bool Function()) job) async {
    var total = 0, base = 0, baseMs = 0; Object? err; final w = Stopwatch()..start(), end = secs * 1000, warm = end ~/ 4; bool dead() => _stop || w.elapsedMilliseconds >= end; final cs = [for (var i = 0; i < lines; i++) _c()];
    double rate() { final ms = w.elapsedMilliseconds - baseMs; return ms <= 0 ? 0 : (total - base) * 8 / ms / 1000; }
    final t = Timer.periodic(const Duration(milliseconds: 250), (_) { if (base == 0 && w.elapsedMilliseconds >= warm && total > 0) { base = total; baseMs = w.elapsedMilliseconds; return; } on?.call(rate()); });
    final all = Future.wait([for (final c in cs) job(c, (n) => total += n, dead).catchError((Object e) { err ??= e; })]);
    await Future.any([all, Future.delayed(Duration(milliseconds: end + 300))]); final v = rate(); t.cancel(); for (final c in cs) { c.close(force: true); _open.remove(c); }
    if (total == 0) throw err ?? const SocketException('veri yok'); return v;
  }
}
/// Olculen hizin pratikte ne anlama geldigi.
String verdict(double mbps) => mbps >= 50 ? '4K yayınlar rahat akar.' : mbps >= 25 ? '4K için yeterli, Full HD rahat akar.' : mbps >= 10 ? 'Full HD için yeterli, 4K takılabilir.' : mbps >= 5 ? 'HD için yeterli, Full HD takılabilir.' : 'Yalnızca düşük çözünürlük için yeterli.';
