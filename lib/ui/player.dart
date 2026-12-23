import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import 'common.dart';

class VodItem {
  final String title, sub, url;
  final HistoryItem? history; // null: gecmise yazma (arsiv)
  const VodItem({required this.title, this.sub = '', required this.url, this.history});
}

/// Ayarlari uygulanmis oynatici. Canli yayinda kopan TS baglantisini mpv kendisi de yeniler.
Player makePlayer(AppState app, {required bool live, bool small = false}) {
  final p = Player(configuration: PlayerConfiguration(title: 'AZD IPTV', bufferSize: (small ? 8 : live ? 32 : 64) * 1024 * 1024, logLevel: MPVLogLevel.error));
  final n = p.platform;
  if (n is NativePlayer) {
    unawaited(() async {
      try {
        await n.setProperty('network-timeout', '15');
        await n.setProperty('cache-secs', '${live ? app.bufferSecs : 60}');
        await n.setProperty('demuxer-readahead-secs', '${live ? app.bufferSecs : 60}');
        if (live) await n.setProperty('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_delay_max=4');
      } catch (_) {}
    }());
  }
  return p;
}
VideoController makeController(AppState app, Player p) => VideoController(p, configuration: VideoControllerConfiguration(enableHardwareAcceleration: app.hwdec));
Map<String, String> headersFor(AppState app, [LiveChannel? c]) => {'User-Agent': (c?.userAgent.isNotEmpty ?? false) ? c!.userAgent : app.userAgent, if (c != null && c.referrer.isNotEmpty) 'Referer': c.referrer};

class PlayerScreen extends StatefulWidget {
  final List<LiveChannel>? channels;
  final List<VodItem>? items;
  final int index;
  const PlayerScreen.live(this.channels, this.index, {super.key}) : items = null;
  const PlayerScreen.vod(this.items, {super.key, this.index = 0}) : channels = null;
  @override State<PlayerScreen> createState() => PlayerScreenState();
}

/// Kitaplik cozucu uyarilarini da "hata" diye bildirir (canli yayinin ilk karelerinde olagandir);
/// yeniden baglanmayi yalniz acilis hatalari baslatir, gerisini _tick icindeki takilma denetimi yakalar.
bool _fatal(String e) => e.startsWith('Failed to open') || e.startsWith('Failed to recognize') || e.startsWith('tcp:') || e.startsWith('No video or audio');

class PlayerScreenState extends State<PlayerScreen> {
  late final AppState app = AppScope.read(context);
  late final Player p = makePlayer(app, live: live);
  late final VideoController vc = makeController(app, p);
  late int ix = widget.index;
  final _subs = <StreamSubscription>[];
  final _root = FocusNode();
  Timer? _hide, _watch, _sleep, _retryT, _numT, _toastT;
  bool ui = true, lock = false, started = false, _inited = false, _alt = false;
  int tries = 0, _gen = 0;
  DateTime _lastMove = DateTime.now();
  Duration _lastPos = Duration.zero;
  String? note, toast; // note: kalici durum, toast: kisa bilgi
  bool failed = false;
  BoxFit fit = BoxFit.contain;
  DateTime? sleepAt;
  List<Programme> epg = const [];
  String num_ = '';
  int _saved = 0;
  bool _bg = false;
  late final AppLifecycleListener _life;

