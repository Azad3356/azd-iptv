import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_state.dart';
import '../core/cast.dart';
import '../core/health.dart' show viewNames;
import '../core/models.dart';
import '../core/native.dart';
import '../core/session.dart' show isIOS;
import 'cast.dart';
import 'common.dart';
import 'library.dart';
import 'live.dart';
import 'login.dart';
import 'tools.dart';
import 'vod.dart';

class Root extends StatelessWidget {
  const Root({super.key});
  @override
  Widget build(BuildContext context) { final app = AppScope.of(context);
    if (!app.ready) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (app.profile == null) return const ProfilesScreen();
    if (app.catalog.isEmpty) return Scaffold(body: SafeArea(child: app.error != null
        ? EmptyNote(Icons.cloud_off_rounded, 'Listeye bağlanılamadı', text: app.error, action: Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [FilledButton(autofocus: true, onPressed: () => app.open(app.profile!), child: const Text('Tekrar dene')), OutlinedButton(onPressed: app.close, child: const Text('Listelerime dön'))]))
        : app.loading ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [const Brand(size: 34), const SizedBox(height: 26), const CircularProgressIndicator(), const SizedBox(height: 16), Text(app.step, style: const TextStyle(color: kMuted)), const SizedBox(height: 18), TextButton(onPressed: app.close, child: const Text('Vazgeç'))]))
        : EmptyNote(Icons.inbox_outlined, 'Bu listede içerik yok', action: OutlinedButton(onPressed: app.close, child: const Text('Listelerime dön')))));
    return const Shell(); }
}

class Shell extends StatefulWidget { const Shell({super.key}); @override State<Shell> createState() => ShellState(); }
class ShellState extends State<Shell> {
  int tab = 0; final seen = <int>{0};
  void go(int i) => setState(() { tab = i; seen.add(i); });
  static const _t = [('Ana sayfa', Icons.home_outlined, Icons.home_rounded), ('Canlı TV', Icons.live_tv_outlined, Icons.live_tv_rounded), ('Filmler', Icons.movie_outlined, Icons.movie_rounded), ('Diziler', Icons.video_library_outlined, Icons.video_library_rounded), ('Ayarlar', Icons.settings_outlined, Icons.settings_rounded)];
  @override
  Widget build(BuildContext context) { final wide = isWide(context), pages = [HomeTab(go), const LiveScreen(), const VodScreen(Kind.movie), const VodScreen(Kind.series), const SettingsTab()];
    // Acilmamis sekme kurulmaz: buyuk listelerde acilis hizli kalir.
    final body = IndexedStack(index: tab, children: [for (var i = 0; i < pages.length; i++) seen.contains(i) ? TickerMode(enabled: i == tab, child: ExcludeFocus(excluding: i != tab, child: pages[i])) : const SizedBox()]);
    final bar = AppBar(title: tab == 0 ? const Brand(size: 23) : Text(_t[tab].$1), actions: [ListenableBuilder(listenable: AppScope.read(context).cast, builder: (context, _) { final app = AppScope.read(context), on = app.cast.state == CastState.connected; return IconButton(tooltip: 'Televizyona yansıt', onPressed: () async { if (app.casting.active) { Navigator.push(context, MaterialPageRoute(builder: (_) => const CastScreen())); } else if (on) { await app.cast.disconnect(); } else if (await pickCast(context) == true && context.mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${app.cast.device?.name} bağlandı. Açtığın kanal ve filmler televizyonda oynar.'))); } }, icon: Icon(on ? Icons.cast_connected_rounded : Icons.cast_rounded, color: on ? kAccent : null)); }),
      IconButton(tooltip: 'İndirilenler ve kayıtlar', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LibraryScreen())), icon: const Icon(Icons.download_for_offline_outlined)), IconButton(tooltip: 'Ara', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchScreen())), icon: const Icon(Icons.search_rounded)), const SizedBox(width: 6)]);
    return PopScope(canPop: tab == 0, onPopInvokedWithResult: (d, _) { if (!d) go(0); }, child: wide
        ? Scaffold(body: SafeArea(child: Row(children: [NavigationRail(selectedIndex: tab, onDestinationSelected: go, labelType: NavigationRailLabelType.all, destinations: [for (final (n, a, b) in _t) NavigationRailDestination(icon: Icon(a), selectedIcon: Icon(b, color: kAccent), label: Text(n))]), Expanded(child: Column(children: [bar, Expanded(child: body), const NowBar()]))])))
        : Scaffold(appBar: bar, body: body, bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [const NowBar(), NavigationBar(selectedIndex: tab, onDestinationSelected: go, destinations: [for (final (n, a, b) in _t) NavigationDestination(icon: Icon(a), selectedIcon: Icon(b, color: kAccent), label: n)])]))); }
}

