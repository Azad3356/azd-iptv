import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'app_state.dart';
import 'cast.dart';
import 'library.dart';
import 'models.dart';
import 'native.dart';
import 'relay.dart';

class VodItem {
  final String title, sub, url, image, cat;
  final HistoryItem? history; // null: gecmise yazma (arsiv, kayit)
  final Saved? saved; // cihazdaki dosya
  const VodItem({required this.title, this.sub = '', required this.url, this.history, this.image = '', this.cat = '', this.saved});
  String get ext { if (saved != null) return saved!.ext; final s = Uri.tryParse(url)?.path.split('/').last ?? '', i = s.lastIndexOf('.'); return i < 0 ? '' : s.substring(i + 1).toLowerCase(); }
}
/// Apple oynaticisinin acabildigi dosya turleri.
bool appleExt(String e) => const {'mp4', 'm4v', 'mov', 'm3u8', 'ts'}.contains(e);
String hlsOf(String url) { final u = Uri.parse(url); return u.path.toLowerCase().endsWith('.ts') ? u.replace(path: '${u.path.substring(0, u.path.length - 3)}.m3u8').toString() : url; }
int resumeAt(AppState app, VodItem v) { final h = v.history == null ? null : app.historyOf(v.history!.key); return h != null && !h.finished && h.pos > 15 ? h.pos - 3 : 0; }

/// Baska bir ekranda (Chromecast, Apple oynaticisi) acilacak adresi hazirlar. (adres, tur, canli mi)
Future<(String, String, bool)> outsideUrl(AppState app, {LiveChannel? ch, VodItem? v, required String host}) async {
  await app.relay.ensure(); const hls = 'application/x-mpegURL';
  if (ch != null) {
    final h = await app.hub(ch); final end = DateTime.now().add(const Duration(seconds: 30));
    while (h.segs.length < 2 && !h.closed && DateTime.now().isBefore(end)) { await Future.delayed(const Duration(milliseconds: 100)); }
    if (h.segs.isNotEmpty && !h.closed) return (app.relay.hubUrl(h, hls: true, host: host), hls, true);
    h.release(); final u = app.source!.liveUrl(ch, hls: true); // bolunemeyen (fMP4/sifreli) HLS: oldugu gibi aktar
    if (h.error != null && Uri.parse(u).path.endsWith('.m3u8') && h.cutter.videoType == 0 && h.fails < 10) return (app.relay.passUrl(Src(u, app.headers(ch)), 'm3u8', host: host), hls, true);
    throw const CastException('Yayın sunucudan alınamadı.');
  }
  final s = v!.saved; if (s != null) { final f = app.library.file(s); return s.rec ? (app.relay.fileUrl(f, hls: true, host: host), hls, false) : (app.relay.fileUrl(f, host: host), Relay.mime(s.ext), false); }
  final e = v.ext; if (e == 'ts' || e == 'm3u8') return (app.relay.passUrl(Src(hlsOf(v.url), app.headers()), 'm3u8', host: host), hls, false);
  return (app.needsRelay() ? app.relay.passUrl(Src(v.url, app.headers()), e.isEmpty ? 'mp4' : e, host: host) : v.url, Relay.mime(e), false);
}

/// Chromecast'te ne oynadigini tutar; ekran kapansa da surer.
class CastSession extends ChangeNotifier {
  final AppState app; CastSession(this.app) { app.cast.onFinished = _next; app.cast.addListener(_cast); }
  List<LiveChannel>? channels; List<VodItem>? items; int index = 0, _gen = 0; String? error; bool loading = false; LiveHub? _hub; Timer? _t;
  bool get live => channels != null; bool get active => channels != null || items != null; int get count => channels?.length ?? items?.length ?? 0;
  LiveChannel get ch => channels![index]; VodItem get item => items![index];
  String get title => live ? ch.name : item.title; String get sub => live ? 'Canlı yayın' : item.sub; String get image => live ? ch.logo : item.image;

