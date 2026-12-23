import 'dart:io';
import 'package:flutter/material.dart';
import '../core/app_state.dart';
import '../core/library.dart';
import '../core/native.dart';
import '../core/session.dart';
import 'common.dart';
import 'launch.dart';

VodItem savedItem(Saved s) => VodItem(title: s.title, sub: s.rec ? 'Kayıt · ${dayName(DateTime.fromMillisecondsSinceEpoch(s.at))} ${hm(DateTime.fromMillisecondsSinceEpoch(s.at))}' : s.sub, url: '', image: s.image, cat: s.cat, saved: s,
    history: HistoryItem(key: s.rec ? 'rec:${s.id}' : s.key, id: s.itemId, name: s.title, image: s.image, seriesId: s.seriesId, sub: s.sub));

/// Indirilenler ve kayitlar.
class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key});
  Future<void> _menu(BuildContext c, AppState app, Saved s) async {
    final v = await showModalBottomSheet<String>(context: c, backgroundColor: kCard, builder: (d) { Widget t(String k, IconData i, String n, [Color? col]) => ListTile(autofocus: k == 'oynat', leading: Icon(i, color: col), title: Text(n, style: TextStyle(color: col)), onTap: () => Navigator.pop(d, k));
      return SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [t('oynat', Icons.play_arrow_rounded, 'Oynat'), t('tv', Icons.cast_rounded, 'Televizyona yansıt'), if (Platform.isAndroid) ...[t('harici', Icons.open_in_new, 'Harici oynatıcıda aç'), t('tasi', Icons.drive_file_move_outline, 'Telefonun Filmler klasörüne taşı')], if (isIOS) t('paylas', Icons.ios_share_rounded, 'Paylaş ya da başka uygulamada aç'), t('sil', Icons.delete_outline, 'Sil', const Color(0xFFFF8A80))])); });
    if (v == null || !c.mounted) return;
    switch (v) {
      case 'oynat': await playVod(c, [savedItem(s)]); case 'tv': await castThis(c, items: [savedItem(s)]); case 'harici': await openExternal(c, v: savedItem(s)); case 'paylas': await Native.share(app.library.file(s).path);
      case 'tasi': say(c, 'Taşınıyor…'); final ok = await app.downloads.export(s); if (c.mounted) say(c, ok ? 'Filmler > AZD IPTV klasörüne taşındı. Galeri\'de de görünür.' : 'Taşınamadı. Yer ya da depolama izni eksik olabilir.');
      case 'sil': final ok = await showDialog<bool>(context: c, builder: (d) => AlertDialog(title: const Text('Silinsin mi?'), content: Text('"${s.title}" cihazdan silinecek (${size(s.bytes)}).'), actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Sil'))])); if (ok == true) await app.library.remove(s);
    }
  }
  @override
  Widget build(BuildContext context) { final app = AppScope.of(context), l = app.library, d = app.downloads, r = app.recorder;
    return Scaffold(appBar: AppBar(title: const Text('İndirilenler ve kayıtlar')), body: SafeArea(child: ListenableBuilder(listenable: Listenable.merge([l, d, r]), builder: (context, _) {
      final jobs = [for (final j in d.jobs.values) if (!app.hidden(j.item)) j], recs = [for (final s in l.items) if (s.rec && s.id != r.item?.id && !app.hidden(s)) s], dls = [for (final s in l.items) if (!s.rec && !app.hidden(s)) s];
      Widget head(String t) => Padding(padding: const EdgeInsets.fromLTRB(16, 18, 16, 6), child: Text(t, style: const TextStyle(color: kAccent, fontWeight: FontWeight.w700)));
      Widget pic(Saved s) => ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 62, height: 62, child: NetImage(s.image, s.title, fit: s.rec ? BoxFit.contain : BoxFit.cover, cacheWidth: 62)));
      Widget item(Saved s, bool first) => Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Tap(autofocus: first, onTap: () => playVod(context, [savedItem(s)]), onLong: () => _menu(context, app, s), child: Padding(padding: const EdgeInsets.all(8), child: Row(children: [pic(s), const SizedBox(width: 14), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text([if (s.sub.isNotEmpty) s.sub, if (s.rec) '${dayName(DateTime.fromMillisecondsSinceEpoch(s.at))} ${hm(DateTime.fromMillisecondsSinceEpoch(s.at))}', if (s.secs > 0) dur(Duration(seconds: s.secs)), size(s.bytes)].join(' · '), style: const TextStyle(color: kMuted, fontSize: 12.5))])), IconButton(tooltip: 'Seçenekler', onPressed: () => _menu(context, app, s), icon: const Icon(Icons.more_vert))]))));
      Widget job(Job j) { final on = j.state == JobState.running, t = switch (j.state) { JobState.waiting => 'Sırada', JobState.running => ['%${(j.progress * 100).floor()}', if (j.size > 0) size(j.size), if (j.speed > 0) '${(j.speed * 8).toStringAsFixed(0)} Mbps'].join(' · '), JobState.paused => 'Duraklatıldı · %${(j.progress * 100).floor()}', JobState.failed => 'İndirilemedi. ${j.why ?? ''}' };
        return Padding(padding: const EdgeInsets.fromLTRB(16, 8, 8, 8), child: Row(children: [pic(j.item), const SizedBox(width: 14), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text([j.item.title, if (j.item.sub.isNotEmpty) j.item.sub].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)), const SizedBox(height: 6), LinearProgressIndicator(value: j.state == JobState.waiting ? null : j.progress, minHeight: 4, borderRadius: BorderRadius.circular(4), backgroundColor: Colors.white12), const SizedBox(height: 5), Text(j.why != null && j.state != JobState.failed ? '$t · ${j.why}' : t, style: TextStyle(color: j.state == JobState.failed ? kAccent : kMuted, fontSize: 12.5))])),
          IconButton(tooltip: on ? 'Duraklat' : 'Sürdür', onPressed: j.state == JobState.waiting ? null : () => on ? d.pause(j) : d.resume(j), icon: Icon(on ? Icons.pause_rounded : j.state == JobState.failed ? Icons.refresh_rounded : Icons.play_arrow_rounded)), IconButton(tooltip: 'Vazgeç', onPressed: () => d.cancel(j), icon: const Icon(Icons.close_rounded))])); }
      if (jobs.isEmpty && recs.isEmpty && dls.isEmpty && !r.on) return const EmptyNote(Icons.download_for_offline_outlined, 'Henüz bir şey yok', text: 'Film ve bölüm sayfalarındaki "İndir" ile internet olmadan izleyebilirsin. Canlı yayını kaydetmek için oynatıcıdaki kırmızı düğmeye dokun.');
      return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        if (r.on) ...[head('Kaydediliyor'), ListTile(leading: const Icon(Icons.fiber_manual_record, color: Color(0xFFFF4D4D)), title: Text(r.item!.title), subtitle: Text('${dur(DateTime.now().difference(r.began!))} · ${size(r.bytes)}${r.until == null ? '' : ' · ${hm(r.until!)} bitecek'}', style: const TextStyle(color: kMuted)), trailing: FilledButton(onPressed: r.stop, child: const Text('Durdur')))],
        if (jobs.isNotEmpty) ...[head('İndiriliyor'), for (final j in jobs) job(j)],
        if (dls.isNotEmpty) ...[head('İndirilenler'), for (final (i, s) in dls.indexed) item(s, i == 0)],
        if (recs.isNotEmpty) ...[head('Kayıtlar'), for (final (i, s) in recs.indexed) item(s, i == 0 && dls.isEmpty)],
        if (l.bytes > 0) Padding(padding: const EdgeInsets.fromLTRB(16, 18, 16, 0), child: Text('Toplam ${size(l.bytes)}.${isIOS ? ' Dosyalar uygulaması > iPhone\'umda > AZD IPTV klasöründe de görünür.' : ''}', style: const TextStyle(color: kMuted, fontSize: 12.5)))]);
    }))); }
}