class HomeTab extends StatelessWidget {
  final ValueChanged<int> go; const HomeTab(this.go, {super.key});
  @override
  Widget build(BuildContext context) { final app = AppScope.of(context), c = app.catalog, a = app.source?.account;
    final live = {for (final x in app.live) x.key: x}, mv = {for (final x in app.movies) x.id: x}, sr = {for (final x in app.series) x.id: x};
    final cont = [for (final h in app.history) if (!h.key.startsWith('live:') && (h.seriesId.isNotEmpty ? sr.containsKey(h.seriesId) : !h.finished && mv.containsKey(h.id))) h].take(20).toList();
    final recent = [for (final h in app.history) ?live[h.key]].take(20).toList(), fav = [for (final x in app.live) if (app.isFav(x.key)) x].take(40).toList();
    final fresh = ([...app.movies]..sort((x, y) => y.added.compareTo(x.added))).where((m) => m.added > 0).take(20).toList();
    final left = a?.expires?.difference(DateTime.now()).inDays;
    Widget tile(int i, String t, IconData ic, int n, List<Color> g) => Expanded(child: Tap(autofocus: i == 1, radius: 16, onTap: () => go(i), child: Ink(height: 112, decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: g)), padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(ic, size: 28), const Spacer(), FittedBox(child: Text(t, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))), Text('$n', style: const TextStyle(color: Colors.white70, fontSize: 13))]))));
    Widget head(String t) => Padding(padding: const EdgeInsets.fromLTRB(16, 22, 16, 8), child: Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)));
    Widget chans(List<LiveChannel> l) => SizedBox(height: 104, child: ListView.builder(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), itemExtent: 124, itemCount: l.length, itemBuilder: (_, i) => Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Tap(color: kCard, onTap: () => openLive(context, l, i), onLong: () => app.toggleFav(l[i].key),
        child: Padding(padding: const EdgeInsets.all(10), child: Column(children: [Expanded(child: NetImage(l[i].logo, l[i].name, fit: BoxFit.contain, cacheWidth: 104)), const SizedBox(height: 6), Text(l[i].name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))]))))));
    Widget posters(int n, Widget Function(int) f) => SizedBox(height: 214, child: ListView.builder(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), itemExtent: 124, itemCount: n, itemBuilder: (_, i) => f(i)));
    return RefreshIndicator(onRefresh: () => app.open(app.profile!, refresh: true), child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 12), child: Row(children: [Expanded(child: Text('${app.profile!.name}${left == null ? '' : left < 0 ? ' · süresi dolmuş' : ' · $left gün kaldı'}', style: TextStyle(color: left != null && left < 7 ? kAccent : kMuted))), if (app.loading) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))])),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Row(children: [tile(1, 'Canlı TV', Icons.live_tv_rounded, c.live.length, const [Color(0xFFB4541A), Color(0xFF6E2A12)]), const SizedBox(width: 10), tile(2, 'Filmler', Icons.movie_rounded, c.movies.length, const [Color(0xFF1F5E8C), Color(0xFF143352)]), const SizedBox(width: 10), tile(3, 'Diziler', Icons.video_library_rounded, c.series.length, const [Color(0xFF2B7A5B), Color(0xFF154233)])])),
      if (c.failed.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 0), child: Text('Alınamayan bölümler: ${c.failed.join(', ')}. Yenilemek için aşağı çek.', style: const TextStyle(color: kAccent, fontSize: 13))),
      if (cont.isNotEmpty) ...[head('İzlemeye devam et'), posters(cont.length, (i) { final h = cont[i]; return PosterCard(name: h.name, image: h.image, sub: h.sub.isEmpty ? null : h.sub, progress: h.progress, onTap: () => h.seriesId.isNotEmpty ? openSeries(context, sr[h.seriesId]!) : openMovie(context, mv[h.id]!), onLong: () => app.forget(h.key)); })],
      if (fav.isNotEmpty) ...[head('Favori kanallar'), chans(fav)], if (recent.isNotEmpty) ...[head('Son izlenen kanallar'), chans(recent)],
      if (fresh.isNotEmpty) ...[head('Yeni eklenen filmler'), posters(fresh.length, (i) => PosterCard(name: fresh[i].name, image: fresh[i].poster, rating: fresh[i].rating, onTap: () => openMovie(context, fresh[i])))],
    ])); }
}

