import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:http/http.dart' as http;
import 'models.dart';

const defaultUserAgent = 'AZD-IPTV/1.0';

/// Ag islemleri icin tek nokta: zaman asimi ve anlasilir Turkce hata.
class Net {
  final String userAgent;
  final http.Client client;
  Net({this.userAgent = defaultUserAgent, http.Client? client}) : client = client ?? http.Client();

  static IptvException explain(Object e) {
    if (e is IptvException) return e;
    if (e is TimeoutException) return const IptvException('Sunucu zamanında yanıt vermedi. Bağlantını kontrol edip tekrar dene.');
    if (e is SocketException) return const IptvException('Sunucuya ulaşılamadı. Adresi, portu ve internet bağlantını kontrol et.');
    if (e is HandshakeException || e is TlsException) return const IptvException('Güvenli bağlantı (HTTPS) kurulamadı. Adresi http:// ile dene.');
    if (e is FormatException) return const IptvException('Sunucudan beklenmeyen bir yanıt geldi.');
    return const IptvException('Bağlantı kurulamadı.');
  }

  Future<String> text(Uri u, {Duration timeout = const Duration(seconds: 40)}) async {
    try {
      final r = await client.get(u, headers: {'User-Agent': userAgent, 'Accept-Encoding': 'gzip'}).timeout(timeout);
      if (r.statusCode == 401 || r.statusCode == 403) throw const IptvException('Sunucu erişimi reddetti. Kullanıcı adı/şifre yanlış ya da abonelik kapalı olabilir.');
      if (r.statusCode == 404) throw const IptvException('Adres sunucuda bulunamadı (404).');
      if (r.statusCode >= 400) throw IptvException('Sunucu hata verdi (${r.statusCode}).');
      return utf8.decode(r.bodyBytes, allowMalformed: true);
    } catch (e) { throw explain(e); }
  }

  /// Buyuk dosyalari (M3U, EPG) dogrudan diske indirir.
  Future<void> download(Uri u, File to, {Duration timeout = const Duration(minutes: 4)}) async {
    final tmp = File('${to.path}.part');
    try {
      final r = await client.send(http.Request('GET', u)..headers['User-Agent'] = userAgent).timeout(const Duration(seconds: 40));
      if (r.statusCode == 401 || r.statusCode == 403) throw const IptvException('Sunucu erişimi reddetti. Kullanıcı adı/şifre yanlış ya da abonelik kapalı olabilir.');
      if (r.statusCode >= 400) throw IptvException('Sunucu hata verdi (${r.statusCode}).');
      await r.stream.timeout(const Duration(seconds: 45)).pipe(tmp.openWrite()).timeout(timeout);
      await tmp.rename(to.path);
    } catch (e) {
      try { if (await tmp.exists()) await tmp.delete(); } catch (_) {}
      throw explain(e);
    }
  }
}

class XtreamApi {
  final String base, username, password;
  final Net net;
  XtreamApi(String server, this.username, this.password, this.net) : base = normalize(server);

  /// "ornek.com:8080/get.php?..." gibi her yazim "http://ornek.com:8080" olur.
  static String normalize(String s) {
    s = s.trim();
    if (s.isEmpty) return '';
    if (!s.contains('://')) s = 'http://$s';
    final u = Uri.tryParse(s);
    if (u == null || u.host.isEmpty) return '';
    var p = u.path.replaceFirst(RegExp(r'/(player_api|get|xmltv|panel_api)\.php.*$'), '').replaceFirst(RegExp(r'/c/?$'), '');
    while (p.endsWith('/')) { p = p.substring(0, p.length - 1); }
    return '${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}$p';
  }

  /// get.php?username=..&password=.. bicimindeki M3U baglantisini Xtream hesabina cevirir.
  static ({String server, String user, String pass})? fromM3uUrl(String url) {
    final u = Uri.tryParse(url.trim());
    if (u == null || !u.path.endsWith('get.php')) return null;
    final a = u.queryParameters['username'] ?? '', b = u.queryParameters['password'] ?? '';
    return a.isEmpty || b.isEmpty ? null : (server: normalize(url), user: a, pass: b);
  }

  Uri uri([String? action, Map<String, String> q = const {}]) =>
      Uri.parse('$base/player_api.php').replace(queryParameters: {'username': username, 'password': password, 'action': ?action, ...q});
  Uri get xmltv => Uri.parse('$base/xmltv.php').replace(queryParameters: {'username': username, 'password': password});

  String _p(String kind, String file) => '$base/$kind/${Uri.encodeComponent(username)}/${Uri.encodeComponent(password)}/$file';
  String live(String id, {bool hls = false}) => _p('live', '$id.${hls ? 'm3u8' : 'ts'}');
  String movie(String id, String ext) => _p('movie', '$id.${ext.isEmpty ? 'mp4' : ext}');
  String episode(String id, String ext) => _p('series', '$id.${ext.isEmpty ? 'mp4' : ext}');