  bool get live => widget.channels != null;
  LiveChannel get ch => widget.channels![ix];
  VodItem get item => widget.items![ix];
  int get count => live ? widget.channels!.length : widget.items!.length;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_inited) return;
    _inited = true;
    WakelockPlus.enable().catchError((_) {});
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    _subs.addAll([
      p.stream.error.listen((e) { if (!started && _fatal(e)) _problem(); }),
      p.stream.completed.listen((d) { if (d) _ended(); }),
      p.stream.width.listen((w) { if ((w ?? 0) > 0) _ok(); }),
      p.stream.audioParams.listen((a) { if ((a.sampleRate ?? 0) > 0 && p.state.position > Duration.zero) _ok(); }), // radyo kanallari
    ]);
    _life = AppLifecycleListener(onHide: _hidden, onShow: _shown);
    _watch = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    _play();
    _poke();
  }

  // Arka planda: canli yayin kapanir (aboneligin baglantisini mesgul etmesin), film duraklar ve yeri kaydedilir.
  void _hidden() { _bg = true; _retryT?.cancel(); _save(); if (live) { p.stop(); } else { p.pause(); } }
  void _shown() { if (!_bg) return; _bg = false; if (live) { _play(); } else { if (!started) _play(); _poke(); } }

  Future<void> _play({bool keepTries = false}) async {
    final g = ++_gen;
    _retryT?.cancel();
    if (!keepTries) { tries = 0; _alt = false; }
    setState(() { started = false; failed = false; note = tries == 0 ? 'Açılıyor…' : 'Yeniden bağlanıyor… ($tries)'; });
    _lastMove = DateTime.now(); _lastPos = Duration.zero;
    String url; Duration? start; Map<String, String> h;
    if (live) {
      // Iki kez acilamazsa diger bicimi dene (ts <-> m3u8): paneller bazen yalniz birini verir.
      url = app.source!.liveUrl(ch, hls: _alt ? !app.hls : app.hls); h = headersFor(app, ch);
      if (tries == 0) { app.remember(HistoryItem(key: ch.key, id: ch.id, name: ch.name, image: ch.logo, at: DateTime.now().millisecondsSinceEpoch), notify: false); _loadEpg(); }
    } else {
      url = item.url; h = headersFor(app); final old = item.history == null ? null : app.historyOf(item.history!.key);
      final at = tries > 0 && _saved > 0 ? _saved : (old != null && !old.finished ? old.pos : 0);
      if (at > 15) start = Duration(seconds: at - 3);
    }
    try { await p.open(Media(url, httpHeaders: h, start: start)); } catch (_) { if (g == _gen) _problem(); }
  }

  void _ok() { if (!started && mounted) setState(() { started = true; tries = 0; note = null; failed = false; _lastMove = DateTime.now(); }); }

  void _problem() {
    if (!mounted || _bg || (_retryT?.isActive ?? false) || failed) return;
    tries++;
    if (tries == 2 || tries == 4) _alt = !_alt;
    if (tries > (live ? 6 : 3)) { _hide?.cancel(); setState(() { failed = true; ui = true; note = live ? 'Kanal açılamadı. Yayın kapalı olabilir ya da aboneliğinin bağlantı sınırı dolmuş olabilir.' : 'Video açılamadı. Dosya sunucuda bulunmuyor olabilir.'; }); return; }
    setState(() { started = false; note = 'Yeniden bağlanıyor… ($tries)'; });
    _retryT = Timer(Duration(milliseconds: tries == 1 ? 300 : 1200 * tries), () => _play(keepTries: true));
  }

  void _ended() {
    if (!mounted || _bg) return;
    if (live) { _problem(); return; } // canli yayin "bitmez": baglanti kopmustur
    final d = p.state.duration, pos = p.state.position;
    if (d > Duration.zero && pos < d * 0.95) { _save(); _problem(); return; }
    _save(done: true);
    if (app.autoNext && ix + 1 < count) { go(1); } else if (mounted) { Navigator.maybePop(context); }
  }

  void _tick() {
    if (!mounted || _bg) return;
    final pos = p.state.position, now = DateTime.now();
    if (pos != _lastPos) { _lastPos = pos; _lastMove = now; if (!started && pos > const Duration(milliseconds: 300) ) _ok(); }
    else if (p.state.playing && !failed && !(_retryT?.isActive ?? false) && now.difference(_lastMove) > Duration(seconds: started ? 12 : 18)) { _lastMove = now; _problem(); }
    if (!live && started && now.second % 10 == 0) _save();
    if (sleepAt != null && now.isAfter(sleepAt!)) { sleepAt = null; Navigator.maybePop(context); return; }
    if (ui) setState(() {});
  }

  void _save({bool done = false}) {
    if (live) return;
    final h = item.history, d = p.state.duration.inSeconds, s = p.state.position.inSeconds;
    if (s > 5) _saved = s;
    if (h == null || d < 30 || (s < 15 && !done)) return;
    app.remember(h.at_(done ? d : s, d), notify: false);
  }

  Future<void> _loadEpg() async { final c = ch, l = await app.epg(c); if (mounted && live && c.id == ch.id) setState(() => epg = l); }

  void go(int d) {
    if (count < 2) return;
    _save(); _saved = 0;
    setState(() { ix = (ix + d) % count; if (ix < 0) ix += count; epg = const []; });
    _play(); _poke();
  }
  void jump(int i) { if (i == ix) return; _save(); _saved = 0; setState(() { ix = i; epg = const []; }); _play(); _poke(); }

  void _poke() { _hide?.cancel(); if (!ui) setState(() => ui = true); _hide = Timer(const Duration(seconds: 5), () { if (mounted && p.state.playing && !failed) setState(() => ui = false); }); }
  void _say(String t) { _toastT?.cancel(); setState(() => toast = t); _toastT = Timer(const Duration(milliseconds: 1100), () { if (mounted) setState(() => toast = null); }); }
  void _seek(int s) { if (live) return; final d = p.state.duration; var t = p.state.position + Duration(seconds: s); if (t < Duration.zero) t = Duration.zero; if (d > Duration.zero && t > d) t = d; p.seek(t); _say('${s > 0 ? '+' : ''}$s sn'); _poke(); }
  void _toggle() { p.playOrPause(); _poke(); }
  void _volume(double v) { final n = v.clamp(0.0, 100.0); p.setVolume(n); _say('Ses %${n.round()}'); }

  @override
  void dispose() {
    _save(); _life.dispose();
    final a = app; // onceki ekran 'Devam et'i ve cubuklari hemen gostersin
    WidgetsBinding.instance.addPostFrameCallback((_) => a.touch());
    for (final t in [_hide, _watch, _sleep, _retryT, _numT, _toastT]) { t?.cancel(); }
    for (final s in _subs) { s.cancel(); }
    p.dispose(); _root.dispose();
    WakelockPlus.disable().catchError((_) {});
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  KeyEventResult _key(FocusNode n, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.goBack || k == LogicalKeyboardKey.escape) return KeyEventResult.ignored;
    if (lock) return KeyEventResult.handled;
    if (k == LogicalKeyboardKey.mediaPlayPause || k == LogicalKeyboardKey.space) { _toggle(); return KeyEventResult.handled; }
    if (k == LogicalKeyboardKey.channelUp || k == LogicalKeyboardKey.pageUp) { go(1); return KeyEventResult.handled; }
    if (k == LogicalKeyboardKey.channelDown || k == LogicalKeyboardKey.pageDown) { go(-1); return KeyEventResult.handled; }
    final digit = live && k.keyLabel.length == 1 ? int.tryParse(k.keyLabel) : null;
    if (digit != null) { _digit(digit); return KeyEventResult.handled; }
    if (!_root.hasPrimaryFocus) { _poke(); return KeyEventResult.ignored; } // odak dugmelerde: yon tuslari orada gezer
    if (k == LogicalKeyboardKey.arrowUp) { live ? go(1) : _poke(); return KeyEventResult.handled; }
    if (k == LogicalKeyboardKey.arrowDown) { if (live) { go(-1); } else { _poke(); _root.nextFocus(); } return KeyEventResult.handled; }
    if (k == LogicalKeyboardKey.arrowLeft) { live ? _openList() : _seek(-10); return KeyEventResult.handled; }
    if (k == LogicalKeyboardKey.arrowRight) { if (live) { _poke(); _root.nextFocus(); } else { _seek(10); } return KeyEventResult.handled; }
    if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter) { if (ui && !live) { _toggle(); } else { _poke(); _root.nextFocus(); } return KeyEventResult.handled; }
    return KeyEventResult.ignored;
  }
  void _digit(int d) {
    if (num_.length < 5) setState(() => num_ += '$d');
    _numT?.cancel();
    _numT = Timer(const Duration(milliseconds: 1600), () { final n = int.tryParse(num_) ?? -1, i = widget.channels!.indexWhere((c) => c.number == n); setState(() => num_ = ''); i >= 0 ? jump(i) : _say('Kanal $n yok'); });
  }

  void _openList() {
    if (!live) return;
    showGeneralDialog(context: context, barrierDismissible: true, barrierLabel: 'Kanal listesi', barrierColor: Colors.black38, transitionDuration: const Duration(milliseconds: 160),
        pageBuilder: (d, _, _) => Align(alignment: Alignment.centerLeft, child: Material(color: const Color(0xF2101520), child: SafeArea(child: SizedBox(width: 340, child: ListView.builder(
              controller: ScrollController(initialScrollOffset: (ix * 58.0 - 116).clamp(0, double.infinity)), itemExtent: 58, itemCount: count, itemBuilder: (c, i) { final x = widget.channels![i];
                return Tap(autofocus: i == ix, selected: i == ix, onTap: () { Navigator.pop(d); jump(i); }, child: Row(children: [SizedBox(width: 48, child: Text('${x.number}', textAlign: TextAlign.center, style: const TextStyle(color: kMuted, fontSize: 12))),
                  SizedBox(width: 44, height: 34, child: NetImage(x.logo, x.name, fit: BoxFit.contain, cacheWidth: 44)), const SizedBox(width: 10), Expanded(child: Text(x.name, maxLines: 1, overflow: TextOverflow.ellipsis))])); }))))));
  }

  Future<void> _sheet(String title, List<(String, bool, VoidCallback)> rows) async {
    _hide?.cancel();
    await showModalBottomSheet(context: context, backgroundColor: kCard, isScrollControlled: true, builder: (d) => SafeArea(child: ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(d).height * .8), child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 14, 12, 12), children: [
          Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
          for (final (i, (t, on, f)) in rows.indexed) Tap(autofocus: i == 0, onTap: () { Navigator.pop(d); f(); }, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13), child: Row(children: [Expanded(child: Text(t)), if (on) const Icon(Icons.check, color: kAccent, size: 20)]))),
        ]))));
    _poke();
  }
  static const _dil = {'tur': 'Türkçe', 'tr': 'Türkçe', 'eng': 'İngilizce', 'en': 'İngilizce', 'deu': 'Almanca', 'ger': 'Almanca', 'de': 'Almanca', 'fra': 'Fransızca', 'fre': 'Fransızca', 'fr': 'Fransızca', 'ara': 'Arapça', 'ar': 'Arapça', 'kur': 'Kürtçe', 'ku': 'Kürtçe', 'rus': 'Rusça', 'spa': 'İspanyolca', 'ita': 'İtalyanca', 'ori': 'Orijinal'};
  String _tn(String? title, String? lang, String id) { final l = lang == null ? '' : _dil[lang.toLowerCase()] ?? lang.toUpperCase(); return [if (l.isNotEmpty) l, if (title != null && title.isNotEmpty && title != l) title].join(' · ').ifEmpty('Parça $id'); }
  void _tracks() {
    final t = p.state.tracks, s = p.state.track;
    _sheet('Ses ve altyazı', [
      for (final a in t.audio) if (a.id != 'auto' && a.id != 'no') ('🔊  ${_tn(a.title, a.language, a.id)}', a.id == s.audio.id, () => p.setAudioTrack(a)),
      ('💬  Altyazı kapalı', s.subtitle.id == 'no', () => p.setSubtitleTrack(SubtitleTrack.no())),
      for (final a in t.subtitle) if (a.id != 'auto' && a.id != 'no') ('💬  ${_tn(a.title, a.language, a.id)}', a.id == s.subtitle.id, () => p.setSubtitleTrack(a)),
    ]);
  }
  void _more() => _sheet('Seçenekler', [
        for (final (n, f) in [('Sığdır', BoxFit.contain), ('Doldur (kırp)', BoxFit.cover), ('Ger', BoxFit.fill)]) ('🖥️  Görüntü: $n', fit == f, () => setState(() => fit = f)),
        if (!live) for (final r in [0.75, 1.0, 1.25, 1.5, 2.0]) ('⏩  Hız: ${r}x', p.state.rate == r, () => p.setRate(r)),
        for (final m in [15, 30, 60, 120]) ('🌙  $m dakika sonra kapat', false, () { setState(() => sleepAt = DateTime.now().add(Duration(minutes: m))); _say('$m dk sonra kapanacak'); }),
        if (sleepAt != null) ('🌙  Uyku zamanlayıcısını iptal et', false, () => setState(() => sleepAt = null)),
      ]);

  @override
  Widget build(BuildContext context) {
    final z = MediaQuery.sizeOf(context);
    return PopScope(canPop: !lock, child: Scaffold(backgroundColor: Colors.black, body: Focus(focusNode: _root, autofocus: true, onKeyEvent: _key, child: GestureDetector(behavior: HitTestBehavior.opaque,
        onTap: () { if (ui) { _hide?.cancel(); setState(() => ui = false); } else { _poke(); } },
        onDoubleTapDown: lock ? null : (d) => live ? _toggle() : _seek(d.localPosition.dx < z.width / 2 ? -10 : 10), onDoubleTap: lock ? null : () {},
        onVerticalDragUpdate: lock ? null : (d) { if (d.localPosition.dx > z.width / 2) _volume(p.state.volume - d.delta.dy * 100 / z.height * 1.4); },
        onHorizontalDragEnd: lock || !live ? null : (d) { final v = d.primaryVelocity ?? 0; if (v.abs() > 500) go(v < 0 ? 1 : -1); },
        child: Stack(fit: StackFit.expand, children: [
          Video(controller: vc, controls: NoVideoControls, pauseUponEnteringBackgroundMode: false, fit: fit, fill: Colors.black, wakelock: false),
          if (note == null) StreamBuilder<bool>(stream: p.stream.buffering, builder: (_, s) => s.data == true ? const Center(child: SizedBox(width: 44, height: 44, child: CircularProgressIndicator(strokeWidth: 3))) : const SizedBox()),
          if (toast != null) Align(alignment: const Alignment(0, -.55), child: _pill(toast!)),
          if (num_.isNotEmpty) Positioned(right: 30, top: 24, child: Text(num_, style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w800, color: kAccent))),
          if (lock) (ui ? Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.all(26), child: IconButton.filled(iconSize: 28, onPressed: () { setState(() => lock = false); _poke(); }, icon: const Icon(Icons.lock)))) : const SizedBox())
          else IgnorePointer(ignoring: !ui, child: ExcludeFocus(excluding: !ui, child: AnimatedOpacity(opacity: ui ? 1 : 0, duration: const Duration(milliseconds: 160), child: _controls()))),
          if (note != null && !lock) _noteBox(), // denetimlerin ustunde: dugmelerine basilabilsin
        ])))));
  }

  Widget _pill(String t) => Container(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10), decoration: BoxDecoration(color: Colors.black.withValues(alpha: .72), borderRadius: BorderRadius.circular(30)), child: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)));
  Widget _noteBox() => Center(child: Container(constraints: const BoxConstraints(maxWidth: 420), padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: Colors.black.withValues(alpha: .6), borderRadius: BorderRadius.circular(16)), child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (failed) const Icon(Icons.signal_wifi_bad, size: 38, color: kAccent) else const SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 3)),
        const SizedBox(height: 12), Text(note!, textAlign: TextAlign.center),
        if (failed) Padding(padding: const EdgeInsets.only(top: 14), child: Wrap(spacing: 10, children: [FilledButton(autofocus: true, onPressed: _play, child: const Text('Tekrar dene')), if (live && count > 1) OutlinedButton(onPressed: () => go(1), child: const Text('Sonraki kanal'))])),
      ])));

  Widget _btn(IconData i, String tip, VoidCallback f, {double size = 26, Color? c}) => IconButton(tooltip: tip, focusColor: const Color(0x66FFB224), iconSize: size, color: c ?? Colors.white, onPressed: () { _poke(); f(); }, icon: Icon(i));

  Widget _controls() {
    final now = epg.where((e) => e.isNow()).firstOrNull, next = epg.where((e) => e.start.isAfter(DateTime.now())).firstOrNull;
    final title = live ? ch.name : item.title, sub = live ? (now == null ? '' : '${hm(now.start)}–${hm(now.end)}  ${now.title}') : item.sub;
    return DecoratedBox(decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xCC000000), Color(0x22000000), Color(0x22000000), Color(0xDD000000)], stops: [0, .3, .6, 1])),
        child: SafeArea(minimum: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: Column(children: [
          Row(children: [
            _btn(Icons.arrow_back, 'Geri', () => Navigator.maybePop(context)),
            if (live) Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: SizedBox(width: 48, height: 36, child: NetImage(ch.logo, ch.name, fit: BoxFit.contain, cacheWidth: 48))),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(live ? '${ch.number}  $title' : title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFCBD2DE), fontSize: 13))])),
            if (sleepAt != null) Text('🌙 ${sleepAt!.difference(DateTime.now()).inMinutes + 1} dk  ', style: const TextStyle(color: kMuted)),
            if (live) _btn(app.isFav(ch.key) ? Icons.favorite : Icons.favorite_border, 'Favori', () => setState(() => app.toggleFav(ch.key)), c: app.isFav(ch.key) ? kAccent : null),
            _btn(Icons.lock_open, 'Ekranı kilitle', () => setState(() => lock = true)),
          ]),
          const Spacer(),
          if (!failed) StreamBuilder<bool>(stream: p.stream.playing, initialData: p.state.playing, builder: (_, s) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (count > 1) _btn(Icons.skip_previous_rounded, live ? 'Önceki kanal' : 'Önceki bölüm', () => go(-1), size: 38),
            if (!live) _btn(Icons.replay_10_rounded, '10 sn geri', () => _seek(-10), size: 38),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: _btn(s.data == true ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded, 'Oynat / duraklat', _toggle, size: 64)),
            if (!live) _btn(Icons.forward_10_rounded, '10 sn ileri', () => _seek(10), size: 38),
            if (count > 1) _btn(Icons.skip_next_rounded, live ? 'Sonraki kanal' : 'Sonraki bölüm', () => go(1), size: 38),
          ])),
          const Spacer(),
          if (live && now != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: LinearProgressIndicator(value: now.progress(), minHeight: 3, backgroundColor: Colors.white24)),
          if (!live) _seekBar(),
          Row(children: [
            if (live) ...[const SizedBox(width: 10), const Icon(Icons.circle, size: 10, color: Color(0xFFFF4D4D)), const SizedBox(width: 6), const Text('CANLI', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
              Expanded(child: Padding(padding: const EdgeInsets.only(left: 14), child: Text(next == null ? '' : 'Sırada ${hm(next.start)}  ${next.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFCBD2DE), fontSize: 13)))),
              _btn(Icons.list_rounded, 'Kanal listesi', _openList)] else const Spacer(),
            _btn(Icons.subtitles_outlined, 'Ses ve altyazı', _tracks), _btn(Icons.tune_rounded, 'Seçenekler', _more),
          ]),
        ])));
  }

  double? _drag;
  Widget _seekBar() {
    final d = p.state.duration.inMilliseconds.toDouble(), pos = p.state.position.inMilliseconds.toDouble().clamp(0.0, d <= 0 ? 0.0 : d), v = _drag ?? pos;
    return Row(children: [SizedBox(width: 66, child: Text(dur(Duration(milliseconds: v.round())), textAlign: TextAlign.center, style: const TextStyle(fontSize: 13))),
      Expanded(child: ExcludeFocus(child: Slider(value: v, max: d <= 0 ? 1 : d, secondaryTrackValue: d <= 0 ? null : p.state.buffer.inMilliseconds.toDouble().clamp(0.0, d), onChangeStart: (_) => _hide?.cancel(), onChanged: d <= 0 ? null : (x) => setState(() => _drag = x),
          onChangeEnd: (x) { p.seek(Duration(milliseconds: x.round())); setState(() => _drag = null); _poke(); }))),
      SizedBox(width: 66, child: Text(dur(p.state.duration), textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)))]);
  }
}

