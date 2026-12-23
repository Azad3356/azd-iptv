import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_state.dart';

const kBg = Color(0xFF0A0D13), kCard = Color(0xFF151A24), kLine = Color(0xFF242B38), kAccent = Color(0xFFFFB224), kMuted = Color(0xFF8D97A8);

ThemeData buildTheme() {
  final s = ColorScheme.fromSeed(seedColor: kAccent, brightness: Brightness.dark).copyWith(surface: kBg, primary: kAccent, onPrimary: const Color(0xFF1B1200), surfaceContainer: kCard, outlineVariant: kLine);
  final r = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  return ThemeData(colorScheme: s, scaffoldBackgroundColor: kBg, useMaterial3: true, dividerColor: kLine,
      appBarTheme: const AppBarTheme(backgroundColor: kBg, surfaceTintColor: Colors.transparent, titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white)),
      navigationBarTheme: const NavigationBarThemeData(backgroundColor: Color(0xFF0E121A), indicatorColor: Color(0x33FFB224), height: 66),
      navigationRailTheme: const NavigationRailThemeData(backgroundColor: Color(0xFF0E121A), indicatorColor: Color(0x33FFB224)),
      inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: kCard, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kLine)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kLine))),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: r, minimumSize: const Size(64, 50), textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: r, minimumSize: const Size(64, 50))),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating));
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);
  static AppState of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext c) => c.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

bool isWide(BuildContext c) => MediaQuery.sizeOf(c).width >= 820;

/// Dokunmatik ve TV kumandasi icin ortak tiklanabilir alan: odaklanan oge belirgin cerceve alir.
class Tap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap, onLong;
  final double radius;
  final Color? color;
  final bool autofocus, selected;
  final ValueChanged<bool>? onFocus;
  const Tap({super.key, required this.child, this.onTap, this.onLong, this.radius = 12, this.color, this.autofocus = false, this.selected = false, this.onFocus});
  @override State<Tap> createState() => _TapState();
}
class _TapState extends State<Tap> {
  bool _f = false, _down = false, _held = false;
  /// Kumandada Tamam tusunu basili tutmak, dokunmatikteki uzun basmanin karsiligi.
  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (widget.onLong == null || (e.logicalKey != LogicalKeyboardKey.select && e.logicalKey != LogicalKeyboardKey.enter)) return KeyEventResult.ignored;
    if (e is KeyDownEvent) { _down = true; _held = false; }
    else if (e is KeyRepeatEvent) { if (_down && !_held) { _held = true; widget.onLong!(); } }
    else if (e is KeyUpEvent) { final tap = _down && !_held; _down = false; if (tap) widget.onTap?.call(); }
    return KeyEventResult.handled;
  }
  @override
  Widget build(BuildContext context) => Focus(canRequestFocus: false, skipTraversal: true, onKeyEvent: _key, child: _body(context));
  Widget _body(BuildContext context) => Semantics(button: true, selected: widget.selected, child: Material(
      color: widget.selected ? const Color(0x26FFB224) : widget.color ?? Colors.transparent, borderRadius: BorderRadius.circular(widget.radius), clipBehavior: Clip.antiAlias,
      child: InkWell(autofocus: widget.autofocus, onTap: widget.onTap, onLongPress: widget.onLong, onFocusChange: (v) {
            final show = v && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
            if (show != _f) setState(() => _f = show);
            if (v) { widget.onFocus?.call(v); if (show) Scrollable.ensureVisible(context, alignment: .5, duration: const Duration(milliseconds: 120)); }
          },
          child: DecoratedBox(position: DecorationPosition.foreground, decoration: BoxDecoration(borderRadius: BorderRadius.circular(widget.radius), border: Border.all(color: _f ? kAccent : Colors.transparent, width: 2.5)), child: widget.child))));
}

class NetImage extends StatelessWidget {
  final String url, name;
  final BoxFit fit;
  final double? cacheWidth;
  const NetImage(this.url, this.name, {super.key, this.fit = BoxFit.cover, this.cacheWidth});
  Widget _ph(BuildContext c) => Container(color: const Color(0xFF1D2431), alignment: Alignment.center, padding: const EdgeInsets.all(6),
      child: FittedBox(fit: BoxFit.scaleDown, child: Text(_ini(name), style: const TextStyle(color: kMuted, fontWeight: FontWeight.w800, fontSize: 20))));
  static String _ini(String n) { final w = n.split(RegExp(r'[\s:|\-._]+')).where((e) => e.isNotEmpty).toList(); return w.isEmpty ? '•' : w.take(2).map((e) => e.characters.first.toUpperCase()).join(); }
  @override
  Widget build(BuildContext context) => !url.startsWith('http') ? _ph(context) : CachedNetworkImage(imageUrl: url, fit: fit, memCacheWidth: ((cacheWidth ?? 200) * MediaQuery.devicePixelRatioOf(context)).round(),
      fadeInDuration: const Duration(milliseconds: 120), placeholder: (c, _) => _ph(c), errorWidget: (c, _, _) => _ph(c));
}

