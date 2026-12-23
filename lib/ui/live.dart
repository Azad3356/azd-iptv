import 'dart:async';
import 'package:flutter/material.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import 'common.dart';
import 'player.dart';

const kAll = '__all', kFav = '__fav', kRecent = '__recent';

void openLive(BuildContext c, List<LiveChannel> l, int i) => Navigator.push(c, MaterialPageRoute(builder: (_) => PlayerScreen.live(l, i)));

/// Kategori listesi (sayilariyla). Kilitli olana dokununca PIN sorulur.
class CategoryList extends StatelessWidget {
  final Kind kind; final List<Category> cats; final Map<String, int> counts; final String selected; final int total; final ValueChanged<String> onPick; final bool recent;
  const CategoryList({super.key, required this.kind, required this.cats, required this.counts, required this.selected, required this.total, required this.onPick, this.recent = false});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final rows = <(String, String, IconData?, int?)>[(kAll, 'Tümü', Icons.apps_rounded, total), (kFav, 'Favoriler', Icons.favorite, null), if (recent) (kRecent, 'Son izlenenler', Icons.history, null), for (final c in cats) (c.id, c.name, null, counts[c.id] ?? 0)];
    return ListView.builder(padding: const EdgeInsets.all(8), itemExtent: 50, itemCount: rows.length, itemBuilder: (_, i) { final (id, n, ic, k) = rows[i]; final lk = app.isMarked(kind, id);
      return Tap(selected: id == selected, onTap: () async { if (app.isLocked(kind, id) && !await askPin(context)) return; onPick(id); },
          onLong: ic != null ? null : () => _menu(context, app, id, n), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
            if (ic != null) Padding(padding: const EdgeInsets.only(right: 10), child: Icon(ic, size: 18, color: kAccent)), Expanded(child: Text(n, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: id == selected ? FontWeight.w700 : FontWeight.w500))),
            if (lk && app.hasPin) const Icon(Icons.lock_outline, size: 16, color: kMuted) else if (k != null) Text('$k', style: const TextStyle(color: kMuted, fontSize: 12))])));
    });
  }
  Future<void> _menu(BuildContext context, AppState app, String id, String n) async {
    if (!app.hasPin) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Kategori kilitlemek için önce Ayarlar\'dan PIN belirle.'))); return; }
    if (!app.unlocked && !await askPin(context)) return;
    app.toggleLock(kind, id);
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(app.isMarked(kind, id) ? '"$n" kilitlendi.' : '"$n" kilidi kaldırıldı.')));
  }
}

/// Telefon icin kategori secici.
class CategoryBar extends StatelessWidget {
  final String label; final Widget Function(void Function() close) list; final Widget? trailing;
  const CategoryBar(this.label, this.list, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: Row(children: [
        Expanded(child: Tap(color: kCard, onTap: () => showModalBottomSheet(context: context, isScrollControlled: true, backgroundColor: kBg, builder: (d) => SizedBox(height: MediaQuery.sizeOf(d).height * .78, child: list(() => Navigator.pop(d)))),
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12), child: Row(children: [const Icon(Icons.folder_open_rounded, size: 20, color: kAccent), const SizedBox(width: 10), Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))), const Icon(Icons.expand_more)])))),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!]]));
}

class NowLine extends StatefulWidget {
  final LiveChannel ch;
  const NowLine(this.ch, {super.key});
  @override State<NowLine> createState() => _NowLineState();
}
class _NowLineState extends State<NowLine> {
  Programme? now; Timer? _t;
  @override void initState() { super.initState(); _t = Timer(const Duration(milliseconds: 260), _get); } // hizli kaydirirken istek yagdirma
  @override void didUpdateWidget(NowLine o) { super.didUpdateWidget(o); if (o.ch.id != widget.ch.id) { now = null; _t?.cancel(); _t = Timer(const Duration(milliseconds: 260), _get); } }
  @override void dispose() { _t?.cancel(); super.dispose(); }
  Future<void> _get() async { final id = widget.ch.id, l = await AppScope.read(context).epg(widget.ch); if (mounted && widget.ch.id == id) setState(() => now = l.where((e) => e.isNow()).firstOrNull); }
  @override
  Widget build(BuildContext context) => now == null ? const SizedBox(height: 18) : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${hm(now!.start)}  ${now!.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kMuted, fontSize: 12.5)), const SizedBox(height: 4),
        ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(value: now!.progress(), minHeight: 2.5, backgroundColor: kLine))]);
}

