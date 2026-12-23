import 'package:flutter/material.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../core/xtream.dart';
import 'common.dart';
import 'live.dart' show CategoryList, CategoryBar, kAll, kFav;
import 'player.dart';

enum Sort { list, newest, name, rating }
const _sortName = {Sort.list: 'Liste sırası', Sort.newest: 'Yeni eklenen', Sort.name: 'A–Z', Sort.rating: 'Puan'};

void openMovie(BuildContext c, Movie m) => Navigator.push(c, MaterialPageRoute(builder: (_) => MovieScreen(m)));
void openSeries(BuildContext c, Series s) => Navigator.push(c, MaterialPageRoute(builder: (_) => SeriesScreen(s)));

/// Film ve dizi ortak izgara ekrani.
class VodScreen extends StatefulWidget { final Kind kind; const VodScreen(this.kind, {super.key}); @override State<VodScreen> createState() => _VodState(); }
class _VodState extends State<VodScreen> {
  String cat = kAll; Sort sort = Sort.list;
  bool get mv => widget.kind == Kind.movie;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), cats = mv ? app.catalog.vodCats : app.catalog.seriesCats, counts = <String, int>{};
    // Film ve diziyi tek satir tipine indir: (anahtar, ad, resim, kategori, puan, eklenme, ac)
    final all = mv ? [for (final m in app.movies) (m.key, m.name, m.poster, m.categoryId, m.rating, m.added, () => openMovie(context, m))]
        : [for (final s in app.series) (s.key, s.name, s.poster, s.categoryId, s.rating, s.added, () => openSeries(context, s))];
    for (final c in mv ? app.catalog.movies.map((e) => e.categoryId) : app.catalog.series.map((e) => e.categoryId)) { counts[c] = (counts[c] ?? 0) + 1; }
    final l = [for (final e in all) if (cat == kAll || (cat == kFav ? app.isFav(e.$1) : e.$4 == cat)) e];
    switch (sort) { case Sort.newest: l.sort((a, b) => b.$6.compareTo(a.$6)); case Sort.name: final k = {for (final e in l) e.$1: fold(e.$2)}; l.sort((a, b) => k[a.$1]!.compareTo(k[b.$1]!)); case Sort.rating: l.sort((a, b) => b.$5.compareTo(a.$5)); case Sort.list: break; }
    Widget list([VoidCallback? done]) => CategoryList(kind: widget.kind, cats: cats, counts: counts, selected: cat, total: all.length, onPick: (v) { setState(() => cat = v); done?.call(); });
    final label = cat == kAll ? (mv ? 'Tüm filmler' : 'Tüm diziler') : cat == kFav ? 'Favoriler' : cats.where((c) => c.id == cat).firstOrNull?.name ?? '';
    final sorter = PopupMenuButton<Sort>(tooltip: 'Sırala', initialValue: sort, onSelected: (s) => setState(() => sort = s), itemBuilder: (_) => [for (final s in Sort.values) PopupMenuItem(value: s, child: Text(_sortName[s]!))], child: const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.sort_rounded)));
    final grid = l.isEmpty ? EmptyNote(mv ? Icons.movie_outlined : Icons.video_library_outlined, cat == kFav ? 'Henüz favori yok' : 'Bu bölümde içerik yok', text: cat == kFav ? 'Bir afişe uzun basarak favorilere ekleyebilirsin.' : null)
        : GridView.builder(padding: const EdgeInsets.fromLTRB(10, 0, 10, 16), gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 138, childAspectRatio: .56, crossAxisSpacing: 4, mainAxisSpacing: 4), itemCount: l.length,
            itemBuilder: (_, i) { final e = l[i]; return PosterCard(name: e.$2, image: e.$3, rating: e.$5, fav: app.isFav(e.$1), progress: mv ? app.historyOf(e.$1)?.progress ?? 0 : 0, onTap: e.$7, onLong: () => app.toggleFav(e.$1)); });
    if (!isWide(context)) return Column(children: [CategoryBar(label, (c) => list(c), trailing: sorter), Expanded(child: grid)]);
    return Row(children: [SizedBox(width: 230, child: list()), const VerticalDivider(width: 1), Expanded(child: Column(children: [Padding(padding: const EdgeInsets.fromLTRB(16, 6, 6, 6), child: Row(children: [Expanded(child: Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))), sorter])), Expanded(child: grid)]))]);
  }
}