  /// Arsiv adresi sunucu saatiyle yazilir; panel ham saati verdiyse aynen kullanilir.
  String timeshift(String id, Programme p, Duration serverOffset) {
    String t = '';
    final m = RegExp(r'^(\d{4}-\d\d-\d\d)[ T](\d\d):(\d\d)').firstMatch(p.rawStart);
    if (m != null) { t = '${m[1]}:${m[2]}-${m[3]}'; }
    else {
      final d = p.start.toUtc().add(serverOffset); String z(int v) => v.toString().padLeft(2, '0');
      t = '${d.year}-${z(d.month)}-${z(d.day)}:${z(d.hour)}-${z(d.minute)}';
    }
    final mins = (p.end.difference(p.start).inSeconds / 60).ceil().clamp(1, 1440);
    return '$base/timeshift/${Uri.encodeComponent(username)}/${Uri.encodeComponent(password)}/$mins/$t/$id.ts';
  }

  Future<AccountInfo> login() async {
    if (base.isEmpty) throw const IptvException('Sunucu adresi geçersiz. Örnek: http://sunucu.com:8080');
    return parseAccount(await net.text(uri(), timeout: const Duration(seconds: 20)));
  }

  static AccountInfo parseAccount(String body) {
    dynamic j;
    try { j = jsonDecode(body); } catch (_) { throw const IptvException('Bu adres bir Xtream Codes sunucusu gibi yanıt vermedi. Adresi ve portu kontrol et.'); }
    final u = j is Map ? j['user_info'] : null;
    if (u is! Map) throw const IptvException('Kullanıcı adı ya da şifre hatalı.');
    if (toInt(u['auth'], 1) == 0) throw const IptvException('Kullanıcı adı ya da şifre hatalı.');
    final st = str(u['status']), exp = toInt(u['exp_date']), s = (j as Map)['server_info'];
    if (st.isNotEmpty && !{'active', 'trial'}.contains(st.toLowerCase())) {
      throw IptvException(st.toLowerCase() == 'expired' ? 'Aboneliğin süresi dolmuş. Sağlayıcınla görüş.' : 'Hesap etkin değil (durum: $st). Sağlayıcınla görüş.');
    }
    var off = Duration.zero;
    if (s is Map) {
      final now = toInt(s['timestamp_now']), t = DateTime.tryParse('${str(s['time_now']).replaceFirst(' ', 'T')}Z');
      if (now > 0 && t != null) off = Duration(minutes: ((t.millisecondsSinceEpoch ~/ 1000 - now) / 900).round() * 15);
    }
    return AccountInfo(status: st, username: str(u['username']), timezone: s is Map ? str(s['timezone']) : '', expires: exp > 0 ? DateTime.fromMillisecondsSinceEpoch(exp * 1000) : null,
        maxConnections: toInt(u['max_connections']), activeConnections: toInt(u['active_cons']), serverOffset: off);
  }

  Future<SeriesInfo> seriesInfo(Series s) async => parseSeriesInfo(await net.text(uri('get_series_info', {'series_id': s.id})), s);
  Future<MovieInfo> movieInfo(String id) async => parseMovieInfo(await net.text(uri('get_vod_info', {'vod_id': id})));
  Future<List<Programme>> epg(String id, {bool full = false}) async => parseEpg(full
      ? await net.text(uri('get_simple_data_table', {'stream_id': id}), timeout: const Duration(seconds: 20))
      : await net.text(uri('get_short_epg', {'stream_id': id, 'limit': '6'}), timeout: const Duration(seconds: 12)));

  static List<Map> _list(String body) {
    final j = jsonDecode(body);
    if (j is List) return j.whereType<Map>().toList();
    if (j is Map && j.values.every((v) => v is Map)) return j.values.cast<Map>().toList(); // {"0":{..},"1":{..}}
    if (j is Map && j['user_info'] != null) throw const IptvException('Sunucu bu bölümü desteklemiyor.');
    return const [];
  }
  static String _cat(Map m) {
    final c = str(m['category_id']);
    if (c.isNotEmpty) return c;
    final l = m['category_ids'];
    return l is List && l.isNotEmpty ? str(l.first) : '';
  }
  static List<Category> parseCategories(String b) => [for (final m in _list(b)) Category(str(m['category_id']), str(m['category_name']))];
  static List<LiveChannel> parseLive(String b) => [for (final m in _list(b)) if (str(m['stream_id']).isNotEmpty) LiveChannel(id: str(m['stream_id']), name: str(m['name']), logo: str(m['stream_icon']), categoryId: _cat(m),
      epgId: str(m['epg_channel_id']), number: toInt(m['num']), archiveDays: toInt(m['tv_archive']) == 1 ? toInt(m['tv_archive_duration'], 1).clamp(1, 60) : 0)];
  static List<Movie> parseMovies(String b) => [for (final m in _list(b)) if (str(m['stream_id']).isNotEmpty) Movie(id: str(m['stream_id']), name: str(m['name']), poster: str(m['stream_icon']), categoryId: _cat(m),
      ext: str(m['container_extension']), rating: toDbl(m['rating']), added: toInt(m['added']))];
  static List<Series> parseSeries(String b) => [for (final m in _list(b)) if (str(m['series_id']).isNotEmpty) Series(id: str(m['series_id']), name: str(m['name']), poster: str(m['cover']), categoryId: _cat(m),
      plot: str(m['plot']), genre: str(m['genre']), cast: str(m['cast']), released: str(m['releaseDate'] ?? m['release_date']), rating: toDbl(m['rating']), added: toInt(m['last_modified']))];