class LiveScreen extends StatefulWidget { const LiveScreen({super.key}); @override State<LiveScreen> createState() => _LiveState(); }
class _LiveState extends State<LiveScreen> {
  String cat = kAll; LiveChannel? focus;
  List<LiveChannel> _list(AppState app) => switch (cat) {
        kAll => app.live, kFav => [for (final c in app.live) if (app.isFav(c.key)) c],
        kRecent => () { final m = {for (final c in app.live) c.key: c}; return [for (final h in app.history) ?m[h.key]]; }(),
        _ => app.isLocked(Kind.live, cat) ? const [] : [for (final c in app.catalog.live) if (c.categoryId == cat) c] };
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), list = _list(app), counts = <String, int>{};
    for (final c in app.catalog.live) { counts[c.categoryId] = (counts[c.categoryId] ?? 0) + 1; }
    Widget cats([VoidCallback? done]) => CategoryList(kind: Kind.live, cats: app.catalog.liveCats, counts: counts, selected: cat, total: app.live.length, recent: true, onPick: (v) { setState(() { cat = v; focus = null; }); done?.call(); });
    final label = switch (cat) { kAll => 'Tüm kanallar', kFav => 'Favoriler', kRecent => 'Son izlenenler', _ => app.catalog.liveCats.where((c) => c.id == cat).firstOrNull?.name ?? 'Kanallar' };
    final tools = [
      IconButton.filledTonal(tooltip: 'Yayın akışı', onPressed: list.isEmpty ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => GuideScreen(list, label))), icon: const Icon(Icons.view_timeline_outlined)),
      IconButton.filledTonal(tooltip: 'Çoklu ekran', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MultiScreen(_pick))), icon: const Icon(Icons.grid_view_rounded))];
    final body = list.isEmpty ? EmptyNote(cat == kFav ? Icons.favorite_border : Icons.tv_off_rounded, cat == kFav ? 'Henüz favori kanal yok' : cat == kRecent ? 'Henüz kanal izlemedin' : 'Bu bölümde kanal yok', text: cat == kFav ? 'Bir kanala uzun basarak favorilere ekleyebilirsin.' : null)
        : ListView.builder(padding: const EdgeInsets.fromLTRB(8, 0, 8, 12), itemExtent: 70, itemCount: list.length, itemBuilder: (_, i) { final c = list[i];
            return Tap(selected: isWide(context) && focus?.id == c.id, onTap: () => openLive(context, list, i), onLong: () => app.toggleFav(c.key), onFocus: (_) { if (focus?.id != c.id) setState(() => focus = c); }, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Row(children: [
              SizedBox(width: 40, child: Text('${c.number}', textAlign: TextAlign.center, maxLines: 1, style: const TextStyle(color: kMuted, fontSize: 12))),
              ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 62, height: 46, child: NetImage(c.logo, c.name, fit: BoxFit.contain, cacheWidth: 62))), const SizedBox(width: 12),
              Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)), const SizedBox(height: 3), NowLine(c)])),
              if (c.archiveDays > 0) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.history_rounded, size: 17, color: kMuted)), if (app.isFav(c.key)) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.favorite, size: 16, color: kAccent)),
              ExcludeFocus(child: IconButton(tooltip: 'Program akışı', onPressed: () => MediaQuery.sizeOf(context).width >= 1100 ? setState(() => focus = c) : showSchedule(context, c), icon: const Icon(Icons.chevron_right, color: kMuted)))])));
          });
    if (!isWide(context)) return Column(children: [CategoryBar(label, (close) => cats(close), trailing: Row(children: [tools[0], const SizedBox(width: 4), tools[1]])), Expanded(child: body)]);
    final f = focus ?? list.firstOrNull;
    return Row(children: [SizedBox(width: 230, child: cats()), const VerticalDivider(width: 1), Expanded(flex: 3, child: Column(children: [Padding(padding: const EdgeInsets.fromLTRB(16, 8, 8, 8), child: Row(children: [Expanded(child: Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))), ...tools])), Expanded(child: body)])),
      if (MediaQuery.sizeOf(context).width >= 1100) ...[const VerticalDivider(width: 1), Expanded(flex: 2, child: f == null ? const SizedBox() : Schedule(f, key: ValueKey(f.id)))]]);
  }
  static Future<LiveChannel?> _pick(BuildContext context) => Navigator.push<LiveChannel>(context, MaterialPageRoute(builder: (_) => const ChannelPicker()));
}

