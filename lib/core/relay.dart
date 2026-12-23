import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'ts.dart';

/// Yayinin alinabilecegi bir adres ve istek basliklari.
class Src { final String url; final Map<String, String> headers; const Src(this.url, [this.headers = const {}]); }

HttpClient _client() => HttpClient()..connectionTimeout = const Duration(seconds: 12)..autoUncompress = false..userAgent = null;
Future<HttpClientResponse> _get(HttpClient c, Src s, {Map<String, String> extra = const {}, String method = 'GET'}) async {
  final q = await c.openUrl(method, Uri.parse(s.url)); q.followRedirects = true; q.maxRedirects = 8;
  for (final e in {...s.headers, ...extra}.entries) { q.headers.set(e.key, e.value); }
  return q.close().timeout(const Duration(seconds: 20));
}
bool _isList(HttpHeaders h, String url) => (h.value('content-type') ?? '').toLowerCase().contains('mpegurl') || Uri.parse(url).path.toLowerCase().endsWith('.m3u8');

class _Raw { // canli akisi dogrudan okuyan istemci (kendi oynaticimiz)
  final Socket s; final _q = <List<int>>[]; int _size = 0; bool _busy = false, dead = false; void Function()? onGone;
  // HttpResponse istemcinin gittigini bildirmez; soketin kendisi bildirir.
  _Raw(this.s) { s.listen((_) {}, onDone: close, onError: (_) => close(), cancelOnError: true); s.done.catchError((_) => close()); }
  void add(List<int> b) { if (dead) return; _q.add(b); _size += b.length; if (_size > 48 << 20) { close(); return; } _pump(); }
  Future<void> _pump() async {
    if (_busy) return; _busy = true;
    try { while (_q.isNotEmpty && !dead) { final b = _q.removeAt(0); _size -= b.length; s.add(b); await s.flush(); } } catch (_) { close(); }
    _busy = false;
  }
  void close() { if (dead) return; dead = true; _q.clear(); s.destroy(); onGone?.call(); }
}

/// Bir kanala TEK baglanti acar ve onu ayni anda izleme, kayit ve yansitmaya dagitir.
/// (Aboneliklerin cogu ayni anda 1-2 baglantiya izin verir.)
class LiveHub extends ChangeNotifier {
  final String id, key, name; final List<Src> srcs;
  LiveHub(this.id, this.key, this.name, this.srcs);
  static const keep = 7;
  final segs = <Seg>[]; final _raws = <_Raw>{}; final _taps = <void Function(Seg)>{};
  late final TsCutter cutter = TsCutter(_onSeg);
  int seq = 0, fails = 0; bool closed = false, live = false; String? error;
  DateTime _polled = DateTime(2000), _grace = DateTime(2000);
  HttpClient? _c; Timer? _t;

  void start() { _t ??= Timer.periodic(const Duration(seconds: 5), (_) => _idle()); _grace = DateTime.now().add(const Duration(seconds: 20)); _run(); }
  void _touch() => _polled = DateTime.now();
  bool get busy => _raws.any((r) => !r.dead) || _taps.isNotEmpty || DateTime.now().isBefore(_grace) || DateTime.now().difference(_polled).inSeconds < 40;
  /// Kullanan bitti: baska izleyen ya da kayit yoksa baglantiyi beklemeden birak.
  void release() { _raws.removeWhere((r) => r.dead); if (_raws.isEmpty && _taps.isEmpty) close(); }
  void _idle() { _raws.removeWhere((r) => r.dead); if (!busy) close(); }
  void tap(void Function(Seg) f) => _taps.add(f);
  void untap(void Function(Seg) f) => _taps.remove(f);

  void _onSeg(Seg s) { segs.add(s); if (segs.length > keep) segs.removeAt(0); for (final f in _taps.toList()) { f(s); } }
  void _feed(List<int> b) {
    cutter.add(b); if (!live) { live = true; fails = 0; error = null; notifyListeners(); }
    for (final r in _raws.toList()) { r.add(b); }
    if (cutter.notTs) throw const FormatException('ts degil');
  }

  /// Ag yolu degisti (VPN acildi/kapandi): eski baglantiyi hemen birak.
  void reconnect() => _c?.close(force: true);

