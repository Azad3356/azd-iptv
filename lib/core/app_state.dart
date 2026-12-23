import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'cast.dart';
import 'library.dart';
import 'models.dart';
import 'native.dart';
import 'relay.dart';
import 'session.dart';
import 'source.dart';
import 'vpn.dart';
import 'xtream.dart';

enum Kind { live, movie, series }

/// Izleme gecmisi. Adres saklanmaz: icinde kullanici adi ve sifre gecer.
class HistoryItem {
  final String key, id, name, image, seriesId, sub;
  final int pos, dur, at; // sn, sn, epoch ms
  const HistoryItem({required this.key, required this.id, required this.name, this.image = '', this.seriesId = '', this.sub = '', this.pos = 0, this.dur = 0, this.at = 0});
  double get progress => dur <= 0 ? 0 : (pos / dur).clamp(0.0, 1.0);
  bool get finished => dur > 0 && pos > dur * 0.95;
  HistoryItem at_(int p, int d) => HistoryItem(key: key, id: id, name: name, image: image, seriesId: seriesId, sub: sub, pos: p, dur: d, at: DateTime.now().millisecondsSinceEpoch);
  Map<String, dynamic> toJson() => {'k': key, 'i': id, 'n': name, 'g': image, 's': seriesId, 'u': sub, 'p': pos, 'd': dur, 'a': at};
  factory HistoryItem.fromJson(Map j) => HistoryItem(key: str(j['k']), id: str(j['i']), name: str(j['n']), image: str(j['g']), seriesId: str(j['s']), sub: str(j['u']), pos: toInt(j['p']), dur: toInt(j['d']), at: toInt(j['a']));
}

/// Sifreler cihazin guvenli deposunda durur (Android Keystore / iOS Keychain).
abstract class SecretStore { Future<String?> read(String k); Future<void> write(String k, String? v); }

class DeviceSecrets implements SecretStore {
  static const _s = FlutterSecureStorage();
  @override Future<String?> read(String k) => _s.read(key: k);
  @override Future<void> write(String k, String? v) => v == null ? _s.delete(key: k) : _s.write(key: k, value: v);
}
/// Yalnizca gelistirme/test icin (Linux'ta anahtarlik olmayabilir).
class PrefSecrets implements SecretStore {
  @override Future<String?> read(String k) async => (await SharedPreferences.getInstance()).getString('dev.$k');
  @override Future<void> write(String k, String? v) async { final p = await SharedPreferences.getInstance(); v == null ? await p.remove('dev.$k') : await p.setString('dev.$k', v); }
}

class AppState extends ChangeNotifier {
  final SecretStore secrets;
  AppState({SecretStore? secrets}) : secrets = secrets ?? (Platform.isLinux ? PrefSecrets() : DeviceSecrets());

  late SharedPreferences _p;
  late Directory _root;
  bool ready = false;
  List<Profile> profiles = [];
  Profile? profile;
  IptvSource? source;
  Catalog catalog = const Catalog();
  bool loading = false;
  String step = '';
  String? error;
  int _loadNo = 0;

  Set<String> favorites = {};
  List<HistoryItem> history = [];
  Set<String> locked = {}; // "live:12" gibi kategori anahtarlari
  String _pin = '';
  bool unlocked = false;

  // ayarlar
  bool hls = false, hwdec = true, autoNext = true, autoPip = true, external = false;
  int bufferSecs = 20, epgShift = 0;
  /// Goruntu yolu (health.dart): kullanicinin secimi ve otomatigin bu cihazda buldugu (viewSettled: hepsi denendi, en iyisi secildi).
  int view = 0, autoView = 1; final viewLoss = <int, double>{}; bool canView = Platform.isAndroid, viewSettled = false; int get viewNow => view == 0 ? autoView : view;
  String userAgent = defaultUserAgent;

  // hizmetler (profilden bagimsiz)
  final vpn = Vpn(), relay = Relay(), cast = Cast(), library = Library();
  late final recorder = Recorder(library, relay);
  late final downloads = Downloads(library, vpn);
  late final casting = CastSession(this);
  late final apple = AppleSession(this);