class ChannelPicker extends StatefulWidget { const ChannelPicker({super.key}); @override State<ChannelPicker> createState() => _PickState(); }
class _PickState extends State<ChannelPicker> {
  String q = '';
  @override
  Widget build(BuildContext context) { final app = AppScope.of(context), k = fold(q); final l = [for (final c in app.live) if (k.isEmpty || fold(c.name).contains(k)) c]..sort((a, b) => (app.isFav(b.key) ? 1 : 0) - (app.isFav(a.key) ? 1 : 0));
    return Scaffold(appBar: AppBar(title: TextField(autofocus: false, decoration: const InputDecoration(hintText: 'Kanal ara', isDense: true, prefixIcon: Icon(Icons.search)), onChanged: (v) => setState(() => q = v))),
        body: ListView.builder(itemExtent: 60, itemCount: l.length, itemBuilder: (_, i) => Tap(autofocus: i == 0, onTap: () => Navigator.pop(context, l[i]), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Row(children: [SizedBox(width: 56, height: 40, child: NetImage(l[i].logo, l[i].name, fit: BoxFit.contain, cacheWidth: 56)), const SizedBox(width: 14), Expanded(child: Text(l[i].name)), if (app.isFav(l[i].key)) const Icon(Icons.favorite, size: 16, color: kAccent)]))))); }
}

void showSchedule(BuildContext context, LiveChannel c) => showModalBottomSheet(context: context, isScrollControlled: true, backgroundColor: kBg, builder: (d) => SizedBox(height: MediaQuery.sizeOf(d).height * .82, child: Schedule(c)));