Widget _header(BuildContext c, {required String name, required String poster, required List<String> facts, required List<Widget> actions, String plot = '', List<(String, String)> rows = const []}) {
  final wide = isWide(c), im = ClipRRect(borderRadius: BorderRadius.circular(12), child: SizedBox(width: wide ? 200 : 118, height: wide ? 300 : 177, child: NetImage(poster, name)));
  final info = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name, style: TextStyle(fontSize: wide ? 28 : 21, fontWeight: FontWeight.w800, height: 1.15)), const SizedBox(height: 8),
    if (facts.isNotEmpty) Text(facts.join('  ·  '), style: const TextStyle(color: Color(0xFFCBD2DE), height: 1.4)), if (wide) ...[const SizedBox(height: 16), Wrap(spacing: 10, runSpacing: 10, children: actions)]]);
  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [im, SizedBox(width: wide ? 24 : 14), Expanded(child: info)]),
    if (!wide) ...[const SizedBox(height: 16), for (final a in actions) Padding(padding: const EdgeInsets.only(bottom: 8), child: SizedBox(width: double.infinity, child: a))],
    if (plot.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 14), child: Text(plot, style: const TextStyle(height: 1.5, color: Color(0xFFCBD2DE)))),
    for (final (k, v) in rows) if (v.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text.rich(TextSpan(children: [TextSpan(text: '$k  ', style: const TextStyle(color: kMuted)), TextSpan(text: v)]))),
  ]);
}

class MovieScreen extends StatefulWidget { final Movie m; const MovieScreen(this.m, {super.key}); @override State<MovieScreen> createState() => _MovieState(); }
class _MovieState extends State<MovieScreen> {
  MovieInfo info = const MovieInfo(); bool _i = false;
  @override void didChangeDependencies() { super.didChangeDependencies(); if (_i) return; _i = true; AppScope.read(context).source!.movieInfo(widget.m).then((v) { if (mounted) setState(() => info = v); }).catchError((_) {}); }
  Future<void> _play({bool restart = false}) async { final app = AppScope.read(context), m = widget.m; if (restart) app.forget(m.key);
    await Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerScreen.vod([VodItem(title: m.name, url: app.source!.movieUrl(m), history: HistoryItem(key: m.key, id: m.id, name: m.name, image: m.poster))]))); if (mounted) setState(() {}); }
  @override
  Widget build(BuildContext context) { final app = AppScope.of(context), m = widget.m, h = app.historyOf(m.key), go = h != null && !h.finished && h.pos > 15, r = m.rating > 0 ? m.rating : info.rating;
    return Scaffold(appBar: AppBar(actions: [IconButton(tooltip: 'Favori', onPressed: () => app.toggleFav(m.key), icon: Icon(app.isFav(m.key) ? Icons.favorite : Icons.favorite_border, color: app.isFav(m.key) ? kAccent : null)), const SizedBox(width: 8)]),
      body: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(18, 6, 18, 28), child: _header(context, name: m.name, poster: m.poster, facts: [if (r > 0) '★ ${r.toStringAsFixed(1)}', if (info.released.isNotEmpty) info.released, if (info.duration.isNotEmpty) info.duration, if (info.genre.isNotEmpty) info.genre], plot: info.plot,
        rows: [('Yönetmen', info.director), ('Oyuncular', info.cast)], actions: [FilledButton.icon(autofocus: true, onPressed: _play, icon: const Icon(Icons.play_arrow_rounded), label: Text(go ? 'Devam et · ${dur(Duration(seconds: h.pos))}' : 'Oynat')), if (go) OutlinedButton.icon(onPressed: () => _play(restart: true), icon: const Icon(Icons.replay), label: const Text('Baştan başlat'))]))); }
}