  Map<String, String> headers([LiveChannel? c]) => {'User-Agent': (c?.userAgent.isNotEmpty ?? false) ? c!.userAgent : userAgent, if (c != null && c.referrer.isNotEmpty) 'Referer': c.referrer};
  /// Cihazin baska bir programi/oynaticisi bu istegi bizim gibi yapamaz: VPN ya da ozel kimlik var.
  bool needsRelay([LiveChannel? c]) => vpn.enabled || userAgent != defaultUserAgent || (c != null && (c.userAgent.isNotEmpty || c.referrer.isNotEmpty));
  bool get oneLine => source?.account?.maxConnections == 1;
  /// Kanali tek baglantiyla paylastiran akis; varsa surmekte olani kullanir.
  Future<LiveHub> hub(LiveChannel c) async {
    await relay.ensure(); final h = headers(c), a = source!.liveUrl(c, hls: hls), b = source!.liveUrl(c, hls: !hls);
    return relay.hub(hubKey(c), c.name, [Src(a, h), if (b != a) Src(b, h)]);
  }
  String hubKey(LiveChannel c) => '${profile?.id}:${c.key}';
  bool hidden(Saved s) => hasPin && !unlocked && locked.contains(s.cat);

  Net _net() => Net(userAgent: userAgent);
  Directory _dir(String id) => Directory('${_root.path}/azd_iptv/$id');

  Future<void> init() async {
    _p = await SharedPreferences.getInstance();
    _root = await getApplicationSupportDirectory();
    hls = _p.getBool('hls') ?? false; hwdec = _p.getBool('hwdec') ?? true; autoNext = _p.getBool('autoNext') ?? true;
    bufferSecs = _p.getInt('buffer') ?? 20; view = _p.getInt('view') ?? (canView && !hwdec ? 3 : 0); autoView = _p.getInt('autoView') ?? 1; viewSettled = _p.getBool('viewSettled') ?? false; epgShift = _p.getInt('epgShift') ?? 0; autoPip = _p.getBool('autoPip') ?? true; external = _p.getBool('external') ?? false; userAgent = _p.getString('ua') ?? defaultUserAgent;
    try {
      final s = await secrets.read('profiles');
      if (s != null) profiles = [for (final j in jsonDecode(s) as List) Profile.fromJson((j as Map).cast<String, dynamic>())];
      _pin = await secrets.read('pin') ?? '';
    } catch (_) { profiles = []; }
    HttpOverrides.global = VpnOverrides(vpn);
    vpn.onRoute = () { relay.reconnect(); unawaited(downloads.proxy()); };
    try { final v = await secrets.read('vpn'); if (v != null) { final j = jsonDecode(v) as Map; vpn.confs = [for (final e in j['l'] as List) VpnConf.of(e as Map)]; vpn.sel = toInt(j['s']); vpn.enabled = j['on'] == true && vpn.current != null; } } catch (_) {}
    await library.init(); unawaited(Native.init());
    if (vpn.enabled) await vpn.start().timeout(const Duration(seconds: 8), onTimeout: () {}); // liste istegi tunelden once cikmasin
    await downloads.init();
    ready = true;
    final last = _p.getString('last'), p = profiles.where((e) => e.id == last).firstOrNull;
    notifyListeners();
    if (p != null) unawaited(open(p));
  }

  Future<void> saveVpn() => secrets.write('vpn', vpn.confs.isEmpty ? null : jsonEncode({'l': [for (final c in vpn.confs) c.toJson()], 's': vpn.sel, 'on': vpn.enabled}));
  /// Uygulama yeniden one geldi.
  Future<void> resumed() => _res ??= () async { try { await relay.revive(); await vpn.revive(); } finally { _res = null; } }();
  Future<void>? _res;

  Future<void> _saveProfiles() => secrets.write('profiles', jsonEncode([for (final p in profiles) p.toJson()]));

