import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/speed.dart';
import '../core/vpn.dart';
import 'common.dart';
import 'launch.dart';

/// Internet ve yayin sunucusu hiz testi.
class SpeedScreen extends StatefulWidget { const SpeedScreen({super.key}); @override State<SpeedScreen> createState() => SpeedState(); }
class SpeedState extends State<SpeedScreen> {
  SpeedTest? _t; String? phase; double live = 0; final net = SpeedResult(), srv = SpeedResult(); bool netOk = false, srvOk = false; String? netErr, srvErr;
  bool get running => _t != null;
  @override void dispose() { _t?.cancel(); super.dispose(); }
  void _on(double v) { if (mounted) setState(() => live = v); }
  void _ph(String s) { if (mounted) setState(() { phase = s; live = 0; }); }
  Future<void> run() async {
    final app = AppScope.read(context), t = _t = SpeedTest(); setState(() { netOk = srvOk = false; netErr = srvErr = null; }); final b = SpeedTest.host; var n = 0;
    try { _ph('Gecikme'); final a = await t.ping(Uri.parse('$b/__down?bytes=0')); net.ping = a.$1; net.jitter = a.$2; _ph('İndirme'); net.down = await t.down(() => Uri.parse('$b/__down?bytes=25000000&n=${n++}'), on: _on); _ph('Yükleme'); net.up = await t.up(Uri.parse('$b/__up'), on: _on); netOk = true; } catch (_) { netErr = 'İnternet ölçümü yapılamadı. Bağlantını denetle.'; }
    if (mounted && _t == t) {
      final m = app.catalog.movies, s = app.source, h = app.headers();
      if (s != null && (m.isNotEmpty || app.catalog.live.isNotEmpty)) {
        try {
          final film = m.isNotEmpty, u = Uri.parse(film ? s.movieUrl(m.first) : s.liveUrl(app.catalog.live.first)); if (!u.scheme.startsWith('http')) throw const HttpException('tur'); _ph('Yayın sunucusu gecikmesi'); srv.ping = 0;
          final o = u.replace(path: '/', query: ''); final a = await t.ping(o, headers: h, n: 4); srv.ping = a.$1; srv.jitter = a.$2; _ph('Yayın sunucusu hızı');
          if (film) { srv.down = await t.down(() => u, headers: {...h, 'Range': 'bytes=0-60000000'}, lines: 1, on: _on); srvOk = true; } // tek baglanti: abonelik sinirina takilmasin
        } catch (_) { srvErr = 'Yayın sunucusu ölçülemedi; meşgul olabilir.'; }
      }
    }
    if (mounted && _t == t) setState(() { _t = null; phase = null; });
  }
  @override
  Widget build(BuildContext context) { final app = AppScope.of(context);
    Widget v(String t, String x, String u, IconData i) => Expanded(child: Container(margin: const EdgeInsets.all(5), padding: const EdgeInsets.symmetric(vertical: 14), decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(14)), child: Column(children: [Icon(i, color: kAccent, size: 20), const SizedBox(height: 6), Text(x, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)), Text(u, style: const TextStyle(color: kMuted, fontSize: 12)), const SizedBox(height: 2), Text(t, style: const TextStyle(fontSize: 12.5))])));
    String f(double d) => d >= 100 ? '${d.round()}' : d.toStringAsFixed(1).replaceAll('.', ',');
    return Scaffold(appBar: AppBar(title: const Text('Hız testi')), body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: ListView(padding: const EdgeInsets.all(16), children: [
      SizedBox(height: 190, child: Center(child: running ? Column(mainAxisSize: MainAxisSize.min, children: [Text(live > 0 ? f(live) : '…', style: const TextStyle(fontSize: 64, fontWeight: FontWeight.w800, height: 1, fontFeatures: [FontFeature.tabularFigures()])), Text(live > 0 ? 'Mbps' : '', style: const TextStyle(color: kMuted)), const SizedBox(height: 14), Text(phase ?? '', style: const TextStyle(color: kAccent, fontWeight: FontWeight.w700)), const SizedBox(height: 10), const SizedBox(width: 180, child: LinearProgressIndicator())])
          : FilledButton.icon(autofocus: true, style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 20)), onPressed: run, icon: const Icon(Icons.speed_rounded), label: Text(netOk || netErr != null ? 'Yeniden ölç' : 'Ölçümü başlat', style: const TextStyle(fontSize: 17))))),
      if (netErr != null) Padding(padding: const EdgeInsets.all(8), child: Text(netErr!, textAlign: TextAlign.center, style: const TextStyle(color: kAccent))),
      if (netOk) ...[const Padding(padding: EdgeInsets.fromLTRB(8, 4, 8, 4), child: Text('İnternet', style: TextStyle(fontWeight: FontWeight.w700))), Row(children: [v('İndirme', f(net.down), 'Mbps', Icons.arrow_downward_rounded), v('Yükleme', f(net.up), 'Mbps', Icons.arrow_upward_rounded), v('Gecikme', '${net.ping}', 'ms', Icons.timer_outlined)]), Padding(padding: const EdgeInsets.all(8), child: Text(verdict(net.down), style: const TextStyle(color: kMuted)))],
      if (srvErr != null) Padding(padding: const EdgeInsets.all(8), child: Text(srvErr!, style: const TextStyle(color: kMuted))),
      if (srvOk) ...[const Padding(padding: EdgeInsets.fromLTRB(8, 10, 8, 4), child: Text('Yayın sunucun', style: TextStyle(fontWeight: FontWeight.w700))), Row(children: [v('İndirme', f(srv.down), 'Mbps', Icons.dns_outlined), v('Gecikme', '${srv.ping}', 'ms', Icons.timer_outlined)]),
        Padding(padding: const EdgeInsets.all(8), child: Text(netOk && srv.down < 15 && net.down > srv.down * 3 ? 'İnternetin hızlı ama yayın sunucusu yavaş veriyor: takılmalar senden değil, sunucudan kaynaklanıyor.' : verdict(srv.down), style: const TextStyle(color: kMuted)))],
      Padding(padding: const EdgeInsets.all(8), child: Text('${app.vpn.enabled ? 'VPN açık: ölçüm tünelden geçiyor. ' : ''}Ölçüm hızına göre birkaç yüz MB veri kullanabilir. İnternet ölçümü Cloudflare sunucularıyla yapılır.', style: const TextStyle(color: kMuted, fontSize: 12.5, height: 1.4))),
    ]))))); }
}