extension on String { String ifEmpty(String o) => isEmpty ? o : this; }

/// Ayni anda 2 ya da 4 kanal. Ses yalnizca secili karede acik.
class MultiScreen extends StatefulWidget {
  final Future<LiveChannel?> Function(BuildContext) pick;
  const MultiScreen(this.pick, {super.key});
  @override State<MultiScreen> createState() => _MultiState();
}
class _MultiState extends State<MultiScreen> {
  late final AppState app = AppScope.read(context);
  final _p = List<(LiveChannel, Player, VideoController)?>.filled(4, null);
  int n = 4, sel = 0;
  late final _life = AppLifecycleListener(onHide: () { for (final e in _p) { e?.$2.stop(); } }, onShow: () { for (final e in _p) { if (e != null) _open(e.$2, e.$1); } });
  Future<void> _open(Player p, LiveChannel c) => p.open(Media(app.source!.liveUrl(c, hls: app.hls), httpHeaders: headersFor(app, c)));
  @override void initState() { super.initState(); _life; WakelockPlus.enable().catchError((_) {}); SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]); }
  @override void dispose() { _life.dispose(); for (final e in _p) { e?.$2.dispose(); } WakelockPlus.disable().catchError((_) {}); SystemChrome.setPreferredOrientations(const []); super.dispose(); }
  void _select(int i) { setState(() => sel = i); for (var k = 0; k < 4; k++) { _p[k]?.$2.setVolume(k == i ? 100 : 0); } }
  Future<void> _add(int i) async {
    final c = await widget.pick(context); if (c == null || !mounted) return;
    _p[i]?.$2.dispose();
    final p = makePlayer(app, live: true, small: true), v = makeController(app, p);
    setState(() => _p[i] = (c, p, v)); _select(i);
    await _open(p, c);
  }
  Widget _cell(int i) { final e = _p[i];
    return Padding(padding: const EdgeInsets.all(3), child: Tap(autofocus: i == 0, radius: 8, color: kCard, onTap: () => e == null ? _add(i) : _select(i), onLong: () => _add(i), child: Container(foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: e != null && sel == i ? kAccent : Colors.transparent, width: 2)), child: e == null
        ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.add_circle_outline, size: 36, color: kMuted), SizedBox(height: 6), Text('Kanal ekle', style: TextStyle(color: kMuted))]))
        : Stack(fit: StackFit.expand, children: [IgnorePointer(child: Video(controller: e.$3, controls: NoVideoControls, pauseUponEnteringBackgroundMode: false, wakelock: false)),
            Positioned(left: 8, bottom: 6, child: Text('${sel == i ? '🔊 ' : ''}${e.$1.name}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 4)]))),
            Positioned(right: 0, top: 0, child: ExcludeFocus(child: IconButton(tooltip: 'Kapat', iconSize: 18, onPressed: () { e.$2.dispose(); setState(() => _p[i] = null); }, icon: const Icon(Icons.close))))])))); }
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: Colors.black, appBar: AppBar(toolbarHeight: 44, backgroundColor: Colors.black, title: const Text('Çoklu ekran', style: TextStyle(fontSize: 16)), actions: [
        for (final k in [2, 4]) TextButton(onPressed: () { setState(() => n = k); if (k == 2) { for (final i in [2, 3]) { _p[i]?.$2.dispose(); _p[i] = null; } if (sel > 1) _select(0); } }, child: Text('$k ekran', style: TextStyle(color: n == k ? kAccent : kMuted)))]),
      body: SafeArea(child: n == 2 ? Row(children: [Expanded(child: _cell(0)), Expanded(child: _cell(1))]) : Column(children: [for (final r in [0, 2]) Expanded(child: Row(children: [Expanded(child: _cell(r)), Expanded(child: _cell(r + 1))]))])));
}
