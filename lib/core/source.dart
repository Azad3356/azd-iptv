import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'm3u.dart';
import 'epg.dart';
import 'models.dart';
import 'xtream.dart';

/// Bir profilin icerigi nereden gelirse gelsin arayuz ayni sinifi kullanir.
abstract class IptvSource {
  final Profile profile;
  final Net net;
  final Directory cache;
  IptvSource(this.profile, this.net, this.cache);

  factory IptvSource.of(Profile p, Net net, Directory cache) => p.type == SourceType.xtream ? XtreamSource(p, net, cache) : M3uSource(p, net, cache);

  AccountInfo? account;
  Future<Catalog> load({bool refresh = false, void Function(String)? onStep});
  String liveUrl(LiveChannel c, {bool hls = false});
  String movieUrl(Movie m);
  String episodeUrl(Episode e);
  Future<SeriesInfo> seriesInfo(Series s);
  Future<MovieInfo> movieInfo(Movie m);
  Future<List<Programme>> epg(LiveChannel c, {bool full = false});
  String? catchupUrl(LiveChannel c, Programme p);

  static const maxAge = Duration(hours: 12);
  File file(String n) => File('${cache.path}/$n');
  Future<bool> fresh(File f) async => await f.exists() && DateTime.now().difference(await f.lastModified()) < maxAge;
}

class XtreamSource extends IptvSource {
  late final XtreamApi api = XtreamApi(profile.server, profile.username, profile.password, net);
  XtreamSource(super.profile, super.net, super.cache);

  Future<R?> _get<R>(String action, R Function(String) parse, bool refresh, List<String> failed, String label) async {
    final f = file('$action.json');
    String? body;
    if (!refresh && await fresh(f)) body = await f.readAsString();
    if (body == null) {
      try {
        body = await net.text(api.uri(action), timeout: const Duration(seconds: 90));
        final r = await inBackground(parse, body);
        await f.writeAsString(body);
        return r;
      } catch (_) {
        if (!await f.exists()) { failed.add(label); return null; }
        body = await f.readAsString(); // sunucu yanit vermiyor: eski liste hic yoktan iyidir
      }
    }
    try { return await inBackground(parse, body); } catch (_) { failed.add(label); try { await f.delete(); } catch (_) {} return null; }
  }

  @override
  Future<Catalog> load({bool refresh = false, void Function(String)? onStep}) async {
    await cache.create(recursive: true);
    onStep?.call('Hesap doğrulanıyor…');
    try { account = await api.login(); }
    on IptvException { if (refresh || !await file('get_live_streams.json').exists()) rethrow; }
    onStep?.call('Kanallar, filmler ve diziler yükleniyor…');
    final failed = <String>[];
    final r = await Future.wait([
      _get('get_live_categories', XtreamApi.parseCategories, refresh, failed, 'Canlı kategoriler'), _get('get_live_streams', XtreamApi.parseLive, refresh, failed, 'Canlı TV'),
      _get('get_vod_categories', XtreamApi.parseCategories, refresh, failed, 'Film kategorileri'), _get('get_vod_streams', XtreamApi.parseMovies, refresh, failed, 'Filmler'),
      _get('get_series_categories', XtreamApi.parseCategories, refresh, failed, 'Dizi kategorileri'), _get('get_series', XtreamApi.parseSeries, refresh, failed, 'Diziler'),
    ]);
    final c = Catalog(liveCats: r[0] as List<Category>? ?? [], live: r[1] as List<LiveChannel>? ?? [], vodCats: r[2] as List<Category>? ?? [], movies: r[3] as List<Movie>? ?? [],
        seriesCats: r[4] as List<Category>? ?? [], series: r[5] as List<Series>? ?? [], failed: failed);
    if (c.isEmpty && failed.isNotEmpty) throw const IptvException('Listeler sunucudan alınamadı. Biraz sonra tekrar dene.');
    return c;
  }