class PosterCard extends StatelessWidget {
  final String name, image;
  final double rating, progress;
  final String? sub;
  final bool fav;
  final VoidCallback onTap;
  final VoidCallback? onLong;
  const PosterCard({super.key, required this.name, required this.image, required this.onTap, this.onLong, this.rating = 0, this.progress = 0, this.sub, this.fav = false});
  @override
  Widget build(BuildContext context) => Tap(onTap: onTap, onLong: onLong, child: Padding(padding: const EdgeInsets.all(4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(9), child: Stack(fit: StackFit.expand, children: [
          NetImage(image, name),
          if (rating > 0) Positioned(left: 6, top: 6, child: _chip('★ ${rating.toStringAsFixed(1)}')),
          if (fav) const Positioned(right: 6, top: 6, child: Icon(Icons.favorite, size: 18, color: kAccent)),
          if (progress > 0) Align(alignment: Alignment.bottomCenter, child: LinearProgressIndicator(value: progress, minHeight: 4, backgroundColor: Colors.black54, color: kAccent)),
        ]))),
        const SizedBox(height: 6),
        Text(name, maxLines: sub == null ? 2 : 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, height: 1.25, fontWeight: FontWeight.w600)),
        if (sub != null) Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: kMuted)),
      ])));
  Widget _chip(String t) => Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(6)),
      child: Text(t, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kAccent)));
}

class EmptyNote extends StatelessWidget {
  final IconData icon; final String title; final String? text; final Widget? action;
  const EmptyNote(this.icon, this.title, {super.key, this.text, this.action});
  @override
  Widget build(BuildContext context) => Center(child: SingleChildScrollView(padding: const EdgeInsets.all(28), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 46, color: kMuted), const SizedBox(height: 14), Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        if (text != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(text!, textAlign: TextAlign.center, style: const TextStyle(color: kMuted, height: 1.45))),
        if (action != null) Padding(padding: const EdgeInsets.only(top: 18), child: action!),
      ]))));
}

/// PIN sorar; dogruysa true.
Future<bool> askPin(BuildContext context) async {
  final app = AppScope.read(context), c = TextEditingController(); String? err;
  final ok = await showDialog<bool>(context: context, builder: (d) => StatefulBuilder(builder: (d, set) {
        void go() { if (app.checkPin(c.text)) { Navigator.pop(d, true); } else { c.clear(); set(() => err = 'PIN yanlış'); } }
        return AlertDialog(title: const Text('Ebeveyn kilidi'), content: TextField(controller: c, autofocus: true, obscureText: true, keyboardType: TextInputType.number, maxLength: 4,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: InputDecoration(labelText: '4 haneli PIN', errorText: err, counterText: ''), onSubmitted: (_) => go()),
            actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')), FilledButton(onPressed: go, child: const Text('Aç'))]);
      }));
  return ok ?? false;
}

String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
String dur(Duration d) { final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60; String z(int v) => v.toString().padLeft(2, '0'); return h > 0 ? '$h:${z(m)}:${z(s)}' : '${z(m)}:${z(s)}'; }
const _ay = ['Oca', 'Şub', 'Mar', 'Nis', 'May', 'Haz', 'Tem', 'Ağu', 'Eyl', 'Eki', 'Kas', 'Ara'], _gun = ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];
String dayName(DateTime d) { final n = DateTime.now(), x = DateTime(d.year, d.month, d.day).difference(DateTime(n.year, n.month, n.day)).inHours; final k = (x / 24).round(); return k == 0 ? 'Bugün' : k == -1 ? 'Dün' : k == 1 ? 'Yarın' : '${_gun[d.weekday - 1]} ${d.day} ${_ay[d.month - 1]}'; }
String fullDate(DateTime d) => '${d.day} ${_ay[d.month - 1]} ${d.year}';

/// Turkce harfe duyarsiz arama anahtari: "ŞIK ÇIĞ" ile "sik cig" eslesir.
String fold(String s) {
  const m = {'ı': 'i', 'İ': 'i', 'I': 'i', 'ş': 's', 'Ş': 's', 'ğ': 'g', 'Ğ': 'g', 'ü': 'u', 'Ü': 'u', 'ö': 'o', 'Ö': 'o', 'ç': 'c', 'Ç': 'c', 'â': 'a', 'î': 'i', 'û': 'u', 'ê': 'e'};
  final b = StringBuffer(); for (final r in s.split('')) { b.write(m[r] ?? r.toLowerCase()); } return b.toString();
}
