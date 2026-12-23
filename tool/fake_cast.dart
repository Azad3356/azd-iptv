// Sinama icin sahte Chromecast: Cast v2 konusur, medyayi gercek cihaz gibi (CORS denetimiyle) indirir.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:azd_iptv/core/cast.dart';

class FakeCast {
  final SecureServerSocket _s; final log = <Map>[]; final body = BytesBuilder(); String playerState = 'IDLE', problem = ''; Map? media; double pos = 0, volume = .5; bool launched = false; final _c = <SecureSocket>{}; int pings = 0; String? contentType;
  FakeCast._(this._s) { _s.listen(_client); }
  int get port => _s.port;
  static Future<FakeCast> start([int port = 0]) async {
    final d = await Directory.systemTemp.createTemp('cast'); // anahtar her seferinde yeniden uretilir, depoya girmez
    final r = await Process.run('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', '-subj', '/CN=sahte-cast', '-keyout', '${d.path}/k.pem', '-out', '${d.path}/c.pem']);
    if (r.exitCode != 0) throw StateError('openssl: ${r.stderr}');
    final x = SecurityContext()..useCertificateChain('${d.path}/c.pem')..usePrivateKey('${d.path}/k.pem'); final s = await SecureServerSocket.bind(InternetAddress.anyIPv4, port, x); await d.delete(recursive: true); return FakeCast._(s);
  }
  Future<void> stop() async { for (final c in _c.toList()) { c.destroy(); } await _s.close(); }
  void _client(SecureSocket s) {
    _c.add(s); var b = Uint8List(0);
    s.listen((x) { b = Uint8List.fromList([...b, ...x]); while (b.length >= 4) { final n = ByteData.sublistView(b, 0, 4).getUint32(0); if (b.length < n + 4) break; final (src, ns, t) = CastWire.decode(Uint8List.sublistView(b, 4, 4 + n)); b = Uint8List.fromList(b.sublist(4 + n)); _msg(s, src, ns, jsonDecode(t) as Map); } }, onDone: () => _c.remove(s), onError: (_) => _c.remove(s));
  }
  void _msg(SecureSocket s, String to, String ns, Map m) {
    void send(Map r, [String from = 'receiver-0', String? n]) => s.add(CastWire.encode(from, to, n ?? ns, jsonEncode(r)));
    Map recv() => {'type': 'RECEIVER_STATUS', 'requestId': m['requestId'] ?? 0, 'status': {'volume': {'level': volume, 'muted': false}, if (launched) 'applications': [{'appId': 'CC1AD845', 'sessionId': 'oturum', 'transportId': 'web-5'}]}};
    void med([Map x = const {}]) => send({'type': 'MEDIA_STATUS', 'requestId': m['requestId'] ?? 0, 'status': [{'mediaSessionId': 1, 'playerState': playerState, 'currentTime': pos, if (media != null) 'media': {'contentId': media!['contentId'], 'duration': media!['streamType'] == 'LIVE' ? -1 : 634.5}, ...x}]}, 'web-5', 'urn:x-cast:com.google.cast.media');
    if (m['type'] == 'PING') { pings++; send({'type': 'PONG'}); return; } if (m['type'] != 'CONNECT') log.add(m);
    switch (m['type']) {
      case 'LAUNCH': launched = true; send(recv()); case 'STOP' when ns.endsWith('receiver'): launched = false; playerState = 'IDLE'; send(recv()); case 'SET_VOLUME': volume = ((m['volume'] as Map)['level'] as num).toDouble(); send(recv());
      case 'LOAD': media = m['media'] as Map; pos = (m['currentTime'] as num? ?? 0).toDouble(); _fetch('${media!['contentId']}').then((_) { playerState = 'PLAYING'; med(); }, onError: (Object e) { problem = '$e'; send({'type': 'LOAD_FAILED', 'requestId': m['requestId']}, 'web-5'); });
      case 'PLAY': playerState = 'PLAYING'; med(); case 'PAUSE': playerState = 'PAUSED'; med(); case 'SEEK': pos = (m['currentTime'] as num).toDouble(); med();
    }
  }
  void finish() { for (final s in _c) { s.add(CastWire.encode('web-5', '*', 'urn:x-cast:com.google.cast.media', jsonEncode({'type': 'MEDIA_STATUS', 'requestId': 0, 'status': [{'mediaSessionId': 1, 'playerState': 'IDLE', 'idleReason': 'FINISHED'}]}))); } }
  Future<void> _fetch(String url) async {
    body.clear(); final hls = '${media!['contentType']}'.contains('mpegURL');
    Future<List<int>> get(Uri u, {bool cors = true, int cap = 1 << 30}) async { final c = HttpClient(), q = await c.getUrl(u); q.headers..set('Origin', 'https://www.gstatic.com')..set('User-Agent', 'Mozilla/5.0 CrKey/1.56'); final r = await q.close(); contentType = r.headers.value('content-type'); if (r.statusCode >= 400) throw 'HTTP ${r.statusCode} $u'; if (cors && r.headers.value('access-control-allow-origin') != '*') throw 'CORS yok: $u'; final o = <int>[]; await for (final b in r) { o.addAll(b); if (o.length > cap) break; } c.close(force: true); return o; }
    var u = Uri.parse(url); if (!hls) { body.add(await get(u, cors: false, cap: 200000)); return; }
    final done = <String>{}; var t = utf8.decode(await get(u)); if (t.contains('#EXT-X-STREAM-INF')) { u = u.resolve(t.split('\n').lastWhere((l) => l.trim().isNotEmpty && !l.startsWith('#')).trim()); t = utf8.decode(await get(u)); }
    for (var k = 0; k < 2; k++) { for (final l in t.split('\n')) { if (l.trim().isEmpty || l.startsWith('#') || !done.add(l)) continue; body.add(await get(u.resolve(l.trim()))); } if (k == 0 && media!['streamType'] == 'LIVE') { await Future.delayed(const Duration(seconds: 3)); t = utf8.decode(await get(u)); } }
    if (done.isEmpty) throw 'bos liste';
  }
}
