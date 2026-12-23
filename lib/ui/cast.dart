import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/cast.dart';
import 'common.dart';
import 'player.dart';

/// Cihaz listesi. Baglaninca true doner. [airplay] verilirse (iPhone) en ustte AirPlay secenegi cikar.
Future<bool?> pickCast(BuildContext context, {VoidCallback? airplay}) => showModalBottomSheet<bool>(context: context, backgroundColor: kCard, isScrollControlled: true, builder: (_) => _Pick(airplay));

class _Pick extends StatefulWidget { final VoidCallback? airplay; const _Pick(this.airplay); @override State<_Pick> createState() => _PickState(); }
class _PickState extends State<_Pick> {
  late final Cast cast = AppScope.read(context).cast; String? err; String? busy; bool late_ = false; Timer? _t;
  @override void initState() { super.initState(); WidgetsBinding.instance.addPostFrameCallback((_) => cast.search()); _t = Timer(const Duration(seconds: 7), () { if (mounted) setState(() => late_ = true); }); }
  @override void dispose() { _t?.cancel(); cast.stopSearch(); super.dispose(); }
  Future<void> _go(CastDevice d) async { setState(() { busy = d.id; err = null; }); try { await cast.connect(d); if (mounted) Navigator.pop(context, true); } catch (e) { if (mounted) setState(() { busy = null; err = '$e'; }); } }
  Future<void> _ip() async {
    final c = TextEditingController(); final v = await showDialog<String>(context: context, builder: (d) => AlertDialog(title: const Text('IP adresiyle bağlan'), content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Chromecast IP adresi', hintText: '192.168.1.20', helperText: 'Google Home uygulamasında cihaz bilgilerinde yazar.'), onSubmitted: (x) => Navigator.pop(d, x)),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Vazgeç')), FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Bağlan'))]));
    final p = (v ?? '').trim().split(':'); if (p.first.isEmpty || !mounted) return; await _go(CastDevice(id: 'ip', name: p.first, host: p.first, port: p.length > 1 ? int.tryParse(p[1]) ?? 8009 : 8009));
  }
  @override
  Widget build(BuildContext context) => SafeArea(child: ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85), child: ListenableBuilder(listenable: cast, builder: (context, _) {
        final l = cast.devices.values.where((d) => d.video).toList()..sort((a, b) => a.name.compareTo(b.name));
        return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(10, 14, 10, 14), children: [
          Padding(padding: const EdgeInsets.fromLTRB(10, 0, 10, 8), child: Row(children: [const Expanded(child: Text('Televizyona yansıt', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17))), if (cast.searching && !late_) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))])),
          if (widget.airplay != null) ListTile(leading: const Icon(Icons.airplay_rounded), title: const Text('AirPlay'), subtitle: const Text('Apple TV ve AirPlay destekli televizyonlar', style: TextStyle(color: kMuted)), onTap: () { Navigator.pop(context, false); widget.airplay!(); }),
          for (final (i, d) in l.indexed) ListTile(autofocus: i == 0, leading: Icon(busy == d.id ? Icons.cast_connected_rounded : Icons.cast_rounded), title: Text(d.name), subtitle: Text(busy == d.id ? 'Bağlanıyor…' : d.model.isEmpty ? d.host : d.model, style: const TextStyle(color: kMuted)), enabled: busy == null, onTap: () => _go(d)),
          if (l.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(cast.searchError ?? (late_ ? 'Chromecast bulunamadı. Telefon ve televizyon aynı Wi-Fi ağında olmalı; iPhone\'da Ayarlar > Gizlilik > Yerel Ağ iznini de denetle.' : 'Aynı ağdaki Chromecast ve Google TV cihazları aranıyor…'), style: const TextStyle(color: kMuted, height: 1.4))),
          if (err != null) Padding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 4), child: Text(err!, style: const TextStyle(color: kAccent))),
          if (busy == 'ip') const ListTile(leading: Icon(Icons.cast_connected_rounded), title: Text('Bağlanıyor…')),
          ListTile(leading: const Icon(Icons.lan_outlined), title: const Text('IP adresiyle bağlan'), enabled: busy == null, onTap: _ip),
        ]);
      })));
}