class SeriesScreen extends StatefulWidget { final Series s; const SeriesScreen(this.s, {super.key}); @override State<SeriesScreen> createState() => _SeriesState(); }
class _SeriesState extends State<SeriesScreen> {
  SeriesInfo? info; String? err; int? season; bool _i = false;
  @override void didChangeDependencies() { super.didChangeDependencies(); if (!_i) { _i = true; _load(); } }
  Future<void> _load() async { setState(() => err = null); try { final v = await AppScope.read(context).source!.seriesInfo(widget.s); if (!mounted) return; final h = _last(); setState(() { info = v; season = v.all.where((e) => e.key == h?.key).firstOrNull?.season ?? (v.seasons.keys.toList()..sort()).firstOrNull; }); } catch (e) { if (mounted) setState(() => err = Net.explain(e).message); } }
  HistoryItem? _last() => AppScope.read(context).history.where((h) => h.seriesId == widget.s.id).firstOrNull;
  Future<void> _play(Episode e) async { final app = AppScope.read(context), l = info!.all, s = widget.s;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerScreen.vod([for (final x in l) VodItem(title: s.name, sub: '${x.season}. Sezon ${x.number}. Bölüm · ${x.title}', url: app.source!.episodeUrl(x),
        history: HistoryItem(key: x.key, id: x.id, name: s.name, image: s.poster, seriesId: s.id, sub: 'S${x.season} B${x.number}'))], index: l.indexOf(e)))); if (mounted) setState(() {}); }
  @override
  Widget build(BuildContext context) { final app = AppScope.of(context), s = info?.series ?? widget.s, h = _last(), all = info?.all ?? const <Episode>[], ks = (info?.seasons.keys.toList() ?? [])..sort();
    var next = all.where((e) => e.key == h?.key).firstOrNull; if (next != null && h!.finished) { final i = all.indexOf(next); next = i + 1 < all.length ? all[i + 1] : null; }
    final start = next ?? all.firstOrNull;
    return Scaffold(appBar: AppBar(actions: [IconButton(tooltip: 'Favori', onPressed: () => app.toggleFav(s.key), icon: Icon(app.isFav(s.key) ? Icons.favorite : Icons.favorite_border, color: app.isFav(s.key) ? kAccent : null)), const SizedBox(width: 8)]),
      body: CustomScrollView(slivers: [
        SliverPadding(padding: const EdgeInsets.fromLTRB(18, 6, 18, 12), sliver: SliverToBoxAdapter(child: _header(context, name: s.name, poster: s.poster, plot: s.plot, facts: [if (s.rating > 0) '★ ${s.rating.toStringAsFixed(1)}', if (s.released.isNotEmpty) s.released, if (s.genre.isNotEmpty) s.genre, if (ks.isNotEmpty) '${ks.length} sezon'], rows: [('Oyuncular', s.cast)],
          actions: [if (start != null) FilledButton.icon(autofocus: true, onPressed: () => _play(start), icon: const Icon(Icons.play_arrow_rounded), label: Text(next != null ? 'Devam et · S${start.season} B${start.number}' : 'Oynat · S${start.season} B${start.number}'))]))),
        if (err != null) SliverToBoxAdapter(child: EmptyNote(Icons.cloud_off, 'Bölümler alınamadı', text: err, action: FilledButton(onPressed: _load, child: const Text('Tekrar dene'))))
        else if (info == null) const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())))
        else if (ks.isEmpty) const SliverToBoxAdapter(child: EmptyNote(Icons.video_library_outlined, 'Bu dizide henüz bölüm yok'))
        else ...[SliverToBoxAdapter(child: SizedBox(height: 48, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 14), children: [for (final k in ks) Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text('$k. Sezon'), selected: k == season, showCheckmark: false, onSelected: (_) => setState(() => season = k)))]))),
          SliverPadding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 28), sliver: SliverList.builder(itemCount: info!.seasons[season]?.length ?? 0, itemBuilder: (_, i) { final e = info!.seasons[season]![i], x = app.historyOf(e.key);
            return Tap(selected: e.key == h?.key, onTap: () => _play(e), child: Padding(padding: const EdgeInsets.all(10), child: Row(children: [ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 116, height: 66, child: Stack(fit: StackFit.expand, children: [NetImage(e.image, '${e.number}', cacheWidth: 116), if (x != null) Align(alignment: Alignment.bottomCenter, child: LinearProgressIndicator(value: x.progress, minHeight: 4, backgroundColor: Colors.black54))]))), const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${e.number}. ${e.title}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)), if (e.seconds > 0) Text('${e.seconds ~/ 60} dk', style: const TextStyle(color: kMuted, fontSize: 12.5)), if (e.plot.isNotEmpty) Text(e.plot, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kMuted, fontSize: 12.5))])), const Icon(Icons.play_arrow_rounded, color: kMuted)]))); }))],
      ])); }
}
