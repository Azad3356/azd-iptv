import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';

class CastDevice {
  final String id, name, model, host; final int port; final bool video;
  const CastDevice({required this.id, required this.name, this.model = '', required this.host, this.port = 8009, this.video = true});
}
class CastMedia {
  final String url, type, title, sub, image; final bool live; final double start;
  const CastMedia({required this.url, required this.type, required this.title, this.sub = '', this.image = '', this.live = false, this.start = 0});
}

/// Google Cast v2: 8009 numarali porttan TLS, 4 bayt uzunluk + protobuf zarfi icinde JSON.
class CastWire {
  static void _v(BytesBuilder b, int n) { while (n > 127) { b.addByte(n & 127 | 128); n >>= 7; } b.addByte(n); }
  static void _s(BytesBuilder b, int f, String s) { final u = utf8.encode(s); _v(b, f << 3 | 2); _v(b, u.length); b.add(u); }
  static Uint8List encode(String src, String dst, String ns, String json) {
    final b = BytesBuilder(); b.add(const [8, 0]); _s(b, 2, src); _s(b, 3, dst); _s(b, 4, ns); b.add(const [40, 0]); _s(b, 6, json);
    final m = b.takeBytes(); return (BytesBuilder()..add((ByteData(4)..setUint32(0, m.length)).buffer.asUint8List())..add(m)).takeBytes();
  }
  /// (gonderen, ad alani, icerik) — bilinmeyen alanlar atlanir.
  static (String, String, String) decode(Uint8List m) {
    var i = 0; final f = <int, String>{};
    int v() { var r = 0, s = 0; while (true) { final x = m[i++]; r |= (x & 127) << s; if (x < 128) return r; s += 7; } }
    while (i < m.length) { final t = v(); switch (t & 7) { case 0: v(); case 1: i += 8; case 5: i += 4; case 2: final n = v(); if (t >> 3 != 7) f[t >> 3] = utf8.decode(Uint8List.sublistView(m, i, i + n), allowMalformed: true); i += n; default: throw const FormatException('protobuf'); } }
    return (f[2] ?? '', f[4] ?? '', f[6] ?? '');
  }
}

enum CastState { off, connecting, connected }

class Cast extends ChangeNotifier {
  static const _conn = 'urn:x-cast:com.google.cast.tp.connection', _beat = 'urn:x-cast:com.google.cast.tp.heartbeat', _recv = 'urn:x-cast:com.google.cast.receiver', _med = 'urn:x-cast:com.google.cast.media', _app = 'CC1AD845'; // Google'in varsayilan alicisi
  CastState state = CastState.off; CastDevice? device; CastMedia? media; String? error;
  bool playing = false, buffering = false; double duration = 0, volume = 1; bool idle = true;
  double _pos = 0; DateTime _posAt = DateTime.now();
  SecureSocket? _s; Timer? _ping; DateTime _heard = DateTime.now(); Uint8List _in = Uint8List(0);
  String? _tid, _sid; int _msid = -1, _rid = 1; final _wait = <int, Completer<Map>>{}; Completer<void>? _ready;
  VoidCallback? onFinished;

  double get position { if (!playing || buffering) return _pos; final p = _pos + DateTime.now().difference(_posAt).inMilliseconds / 1000; return duration > 0 && p > duration ? duration : p; }

  // ---- cihaz bulma
  final devices = <String, CastDevice>{}; BonsoirDiscovery? _d; bool searching = false; String? searchError;
  Future<void> search() async {
    if (_d != null) return; searching = true; searchError = null; notifyListeners();
    try {
      final d = _d = BonsoirDiscovery(type: '_googlecast._tcp'); await d.initialize();
      d.eventStream!.listen((e) {
        if (e is BonsoirDiscoveryServiceFoundEvent) { e.service.resolve(d.serviceResolver); return; }
        if (e is BonsoirDiscoveryServiceLostEvent) { devices.remove(e.service.name); notifyListeners(); return; }
        final s = e is BonsoirDiscoveryServiceResolvedEvent ? e.service : e is BonsoirDiscoveryServiceUpdatedEvent ? e.service : null; if (s == null) return;
        final ip = s.hostAddresses.where((a) => InternetAddress.tryParse(a)?.type == InternetAddressType.IPv4).firstOrNull ?? s.hostAddresses.firstOrNull; if (ip == null) return;
        final a = s.attributes, ca = int.tryParse(a['ca'] ?? ''); // ca bit 0: goruntu destegi (hoparlorleri ayirir)
        devices[s.name] = CastDevice(id: a['id'] ?? s.name, name: a['fn'] ?? s.name, model: a['md'] ?? '', host: ip, port: s.port, video: ca == null || ca & 1 == 1); notifyListeners();
      });
      await d.start();
    } catch (_) { _d = null; searching = false; searchError = 'Cihaz araması başlatılamadı. IP adresiyle ekleyebilirsin.'; notifyListeners(); }
  }
  Future<void> stopSearch() async { final d = _d; _d = null; searching = false; try { await d?.stop(); } catch (_) {} }