  Future<void> play({List<LiveChannel>? channels, List<VodItem>? items, int index = 0, int? start}) async {
    final g = ++_gen; _save(); this.channels = channels; this.items = items; this.index = index; error = null; loading = true; notifyListeners(); final old = _hub; _hub = null;
    try {
      await app.apple.stop(); if (g != _gen) return;
      final d = app.cast.device; if (d == null || app.cast.state != CastState.connected) throw const CastException('Chromecast bağlantısı yok.');
      final host = d.host == '127.0.0.1' ? d.host : await Relay.lanIp(); if (host == null) throw const CastException('Telefon Wi-Fi ağında görünmüyor. Televizyonla aynı ağa bağlan.');
      if (old != null && (channels == null || app.hubKey(channels[index]) != old.key)) old.release();
      final (url, type, l) = await outsideUrl(app, ch: channels?[index], v: items?[index], host: host); if (g != _gen) return;
      final own = Uri.parse(url).host == host; app.relay.lan = own; if (l) _hub = app.relay.active(app.hubKey(ch));
      unawaited(Native.keepAlive(own ? 'Yansıtılıyor: $title' : null, tag: 'cast'));
      if (live) app.remember(HistoryItem(key: ch.key, id: ch.id, name: ch.name, image: ch.logo, at: DateTime.now().millisecondsSinceEpoch));
      await app.cast.load(CastMedia(url: url, type: type, title: title, sub: sub, image: image, live: l, start: live ? 0 : (start ?? resumeAt(app, item)).toDouble())); if (g != _gen) return;
      _t?.cancel(); _t = Timer.periodic(const Duration(seconds: 10), (_) => _save());
    } catch (e) { if (g != _gen) return; error = e is CastException ? e.message : 'Yansıtılamadı.'; }
    loading = false; notifyListeners();
  }
  void _cast() { if (active && app.cast.state == CastState.off && !loading) { error = app.cast.error ?? error; _end(); } notifyListeners(); }
  void _save({bool done = false}) { if (live || items == null || loading) return; final h = item.history, d = app.cast.duration.round(), p = app.cast.position.round(); if (h != null && d > 30 && (p > 15 || done)) app.remember(h.at_(done ? d : p, d), notify: done); }
  void _next() { if (live || items == null) return; _save(done: true); if (app.autoNext && index + 1 < count) { play(items: items, index: index + 1); } else { stop(); } }
  void go(int d) { if (count > 1) play(channels: channels, items: items, index: (index + d) % count); }
  void _end() { _t?.cancel(); _hub?.release(); _hub = null; app.relay.lan = false; unawaited(Native.keepAlive(null, tag: 'cast')); }
  /// Yansitmayi bitirir; son konumu (sn) dondurur.
  Future<int> stop() async { _gen++; final p = app.cast.position.round(); _save(); _end(); channels = null; items = null; error = null; loading = false; notifyListeners(); await app.cast.disconnect(); return p; }
}

/// iPhone/iPad: sistem oynaticisi (AirPlay dugmesi ve kucuk pencere onda bulunur).
class AppleSession {
  final AppState app; AppleSession(this.app) { Native.onApple = _event; }
  LiveHub? _hub; HistoryItem? _h; bool on = false; void Function()? onPip; void Function(int pos, String? error)? onClosed;
  /// Baska bir sey oynatilacaksa kucuk pencereyi kapatir: iki ses birden cikmasin, tek baglantili abonelikte yenisi reddedilmesin.
  Future<void> stop() async { if (!on) return; onClosed = null; onPip = null; _h = null; final h = _hub; _end(); await Native.appleStop(); if (h != null) await Future.delayed(const Duration(milliseconds: 300)); }
  Future<void> open({LiveChannel? ch, VodItem? v, int start = 0}) async {
    final p = onPip, c = onClosed; await stop(); onPip = p; onClosed = c;
    if (v != null && !appleExt(v.ext) && v.ext.isNotEmpty) throw CastException('${v.ext.toUpperCase()} dosyaları Apple oynatıcısında açılmıyor. AirPlay için Denetim Merkezi\'ndeki Ekran Yansıtma\'yı kullanabilirsin.');
    // AirPlay alicisi adresi kendisi acar: 127.0.0.1 ona ulasmaz, telefonun ag adresi gerekir.
    final host = await Relay.lanIp() ?? '127.0.0.1'; final (url, _, live) = await outsideUrl(app, ch: ch, v: v, host: host); app.relay.lan = Uri.parse(url).host == host; if (ch != null) _hub = app.relay.active(app.hubKey(ch)); _h = v?.history;
    on = await Native.applePlay(url: url, title: ch?.name ?? v!.title, sub: v?.sub ?? '', start: start.toDouble(), live: live); if (!on) { _end(); throw const CastException('Sistem oynatıcısı açılamadı.'); }
    unawaited(Native.keepAlive('oynatici', tag: 'apple'));
  }
  void _end() { on = false; _hub?.release(); _hub = null; if (!app.casting.active) app.relay.lan = false; unawaited(Native.keepAlive(null, tag: 'apple')); }
  void _event(Map m) {
    final pos = (m['konum'] as num? ?? 0).round(), d = (m['sure'] as num? ?? 0).round(), h = _h;
    if (h != null && d > 30 && pos > 15) app.remember(h.at_(pos, d));
    if (m['olay'] == 'pip') { onPip?.call(); return; } if (m['olay'] == 'konum') return;
    _end(); _h = null; onClosed?.call(pos, m['olay'] == 'hata' ? 'Apple oynatıcısı bu yayını açamadı. Görüntü ya da ses biçimi desteklenmiyor olabilir.' : null); onClosed = null; onPip = null;
  }
}
final bool isIOS = Platform.isIOS;