/// Uygulama ici VPN (WireGuard).
class VpnScreen extends StatefulWidget { const VpnScreen({super.key}); @override State<VpnScreen> createState() => _VpnState(); }
class _VpnState extends State<VpnScreen> {
  late final app = AppScope.read(context); Vpn get v => app.vpn; String? ip; bool asking = false;
  Future<void> _toggle(bool on) async { ip = null; if (on) { await v.start(); await app.saveVpn(); if (await v.settle()) _ask(); } else { await v.stop(); await app.saveVpn(); } }
  Future<void> _ask() async { if (mounted) setState(() => asking = true); try { final c = HttpClient()..connectionTimeout = const Duration(seconds: 8); final r = await (await c.getUrl(Uri.parse('https://1.1.1.1/cdn-cgi/trace'))).close(); final t = await utf8.decodeStream(r).timeout(const Duration(seconds: 8)); c.close(); String? k(String n) => RegExp('^$n=(.*)\$', multiLine: true).firstMatch(t)?[1]; ip = k('ip') == null ? null : '${k('ip')} · ${k('loc') ?? ''}'; } catch (_) { ip = 'öğrenilemedi'; } if (mounted) setState(() => asking = false); }
  Future<void> _add(String text, String name) async {
    if (!text.contains('PrivateKey')) { if (mounted) say(context, 'Bu bir WireGuard ayar dosyası değil.'); return; }
    v.confs = [...v.confs, VpnConf(name.replaceAll(RegExp(r'\.conf$', caseSensitive: false), ''), text)]; v.sel = v.confs.length - 1; await app.saveVpn(); if (mounted) setState(() {}); await _toggle(true);
  }
  Future<void> _file() async { try { final f = await FilePicker.pickFile(type: FileType.any); if (f == null) return; final b = await f.readAsBytes(); if (b.length > 100000) { if (mounted) say(context, 'Bu dosya bir VPN ayarı olamayacak kadar büyük.'); return; } await _add(utf8.decode(b, allowMalformed: true), f.name); } catch (_) { if (mounted) say(context, 'Dosya seçilemedi. Metni yapıştırarak da ekleyebilirsin.'); } }
  Future<void> _paste() async {
    final c = TextEditingController(text: (await Clipboard.getData('text/plain'))?.text?.contains('PrivateKey') ?? false ? (await Clipboard.getData('text/plain'))!.text : ''), n = TextEditingController(text: 'VPN ${v.confs.length + 1}'); if (!mounted) return;
    final ok = await showDialog<bool>(context: context, builder: (d) => AlertDialog(title: const Text('WireGuard ayarını yapıştır'), content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: n, decoration: const InputDecoration(labelText: 'Ad')), const SizedBox(height: 10), TextField(controller: c, minLines: 6, maxLines: 10, style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5), decoration: const InputDecoration(labelText: 'Ayar metni', hintText: '[Interface]\nPrivateKey = …', alignLabelWithHint: true))])), actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Vazgeç')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Ekle ve bağlan'))]));
    if (ok == true) await _add(c.text, n.text.trim().isEmpty ? 'VPN' : n.text.trim());
  }
  @override void initState() { super.initState(); if (v.state == VpnState.on) WidgetsBinding.instance.addPostFrameCallback((_) => _ask()); }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('VPN')), body: SafeArea(child: ListenableBuilder(listenable: v, builder: (context, _) {
        final (t, sub, col) = switch (v.state) { VpnState.off => ('Kapalı', 'Yayınlar kendi internet adresinle açılıyor.', kMuted), VpnState.connecting => ('Bağlanıyor…', 'Sunucuyla el sıkışılıyor.', kAccent), VpnState.on => ('Bağlı', asking ? 'Çıkış adresi soruluyor…' : ip == null ? 'Uygulamanın tüm trafiği VPN\'den geçiyor.' : 'Çıkış adresi: $ip', const Color(0xFF6BD68F)), VpnState.noReply => ('Sunucu yanıt vermiyor', 'VPN açık kaldıkça uygulama internete çıkmaz. Başka bir ayar dene ya da VPN\'i kapat.', const Color(0xFFFF8A80)), VpnState.failed => ('Bağlanamadı', v.error ?? '', const Color(0xFFFF8A80)) };
        return ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
          Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(18)), child: Row(children: [Icon(v.state == VpnState.on ? Icons.verified_user_rounded : Icons.shield_outlined, size: 40, color: col), const SizedBox(width: 16), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(t, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: col)), const SizedBox(height: 3), Text(sub, style: const TextStyle(color: Color(0xFFCBD2DE), height: 1.35)), if (v.state == VpnState.on) Text('↓ ${size(v.rx)}   ↑ ${size(v.tx)}', style: const TextStyle(color: kMuted, fontSize: 12.5))])), Switch(value: v.enabled, onChanged: v.confs.isEmpty ? null : _toggle)])),
          if (v.confs.isNotEmpty) const Padding(padding: EdgeInsets.fromLTRB(8, 20, 8, 4), child: Text('Ayarlarım', style: TextStyle(color: kAccent, fontWeight: FontWeight.w700))),
          for (final (i, c) in v.confs.indexed) ListTile(leading: Icon(i == v.sel ? Icons.radio_button_checked : Icons.radio_button_off, color: i == v.sel ? kAccent : kMuted), title: Text(c.name), subtitle: Text(RegExp(r'Endpoint\s*=\s*(\S+)', caseSensitive: false).firstMatch(c.conf)?[1] ?? '', style: const TextStyle(color: kMuted)), onTap: () async { v.sel = i; setState(() {}); await _toggle(true); },
              trailing: IconButton(tooltip: 'Sil', icon: const Icon(Icons.delete_outline), onPressed: () async { if (i == v.sel) await v.stop(); v.confs = [...v.confs]..removeAt(i); if (v.sel >= i && v.sel > 0) v.sel--; await app.saveVpn(); if (mounted) setState(() {}); })),
          const Padding(padding: EdgeInsets.fromLTRB(8, 20, 8, 4), child: Text('Ayar ekle', style: TextStyle(color: kAccent, fontWeight: FontWeight.w700))),
          ListTile(autofocus: v.confs.isEmpty, leading: const Icon(Icons.file_open_outlined), title: const Text('WireGuard dosyası seç (.conf)'), onTap: _file), ListTile(leading: const Icon(Icons.content_paste_rounded), title: const Text('Ayar metnini yapıştır'), onTap: _paste),
          const Padding(padding: EdgeInsets.fromLTRB(8, 18, 8, 0), child: Text('AZD IPTV kendi VPN sunucusunu sunmaz: WireGuard destekleyen bir hizmetin (ör. Proton VPN, Mullvad, Surfshark) hesabından .conf dosyası indirip buraya ekle.\n\nVPN yalnızca bu uygulamayı kapsar; telefonun diğer uygulamaları etkilenmez. Açıkken bağlantı koparsa yayın durur, kendi adresinle devam etmez.', style: TextStyle(color: kMuted, fontSize: 12.5, height: 1.45))),
        ]); })));
}