  /// Once baglanip dogrular, ancak basariliysa kaydeder.
  Future<void> addProfile(Profile p, {String? fileText}) async {
    if (p.type == SourceType.m3uUrl) {
      final x = XtreamApi.fromM3uUrl(p.m3u);
      if (x != null) { // get.php baglantisi: Xtream olarak daha zengin (EPG, dizi, arsiv)
        final q = Profile(id: p.id, name: p.name, type: SourceType.xtream, server: x.server, username: x.user, password: x.pass);
        try { await XtreamApi(q.server, q.username, q.password, _net()).login(); p = q; } catch (_) {}
      }
    }
    final d = _dir(p.id);
    if (fileText != null) { await d.create(recursive: true); await File('${d.path}/playlist.m3u').writeAsString(fileText); }
    final src = IptvSource.of(p, _net(), d);
    try {
      final c = await src.load(refresh: true, onStep: (s) { step = s; notifyListeners(); });
      profiles = [...profiles.where((e) => e.id != p.id), p];
      await _saveProfiles();
      _activate(p, src, c);
    } catch (_) {
      if (!profiles.any((e) => e.id == p.id)) { try { await d.delete(recursive: true); } catch (_) {} }
      rethrow;
    } finally { step = ''; notifyListeners(); }
  }

  void _activate(Profile p, IptvSource s, Catalog c) {
    profile = p; source = s; catalog = c; error = null; loading = false; unlocked = false; _epg.clear();
    favorites = (_p.getStringList('fav.${p.id}') ?? const []).toSet();
    locked = (_p.getStringList('lock.${p.id}') ?? const []).toSet();
    try { history = [for (final j in jsonDecode(_p.getString('hist.${p.id}') ?? '[]') as List) HistoryItem.fromJson(j as Map)]; } catch (_) { history = []; }
    unawaited(_p.setString('last', p.id));
    notifyListeners();
  }

  Future<void> open(Profile p, {bool refresh = false}) async {
    final no = ++_loadNo, s = IptvSource.of(p, _net(), _dir(p.id));
    if (profile?.id != p.id) { catalog = const Catalog(); source = null; }
    profile = p; loading = true; error = null; step = 'Bağlanıyor…'; notifyListeners();
    try {
      final c = await s.load(refresh: refresh, onStep: (t) { if (no == _loadNo) { step = t; notifyListeners(); } });
      if (no == _loadNo) _activate(p, s, c);
    } catch (e) {
      if (no != _loadNo) return;
      loading = false; error = Net.explain(e).message; notifyListeners();
    }
  }

  void close() { _loadNo++; profile = null; source = null; catalog = const Catalog(); loading = false; error = null; unawaited(_p.remove('last')); notifyListeners(); }

  Future<void> removeProfile(Profile p) async {
    profiles = profiles.where((e) => e.id != p.id).toList();
    await _saveProfiles();
    for (final k in ['fav', 'lock', 'hist']) { await _p.remove('$k.${p.id}'); }
    try { await _dir(p.id).delete(recursive: true); } catch (_) {}
    if (profile?.id == p.id) { close(); } else { notifyListeners(); }
  }

  // ---- favoriler ve gecmis
  bool isFav(String key) => favorites.contains(key);
  void toggleFav(String key) {
    favorites = {...favorites}; if (!favorites.remove(key)) favorites.add(key);
    unawaited(_p.setStringList('fav.${profile!.id}', favorites.toList())); notifyListeners();
  }
  HistoryItem? historyOf(String key) => history.where((h) => h.key == key).firstOrNull;
  void remember(HistoryItem h, {bool notify = true}) {
    if (profile == null) return;
    history = [h, ...history.where((e) => e.key != h.key && (h.seriesId.isEmpty || e.seriesId != h.seriesId))].take(120).toList();
    unawaited(_p.setString('hist.${profile!.id}', jsonEncode([for (final e in history) e.toJson()])));
    if (notify) notifyListeners();
  }
  void forget(String key) { history = history.where((e) => e.key != key).toList(); unawaited(_p.setString('hist.${profile!.id}', jsonEncode([for (final e in history) e.toJson()]))); notifyListeners(); }
  void touch() => notifyListeners();
  void clearHistory() { history = []; unawaited(_p.remove('hist.${profile!.id}')); notifyListeners(); }