  Future<void> _run() async {
    var i = 0;
    while (!closed) {
      final s = srcs[i % srcs.length], c = _c = _client(); final t0 = DateTime.now();
      try {
        final r = await _get(c, s);
        if (r.statusCode >= 400) throw HttpException('${r.statusCode}');
        if (_isList(r.headers, s.url)) { await _hls(c, s, utf8.decode(await _all(r), allowMalformed: true), r.redirects.isEmpty ? Uri.parse(s.url) : Uri.parse(s.url).resolveUri(r.redirects.last.location)); }
        else { await for (final b in r.timeout(const Duration(seconds: 15))) { if (closed) break; _feed(b); } }
      } on FormatException catch (e) { error = e.message == 'ts degil' ? 'Bu yayının biçimi kaydetmeye ve yansıtmaya uygun değil.' : e.message; live = false; notifyListeners(); c.close(force: true); close(); return; }
      catch (_) {}
      c.close(force: true);
      if (closed) return;
      cutter.breakLine(); live = false;
      // Uzun suredir calisan yayin koptuysa ayni adresten hemen; hic acilmadiysa siradaki adresten dene.
      if (DateTime.now().difference(t0).inSeconds > 5) { fails = 0; } else { fails++; i++; }
      if (fails >= 10) { error = 'Yayın sunucudan alınamadı.'; notifyListeners(); close(); return; }
      notifyListeners();
      await Future.delayed(Duration(milliseconds: min(8000, 400 * (fails + 1))));
    }
  }

  static Future<Uint8List> _all(Stream<List<int>> r, [int cap = 64 << 20]) async { final b = BytesBuilder(copy: false); await for (final x in r.timeout(const Duration(seconds: 20))) { b.add(x); if (b.length > cap) throw const HttpException('buyuk'); } return b.takeBytes(); }

  Future<void> _hls(HttpClient c, Src s, String text, Uri base) async {
    var url = base; var last = -1, bad = 0;
    final v = bestVariant(text, base);
    if (v != null) { url = v; text = utf8.decode(await _all(await _get(c, Src('$url', s.headers))), allowMalformed: true); }
    while (!closed) {
      final l = MediaList.parse(text, url);
      if (l.encrypted) throw const FormatException('Bu yayın şifreli HLS; kaydedilemez ve yansıtılamaz.');
      if (l.fmp4) throw const FormatException('ts degil');
      if (last < 0 && l.items.length > 3) last = l.seq + l.items.length - 4; // canli uca yakin basla
      if (l.seq + l.items.length - 1 < last) { last = l.seq - 1; cutter.breakLine(); } // sunucu numaralari sifirladi
      for (final (i, u) in l.items.indexed) {
        final n = l.seq + i; if (n <= last || closed) continue;
        final r = await _get(c, Src('$u', s.headers));
        if (r.statusCode >= 400) { await r.drain<void>(); if (++bad > 4) throw const HttpException('parca'); last = n; continue; }
        bad = 0; await for (final b in r.timeout(const Duration(seconds: 15))) { if (closed) return; _feed(b); }
        last = n;
      }
      if (l.ended) return;
      await Future.delayed(Duration(milliseconds: (l.target * 500).clamp(700, 4000).round()));
      if (closed) return;
      final r = await _get(c, Src('$url', s.headers)); if (r.statusCode >= 400) throw const HttpException('liste');
      text = utf8.decode(await _all(r), allowMalformed: true);
    }
  }

  Future<void> raw(HttpRequest q) async {
    final h = q.response..statusCode = 200; h.headers..contentType = ContentType('video', 'mp2t')..chunkedTransferEncoding = false..persistentConnection = false;
    final r = _Raw(await h.detachSocket()); _raws.add(r);
    r.onGone = () { _raws.remove(r); if (closed) return; _grace = DateTime.now().add(const Duration(seconds: 2)); Timer(const Duration(milliseconds: 2200), () { if (!closed) _idle(); }); }; // oynatici hemen yeniden baglanabilir
    if (segs.isNotEmpty) r.add(segs.last.bytes); // goruntu hemen gelsin
    final t = cutter.tail; if (t.isNotEmpty) r.add(t);
  }

