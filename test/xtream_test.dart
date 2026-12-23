import 'dart:convert';
import 'package:azd_iptv/core/models.dart';
import 'package:azd_iptv/core/xtream.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sunucu adresi her yazimda ayni sonuca varir', () {
    for (final s in ['ornek.com:8080', ' http://ornek.com:8080/ ', 'http://ornek.com:8080/get.php?username=a&password=b', 'http://ornek.com:8080/player_api.php', 'http://ornek.com:8080/c/']) {
      expect(XtreamApi.normalize(s), 'http://ornek.com:8080', reason: s);
    }
    expect(XtreamApi.normalize('https://ornek.com/panel/'), 'https://ornek.com/panel');
    expect(XtreamApi.normalize('   '), '');
  });

  test('get.php baglantisi hesaba cevrilir, duz M3U cevrilmez', () {
    final a = XtreamApi.fromM3uUrl('http://ornek.com:8080/get.php?username=ali&password=x%26y&type=m3u_plus&output=ts')!;
    expect((a.server, a.user, a.pass), ('http://ornek.com:8080', 'ali', 'x&y'));
    expect(XtreamApi.fromM3uUrl('http://ornek.com/liste.m3u'), isNull);
    expect(XtreamApi.fromM3uUrl('http://ornek.com/get.php?username=ali'), isNull);
  });

  test('ozel karakterli sifre adreste kacirilir', () {
    final x = XtreamApi('ornek.com', 'a b', 'p/w?#', Net());
    expect(x.live('5'), 'http://ornek.com/live/a%20b/p%2Fw%3F%23/5.ts');
    expect(x.live('5', hls: true), endsWith('/5.m3u8'));
    expect(x.movie('7', ''), endsWith('/7.mp4'));
    expect(x.uri('get_series').queryParameters, {'username': 'a b', 'password': 'p/w?#', 'action': 'get_series'});
  });

  test('hesap durumlari anlasilir hataya cevrilir', () {
    Matcher err(String t) => throwsA(isA<IptvException>().having((e) => e.toString(), 'mesaj', contains(t)));
    expect(() => XtreamApi.parseAccount('<html>'), err('Xtream Codes sunucusu gibi yanıt vermedi'));
    expect(() => XtreamApi.parseAccount('{"user_info":{"auth":0}}'), err('şifre hatalı'));
    expect(() => XtreamApi.parseAccount('[]'), err('şifre hatalı'));
    expect(() => XtreamApi.parseAccount('{"user_info":{"auth":1,"status":"Expired"}}'), err('süresi dolmuş'));
    expect(() => XtreamApi.parseAccount('{"user_info":{"auth":"1","status":"Banned"}}'), err('Banned'));
    final a = XtreamApi.parseAccount('{"user_info":{"auth":1,"status":"Active","exp_date":null,"max_connections":"2"},"server_info":{"timestamp_now":1766448000,"time_now":"2025-12-23 03:00:04"}}');
    expect(a.expires, isNull); expect(a.maxConnections, 2); expect(a.serverOffset, const Duration(hours: 3));
  });

  test('listeler tutarsiz tiplerle de cozulur', () {
    final l = XtreamApi.parseLive('[{"num":"3","name":"A","stream_id":12,"category_id":4,"tv_archive":"1","tv_archive_duration":"7"},{"name":"B","stream_id":"13","stream_icon":null,"category_ids":[9],"tv_archive":0},{"name":"kimliksiz"},5]');
    expect(l.map((c) => (c.id, c.number, c.categoryId, c.archiveDays)), [('12', 3, '4', 7), ('13', 0, '9', 0)]);
    expect(XtreamApi.parseMovies('{"0":{"stream_id":1,"name":"F","rating":"7,5"},"1":{"stream_id":2,"name":"G","rating":""}}').length, 2);
    expect(XtreamApi.parseCategories('[]'), isEmpty);
    expect(XtreamApi.parseSeries('null'), isEmpty);
  });

  test('dizi bolumleri harita ya da liste olarak gelebilir, sirali cikar', () {
    const s = Series(id: '1', name: 'D');
    final a = XtreamApi.parseSeriesInfo('{"episodes":{"2":[{"id":"9","episode_num":1}],"1":[{"id":"2","episode_num":"2","title":"iki"},{"id":"1","episode_num":1}]}}', s);
    expect(a.all.map((e) => (e.id, e.season, e.number, e.title)), [('1', 1, 1, 'Bölüm 1'), ('2', 1, 2, 'iki'), ('9', 2, 1, 'Bölüm 1')]);
    expect(XtreamApi.parseSeriesInfo('{"episodes":[[{"id":1,"episode_num":1}]],"info":[]}', s).all.single.season, 1);
    expect(XtreamApi.parseSeriesInfo('{"episodes":null}', s).all, isEmpty);
  });

  test('yayin akisi: base64 ve duz metin basliklar, bozuk kayit atlanir', () {
    String b(String t) => base64.encode(utf8.encode(t));
    final l = XtreamApi.parseEpg(jsonEncode({'epg_listings': [
      {'title': b('Öğle Haberleri'), 'start_timestamp': '2000', 'stop_timestamp': 3000, 'has_archive': 1, 'start': '2026-12-23 01:00:00'},
      {'title': 'Film', 'start_timestamp': 1000, 'stop_timestamp': '2000'},
      {'title': 'Ana Haber!', 'start_timestamp': 3000, 'stop_timestamp': '4000'},
      {'title': b('bitmeyen'), 'start_timestamp': 5000, 'stop_timestamp': 5000}]}));
    expect(l.map((p) => (p.title, p.archived)), [('Film', false), ('Öğle Haberleri', true), ('Ana Haber!', false)]);
  });

  test('arsiv adresi sunucu saatiyle yazilir', () {
    final x = XtreamApi('o.com', 'u', 'p', Net()), s = DateTime.utc(2026, 12, 22, 22, 30);
    final p = Programme(title: '', start: s, end: s.add(const Duration(minutes: 95)));
    expect(x.timeshift('8', p, const Duration(hours: 3)), 'http://o.com/timeshift/u/p/95/2026-12-23:01-30/8.ts');
    expect(x.timeshift('8', Programme(title: '', start: s, end: s.add(const Duration(minutes: 95)), rawStart: '2026-12-22 23:30:00'), Duration.zero), contains('/95/2026-12-22:23-30/'));
  });
}