  static SeriesInfo parseSeriesInfo(String b, Series s) {
    final j = jsonDecode(b), out = <int, List<Episode>>{};
    final e = j is Map ? j['episodes'] : null;
    final groups = e is Map ? e.entries.map((x) => (toInt(x.key, 1), x.value)) : e is List ? [for (var i = 0; i < e.length; i++) (i + 1, e[i])] : const <(int, dynamic)>[];
    for (final (k, v) in groups) {
      for (final m in (v is List ? v : v is Map ? v.values : const []).whereType<Map>()) {
        final info = m['info'] is Map ? m['info'] as Map : const {}, season = toInt(m['season'], k), no = toInt(m['episode_num']);
        final t = str(m['title']);
        out.putIfAbsent(season, () => []).add(Episode(id: str(m['id']), title: t.isEmpty ? 'Bölüm $no' : t, season: season, number: no, ext: str(m['container_extension']),
            plot: str(info['plot']), image: str(info['movie_image']), seconds: toInt(info['duration_secs'])));
      }
    }
    for (final l in out.values) { l.sort((a, b) => a.number.compareTo(b.number)); }
    final i = j is Map && j['info'] is Map ? j['info'] as Map : const {};
    String pick(String a, dynamic v) => a.isNotEmpty ? a : str(v);
    return SeriesInfo(Series(id: s.id, name: s.name, poster: pick(s.poster, i['cover']), categoryId: s.categoryId, plot: pick(s.plot, i['plot']), genre: pick(s.genre, i['genre']),
        cast: pick(s.cast, i['cast']), released: pick(s.released, i['releaseDate']), rating: s.rating > 0 ? s.rating : toDbl(i['rating']), added: s.added), out);
  }

  static MovieInfo parseMovieInfo(String b) {
    final j = jsonDecode(b), i = j is Map && j['info'] is Map ? j['info'] as Map : const {}, bd = i['backdrop_path'];
    return MovieInfo(plot: str(i['plot'] ?? i['description']), cast: str(i['cast'] ?? i['actors']), director: str(i['director']), genre: str(i['genre']), released: str(i['releasedate'] ?? i['release_date']),
        duration: str(i['duration']), rating: toDbl(i['rating']), backdrop: bd is List && bd.isNotEmpty ? str(bd.first) : bd is String ? bd : str(i['cover_big']));
  }

  static List<Programme> parseEpg(String b) {
    final j = jsonDecode(b), l = j is Map ? j['epg_listings'] : j;
    // Basliklar base64'tur; duz metin gonderen paneller de var ("Film" gecerli base64 gorunur ama cozulunce bozulur).
    String d(dynamic v) {
      final s = str(v);
      try {
        final t = utf8.decode(base64.decode(base64.normalize(s)), allowMalformed: true).trim(), bad = '\uFFFD'.allMatches(t).length;
        return bad > 1 || (bad == 1 && t.length < 12) || t.contains(RegExp(r'[\x00-\x08\x0E-\x1F]')) ? s : t;
      } catch (_) { return s; }
    }
    final out = <Programme>[];
    for (final m in (l is List ? l : l is Map ? l.values : const []).whereType<Map>()) {
      final a = toInt(m['start_timestamp']), z = toInt(m['stop_timestamp'] ?? m['end_timestamp']);
      if (a <= 0 || z <= a) continue;
      out.add(Programme(title: d(m['title']), desc: d(m['description']), start: DateTime.fromMillisecondsSinceEpoch(a * 1000), end: DateTime.fromMillisecondsSinceEpoch(z * 1000),
          rawStart: str(m['start']), archived: toInt(m['has_archive']) == 1));
    }
    return out..sort((x, y) => x.start.compareTo(y.start));
  }
}

/// Agir JSON cozumlemesi arayuzu dondurmasin diye ayri isolate'te yapilir.
Future<R> inBackground<R>(R Function(String) f, String body) => Isolate.run(() => f(body));