  /// En az iki parca hazir olana kadar bekler.
  Future<String?> playlist() async {
    _touch(); final end = DateTime.now().add(const Duration(seconds: 25));
    while (segs.length < 2 && !closed && DateTime.now().isBefore(end)) { await Future.delayed(const Duration(milliseconds: 150)); }
    if (segs.isEmpty) return null;
    final b = StringBuffer('#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:${segs.map((e) => e.secs).reduce(max).ceil()}\n#EXT-X-MEDIA-SEQUENCE:${segs.first.seq}\n#EXT-X-INDEPENDENT-SEGMENTS\n');
    for (final s in segs) { if (s.disc) b.write('#EXT-X-DISCONTINUITY\n'); b.write('#EXTINF:${s.secs.toStringAsFixed(3)},\n$id/${s.seq}.ts\n'); }
    return '$b';
  }
  Seg? seg(int n) { _touch(); return segs.where((e) => e.seq == n).firstOrNull; }

  void close() { if (closed) return; closed = true; live = false; _t?.cancel(); _c?.close(force: true); cutter.finish(); for (final r in _raws.toList()) { r.close(); } notifyListeners(); }
}

Uri? bestVariant(String t, Uri base) {
  Uri? best; var bw = -1, cur = -1;
  for (final l in const LineSplitter().convert(t)) {
    if (l.startsWith('#EXT-X-STREAM-INF')) { cur = int.tryParse(RegExp(r'[:,]BANDWIDTH=(\d+)').firstMatch(l)?[1] ?? '') ?? 0; }
    else if (cur >= 0 && l.trim().isNotEmpty && !l.startsWith('#')) { if (cur > bw) { bw = cur; best = base.resolve(l.trim()); } cur = -1; }
  }
  return best;
}
class MediaList {
  final int seq; final double target; final List<Uri> items; final bool encrypted, fmp4, ended;
  const MediaList(this.seq, this.target, this.items, this.encrypted, this.fmp4, this.ended);
  factory MediaList.parse(String t, Uri base) {
    if (!t.contains('#EXTM3U')) throw const HttpException('liste degil');
    int? n(String k) => int.tryParse(RegExp('$k:\\s*(\\d+)').firstMatch(t)?[1] ?? '');
    return MediaList(n('#EXT-X-MEDIA-SEQUENCE') ?? 0, (n('#EXT-X-TARGETDURATION') ?? 4).toDouble(), [for (final l in const LineSplitter().convert(t)) if (l.trim().isNotEmpty && !l.startsWith('#')) base.resolve(l.trim())],
        RegExp(r'#EXT-X-KEY:.*METHOD=(?!NONE)').hasMatch(t), t.contains('#EXT-X-MAP'), t.contains('#EXT-X-ENDLIST'));
  }
}

class _Pass { final Src src; final urls = <int, String>{}; int n = 0; _Pass(this.src) { urls[0] = src.url; } int put(String u) { for (final e in urls.entries) { if (e.value == u) return e.key; } urls[++n] = u; if (urls.length > 600) urls.remove(urls.keys.skip(1).first); return n; } }

/// Cihazin icindeki kucuk HTTP sunucusu. Her adres rastgele bir anahtar icerir; yerel agdan gelen istekler
/// yalniz yansitma sirasinda (lan = true) kabul edilir.
class Relay {
  HttpServer? _s; final String _key = base64Url.encode(List.generate(18, (_) => Random.secure().nextInt(256))); // her acilista yeni
  bool lan = false; int _no = 0;
  final hubs = <String, LiveHub>{}; final _pass = <String, _Pass>{}; final _files = <String, File>{};

  Future<void> ensure() async {
    if (_s != null) return;
    final s = _s = await HttpServer.bind(InternetAddress.anyIPv4, 0); s.autoCompress = false; s.idleTimeout = const Duration(seconds: 60);
    s.listen((q) { _handle(q).catchError((_) async { try { await q.response.close(); } catch (_) {} }); }, onError: (_) {});
  }
  /// iOS, askiya alinan uygulamanin dinleyen soketini kapatabilir: donuste sina, gerekiyorsa yeniden ac.
  Future<void> revive() async {
    if (_s == null) return;
    try { (await Socket.connect('127.0.0.1', _s!.port, timeout: const Duration(seconds: 1))).destroy(); } catch (_) { try { await _s!.close(force: true); } catch (_) {} _s = null; await ensure(); }
  }