  @override String liveUrl(LiveChannel c, {bool hls = false}) => api.live(c.id, hls: hls);
  @override String movieUrl(Movie m) => api.movie(m.id, m.ext);
  @override String episodeUrl(Episode e) => api.episode(e.id, e.ext);
  @override Future<SeriesInfo> seriesInfo(Series s) => api.seriesInfo(s);
  @override Future<MovieInfo> movieInfo(Movie m) => api.movieInfo(m.id);
  @override Future<List<Programme>> epg(LiveChannel c, {bool full = false}) => api.epg(c.id, full: full);
  @override String? catchupUrl(LiveChannel c, Programme p) => c.archiveDays <= 0 ? null : api.timeshift(c.id, p, account?.serverOffset ?? Duration.zero);
}

class M3uSource extends IptvSource {
  Map<String, List<Episode>> _eps = {};
  Map<String, List<Programme>> _epg = {};
  Future<void>? _epgJob;
  M3uSource(super.profile, super.net, super.cache);

  @override
  Future<Catalog> load({bool refresh = false, void Function(String)? onStep}) async {
    await cache.create(recursive: true);
    final f = file('playlist.m3u');
    if (profile.type == SourceType.m3uFile) {
      if (!await f.exists()) throw const IptvException('Liste dosyası bulunamadı. Profili silip dosyayı yeniden ekle.');
    } else if (refresh || !await fresh(f)) {
      onStep?.call('Oynatma listesi indiriliyor…');
      final u = Uri.tryParse(profile.m3u.trim());
      if (u == null || !u.hasScheme || u.host.isEmpty) throw const IptvException('M3U adresi geçersiz. http:// ya da https:// ile başlamalı.');
      try { await net.download(u, f); } on IptvException { if (refresh || !await f.exists()) rethrow; }
    }
    onStep?.call('Liste hazırlanıyor…');
    final path = f.path;
    final r = await Isolate.run(() {
      final t = _read(path);
      if (!t.contains('#EXTINF') && !t.contains('#EXTM3U')) throw const IptvException('Bu dosya bir M3U oynatma listesi değil.');
      return parseM3u(t);
    });
    if (r.catalog.isEmpty) throw const IptvException('Listede hiç kanal ya da film yok.');
    _eps = r.episodes;
    final urls = profile.epgUrl.isNotEmpty ? [profile.epgUrl] : r.epgUrls;
    _epgJob = _loadEpg(urls, r.catalog, refresh); // arka planda; kanal listesi bunu beklemez
    return r.catalog;
  }

  static String _read(String p) => utf8.decode(File(p).readAsBytesSync(), allowMalformed: true);

  Future<void> _loadEpg(List<String> urls, Catalog c, bool refresh) async {
    final only = {for (final x in c.live) if (x.epgId.isNotEmpty) x.epgId.toLowerCase()}, all = <String, List<Programme>>{};
    if (only.isEmpty) return;
    for (var i = 0; i < urls.length && i < 4; i++) {
      final f = file('epg$i.xml'), u = Uri.tryParse(urls[i]);
      if (u == null) continue;
      try {
        if (refresh || !await fresh(f)) await net.download(u, f);
      } catch (_) {}
      try {
        if (await f.exists()) { for (final e in (await parseXmltvFile(f.path, only)).entries) { all.putIfAbsent(e.key, () => e.value); } _epg = all; }
      } catch (_) {}
    }
  }

  @override String liveUrl(LiveChannel c, {bool hls = false}) => c.url;
  @override String movieUrl(Movie m) => m.url;
  @override String episodeUrl(Episode e) => e.url;
  @override Future<MovieInfo> movieInfo(Movie m) async => const MovieInfo();
  @override
  Future<SeriesInfo> seriesInfo(Series s) async {
    final out = <int, List<Episode>>{};
    for (final e in _eps[s.id] ?? const <Episode>[]) { out.putIfAbsent(e.season, () => []).add(e); }
    for (final l in out.values) { l.sort((a, b) => a.number.compareTo(b.number)); }
    return SeriesInfo(s, out);
  }
  @override
  Future<List<Programme>> epg(LiveChannel c, {bool full = false}) async {
    if (c.epgId.isEmpty) return const [];
    await _epgJob;
    final l = _epg[c.epgId.toLowerCase()] ?? const <Programme>[];
    if (full) return l;
    final n = DateTime.now();
    return l.where((p) => p.end.isAfter(n)).take(6).toList();
  }
  @override String? catchupUrl(LiveChannel c, Programme p) => m3uCatchup(c, p.start, p.end);
}