class SearchScreen extends StatefulWidget { const SearchScreen({super.key}); @override State<SearchScreen> createState() => _SearchState(); }
class _SearchState extends State<SearchScreen> {
  String q = ''; Timer? _t; Map<Object, String>? _ix;
  @override void dispose() { _t?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) { final app = AppScope.of(context), k = fold(q.trim()), words = k.split(' ').where((e) => e.isNotEmpty).toList();
    final ix = _ix ??= {for (final c in app.live) c: fold(c.name), for (final m in app.movies) m: fold(m.name), for (final s in app.series) s: fold(s.name)};
    List<T> f<T extends Object>(List<T> l) => words.isEmpty ? [] : l.where((e) { final n = ix[e] ?? ''; return words.every(n.contains); }).take(60).toList();
    final a = f(app.live), b = f(app.movies), s = f(app.series);
    Widget head(String t, int n) => Padding(padding: const EdgeInsets.fromLTRB(16, 18, 16, 6), child: Text('$t  ($n${n == 60 ? '+' : ''})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)));
    Widget row(int n, Widget Function(int) g) => SizedBox(height: 214, child: ListView.builder(scrollDirection: Axis.horizontal, itemExtent: 124, padding: const EdgeInsets.symmetric(horizontal: 12), itemCount: n, itemBuilder: (_, i) => g(i)));
    return Scaffold(appBar: AppBar(title: TextField(autofocus: true, decoration: const InputDecoration(hintText: 'Kanal, film ya da dizi ara', isDense: true, prefixIcon: Icon(Icons.search)), onChanged: (v) { _t?.cancel(); _t = Timer(const Duration(milliseconds: 220), () => setState(() => q = v)); })),
      body: words.isEmpty ? const EmptyNote(Icons.search_rounded, 'Ne izlemek istiyorsun?', text: 'Türkçe harf kullanman gerekmez: "sampiyon" yazınca "Şampiyon" da bulunur.') : a.isEmpty && b.isEmpty && s.isEmpty ? EmptyNote(Icons.search_off_rounded, '"${q.trim()}" bulunamadı') : ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          if (a.isNotEmpty) ...[head('Kanallar', a.length), for (final (i, c) in a.take(12).indexed) Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Tap(onTap: () => openLive(context, a, i), onLong: () => app.toggleFav(c.key), child: Padding(padding: const EdgeInsets.all(8), child: Row(children: [SizedBox(width: 56, height: 40, child: NetImage(c.logo, c.name, fit: BoxFit.contain, cacheWidth: 56)), const SizedBox(width: 12), Expanded(child: Text(c.name)), if (app.isFav(c.key)) const Icon(Icons.favorite, size: 16, color: kAccent)]))))],
          if (b.isNotEmpty) ...[head('Filmler', b.length), row(b.length, (i) => PosterCard(name: b[i].name, image: b[i].poster, rating: b[i].rating, onTap: () => openMovie(context, b[i])))],
          if (s.isNotEmpty) ...[head('Diziler', s.length), row(s.length, (i) => PosterCard(name: s[i].name, image: s[i].poster, rating: s[i].rating, onTap: () => openSeries(context, s[i])))]])); }
}