/// Televizyondaki yayinin kumandasi.
class CastScreen extends StatefulWidget { const CastScreen({super.key}); @override State<CastScreen> createState() => _CastState(); }
class _CastState extends State<CastScreen> {
  late final app = AppScope.read(context); double? _drag; Timer? _t;
  @override void initState() { super.initState(); _t = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); }); }
  @override void dispose() { _t?.cancel(); super.dispose(); }
  Future<void> _here() async { final s = app.casting, l = s.channels, v = s.items, i = s.index; final p = await s.stop(); if (!mounted) return; final h = v?[i].history; if (h != null && p > 15) { final o = app.historyOf(h.key); if (o != null) app.remember(o.at_(p, o.dur), notify: false); }
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => l != null ? PlayerScreen.live(l, i) : PlayerScreen.vod(v, index: i))); }
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Listenable.merge([app.casting, app.cast]), builder: (context, _) {
        final s = app.casting, c = app.cast;
        if (!s.active) return Scaffold(appBar: AppBar(), body: EmptyNote(Icons.cast_rounded, 'Yansıtma kapalı', text: s.error, action: FilledButton(onPressed: () => Navigator.maybePop(context), child: const Text('Geri dön'))));
        final off = c.state != CastState.connected, d = c.duration, pos = (_drag ?? c.position).clamp(0.0, d > 0 ? d : double.infinity).toDouble();
        Widget b(IconData i, String t, VoidCallback? f, [double z = 38, bool auto = false]) => IconButton(autofocus: auto, tooltip: t, iconSize: z, focusColor: const Color(0x66FFB224), onPressed: f, icon: Icon(i));
        return CallbackShortcuts(bindings: {const SingleActivator(LogicalKeyboardKey.mediaPlayPause): c.toggle}, child: Scaffold(appBar: AppBar(title: Text(off ? 'Yansıtma' : c.device?.name ?? '', style: const TextStyle(fontSize: 17)), actions: [TextButton.icon(onPressed: () async { await s.stop(); if (context.mounted) Navigator.maybePop(context); }, icon: const Icon(Icons.stop_circle_outlined), label: const Text('Bitir')), const SizedBox(width: 8)]),
          body: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: Column(children: [
            ClipRRect(borderRadius: BorderRadius.circular(16), child: SizedBox(width: s.live ? 220 : 170, height: s.live ? 140 : 250, child: NetImage(s.image, s.title, fit: s.live ? BoxFit.contain : BoxFit.cover, cacheWidth: 220))),
            const SizedBox(height: 18), Text(s.title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)), if (s.sub.isNotEmpty) Text(s.sub, textAlign: TextAlign.center, style: const TextStyle(color: kMuted)),
            const SizedBox(height: 12),
            if (s.error ?? c.error case final e?) Padding(padding: const EdgeInsets.all(8), child: Text(e, textAlign: TextAlign.center, style: const TextStyle(color: kAccent))) else if (s.loading || c.buffering) const Padding(padding: EdgeInsets.all(8), child: Text('Televizyonda açılıyor…', style: TextStyle(color: kMuted))),
            if (!s.live && d > 0) Row(children: [SizedBox(width: 62, child: Text(dur(Duration(seconds: pos.round())), textAlign: TextAlign.center)), Expanded(child: Slider(value: pos, max: d, onChanged: off ? null : (v) => setState(() => _drag = v), onChangeEnd: (v) { c.seek(v); setState(() => _drag = null); })), SizedBox(width: 62, child: Text(dur(Duration(seconds: d.round())), textAlign: TextAlign.center))]),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [if (s.count > 1) b(Icons.skip_previous_rounded, s.live ? 'Önceki kanal' : 'Önceki bölüm', () => s.go(-1)), if (!s.live) b(Icons.replay_10_rounded, '10 sn geri', off ? null : () => c.seek(c.position - 10)),
              b(c.playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded, 'Oynat / duraklat', off ? null : c.toggle, 68, true), if (!s.live) b(Icons.forward_10_rounded, '10 sn ileri', off ? null : () => c.seek(c.position + 10)), if (s.count > 1) b(Icons.skip_next_rounded, s.live ? 'Sonraki kanal' : 'Sonraki bölüm', () => s.go(1))]),
            Row(children: [b(Icons.volume_down_rounded, 'Sesi kıs', off ? null : () => c.setVolume(c.volume - .05), 24), Expanded(child: ExcludeFocus(child: Slider(value: c.volume.clamp(0, 1), onChanged: off ? null : c.setVolume))), b(Icons.volume_up_rounded, 'Sesi aç', off ? null : () => c.setVolume(c.volume + .05), 24)]),
            const SizedBox(height: 10), Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [OutlinedButton.icon(onPressed: _here, icon: const Icon(Icons.phone_android_rounded), label: const Text('Burada devam et')), if (s.error != null || c.error != null) FilledButton(onPressed: () async { if (off && await pickCast(context) != true) return; s.play(channels: s.channels, items: s.items, index: s.index); }, child: const Text('Tekrar dene'))]),
            if (s.live) const Padding(padding: EdgeInsets.only(top: 14), child: Text('Canlı yayın televizyona bu cihaz üzerinden gider; uygulamayı kapatma ve Wi-Fi\'de kal.', textAlign: TextAlign.center, style: TextStyle(color: kMuted, fontSize: 12.5))),
          ])))))));
      });
}

/// Ana ekranin altindaki ince serit: yansitma ya da kayit surerken gorunur.
class NowBar extends StatelessWidget {
  const NowBar({super.key});
  @override
  Widget build(BuildContext context) { final app = AppScope.read(context);
    return ListenableBuilder(listenable: Listenable.merge([app.casting, app.recorder]), builder: (context, _) { final s = app.casting, r = app.recorder;
      Widget row(IconData i, Color c, String a, String b, VoidCallback? f, IconData x, String xt, VoidCallback g) => Material(color: kCard, child: InkWell(onTap: f, child: Padding(padding: const EdgeInsets.only(left: 14), child: Row(children: [Icon(i, color: c, size: 20), const SizedBox(width: 12), Expanded(child: Text(a, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))), Text(b, style: const TextStyle(color: kMuted, fontFeatures: [FontFeature.tabularFigures()])), IconButton(tooltip: xt, onPressed: g, icon: Icon(x))]))));
      return Column(mainAxisSize: MainAxisSize.min, children: [
        if (r.on) row(Icons.fiber_manual_record, const Color(0xFFFF4D4D), 'Kaydediliyor: ${r.item!.title}', dur(DateTime.now().difference(r.began!)), null, Icons.stop_rounded, 'Kaydı durdur', r.stop),
        if (s.active) row(Icons.cast_connected_rounded, kAccent, s.title, app.cast.device?.name ?? '', () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CastScreen())), Icons.stop_rounded, 'Yansıtmayı bitir', s.stop)]); }); }
}