  // ---- ebeveyn kilidi
  bool get hasPin => _pin.isNotEmpty;
  bool checkPin(String p) { final ok = hasPin && p == _pin; if (ok) { unlocked = true; notifyListeners(); } return ok; }
  Future<void> setPin(String p) async { await secrets.write('pin', p.isEmpty ? null : p); _pin = p; if (p.isEmpty) unlocked = false; notifyListeners(); }
  void relock() { unlocked = false; notifyListeners(); }
  bool isLocked(Kind k, String cat) => hasPin && !unlocked && locked.contains('${k.name}:$cat');
  bool isMarked(Kind k, String cat) => locked.contains('${k.name}:$cat');
  void toggleLock(Kind k, String cat) {
    locked = {...locked}; final id = '${k.name}:$cat'; if (!locked.remove(id)) locked.add(id);
    unawaited(_p.setStringList('lock.${profile!.id}', locked.toList())); notifyListeners();
  }

  // ---- gorunen icerik (kilitli kategoriler haric)
  List<LiveChannel> get live => locked.isEmpty ? catalog.live : [for (final c in catalog.live) if (!isLocked(Kind.live, c.categoryId)) c];
  List<Movie> get movies => locked.isEmpty ? catalog.movies : [for (final c in catalog.movies) if (!isLocked(Kind.movie, c.categoryId)) c];
  List<Series> get series => locked.isEmpty ? catalog.series : [for (final c in catalog.series) if (!isLocked(Kind.series, c.categoryId)) c];

  // ---- EPG: kanal basina kisa sureli onbellek, ayni anda en cok 4 istek
  final _epg = <String, (DateTime, Future<List<Programme>>)>{};
  int _busy = 0;
  final _wait = <Completer<void>>[];
  Future<List<Programme>> epg(LiveChannel c, {bool full = false}) {
    final k = '${c.id}|$full', e = _epg[k];
    if (e != null && DateTime.now().difference(e.$1) < const Duration(minutes: 10)) return e.$2;
    final f = _fetchEpg(c, full);
    _epg[k] = (DateTime.now(), f);
    return f;
  }
  Future<List<Programme>> _fetchEpg(LiveChannel c, bool full) async {
    final s = source; if (s == null) return const [];
    if (_busy >= 4) { final w = Completer<void>(); _wait.add(w); await w.future; }
    _busy++;
    try {
      final l = await s.epg(c, full: full);
      if (epgShift == 0) return l;
      final d = Duration(hours: epgShift);
      return [for (final p in l) Programme(title: p.title, desc: p.desc, start: p.start.add(d), end: p.end.add(d), rawStart: p.rawStart, archived: p.archived)];
    } catch (_) { return const []; }
    finally { _busy--; if (_wait.isNotEmpty) _wait.removeAt(0).complete(); }
  }

  // ---- ayarlar
  Future<void> set({int? view, int? autoView, bool? hls, bool? hwdec, bool? autoNext, int? buffer, int? epgShift, String? ua, bool? autoPip, bool? external}) async {
    if (view != null) { this.view = view; viewLoss.clear(); viewSettled = false; await _p.setInt('view', view); await _p.setBool('viewSettled', false); }
    if (autoView != null) { this.autoView = autoView; await _p.setInt('autoView', autoView); if (viewLoss.length >= 3) { viewSettled = true; await _p.setBool('viewSettled', true); } }
    if (autoPip != null) { this.autoPip = autoPip; await _p.setBool('autoPip', autoPip); }
    if (external != null) { this.external = external; await _p.setBool('external', external); }
    if (hls != null) { this.hls = hls; await _p.setBool('hls', hls); }
    if (hwdec != null) { this.hwdec = hwdec; await _p.setBool('hwdec', hwdec); }
    if (autoNext != null) { this.autoNext = autoNext; await _p.setBool('autoNext', autoNext); }
    if (buffer != null) { bufferSecs = buffer; await _p.setInt('buffer', buffer); }
    if (epgShift != null) { this.epgShift = epgShift; _epg.clear(); await _p.setInt('epgShift', epgShift); }
    if (ua != null) { userAgent = ua.trim().isEmpty ? defaultUserAgent : ua.trim(); await _p.setString('ua', userAgent); }
    notifyListeners();
  }
}
