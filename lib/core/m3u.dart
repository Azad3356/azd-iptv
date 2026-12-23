import 'dart:convert';
import 'models.dart';

/// Bir M3U/M3U8 oynatma listesinin ayristirilmis hali.
class M3uResult {
  final Catalog catalog;
  final List<String> epgUrls;
  final Map<String, List<Episode>> episodes; // dizi id -> bolumler
  const M3uResult(this.catalog, this.epgUrls, this.episodes);
}

final _attr = RegExp(r'([A-Za-z0-9_-]+)="([^"]*)"');
final _se = RegExp(r'^(.*?)[\s._\-|:]*\b[Ss](\d{1,2})[\s._-]*[Ee](\d{1,4})\b[\s._\-|:]*(.*)$');
final _se2 = RegExp(r'^(.*?)[\s._\-|:]+(\d{1,2})x(\d{1,3})\b[\s._\-|:]*(.*)$');
const _vodExt = {'mp4', 'mkv', 'avi', 'mov', 'm4v', 'wmv', 'flv', 'mpg', 'mpeg', 'webm'};

String _extOf(String url) {
  final p = Uri.tryParse(url)?.path ?? url;
  final i = p.lastIndexOf('.');
  return i < 0 || p.length - i > 6 ? '' : p.substring(i + 1).toLowerCase();
}

M3uResult parseM3u(String text) {
  final live = <LiveChannel>[], movies = <Movie>[], epg = <String>[];
  final series = <String, Series>{}, eps = <String, List<Episode>>{};
  final cats = [<String>{}, <String>{}, <String>{}]; // canli, film, dizi (ekleme sirasi korunur)
  final seen = <String, int>{};
  Map<String, String> a = {};
  String name = '', group = '', ua = '', ref = '';
  bool pending = false;

  // Kimlik listedeki siradan bagimsiz olsun ki liste yenilenince favoriler kaybolmasin.
  String stableId(String name, String url) {
    final u = Uri.tryParse(url);
    final base = '${name.toLowerCase()}|${u == null ? url : u.pathSegments.isEmpty ? u.host : u.pathSegments.last}';
    var h = 0xcbf29ce484222325;
    for (final c in utf8.encode(base)) { h = (h ^ c) * 0x100000001b3; }
    final id = h.toUnsigned(64).toRadixString(36);
    final n = seen[id] = (seen[id] ?? 0) + 1;
    return n == 1 ? id : '$id-$n';
  }

  for (var line in const LineSplitter().convert(text)) {
    line = line.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('\uFEFF')) line = line.substring(1);
    if (line.startsWith('#EXTM3U')) {
      for (final m in _attr.allMatches(line)) {
        final k = m[1]!.toLowerCase();
        if (k == 'url-tvg' || k == 'x-tvg-url' || k == 'tvg-url') epg.addAll(m[2]!.split(',').map((e) => e.trim()).where((e) => e.startsWith('http')));
      }
    } else if (line.startsWith('#EXTINF')) {
      a = {for (final m in _attr.allMatches(line)) m[1]!.toLowerCase(): m[2]!.trim()};
      // Ad, tirnak disindaki son virgulden sonra gelir (nitelik degerinde virgul olabilir).
      var q = false, cut = -1;
      for (var i = 0; i < line.length; i++) {
        final c = line[i];
        if (c == '"') { q = !q; } else if (c == ',' && !q) { cut = i; break; }
      }
      name = cut >= 0 ? line.substring(cut + 1).trim() : '';
      if (name.isEmpty) name = a['tvg-name'] ?? '';
      group = a['group-title'] ?? '';
      ua = a['user-agent'] ?? ''; ref = '';
      pending = true;
    } else if (line.startsWith('#EXTGRP:')) {
      if (group.isEmpty) group = line.substring(8).trim();
    } else if (line.startsWith('#EXTVLCOPT:')) {
      final o = line.substring(11), e = o.indexOf('=');
      if (e > 0) {
        final k = o.substring(0, e).trim().toLowerCase(), v = o.substring(e + 1).trim();
        if (k == 'http-user-agent') ua = v;
        if (k == 'http-referrer') ref = v;
      }
    } else if (!line.startsWith('#')) {
      if (!pending) { name = Uri.tryParse(line)?.pathSegments.lastOrNull ?? line; a = {}; group = ''; ua = ''; ref = ''; }
      pending = false;
      var url = line;
      final bar = url.indexOf('|');  // "adres|User-Agent=..&Referer=.." bicimi
      if (bar > 0) {
        for (final kv in url.substring(bar + 1).split('&')) {
          final e = kv.indexOf('=');
          if (e <= 0) continue;
          final k = kv.substring(0, e).toLowerCase(), v = Uri.decodeComponent(kv.substring(e + 1));
          if (k == 'user-agent') ua = v;
          if (k == 'referer' || k == 'referrer') ref = v;
        }
        url = url.substring(0, bar);
      }
      if (name.isEmpty) name = 'Adsız';
      final g = group.isEmpty ? 'Diğer' : group, logo = a['tvg-logo'] ?? '', ext = _extOf(url), path = url.toLowerCase();
      final m = _se.firstMatch(name) ?? _se2.firstMatch(name);
      final isVod = _vodExt.contains(ext) || path.contains('/movie/') || path.contains('/series/');
      if (isVod && (m != null || path.contains('/series/'))) {
        final sName = (m?[1]?.trim().isNotEmpty ?? false) ? m![1]!.trim() : name;
        final sid = 's-${sName.toLowerCase()}';
        cats[2].add(g);
        series.putIfAbsent(sid, () => Series(id: sid, name: sName, poster: logo, categoryId: g));
        final list = eps.putIfAbsent(sid, () => []);
        final season = m == null ? 1 : int.parse(m[2]!), no = m == null ? list.length + 1 : int.parse(m[3]!);
        final t = m?[4]?.trim() ?? '';
        list.add(Episode(id: stableId(name, url), title: t.isEmpty ? 'Bölüm $no' : t, season: season, number: no, ext: ext, image: logo, url: url));
      } else if (isVod) {
        cats[1].add(g);
        movies.add(Movie(id: stableId(name, url), name: name, poster: logo, categoryId: g, ext: ext, url: url));
      } else {
        cats[0].add(g);
        final cu = (a['catchup'] ?? a['catchup-type'] ?? '').toLowerCase();
        final days = toInt(a['catchup-days'] ?? a['tvg-rec'] ?? a['timeshift']);
        live.add(LiveChannel(id: stableId(name, url), name: name, logo: logo, categoryId: g, epgId: a['tvg-id'] ?? '', url: url, userAgent: ua, referrer: ref,
            number: toInt(a['tvg-chno'], live.length + 1), archiveDays: cu.isEmpty && days == 0 ? 0 : (days == 0 ? 7 : days), catchupType: cu, catchupSource: a['catchup-source'] ?? ''));
      }
    }
  }
  List<Category> cl(Set<String> s) => [for (final c in s) Category(c, c)];
  return M3uResult(Catalog(liveCats: cl(cats[0]), vodCats: cl(cats[1]), seriesCats: cl(cats[2]), live: live, movies: movies, series: series.values.toList()), epg, eps);
}

