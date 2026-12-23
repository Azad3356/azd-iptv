// Veri modelleri. IPTV panelleri ayni alani bazen sayi bazen metin dondurur;
// str/toInt/toDbl hepsini tek bicime cevirir.
String str(dynamic v) => v == null ? '' : v.toString().trim();
int toInt(dynamic v, [int d = 0]) => v is int ? v : (v is num ? v.toInt() : int.tryParse(str(v)) ?? double.tryParse(str(v))?.toInt() ?? d);
double toDbl(dynamic v) => v is num ? v.toDouble() : double.tryParse(str(v).replaceAll(',', '.')) ?? 0;

/// Kullaniciya gosterilecek, icinde adres/sifre gecmeyen hata.
class IptvException implements Exception {
  final String message;
  const IptvException(this.message);
  @override
  String toString() => message;
}

enum SourceType { xtream, m3uUrl, m3uFile }

class Profile {
  final String id, name, server, username, password, m3u, epgUrl;
  final SourceType type;
  const Profile({required this.id, required this.name, required this.type, this.server = '', this.username = '', this.password = '', this.m3u = '', this.epgUrl = ''});

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'type': type.name, 'server': server, 'username': username, 'password': password, 'm3u': m3u, 'epgUrl': epgUrl};
  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
      id: str(j['id']), name: str(j['name']), type: SourceType.values.firstWhere((t) => t.name == j['type'], orElse: () => SourceType.xtream),
      server: str(j['server']), username: str(j['username']), password: str(j['password']), m3u: str(j['m3u']), epgUrl: str(j['epgUrl']));
}

class AccountInfo {
  final String status, username, timezone;
  final DateTime? expires;
  final int maxConnections, activeConnections;
  /// Sunucu saati - UTC (catch-up adresleri sunucu saatiyle yazilir).
  final Duration serverOffset;
  const AccountInfo({this.status = '', this.username = '', this.timezone = '', this.expires, this.maxConnections = 0, this.activeConnections = 0, this.serverOffset = Duration.zero});
}

class Category {
  final String id, name;
  const Category(this.id, this.name);
}

class LiveChannel {
  final String id, name, logo, categoryId, epgId, url, userAgent, referrer, catchupType, catchupSource;
  final int number, archiveDays;
  const LiveChannel({required this.id, required this.name, this.logo = '', this.categoryId = '', this.epgId = '', this.url = '', this.userAgent = '',
      this.referrer = '', this.number = 0, this.archiveDays = 0, this.catchupType = '', this.catchupSource = ''});
  String get key => 'live:$id';
}

class Movie {
  final String id, name, poster, categoryId, ext, url;
  final double rating;
  final int added;
  const Movie({required this.id, required this.name, this.poster = '', this.categoryId = '', this.ext = 'mp4', this.url = '', this.rating = 0, this.added = 0});
  String get key => 'movie:$id';
}

class MovieInfo {
  final String plot, cast, director, genre, released, backdrop, duration;
  final double rating;
  const MovieInfo({this.plot = '', this.cast = '', this.director = '', this.genre = '', this.released = '', this.backdrop = '', this.duration = '', this.rating = 0});
}

class Series {
  final String id, name, poster, categoryId, plot, genre, cast, released;
  final double rating;
  final int added;
  const Series({required this.id, required this.name, this.poster = '', this.categoryId = '', this.plot = '', this.genre = '', this.cast = '', this.released = '', this.rating = 0, this.added = 0});
  String get key => 'series:$id';
}

class Episode {
  final String id, title, ext, plot, image, url;
  final int season, number, seconds;
  const Episode({required this.id, required this.title, required this.season, required this.number, this.ext = 'mp4', this.plot = '', this.image = '', this.url = '', this.seconds = 0});
  String get key => 'episode:$id';
}

class SeriesInfo {
  final Series series;
  final Map<int, List<Episode>> seasons;
  const SeriesInfo(this.series, this.seasons);
  List<Episode> get all => [for (final k in seasons.keys.toList()..sort()) ...seasons[k]!];
}

class Programme {
  final String title, desc;
  final DateTime start, end;
  /// Panelin verdigi ham baslangic ("2026-12-23 01:00:00", sunucu saati).
  final String rawStart;
  final bool archived;
  const Programme({required this.title, this.desc = '', required this.start, required this.end, this.rawStart = '', this.archived = false});
  bool isNow([DateTime? t]) { final n = t ?? DateTime.now(); return !n.isBefore(start) && n.isBefore(end); }
  double progress([DateTime? t]) {
    final n = t ?? DateTime.now(), d = end.difference(start).inSeconds;
    return d <= 0 ? 0 : (n.difference(start).inSeconds / d).clamp(0.0, 1.0);
  }
}

class Catalog {
  final List<Category> liveCats, vodCats, seriesCats;
  final List<LiveChannel> live;
  final List<Movie> movies;
  final List<Series> series;
  /// Yuklenemeyen bolumler (or. panel dizi vermiyor): bos liste ile karistirilmasin.
  final List<String> failed;
  const Catalog({this.liveCats = const [], this.vodCats = const [], this.seriesCats = const [], this.live = const [], this.movies = const [], this.series = const [], this.failed = const []});
  bool get isEmpty => live.isEmpty && movies.isEmpty && series.isEmpty;
}
