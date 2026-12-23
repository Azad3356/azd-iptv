import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'models.dart';

final _at = RegExp(r'(start|stop|channel)="([^"]*)"');
final _ti = RegExp(r'<title[^>]*>([\s\S]*?)</title>');
final _de = RegExp(r'<desc[^>]*>([\s\S]*?)</desc>');

String _unesc(String s) {
  if (s.startsWith('<![CDATA[')) return s.substring(9, s.length - (s.endsWith(']]>') ? 3 : 0)).trim();
  if (!s.contains('&')) return s.trim();
  return s.replaceAllMapped(RegExp(r'&(#x?[0-9A-Fa-f]+|\w+);'), (m) {
    final e = m[1]!;
    if (e.startsWith('#')) {
      final c = e[1] == 'x' ? int.tryParse(e.substring(2), radix: 16) : int.tryParse(e.substring(1));
      return c == null || c > 0x10ffff ? '' : String.fromCharCode(c);
    }
    return const {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': ' '}[e] ?? m[0]!;
  }).trim();
}

/// "20261223013000 +0300" -> yerel saat
DateTime? parseXmltvTime(String s) {
  final m = RegExp(r'^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)?\s*([+-]\d{4})?').firstMatch(s.trim());
  if (m == null) return null;
  final g = [for (var i = 1; i <= 6; i++) int.parse(m[i] ?? '0')];
  var t = DateTime.utc(g[0], g[1], g[2], g[3], g[4], g[5]);
  final z = m[7];
  if (z != null) {
    final o = Duration(hours: int.parse(z.substring(1, 3)), minutes: int.parse(z.substring(3, 5)));
    t = z[0] == '+' ? t.subtract(o) : t.add(o);
  }
  return t.toLocal();
}

/// Buyuk XMLTV dosyalari (100 MB+) bellege alinmadan, parca parca okunur.
Future<Map<String, List<Programme>>> parseXmltv(Stream<List<int>> bytes, {Set<String>? only, DateTime? from, DateTime? to}) async {
  final out = <String, List<Programme>>{};
  var buf = '';
  await for (final chunk in const Utf8Decoder(allowMalformed: true).bind(bytes)) {
    buf += chunk;
    var pos = 0;
    for (;;) {
      final a = buf.indexOf('<programme', pos);
      if (a < 0) { pos = buf.length > 16 ? buf.length - 16 : pos; break; }
      final b = buf.indexOf('</programme>', a);
      if (b < 0) { pos = a; break; }
      pos = b + 12;
      final head = buf.indexOf('>', a);
      String st = '', en = '', ch = '';
      for (final m in _at.allMatches(buf.substring(a, head))) {
        switch (m[1]) { case 'start': st = m[2]!; case 'stop': en = m[2]!; case 'channel': ch = _unesc(m[2]!); }
      }
      final id = ch.toLowerCase();
      if (only != null && !only.contains(id)) continue;
      final s = parseXmltvTime(st);
      if (s == null || (to != null && s.isAfter(to))) continue;
      final e = parseXmltvTime(en) ?? s.add(const Duration(minutes: 30));
      if (from != null && e.isBefore(from)) continue;
      final body = buf.substring(head + 1, b);
      out.putIfAbsent(id, () => []).add(Programme(title: _unesc(_ti.firstMatch(body)?[1] ?? ''), desc: _unesc(_de.firstMatch(body)?[1] ?? ''), start: s, end: e));
    }
    if (pos > 0) buf = buf.substring(pos.clamp(0, buf.length));
  }
  for (final l in out.values) { l.sort((x, y) => x.start.compareTo(y.start)); }
  return out;
}

Future<Map<String, List<Programme>>> parseXmltvFile(String path, Set<String> only, {Duration back = const Duration(days: 7), Duration ahead = const Duration(days: 3)}) {
  final now = DateTime.now(), from = now.subtract(back), to = now.add(ahead);
  return Isolate.run(() async {
    final f = File(path), head = await f.openRead(0, 2).expand((x) => x).toList();
    Stream<List<int>> s = f.openRead();
    if (head.length == 2 && head[0] == 0x1f && head[1] == 0x8b) s = s.transform(gzip.decoder);
    return parseXmltv(s, only: only, from: from, to: to);
  });
}
