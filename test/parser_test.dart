import 'dart:convert';
import 'dart:io';
import 'package:azd_iptv/core/epg.dart';
import 'package:azd_iptv/core/m3u.dart';
import 'package:flutter_test/flutter_test.dart';

const list = '''
\uFEFF#EXTM3U url-tvg="http://epg.test/a.xml.gz,http://epg.test/b.xml"
#EXTINF:-1 tvg-id="trt1.tr" tvg-name="TRT 1" tvg-logo="http://l/1.png" group-title="Ulusal",TRT 1 HD
#EXTVLCOPT:http-user-agent=VLC/3.0
http://s.test/live/u/p/101.ts
#EXTINF:-1 tvg-id="a" group-title="Haber, Spor" catchup="append" catchup-days="3" catchup-source="?utc={utc}&lutc={lutc}",Kanal, A
http://s.test/a.m3u8|User-Agent=Foo%20Bar&Referer=http://r.test/
#EXTINF:-1 group-title="Aksiyon",Bir Film (2024)
http://s.test/movie/u/p/5.mkv
#EXTINF:-1 group-title="Yerli Dizi",Örnek Dizi S01 E02 Başlangıç
http://s.test/series/u/p/7.mp4
#EXTINF:-1 group-title="Yerli Dizi",Örnek Dizi S01E01
http://s.test/series/u/p/6.mp4
#EXTINF:-1 group-title="Yerli Dizi",Örnek Dizi S02E01
http://s.test/series/u/p/8.mp4
#EXTINF:-1,Grupsuz
http://s.test/x
''';

void main() {
  test('M3U: kanal, film, dizi ayrimi ve nitelikler', () {
    final r = parseM3u(list), c = r.catalog;
    expect(r.epgUrls, ['http://epg.test/a.xml.gz', 'http://epg.test/b.xml']);
    expect(c.live.map((e) => e.name), ['TRT 1 HD', 'Kanal, A', 'Grupsuz']);
    expect(c.live[0].userAgent, 'VLC/3.0');
    expect(c.live[1].url, 'http://s.test/a.m3u8');
    expect(c.live[1].userAgent, 'Foo Bar');
    expect(c.live[1].referrer, 'http://r.test/');
    expect(c.live[1].categoryId, 'Haber, Spor');
    expect(c.live[2].categoryId, 'Diğer');
    expect(c.movies.single.ext, 'mkv');
    expect(c.series.single.name, 'Örnek Dizi');
    final eps = r.episodes[c.series.single.id]!;
    expect(eps.map((e) => '${e.season}x${e.number}').toSet(), {'1x1', '1x2', '2x1'});
    expect(eps.first.title, 'Başlangıç');
  });
  test('M3U: kimlikler liste sirasi degisince ayni kalir', () {
    final a = parseM3u(list).catalog.live.first.id;
    final b = parseM3u('#EXTM3U\n#EXTINF:-1,Yeni\nhttp://s.test/yeni.ts\n${list.substring(list.indexOf('#EXTINF'))}').catalog.live[1].id;
    expect(a, b);
  });
  test('M3U: arsiv adresi', () {
    final c = parseM3u(list).catalog.live[1], s = DateTime.utc(2026, 1, 1, 10), n = DateTime.utc(2026, 1, 1, 12);
    expect(m3uCatchup(c, s, s.add(const Duration(hours: 1)), now: n), 'http://s.test/a.m3u8?utc=${s.millisecondsSinceEpoch ~/ 1000}&lutc=${n.millisecondsSinceEpoch ~/ 1000}');
    expect(m3uCatchup(parseM3u(list).catalog.live[0], s, n), isNull);
  });
  test('M3U: 60 bin satirlik liste makul surede', () {
    final b = StringBuffer('#EXTM3U\n');
    for (var i = 0; i < 60000; i++) { b.write('#EXTINF:-1 tvg-id="k$i" tvg-logo="http://l/$i.png" group-title="G${i % 90}",Kanal $i\nhttp://s.test/live/u/p/$i.ts\n'); }
    final w = Stopwatch()..start(), r = parseM3u(b.toString());
    expect(r.catalog.live.length, 60000);
    expect(r.catalog.liveCats.length, 90);
    expect(r.catalog.live.map((e) => e.id).toSet().length, 60000);
    expect(w.elapsedMilliseconds, lessThan(8000));
  });
  group('XMLTV', () {
    const x = '<?xml version="1.0"?><tv><channel id="trt1.tr"><display-name>TRT 1</display-name></channel>'
        '<programme start="20261223200000 +0300" stop="20261223210000 +0300" channel="TRT1.tr"><title lang="tr">Ana Haber &amp; Hava</title><desc><![CDATA[Günün <özeti>]]></desc></programme>'
        '<programme start="20261223190000 +0300" stop="20261223200000 +0300" channel="trt1.tr"><title>Önceki</title></programme>'
        '<programme start="20261223190000 +0300" stop="20261223200000 +0300" channel="baska"><title>X</title></programme></tv>';
    test('kucuk parcalar halinde gelse de dogru okunur', () async {
      final by = utf8.encode(x);
      for (final n in [1, 7, 64, by.length]) {
        final s = Stream.fromIterable([for (var i = 0; i < by.length; i += n) by.sublist(i, (i + n).clamp(0, by.length))]);
        final r = await parseXmltv(s, only: {'trt1.tr'});
        expect(r.keys, ['trt1.tr']);
        final l = r['trt1.tr']!;
        expect(l.map((e) => e.title), ['Önceki', 'Ana Haber & Hava']);
        expect(l[1].desc, 'Günün <özeti>');
        expect(l[1].start.toUtc(), DateTime.utc(2026, 12, 23, 17));
      }
    });
    test('gzip dosya', () async {
      final f = File('${Directory.systemTemp.path}/azd_epg_test.xml.gz')..writeAsBytesSync(gzip.encode(utf8.encode(x)));
      final r = await parseXmltvFile(f.path, {'trt1.tr'}, back: const Duration(days: 36500), ahead: const Duration(days: 36500));
      expect(r['trt1.tr']!.length, 2);
      f.deleteSync();
    });
  });
}