/// Bir kanalin gun gun program akisi; arsivi olanlarda gecmis program oynatilir.
class Schedule extends StatefulWidget { final LiveChannel ch; const Schedule(this.ch, {super.key}); @override State<Schedule> createState() => _SchState(); }
class _SchState extends State<Schedule> {
  late final Future<List<Programme>> f = AppScope.read(context).epg(widget.ch, full: true); String? day;
  bool _init = false; late Future<List<Programme>> fut;
  @override void didChangeDependencies() { super.didChangeDependencies(); if (!_init) { _init = true; fut = f; } }
  @override
  Widget build(BuildContext context) { final app = AppScope.of(context), c = widget.ch;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 16, 8, 10), child: Row(children: [SizedBox(width: 60, height: 44, child: NetImage(c.logo, c.name, fit: BoxFit.contain, cacheWidth: 60)), const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)), if (c.archiveDays > 0) Text('${c.archiveDays} gün geri izlenebilir', style: const TextStyle(color: kAccent, fontSize: 12.5))])),
        IconButton(tooltip: 'Favori', onPressed: () => app.toggleFav(c.key), icon: Icon(app.isFav(c.key) ? Icons.favorite : Icons.favorite_border, color: app.isFav(c.key) ? kAccent : null)),
        IconButton.filled(tooltip: 'İzle', onPressed: () => openLive(context, [c], 0), icon: const Icon(Icons.play_arrow_rounded))])),
      Expanded(child: FutureBuilder<List<Programme>>(future: fut, builder: (_, s) {
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final l = s.data!; if (l.isEmpty) return const EmptyNote(Icons.event_busy_rounded, 'Program bilgisi yok', text: 'Sağlayıcın bu kanal için yayın akışı vermiyor.');
        final days = <String>[]; for (final p in l) { final d = dayName(p.start); if (!days.contains(d)) days.add(d); }
        final sel = day ?? (days.contains('Bugün') ? 'Bugün' : days.first), rows = [for (final p in l) if (dayName(p.start) == sel) p], n = DateTime.now();
        final at = rows.indexWhere((p) => p.end.isAfter(n));
        return Column(children: [SizedBox(height: 44, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [for (final d in days) Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(d), selected: d == sel, showCheckmark: false, onSelected: (_) => setState(() => day = d)))])),
          Expanded(child: ListView.builder(key: ValueKey(sel), controller: ScrollController(initialScrollOffset: at > 1 ? (at - 1) * 66.0 : 0), itemExtent: 66, padding: const EdgeInsets.fromLTRB(8, 6, 8, 16), itemCount: rows.length, itemBuilder: (_, i) { final p = rows[i], now = p.isNow(n), past = p.end.isBefore(n);
            final can = past && c.archiveDays > 0 && n.difference(p.start).inDays < c.archiveDays;
            return Tap(selected: now, onTap: () => now ? openLive(context, [c], 0) : can ? _arch(p) : _info(p), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Row(children: [SizedBox(width: 50, child: Text(hm(p.start), style: TextStyle(fontWeight: FontWeight.w700, color: now ? kAccent : past ? kMuted : null))),
              Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: past && !can ? kMuted : null)), if (p.desc.isNotEmpty) Text(p.desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kMuted, fontSize: 12.5))])),
              if (now) const Icon(Icons.play_circle_fill, color: kAccent) else if (can) const Icon(Icons.replay_circle_filled_rounded, color: Colors.white70)]))); }))]);
      }))]); }
  void _arch(Programme p) { final app = AppScope.read(context), u = app.source!.catchupUrl(widget.ch, app.epgShift == 0 ? p : Programme(title: p.title, start: p.start.subtract(Duration(hours: app.epgShift)), end: p.end.subtract(Duration(hours: app.epgShift)), rawStart: p.rawStart));
    if (u == null) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bu kanalın arşiv biçimi desteklenmiyor.'))); return; }
    Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerScreen.vod([VodItem(title: p.title, sub: '${widget.ch.name} · ${dayName(p.start)} ${hm(p.start)}', url: u)]))); }
  void _info(Programme p) => showDialog(context: context, builder: (d) => AlertDialog(title: Text(p.title), content: SingleChildScrollView(child: Text('${dayName(p.start)}  ${hm(p.start)} – ${hm(p.end)}\n\n${p.desc.isEmpty ? 'Açıklama yok.' : p.desc}')), actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Kapat'))]));
}

/// Zaman cizelgesi: solda kanallar sabit, sagda programlar birlikte kayar.
class GuideScreen extends StatefulWidget { final List<LiveChannel> channels; final String title; const GuideScreen(this.channels, this.title, {super.key}); @override State<GuideScreen> createState() => _GuideState(); }
class _GuideState extends State<GuideScreen> {
  static const pxMin = 4.6, hours = 30, rowH = 62.0;
  late final DateTime t0; final off = ValueNotifier<double>(0); double view = 600; Timer? _t;
  @override void initState() { super.initState(); final n = DateTime.now(); t0 = DateTime(n.year, n.month, n.day, n.hour).subtract(const Duration(hours: 6)); off.value = _x(n) - 90; _t = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {})); }
  @override void dispose() { _t?.cancel(); off.dispose(); super.dispose(); }
  double _x(DateTime t) => t.difference(t0).inSeconds / 60 * pxMin;
  void _move(double d) => off.value = (off.value + d).clamp(0.0, (hours * 60 * pxMin - view).clamp(0.0, double.infinity));
  @override
  Widget build(BuildContext context) { final side = isWide(context) ? 190.0 : 104.0;
    return Scaffold(appBar: AppBar(title: Text('Yayın akışı · ${widget.title}'), actions: [IconButton(tooltip: 'Geri', onPressed: () => _move(-60 * pxMin), icon: const Icon(Icons.chevron_left)), TextButton(onPressed: () => off.value = _x(DateTime.now()) - 90, child: const Text('Şimdi')), IconButton(tooltip: 'İleri', onPressed: () => _move(60 * pxMin), icon: const Icon(Icons.chevron_right))]),
      body: SafeArea(child: LayoutBuilder(builder: (_, b) { view = b.maxWidth - side; return GestureDetector(onHorizontalDragUpdate: (d) => _move(-d.delta.dx), child: Column(children: [
        SizedBox(height: 30, child: Row(children: [SizedBox(width: side), Expanded(child: ClipRect(child: _slide(Stack(children: [for (var h = 0; h < hours; h++) Positioned(left: h * 60 * pxMin, top: 6, child: Text('${h == 0 || t0.add(Duration(hours: h)).hour == 0 ? '${dayName(t0.add(Duration(hours: h)))} ' : ''}${hm(t0.add(Duration(hours: h)))}', style: const TextStyle(color: kMuted, fontSize: 12.5)))]))))])),
        Expanded(child: ListView.builder(itemExtent: rowH, itemCount: widget.channels.length, itemBuilder: (_, i) { final c = widget.channels[i]; return Row(children: [
          SizedBox(width: side, child: Tap(autofocus: i == 0, onTap: () => openLive(context, widget.channels, i), child: Padding(padding: const EdgeInsets.all(6), child: Row(children: [if (side > 150) Padding(padding: const EdgeInsets.only(right: 8), child: SizedBox(width: 46, child: NetImage(c.logo, c.name, fit: BoxFit.contain, cacheWidth: 46))), Expanded(child: Text(c.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)))])))),
          Expanded(child: ClipRect(child: _slide(_Row(c, this))))]); }))])); }))); }
  Widget _slide(Widget child) => ValueListenableBuilder<double>(valueListenable: off, builder: (_, v, w) => Transform.translate(offset: Offset(-v, 0), child: w), child: OverflowBox(alignment: Alignment.topLeft, maxWidth: hours * 60 * pxMin, minWidth: hours * 60 * pxMin, child: child));
}
class _Row extends StatefulWidget { final LiveChannel c; final _GuideState g; const _Row(this.c, this.g); @override State<_Row> createState() => _RowState(); }
class _RowState extends State<_Row> {
  List<Programme>? l; Timer? _t;
  @override void initState() { super.initState(); _t = Timer(const Duration(milliseconds: 200), () async { final r = await AppScope.read(context).epg(widget.c, full: true); if (mounted) setState(() => l = r); }); }
  @override void dispose() { _t?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) { final g = widget.g, end = g.t0.add(const Duration(hours: _GuideState.hours)), n = DateTime.now();
    return Stack(children: [for (final p in l ?? const <Programme>[]) if (p.end.isAfter(g.t0) && p.start.isBefore(end)) () { final a = g._x(p.start).clamp(0.0, double.infinity), z = g._x(p.end.isAfter(end) ? end : p.end), now = p.isNow(n);
        return Positioned(left: a, width: (z - a).clamp(2.0, double.infinity), top: 2, bottom: 2, child: Container(margin: const EdgeInsets.only(right: 3), decoration: BoxDecoration(color: now ? const Color(0x33FFB224) : kCard, borderRadius: BorderRadius.circular(7), border: Border.all(color: now ? const Color(0x88FFB224) : kLine)),
            child: ExcludeFocus(child: InkWell(onTap: () => now ? openLive(context, [widget.c], 0) : showSchedule(context, widget.c), child: ValueListenableBuilder<double>(valueListenable: g.off, builder: (_, v, w) => Padding(padding: EdgeInsets.fromLTRB(8 + (v - a).clamp(0.0, (z - a - 60).clamp(0.0, double.infinity)), 6, 8, 6), child: w), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)), Text('${hm(p.start)} – ${hm(p.end)}', maxLines: 1, overflow: TextOverflow.clip, style: const TextStyle(fontSize: 11, color: kMuted))])))))); }(),
      if (l != null && l!.isEmpty) Positioned(left: g._x(n) - 80, top: 20, child: const Text('Program bilgisi yok', style: TextStyle(color: kMuted, fontSize: 12.5))),
      Positioned(left: g._x(n), top: 0, bottom: 0, width: 2, child: const ColoredBox(color: Color(0xFFFF4D4D)))]); }
}