  // ---- baglanti
  Future<void> connect(CastDevice d) async {
    await disconnect(); device = d; state = CastState.connecting; error = null; notifyListeners();
    try {
      // Cast cihazlari kendinden imzali sertifika kullanir; protokol geregi dogrulanamaz.
      final s = _s = await SecureSocket.connect(d.host, d.port, onBadCertificate: (_) => true, timeout: const Duration(seconds: 7));
      _in = Uint8List(0); _heard = DateTime.now();
      s.listen((b) { if (_s == s) _data(b); }, onError: (_) { if (_s == s) _lost(); }, onDone: () { if (_s == s) _lost(); }, cancelOnError: true);
      _send('receiver-0', _conn, {'type': 'CONNECT', 'origin': {}});
      _ping = Timer.periodic(const Duration(seconds: 5), (_) { if (DateTime.now().difference(_heard).inSeconds > 18) { _lost(); } else { _send('receiver-0', _beat, {'type': 'PING'}); } });
      _ready = Completer<void>(); await _ask('receiver-0', _recv, {'type': 'LAUNCH', 'appId': _app}, secs: 15).then((r) { if (r['type'] == 'LAUNCH_ERROR') throw const SocketException('launch'); });
      await _ready!.future.timeout(const Duration(seconds: 15)); state = CastState.connected; notifyListeners();
    } catch (_) { _drop(); error = '${d.name} cihazına bağlanılamadı. İkisi de aynı Wi-Fi ağında olmalı.'; state = CastState.off; notifyListeners(); throw CastException(error!); }
  }
  void _lost() { final n = device?.name; _drop(); state = CastState.off; idle = true; error = '${n ?? 'Cihaz'} ile bağlantı koptu.'; notifyListeners(); }
  void _drop() { _ping?.cancel(); final s = _s; _s = null; s?.destroy(); _tid = _sid = null; _msid = -1; for (final c in _wait.values) { if (!c.isCompleted) c.completeError(const SocketException('kapandi')); } _wait.clear(); playing = buffering = false; }
  /// Televizyondaki oynatmayi da durdurup baglantiyi keser.
  Future<void> disconnect() async {
    if (_s != null) { if (_sid != null) { try { await _ask('receiver-0', _recv, {'type': 'STOP', 'sessionId': _sid}, secs: 2); } catch (_) {} } _drop(); }
    state = CastState.off; device = null; media = null; idle = true; error = null; notifyListeners();
  }

  void _send(String to, String ns, Map m) { try { _s?.add(CastWire.encode('azd-1', to, ns, jsonEncode(m))); } catch (_) { _lost(); } }
  Future<Map> _ask(String to, String ns, Map m, {int secs = 10}) { final id = _rid++, c = _wait[id] = Completer<Map>(); _send(to, ns, {...m, 'requestId': id}); return c.future.timeout(Duration(seconds: secs), onTimeout: () { _wait.remove(id); throw TimeoutException('cast'); }); }