  static Future<String?> lanIp() async {
    try {
      final l = await NetworkInterface.list(type: InternetAddressType.IPv4);
      int rank(String n) => n.startsWith('en') || n.startsWith('wl') || n.startsWith('eth') || n.startsWith('ap') ? 0 : n.startsWith('bridge') ? 1 : 9; // hucresel (pdp_ip, rmnet) ve sanal agi ele
      final a = [for (final i in l) for (final x in i.addresses) if (!x.isLoopback && !x.isLinkLocal && rank(i.name) < 9) (rank(i.name), x.address)]..sort((x, y) => x.$1.compareTo(y.$1));
      return a.firstOrNull?.$2;
    } catch (_) { return null; }
  }
  String _base(String host) => 'http://$host:${_s!.port}/$_key';

  LiveHub hub(String key, String name, List<Src> srcs) {
    final old = hubs[key]; if (old != null && !old.closed) return old;
    final h = LiveHub('h${++_no}', key, name, srcs); hubs[key] = h; h.addListener(() { if (h.closed && hubs[key] == h) hubs.remove(key); }); h.start(); return h;
  }
  LiveHub? active(String key) { final h = hubs[key]; return h == null || h.closed ? null : h; }
  String hubUrl(LiveHub h, {bool hls = false, String host = '127.0.0.1'}) => '${_base(host)}/live/${h.id}.${hls ? 'm3u8' : 'ts'}';
  String passUrl(Src s, String ext, {String host = '127.0.0.1'}) { final id = 'p${++_no}'; _pass[id] = _Pass(s); if (_pass.length > 6) _pass.remove(_pass.keys.first); return '${_base(host)}/pass/$id/0.$ext'; }
  String fileUrl(File f, {bool hls = false, String host = '127.0.0.1'}) { final id = 'f${++_no}'; _files[id] = f; if (_files.length > 6) _files.remove(_files.keys.first); return '${_base(host)}/file/$id.${hls ? 'm3u8' : f.path.split('.').last}'; }
  void reconnect() { for (final h in hubs.values.toList()) { h.reconnect(); } }

  Future<void> _handle(HttpRequest q) async {
    final r = q.response, p = q.uri.pathSegments;
    if (!(q.connectionInfo?.remoteAddress.isLoopback ?? false) && !lan || p.length < 3 || p[0] != _key) { r.statusCode = 403; await r.close(); return; }
    // Chromecast HLS'i tarayici kurallariyla (CORS) ister; saglayicilar bu basliklari gondermez.
    r.headers..set('Access-Control-Allow-Origin', '*')..set('Access-Control-Allow-Headers', '*')..set('Access-Control-Allow-Methods', 'GET, HEAD, OPTIONS')..set('Access-Control-Expose-Headers', '*');
    if (q.method == 'OPTIONS') { r.statusCode = 204; await r.close(); return; }
    Future<void> body(List<int> b, String type) async { r.headers.contentType = ContentType.parse(type); r.headers.set('Cache-Control', 'no-cache'); r.contentLength = b.length; if (q.method != 'HEAD') r.add(b); await r.close(); }
    Future<void> none([int c = 404]) async { r.statusCode = c; await r.close(); }
    switch (p[1]) {
      case 'live':
        final h = hubs.values.where((e) => e.id == p[2].split('.').first).firstOrNull; if (h == null) return none(410);
        if (p.length == 4) { final s = h.seg(int.tryParse(p[3].split('.').first) ?? -1); return s == null ? none() : body(s.bytes, 'video/mp2t'); }
        if (p[2].endsWith('.m3u8')) { final t = await h.playlist(); return t == null ? none(503) : body(utf8.encode(t), 'application/x-mpegURL'); }
        return h.raw(q);
      case 'pass':
        final s = _pass[p[2]], u = s?.urls[int.tryParse(p.last.split('.').first) ?? -1]; if (s == null || u == null) return none(410);
        final c = _client();
        try {
          final range = q.headers.value('range'), up = await _get(c, Src(u, s.src.headers), extra: {'range': ?range}, method: q.method == 'HEAD' ? 'HEAD' : 'GET');
          final list = _isList(up.headers, u) && up.statusCode < 400 && q.method != 'HEAD';
          if (list) { final base = up.redirects.isEmpty ? Uri.parse(u) : Uri.parse(u).resolveUri(up.redirects.last.location); return await body(utf8.encode(_rewrite(utf8.decode(await LiveHub._all(up), allowMalformed: true), base, s)), 'application/x-mpegURL'); }
          r.statusCode = up.statusCode; for (final k in ['content-type', 'content-range', 'accept-ranges', 'last-modified', 'etag']) { final v = up.headers.value(k); if (v != null) r.headers.set(k, v); }
          if (up.contentLength >= 0) r.contentLength = up.contentLength;
          await r.addStream(up); await r.close();
        } catch (_) { try { r.statusCode = 502; } catch (_) {} await r.close(); } finally { c.close(force: true); }
      case 'file':
        final id = p[2].split('.').first, f = _files[id]; if (f == null || !await f.exists()) return none(410);
        if (p[2].endsWith('.m3u8')) { final x = File('${f.path}.idx'); return await x.exists() ? body(utf8.encode(recordingPlaylist(await x.readAsString(), '$id.ts')), 'application/x-mpegURL') : none(); }
        await _file(q, f);
      default: return none();
    }
  }