class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key});
  @override
  Widget build(BuildContext context) { final app = AppScope.of(context), a = app.source?.account, m = ScaffoldMessenger.of(context);
    Widget head(String t) => Padding(padding: const EdgeInsets.fromLTRB(16, 20, 16, 6), child: Text(t, style: const TextStyle(color: kAccent, fontWeight: FontWeight.w700)));
    Widget choice<T>(String t, String sub, T v, Map<T, String> o, ValueChanged<T> f) => ListTile(title: Text(t), subtitle: Text(sub, style: const TextStyle(color: kMuted)), trailing: DropdownButton<T>(value: o.containsKey(v) ? v : o.keys.first, underline: const SizedBox(), borderRadius: BorderRadius.circular(12), items: [for (final e in o.entries) DropdownMenuItem(value: e.key, child: Text(e.value))], onChanged: (x) { if (x != null) f(x as T); }));
    return ListView(padding: const EdgeInsets.only(bottom: 30), children: [
      head('Hesap'),
      ListTile(leading: const Icon(Icons.account_circle_outlined), title: Text(app.profile!.name), subtitle: Text([if (a?.username.isNotEmpty ?? false) a!.username, if (a?.expires != null) 'Bitiş: ${fullDate(a!.expires!)}', if ((a?.maxConnections ?? 0) > 0) 'Bağlantı: ${a!.activeConnections}/${a.maxConnections}'].join(' · '), style: const TextStyle(color: kMuted))),
      ListTile(leading: const Icon(Icons.refresh), title: const Text('Listeyi yenile'), subtitle: Text(app.loading ? app.step : 'Kanal, film ve dizileri sunucudan yeniden al', style: const TextStyle(color: kMuted)), onTap: app.loading ? null : () => app.open(app.profile!, refresh: true)),
      ListTile(leading: const Icon(Icons.switch_account_outlined), title: const Text('Liste değiştir ya da ekle'), onTap: app.close),
      head('Araçlar'),
      ListTile(leading: const Icon(Icons.download_for_offline_outlined), title: const Text('İndirilenler ve kayıtlar'), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LibraryScreen()))),
      ListenableBuilder(listenable: app.vpn, builder: (context, _) => ListTile(leading: Icon(app.vpn.enabled ? Icons.verified_user_rounded : Icons.shield_outlined, color: app.vpn.enabled ? kAccent : null), title: const Text('VPN'), subtitle: Text(app.vpn.enabled ? 'Açık · ${app.vpn.current?.name ?? ''}' : 'Kapalı', style: const TextStyle(color: kMuted)), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VpnScreen())))),
      ListTile(leading: const Icon(Icons.speed_rounded), title: const Text('Hız testi'), subtitle: const Text('İnternetin ve yayın sunucunun hızı', style: TextStyle(color: kMuted)), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SpeedScreen()))),
      head('Oynatma'),
      SwitchListTile(title: const Text('Harici oynatıcı kullan'), subtitle: Text(isIOS ? 'Yayınlar VLC, Infuse, nPlayer ya da Outplayer\'da açılır' : 'Yayınlar VLC, MX Player gibi bir uygulamada açılır', style: const TextStyle(color: kMuted)), value: app.external, onChanged: (v) => app.set(external: v)),
      if (Native.pipOk) SwitchListTile(title: const Text('Çıkınca küçük pencere'), subtitle: const Text('İzlerken ana ekrana dönünce yayın köşede sürer', style: TextStyle(color: kMuted)), value: app.autoPip, onChanged: (v) => app.set(autoPip: v)),
      choice('Canlı yayın biçimi', 'Kanal açılmazsa diğer biçim kendiliğinden denenir', app.hls, const {false: 'MPEG-TS', true: 'HLS (m3u8)'}, (v) => app.set(hls: v)),
      choice('Tampon', 'Yavaş bağlantıda artır; kanal açılışı biraz gecikir', app.bufferSecs, const {3: '3 sn', 10: '10 sn', 20: '20 sn', 40: '40 sn'}, (v) => app.set(buffer: v)),
      if (app.canView) choice('Görüntü yolu', 'Görüntü takılıyor ya da bozuksa başka bir yol dene', app.view, viewNames, (v) => app.set(view: v))
      else SwitchListTile(title: const Text('Donanım hızlandırma'), subtitle: const Text('Görüntü bozuksa kapat', style: TextStyle(color: kMuted)), value: app.hwdec, onChanged: (v) => app.set(hwdec: v)),
      SwitchListTile(title: const Text('Sonraki bölüme geç'), subtitle: const Text('Bölüm bitince sıradaki kendiliğinden başlar', style: TextStyle(color: kMuted)), value: app.autoNext, onChanged: (v) => app.set(autoNext: v)),
      choice('Yayın akışı saat farkı', 'Program saatleri kayıksa düzelt', app.epgShift, {for (var i = -12; i <= 12; i++) i: '${i > 0 ? '+' : ''}$i sa'}, (v) => app.set(epgShift: v)),
      ListTile(title: const Text('User-Agent'), subtitle: Text(app.userAgent, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kMuted)), onTap: () async { final c = TextEditingController(text: app.userAgent);
        final v = await showDialog<String>(context: context, builder: (d) => AlertDialog(title: const Text('User-Agent'), content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(helperText: 'Boş bırakırsan varsayılana döner.')), actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Vazgeç')), FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Kaydet'))])); if (v != null) await app.set(ua: v); }),
      head('Ebeveyn kilidi'),
      if (!app.hasPin) ListTile(leading: const Icon(Icons.lock_outline), title: const Text('PIN belirle'), subtitle: const Text('Sonra kilitlemek istediğin kategoriye uzun bas', style: TextStyle(color: kMuted)), onTap: () async { final p = await _newPin(context); if (p != null) { await app.setPin(p); m.showSnackBar(const SnackBar(content: Text('PIN kaydedildi. Kilitlemek için bir kategoriye uzun bas.'))); } })
      else ...[ListTile(leading: Icon(app.unlocked ? Icons.lock_open : Icons.lock), title: Text(app.unlocked ? 'Şimdi kilitle' : 'Kilidi aç'), subtitle: Text('${app.locked.length} kategori kilitli', style: const TextStyle(color: kMuted)), onTap: () => app.unlocked ? app.relock() : askPin(context)),
        ListTile(leading: const Icon(Icons.lock_reset), title: const Text('PIN\'i kaldır'), onTap: () async { if (!app.unlocked && !await askPin(context)) return; await app.setPin(''); })],
      head('Gizlilik'), ListTile(leading: const Icon(Icons.delete_sweep_outlined), title: const Text('İzleme geçmişini temizle'), onTap: () { app.clearHistory(); m.showSnackBar(const SnackBar(content: Text('İzleme geçmişi temizlendi.'))); }),
      const Padding(padding: EdgeInsets.fromLTRB(16, 20, 16, 0), child: Text('AZD IPTV 1.1.2 · Yalnızca oynatıcıdır, içinde kanal ya da liste yoktur.\nVideo motoru: libmpv (LGPL). VPN: wireguard-go (MIT).', style: TextStyle(color: kMuted, fontSize: 12.5, height: 1.5))),
    ]); }
  Future<String?> _newPin(BuildContext context) { final c = TextEditingController(); return showDialog<String>(context: context, builder: (d) => StatefulBuilder(builder: (d, set) => AlertDialog(title: const Text('Yeni PIN'), content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.number, maxLength: 4, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: const InputDecoration(labelText: '4 hane'), onChanged: (_) => set(() {})),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Vazgeç')), FilledButton(onPressed: c.text.length == 4 ? () => Navigator.pop(d, c.text) : null, child: const Text('Kaydet'))]))); }
}