  void _data(Uint8List b) {
    _heard = DateTime.now(); _in = _in.isEmpty ? b : (Uint8List(_in.length + b.length)..setAll(0, _in)..setAll(_in.length, b)); var i = 0;
    while (_in.length - i >= 4) { final n = ByteData.sublistView(_in, i, i + 4).getUint32(0); if (n > 1 << 20) { _lost(); return; } if (_in.length - i - 4 < n) break; final m = Uint8List.sublistView(_in, i + 4, i + 4 + n); i += 4 + n; try { _msg(CastWire.decode(m)); } catch (_) {} if (_s == null) return; }
    _in = Uint8List.fromList(Uint8List.sublistView(_in, i));
  }
  void _msg((String, String, String) m) {
    final (from, ns, txt) = m; final j = jsonDecode(txt) as Map, type = j['type'];
    if (ns == _beat) { if (type == 'PING') _send(from, _beat, {'type': 'PONG'}); return; }
    if (ns == _conn) { if (type == 'CLOSE' && from == _tid) _lost(); return; }
    if (ns == _recv && type == 'RECEIVER_STATUS') {
      final st = j['status'] as Map? ?? {}; volume = ((st['volume'] as Map?)?['level'] as num?)?.toDouble() ?? volume;
      final a = [for (final x in st['applications'] as List? ?? const []) x as Map].where((x) => x['appId'] == _app).firstOrNull;
      if (a != null && a['transportId'] != _tid) { _tid = a['transportId'] as String; _sid = a['sessionId'] as String?; _send(_tid!, _conn, {'type': 'CONNECT', 'origin': {}}); if (!(_ready?.isCompleted ?? true)) _ready!.complete(); }
      else if (a == null && _tid != null && state == CastState.connected) { _lost(); error = 'Televizyonda oynatma kapatıldı.'; }
      notifyListeners();
    }
    if (ns == _med && type == 'MEDIA_STATUS') {
      final s = (j['status'] as List?)?.firstOrNull as Map?;
      if (s != null) {
        _msid = (s['mediaSessionId'] as num?)?.toInt() ?? _msid; final ps = s['playerState']; playing = ps == 'PLAYING' || ps == 'BUFFERING'; buffering = ps == 'BUFFERING' || ps == 'LOADING';
        if (s['currentTime'] is num) { _pos = (s['currentTime'] as num).toDouble(); _posAt = DateTime.now(); }
        final d = (s['media'] as Map?)?['duration']; if (d is num && d > 0) duration = d.toDouble();
        final was = idle; idle = ps == 'IDLE'; notifyListeners();
        if (idle && !was) { if (s['idleReason'] == 'FINISHED') { onFinished?.call(); } else if (s['idleReason'] == 'ERROR') { error = _bad; notifyListeners(); } }
      }
    }
    final id = (j['requestId'] as num?)?.toInt() ?? 0; final c = _wait.remove(id); if (c != null && !c.isCompleted) c.complete(j);
  }
  String get _bad => 'Televizyon bu yayını oynatamadı. Görüntü ya da ses biçimi (ör. MKV, HEVC, MP2 ses) desteklenmiyor olabilir.';

  // ---- oynatma
  Future<void> load(CastMedia m) async {
    if (_tid == null) throw const CastException('Önce bir cihaza bağlan.');
    media = m; error = null; duration = 0; _pos = m.start; _posAt = DateTime.now(); idle = true; buffering = true; notifyListeners(); final hls = m.type.contains('mpegURL');
    try {
      final r = await _ask(_tid!, _med, {'type': 'LOAD', 'autoplay': true, 'currentTime': m.live ? null : m.start, 'media': {'contentId': m.url, 'contentUrl': m.url, 'contentType': m.type, 'streamType': m.live ? 'LIVE' : 'BUFFERED', if (hls) 'hlsSegmentFormat': 'ts', if (hls) 'hlsVideoSegmentFormat': 'mpeg2_ts',
        'metadata': {'metadataType': 0, 'title': m.title, 'subtitle': m.sub, if (m.image.startsWith('http')) 'images': [{'url': m.image}]}}}, secs: 40);
      if (r['type'] != 'MEDIA_STATUS') throw CastException(_bad);
    } catch (e) { buffering = false; error = e is CastException ? e.message : _bad; notifyListeners(); throw CastException(error!); }
  }
  void _cmd(String t, [Map m = const {}]) { if (_tid != null && _msid >= 0) _send(_tid!, _med, {'type': t, 'mediaSessionId': _msid, 'requestId': _rid++, ...m}); }
  void toggle() { playing ? _cmd('PAUSE') : _cmd('PLAY'); }
  void seek(double s) { final t = s.clamp(0.0, duration > 0 ? duration : double.infinity).toDouble(); _pos = t; _posAt = DateTime.now(); _cmd('SEEK', {'currentTime': t, 'resumeState': 'PLAYBACK_START'}); notifyListeners(); }
  void setVolume(double v) { volume = v.clamp(0.0, 1.0); _send('receiver-0', _recv, {'type': 'SET_VOLUME', 'requestId': _rid++, 'volume': {'level': volume}}); notifyListeners(); }
}
class CastException implements Exception { final String message; const CastException(this.message); @override String toString() => message; }