/// M3U kanallari icin arsiv (catch-up) adresi. Desteklenmeyen turde null.
String? m3uCatchup(LiveChannel c, DateTime start, DateTime end, {DateTime? now}) {
  if (c.archiveDays <= 0) return null;
  final n = now ?? DateTime.now(), s = start.millisecondsSinceEpoch ~/ 1000, e = end.millisecondsSinceEpoch ~/ 1000, nw = n.millisecondsSinceEpoch ~/ 1000;
  final u = start.toUtc();
  String p2(int v) => v.toString().padLeft(2, '0');
  String fill(String t) => t.replaceAllMapped(RegExp(r'\$?\{([A-Za-z]+)(?::([0-9]+))?\}'), (m) {
        switch (m[1]) {
          case 'utc': case 'start': return '$s';
          case 'utcend': case 'end': return '$e';
          case 'lutc': case 'now': case 'timestamp': return '$nw';
          case 'duration': return '${(e - s) ~/ (int.tryParse(m[2] ?? '1') ?? 1)}';
          case 'offset': return '${(nw - s) ~/ (int.tryParse(m[2] ?? '1') ?? 1)}';
          case 'Y': return '${u.year}'; case 'm': return p2(u.month); case 'd': return p2(u.day);
          case 'H': return p2(u.hour); case 'M': return p2(u.minute); case 'S': return p2(u.second);
        }
        return m[0]!;
      });
  switch (c.catchupType) {
    case 'append': return c.catchupSource.isEmpty ? null : c.url + fill(c.catchupSource);
    case 'xc':
      final m = RegExp(r'^(https?://[^/]+)/(?:live/)?([^/]+)/([^/]+)/(\d+)(?:\.\w+)?$').firstMatch(c.url);
      if (m == null) return null;
      return '${m[1]}/timeshift/${m[2]}/${m[3]}/${(e - s) ~/ 60}/${u.year}-${p2(u.month)}-${p2(u.day)}:${p2(u.hour)}-${p2(u.minute)}/${m[4]}.ts';
    case 'shift': case 'timeshift': case '':
      return '${c.url}${c.url.contains('?') ? '&' : '?'}utc=$s&lutc=$nw';
    default: return c.catchupSource.isEmpty ? null : fill(c.catchupSource);
  }
}
