import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_state.dart';
import '../core/cast.dart';
import '../core/models.dart';
import '../core/native.dart';
import '../core/session.dart';
import 'cast.dart';
import 'common.dart';
import 'player.dart';

void say(BuildContext c, String t) { final m = ScaffoldMessenger.maybeOf(c); m?..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(t))); }
void _push(BuildContext c, Widget w, bool replace) { final r = MaterialPageRoute<void>(builder: (_) => w); replace ? Navigator.pushReplacement(c, r) : Navigator.push(c, r); }

/// Her "oynat" buradan gecer: yansitma acikken televizyonda, tercih edildiyse harici oynaticida, yoksa uygulamada acar.
Future<void> playLive(BuildContext c, List<LiveChannel> l, int i) async {
  final app = AppScope.read(c);
  if (app.cast.state == CastState.connected) { app.casting.play(channels: l, index: i); return _push(c, const CastScreen(), false); }
  if (app.external && await openExternal(c, ch: l[i])) { app.remember(HistoryItem(key: l[i].key, id: l[i].id, name: l[i].name, image: l[i].logo, at: DateTime.now().millisecondsSinceEpoch)); return; }
  if (c.mounted) await Navigator.push(c, MaterialPageRoute(builder: (_) => PlayerScreen.live(l, i)));
}
Future<void> playVod(BuildContext c, List<VodItem> l, [int i = 0]) async {
  final app = AppScope.read(c);
  if (app.cast.state == CastState.connected) { app.casting.play(items: l, index: i); return _push(c, const CastScreen(), false); }
  if (app.external && await openExternal(c, v: l[i])) return;
  if (c.mounted) await Navigator.push(c, MaterialPageRoute(builder: (_) => PlayerScreen.vod(l, index: i)));
}

/// Cihaz sectirir ve yansitmayi baslatir. Baslatilirsa true.
Future<bool> castThis(BuildContext c, {List<LiveChannel>? channels, List<VodItem>? items, int index = 0, int? start, bool replace = false, Future<void> Function()? before}) async {
  final app = AppScope.read(c);
  if (app.cast.state != CastState.connected && await pickCast(c) != true) return false;
  await before?.call(); if (!c.mounted) return false;
  app.casting.play(channels: channels, items: items, index: index, start: start); _push(c, const CastScreen(), replace); return true;
}

Future<bool> openExternal(BuildContext c, {LiveChannel? ch, VodItem? v}) async {
  final app = AppScope.read(c), s = v?.saved, url = ch != null ? app.source!.liveUrl(ch, hls: app.hls) : v!.url, title = ch?.name ?? [v!.title, if (v.sub.isNotEmpty) v.sub].join(' · ');
  if (app.vpn.enabled && s == null) {
    final ok = await showDialog<bool>(context: c, builder: (d) => AlertDialog(title: const Text('VPN dışına çıkılacak'), content: const Text('Uygulama içi VPN yalnızca AZD IPTV\'yi kapsar. Harici oynatıcı yayını VPN\'siz, kendi internet adresinle açar.'), actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Yine de aç'))]));
    if (ok != true || !c.mounted) return false;
  }
  if (isIOS) {
    if (s != null) { await Native.share(app.library.file(s).path); return true; }
    final l = [for (final p in iosPlayers) if (await Native.canOpen(p.$2)) p]; if (!c.mounted) return false;
    if (l.isEmpty) { final go = await showDialog<bool>(context: c, builder: (d) => AlertDialog(title: const Text('Harici oynatıcı yok'), content: const Text('VLC, Infuse, nPlayer ya da Outplayer yüklü olmalı. VLC ücretsizdir.'), actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Kapat')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('App Store\'da VLC'))])); if (go == true) await Native.open('itms-apps://apps.apple.com/app/id650377962'); return false; }
    final p = l.length == 1 ? l.first : await showModalBottomSheet<(String, String, String Function(String))>(context: c, backgroundColor: kCard, builder: (d) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final x in l) ListTile(leading: const Icon(Icons.open_in_new), title: Text(x.$1), onTap: () => Navigator.pop(d, x))])));
    if (p == null) return false; await app.apple.stop(); return Native.open(p.$3(url));
  }
  final ok = s != null ? await Native.androidExternalFile(app.library.file(s).path, title) : await Native.androidExternal(url, title, app.headers(ch), v == null ? 0 : resumeAt(app, v) * 1000);
  if (!ok && c.mounted) say(c, Platform.isAndroid ? 'Uygun oynatıcı bulunamadı. VLC ya da MX Player kur.' : 'Harici oynatıcı bu cihazda desteklenmiyor.');
  return ok;
}

/// Film/bolum indirme dugmesinin davranisi: basla, durumu goster, tamamlandiysa bildir.
Future<void> download(BuildContext c, {required String url, required String key, required String title, String sub = '', String image = '', String itemId = '', String seriesId = '', String cat = '', required String ext}) async {
  final app = AppScope.read(c), d = app.downloads;
  if (app.library.forKey(key) != null) return say(c, 'Zaten indirilmiş. "İndirilenler ve kayıtlar"da bulabilirsin.');
  if (d.forKey(key) != null) return say(c, 'Zaten indiriliyor.');
  if (ext == 'm3u8') return say(c, 'Bu video parça parça yayınlanıyor (HLS), indirilemiyor.');
  final ok = await d.add(url: url, headers: app.headers(), title: title, sub: sub, image: image, key: key, itemId: itemId, seriesId: seriesId, cat: cat, ext: ext);
  if (c.mounted) say(c, ok ? 'İndirme başladı.' : 'İndirme başlatılamadı.');
}
String size(num b) => b >= 1 << 30 ? '${(b / (1 << 30)).toStringAsFixed(1).replaceAll('.', ',')} GB' : b >= 1 << 20 ? '${(b / (1 << 20)).round()} MB' : '${(b / 1024).round()} KB';
Future<void> copy(BuildContext c, String t, String msg) async { await Clipboard.setData(ClipboardData(text: t)); if (c.mounted) say(c, msg); }