  static const _mime = {'ts': 'video/mp2t', 'mp4': 'video/mp4', 'm4v': 'video/mp4', 'mov': 'video/quicktime', 'mkv': 'video/x-matroska', 'webm': 'video/webm', 'avi': 'video/x-msvideo'};
  static String mime(String ext) => _mime[ext.toLowerCase()] ?? 'video/mp4';
  Future<void> _file(HttpRequest q, File f) async {
    final n = await f.length(), r = q.response, m = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(q.headers.value('range') ?? ''); var a = 0, z = n - 1;
    if (m != null) { if (m[1]!.isEmpty) { a = max(0, n - (int.tryParse(m[2]!) ?? 0)); } else { a = int.parse(m[1]!); if (m[2]!.isNotEmpty) z = min(z, int.parse(m[2]!)); } if (a > z) { r.statusCode = 416; r.headers.set('Content-Range', 'bytes */$n'); await r.close(); return; } r.statusCode = 206; r.headers.set('Content-Range', 'bytes $a-$z/$n'); }
    r.headers..contentType = ContentType.parse(mime(f.path.split('.').last))..set('Accept-Ranges', 'bytes'); r.contentLength = z - a + 1;
    if (q.method != 'HEAD') await r.addStream(f.openRead(a, z + 1)); await r.close();
  }

  static String _rewrite(String t, Uri base, _Pass s) {
    String link(String u) { final x = base.resolve(u), e = x.pathSegments.lastOrNull?.split('.').last.toLowerCase() ?? ''; return '${s.put('$x')}.${RegExp(r'^[a-z0-9]{1,5}$').hasMatch(e) ? e : 'bin'}'; }
    return [for (final l in const LineSplitter().convert(t)) l.trim().isEmpty ? l : l.startsWith('#') ? l.replaceAllMapped(RegExp(r'URI="([^"]+)"'), (m) => 'URI="${link(m[1]!)}"') : link(l.trim())].join('\n');
  }
}

/// Kayitla birlikte yazilan dizin ("sure uzunluk baslangic kopuk") satirlarindan oynatma listesi uretir.
String recordingPlaylist(String idx, String file) {
  final l = [for (final x in const LineSplitter().convert(idx)) if (x.split(' ') case [final s, final n, final o, final d]) (double.parse(s), n, o, d == '1')];
  final b = StringBuffer('#EXTM3U\n#EXT-X-VERSION:4\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-TARGETDURATION:${l.isEmpty ? 4 : l.map((e) => e.$1).reduce(max).ceil()}\n#EXT-X-MEDIA-SEQUENCE:0\n');
  for (final (s, n, o, d) in l) { if (d) b.write('#EXT-X-DISCONTINUITY\n'); b.write('#EXTINF:${s.toStringAsFixed(3)},\n#EXT-X-BYTERANGE:$n@$o\n$file\n'); }
  return '$b#EXT-X-ENDLIST\n';
}
