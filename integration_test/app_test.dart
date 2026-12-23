// Sahte sunucuya karsi uctan uca test (Linux penceresinde gercek libmpv ile oynatir).
//   AZD_MOCK=http://127.0.0.1:9100 AZD_SHOTS=/klasor flutter test integration_test -d linux
import 'dart:io';
import 'dart:math' show max;
import 'package:azd_iptv/core/app_state.dart';
import 'package:azd_iptv/main.dart';
import 'package:azd_iptv/ui/common.dart';
import 'package:azd_iptv/ui/home.dart';
import 'package:azd_iptv/ui/player.dart';
import 'package:azd_iptv/ui/cast.dart';
import 'package:azd_iptv/ui/library.dart';
import 'package:azd_iptv/ui/tools.dart';
import 'package:azd_iptv/core/library.dart';
import 'package:azd_iptv/core/models.dart';
import 'package:azd_iptv/core/native.dart';
import 'package:azd_iptv/core/vpn.dart';
import '../tool/fake_cast.dart';
// ignore: depend_on_referenced_packages
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

final mock = Platform.environment['AZD_MOCK']!, shots = Platform.environment['AZD_SHOTS']!, tag = Platform.environment['AZD_TAG'] ?? 'p';
/// Paralel kosu icin: yalniz adi bu metinle baslayan testler.
final only = (Platform.environment['AZD_ONLY'] ?? '').split(',');
void scenario(String n, Future<void> Function(WidgetTester) f, {Timeout? timeout}) { if (only.any(n.startsWith)) testWidgets(n, (t) async { await f(t); FocusManager.instance.primaryFocus?.unfocus(); await t.pump(const Duration(milliseconds: 200)); await t.pumpWidget(const SizedBox()); await t.pump(const Duration(seconds: 1)); }, timeout: timeout); }

/// Test makinesinde NetworkManager yok; indirme eklentisi yalniz "ag var mi" diye sorar.
class _Net extends ConnectivityPlatform { @override Future<List<ConnectivityResult>> checkConnectivity() async => [ConnectivityResult.wifi]; @override Stream<List<ConnectivityResult>> get onConnectivityChanged => Stream.value([ConnectivityResult.wifi]); }

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  MediaKit.ensureInitialized();
  ConnectivityPlatform.instance = _Net();

  Future<void> wait(WidgetTester t, bool Function() ok, String what, {int secs = 15}) async {
    final end = DateTime.now().add(Duration(seconds: secs));
    while (!ok()) { if (DateTime.now().isAfter(end)) fail('Zaman aşımı: $what'); await t.pump(const Duration(milliseconds: 100)); }
    await t.pump(const Duration(milliseconds: 350));
  }
  Future<void> see(WidgetTester t, Finder f, {int secs = 15}) => wait(t, () => f.evaluate().isNotEmpty, f.toString(), secs: secs);
  Future<void> shot(WidgetTester t, String n) async { await t.pump(const Duration(milliseconds: 700)); final r = await Process.run('import', ['-window', 'root', '$shots/$tag-$n.png']); expect(r.exitCode, 0, reason: '${r.stderr}'); }
  Future<void> tap(WidgetTester t, Finder f) async { await see(t, f); await t.ensureVisible(f.first); await t.pump(const Duration(milliseconds: 200)); await t.tap(f.first, warnIfMissed: false); await t.pump(const Duration(milliseconds: 500)); }
  Future<String> log(WidgetTester t) async => File(Platform.environment['AZD_LOG']!).readAsStringSync();
  PlayerScreenState pl(WidgetTester t) => t.state<PlayerScreenState>(find.byType(PlayerScreen));
  Future<void> playing(WidgetTester t, String what, {int secs = 25}) => wait(t, () { final s = pl(t); return s.started && s.p.state.position > const Duration(milliseconds: 700); }, what, secs: secs);
  Future<void> back(WidgetTester t) async { Navigator.of(t.element(find.byType(Scaffold).last)).pop(); await t.pump(const Duration(milliseconds: 700)); }
  Future<AppState> boot(WidgetTester t) async { final a = AppState(); await t.pumpWidget(AzdApp(a)); await a.init(); await t.pump(const Duration(milliseconds: 300)); return a; }
  Future<void> login(WidgetTester t, String pass) async {
    await t.enterText(find.widgetWithText(TextField, 'Sunucu adresi'), mock.replaceFirst('http://', '')); await t.enterText(find.widgetWithText(TextField, 'Kullanıcı adı'), 'azad'); await t.enterText(find.widgetWithText(TextField, 'Şifre'), pass);
    await tap(t, find.text('Bağlan')); }
  Future<AppState> ready(WidgetTester t, {String user = 'azad'}) async { (await SharedPreferences.getInstance()).clear(); final a = await boot(t); await see(t, find.text('Bağlan')); if (user == 'azad') { await login(t, 'gizli1'); } else { await a.addProfile(Profile(id: 'tek', name: 'Tek', type: SourceType.xtream, server: mock, username: user, password: 'gizli1')); } await see(t, find.byType(Shell), secs: 25); return a; }
  Future<void> nav(WidgetTester t, String n) => tap(t, find.descendant(of: find.byType(isWide(t.element(find.byType(Shell))) ? NavigationRail : NavigationBar), matching: find.text(n)));

  scenario('giris: yanlis sifre anlasilir hata, dogru sifre ana sayfa', (t) async {
    (await SharedPreferences.getInstance()).clear();
    final a = await boot(t); await see(t, find.text('Bağlan'));
    await login(t, 'yanlis'); await see(t, find.text('Kullanıcı adı ya da şifre hatalı.')); await shot(t, '01-giris');
    expect(a.profiles, isEmpty);
    await login(t, 'gizli1'); await see(t, find.byType(Shell), secs: 25);
    expect(a.catalog.live.length, 411); expect(a.catalog.movies.length, 304); expect(a.catalog.series.length, 3); expect(a.catalog.failed, isEmpty);
    expect(a.source!.account!.serverOffset, const Duration(hours: 1)); expect(find.textContaining('43 gün kaldı').evaluate().isNotEmpty || find.textContaining('42 gün kaldı').evaluate().isNotEmpty, isTrue);
    await shot(t, '02-ana');
  });

  scenario('canli: oynar, kanal degisir, ts acilmazsa hls, kopunca toparlanir', (t) async {
    final a = await ready(t); await nav(t, 'Canlı TV'); await see(t, find.text('TRT 1 HD')); await t.pump(const Duration(seconds: 2)); await shot(t, '03-canli');
    await tap(t, find.text('TRT 1 HD')); await playing(t, 'TRT 1 acilmali'); await t.pump(const Duration(seconds: 1)); await shot(t, '04-oynatici');
    pl(t).go(1); await playing(t, 'Kanal D'); expect(pl(t).ch.name, 'Kanal D HD');
    pl(t).jump(4); await playing(t, 'NTV: ts 404 -> hls', secs: 30); expect(await log(t), contains('/live/azad/gizli1/105.m3u8'));
    pl(t).jump(5); await playing(t, 'kopan yayin'); final n = (await log(t)).split('/106.ts').length;
    await wait(t, () => File(Platform.environment['AZD_LOG']!).readAsStringSync().split('/106.ts').length > n && pl(t).started, 'kopunca yeniden baglanma', secs: 30);
    pl(t).jump(7); await see(t, find.textContaining('Kanal açılamadı'), secs: 45); await shot(t, '05-kapali');
    await back(t); expect(a.history.length, 5);
  }, timeout: const Timeout(Duration(minutes: 4)));

  scenario('arsiv: gecmis program dogru sunucu saatiyle istenir', (t) async {
    await ready(t); await nav(t, 'Canlı TV'); await see(t, find.text('TRT 1 HD')); await showSched(t);
    await see(t, find.text('Bugün')); await t.pump(const Duration(seconds: 1)); await shot(t, '06-akis');
    await tap(t, find.byIcon(Icons.replay_circle_filled_rounded)); await playing(t, 'arsiv');
    final m = RegExp(r'/timeshift/azad/gizli1/60/(\d{4})-(\d\d)-(\d\d):(\d\d)-(\d\d)/101\.ts').allMatches(await log(t)).last;
    final srv = DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!), int.parse(m[5]!)).subtract(const Duration(hours: 1));
    expect(srv.isBefore(DateTime.now().toUtc()), isTrue); expect(DateTime.now().toUtc().difference(srv).inHours, lessThan(26)); await back(t);
  }, timeout: const Timeout(Duration(minutes: 2)));

  scenario('film: oynat, sar, ses/altyazi, kaldigi yerden devam', (t) async {
    final a = await ready(t); await nav(t, 'Filmler'); await see(t, find.text('Şampiyon')); await t.pump(const Duration(seconds: 1)); await shot(t, '07-filmler');
    await tap(t, find.text('Şampiyon')); await see(t, find.textContaining('Gerçek bir hikâyeden')); await shot(t, '08-film');
    await tap(t, find.text('Oynat')); await playing(t, 'film'); final p = pl(t).p;
    await wait(t, () => p.state.tracks.audio.where((e) => e.id != 'auto' && e.id != 'no').length == 2 && p.state.tracks.subtitle.where((e) => e.id != 'auto' && e.id != 'no').length == 1, 'ses/altyazi parcalari');
    await p.seek(const Duration(seconds: 50)); await wait(t, () => p.state.position > const Duration(seconds: 51), 'sarma'); await t.pump(const Duration(seconds: 1)); await shot(t, '09-film-oynatici');
    await back(t); await see(t, find.textContaining('Devam et')); final h = a.historyOf('movie:501')!; expect(h.pos, greaterThan(49)); expect(h.dur, inInclusiveRange(85, 95));
    await tap(t, find.textContaining('Devam et')); await playing(t, 'devam'); await wait(t, () => pl(t).p.state.position > const Duration(seconds: 46), 'kaldigi yer'); await back(t);
  }, timeout: const Timeout(Duration(minutes: 2)));

  scenario('arka plan: canli yayin kapanir ve donunce acilir, film duraklar', (t) async {
    final a = await ready(t); Future<void> life(List<AppLifecycleState> l) async { for (final e in l) { t.binding.handleAppLifecycleStateChanged(e); } }
    const out = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused], into = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];
    await nav(t, 'Canlı TV'); await tap(t, find.text('TRT 1 HD')); await playing(t, 'canli'); final n = '/101.ts'.allMatches(await log(t)).length; expect(n, 1, reason: 'tek acilis tek istek');
    await life(out); await Future.delayed(const Duration(seconds: 3)); expect(pl(t).p.state.playing, isFalse); expect('/101.ts'.allMatches(await log(t)).length, n, reason: 'arka planda yeniden baglanmamali');
    await life(into); await t.pump(const Duration(milliseconds: 300)); await playing(t, 'canli geri'); expect('/101.ts'.allMatches(await log(t)).length, n + 1); await back(t);
    await nav(t, 'Filmler'); await tap(t, find.text('Şampiyon')); await tap(t, find.text('Oynat')); await playing(t, 'film'); await pl(t).p.seek(const Duration(seconds: 40)); await wait(t, () => pl(t).p.state.position > const Duration(seconds: 41), 'sarma');
    await life(out); await Future.delayed(const Duration(seconds: 2)); expect(pl(t).p.state.playing, isFalse); expect(a.historyOf('movie:501')!.pos, greaterThan(40)); final at = pl(t).p.state.position;
    await life(into); await t.pump(const Duration(seconds: 1)); expect(pl(t).p.state.position, at); await pl(t).p.play(); await wait(t, () => pl(t).p.state.position > at + const Duration(seconds: 1), 'devam'); await back(t);
  }, timeout: const Timeout(Duration(minutes: 2)));

  // iPhone tarafi taklit edilir: tek baglantili abonelikte Apple oynaticisi (kucuk pencere) acikken baska sey acilir.
  scenario('pencere: baska kanal acilinca iPhone kucuk penceresi kapanir, tek baglanti kalir', (t) async {
    final calls = <String>[]; Native.fake = (m, _) { calls.add(m); return m == 'applePlay' ? true : null; }; addTearDown(() => Native.fake = null);
    final a = await ready(t, user: 'tek'); int most() => RegExp(r'ACIK (\d+)').allMatches(File(Platform.environment['AZD_LOG']!).readAsStringSync()).map((m) => int.parse(m[1]!)).fold(0, max);
    LiveChannel ch(String n) => a.live.firstWhere((c) => c.name == n); var closed = 0; a.apple.onClosed = (_, _) => closed++;
    await a.apple.open(ch: ch('TRT 1 HD')); expect(a.apple.on, isTrue); expect(calls, contains('applePlay')); expect(a.relay.active(a.hubKey(ch('TRT 1 HD'))), isNotNull);
    await nav(t, 'Canlı TV'); await tap(t, find.text('Kanal D HD')); await playing(t, 'pencere acikken baska kanal');
    expect(calls, contains('appleStop')); expect(a.apple.on, isFalse); expect(closed, 0, reason: 'eski ekran yeniden oynatmamali'); expect(a.relay.active(a.hubKey(ch('TRT 1 HD'))), isNull); expect(pl(t).tries, 0); expect(most(), 1, reason: 'ayni anda tek baglanti'); await back(t); await t.pump(const Duration(seconds: 2)); // uygulamada da pencere, oynatici baglantiyi birakinca acilir (letGo)
    // Ikinci pencere birincinin yerini alir; kapaninca baglanti birakilir.
    await a.apple.open(ch: ch('TRT 1 HD')); await a.apple.open(ch: ch('Kanal D HD')); expect(a.relay.active(a.hubKey(ch('TRT 1 HD'))), isNull); expect(a.apple.on, isTrue); expect(most(), 1);
    Native.onApple!({'olay': 'kapandi', 'konum': 5.0, 'sure': 0}); expect(a.apple.on, isFalse); expect(a.relay.active(a.hubKey(ch('Kanal D HD'))), isNull);
  }, timeout: const Timeout(Duration(minutes: 2)));

  scenario('dizi: sezonlar, sirali bolumler, bitince sonraki bolum', (t) async {
    final a = await ready(t); await nav(t, 'Diziler'); await tap(t, find.text('Kuruluş')); await see(t, find.text('2. Sezon')); await shot(t, '10-dizi');
    await tap(t, find.text('Oynat · S1 B1')); await playing(t, 'bolum 1'); await pl(t).p.seek(const Duration(seconds: 42));
    await wait(t, () => pl(t).ix == 1 && pl(t).started, 'sonraki bolum kendiliginden', secs: 20); await back(t); expect(a.historyOf('episode:70111')!.finished, isTrue); await see(t, find.text('Devam et · S1 B2'));
    await back(t); await tap(t, find.text('Diğer').hitTestable().evaluate().isEmpty ? find.text('Boş Dizi') : find.text('Boş Dizi')); await see(t, find.text('Bu dizide henüz bölüm yok'));
  }, timeout: const Timeout(Duration(minutes: 2)));

  scenario('arama Turkce harf duyarsiz; ebeveyn kilidi icerigi gizler', (t) async {
    final a = await ready(t); await tap(t, find.byIcon(Icons.search_rounded)); await t.enterText(find.byType(TextField), 'sampiyon'); await see(t, find.text('Şampiyon')); await shot(t, '11-arama');
    await t.enterText(find.byType(TextField), 'CIGDEM isik'); await see(t, find.text('Çiğdem ve Işık')); await back(t);
    await a.setPin('4321'); a.toggleLock(Kind.live, '9'); expect(a.live.any((c) => c.name.startsWith('Yetişkin')), isFalse); expect(a.checkPin('0000'), isFalse); expect(a.live.length, 410);
    await nav(t, 'Ayarlar'); await shot(t, '12-ayarlar');
    expect(a.checkPin('4321'), isTrue); expect(a.live.length, 411); await a.setPin('');
  }, timeout: const Timeout(Duration(minutes: 2)));

  scenario('M3U adresi: kanal, dizi ve XMLTV; yayin akisi cizelgesi; coklu ekran', (t) async {
    (await SharedPreferences.getInstance()).clear(); final a = await boot(t); await tap(t, find.text('M3U adresi')); await t.enterText(find.widgetWithText(TextField, 'M3U adresi').last, '$mock/liste.m3u'); await tap(t, find.text('Bağlan')); await see(t, find.byType(Shell));
    expect(a.catalog.live.length, 6); expect(a.catalog.series.single.name, 'Deneme'); expect((await a.epg(a.live.first)).first.title, startsWith('XMLTV'));
    await nav(t, 'Canlı TV'); await tap(t, find.byIcon(Icons.view_timeline_outlined)); await t.pump(const Duration(seconds: 2)); await shot(t, '13-cizelge'); await back(t);
    await tap(t, find.byIcon(Icons.grid_view_rounded)); for (var i = 0; i < 2; i++) { await tap(t, find.text('Kanal ekle')); await tap(t, find.text(i == 0 ? 'TRT 1 HD' : 'Show TV')); await t.pump(const Duration(seconds: 1)); }
    await t.pump(const Duration(seconds: 4)); await shot(t, '14-coklu'); await back(t);
  }, timeout: const Timeout(Duration(minutes: 2)));

  // Yalniz genis ekranda: dokunmadan, sadece kumanda tuslariyla.
  scenario('tv: yalniz kumandayla kanal acilir, degisir, geri donulur', (t) async {
    final a = await ready(t);
    String focused() { final o = <String>[]; void walk(Element e) { final w = e.widget; if (w is Text && w.data != null) o.add(w.data!); e.visitChildren(walk); } final c = FocusManager.instance.primaryFocus?.context; if (c != null) walk(c as Element); return o.length > 12 ? '(${o.length} yazi)' : o.join('|'); }
    Future<void> key(LogicalKeyboardKey k) async { await t.sendKeyEvent(k); await t.pump(const Duration(milliseconds: 220)); }
    final seen = <String>[];
    Future<void> reach(String txt, List<LogicalKeyboardKey> keys) async { for (final k in keys) { for (var i = 0; i < 8; i++) { if (focused().contains(txt)) return; await key(k); seen.add('${k.keyLabel}: ${focused()}'); } } if (!focused().contains(txt)) fail('Kumandayla ulasilamadi: $txt\n${seen.join('\n')}'); }
    final d = LogicalKeyboardKey.arrowDown, u = LogicalKeyboardKey.arrowUp, l = LogicalKeyboardKey.arrowLeft, r = LogicalKeyboardKey.arrowRight, ok = LogicalKeyboardKey.enter;
    await reach('Canlı TV', [d, r, l]); await shot(t, '15-kumanda'); await key(ok); await see(t, find.text('TRT 1 HD'));
    await reach('TRT 1 HD', [r, d, u]); await shot(t, '16-kumanda-liste');
    await t.sendKeyDownEvent(ok); for (var i = 0; i < 4; i++) { await t.sendKeyRepeatEvent(ok); await t.pump(const Duration(milliseconds: 50)); } await t.sendKeyUpEvent(ok); await t.pump(const Duration(milliseconds: 400));
    expect(a.isFav('live:101'), isTrue, reason: 'Tamam basili tutulunca favori'); expect(find.byType(PlayerScreen), findsNothing);
    await key(ok); await playing(t, 'kumandayla acildi');
    await key(u); expect(pl(t).ch.name, 'Kanal D HD'); await key(LogicalKeyboardKey.digit3); await wait(t, () => pl(t).ch.name == 'Show TV', 'numarayla kanal'); await playing(t, 'numara'); await shot(t, '17-kumanda-oynatici');
    await key(l); await t.pump(const Duration(milliseconds: 600)); await shot(t, '18-kumanda-kanal-listesi');
    await t.binding.handlePopRoute(); await t.pump(const Duration(milliseconds: 600)); if (find.byType(PlayerScreen).evaluate().isNotEmpty) { await t.binding.handlePopRoute(); await t.pump(const Duration(milliseconds: 900)); }
    expect(find.byType(PlayerScreen), findsNothing);
  }, timeout: const Timeout(Duration(minutes: 2)));
  int most(String l) => RegExp(r'^ACIK (\d+)$', multiLine: true).allMatches(l).fold(0, (a, m) => int.parse(m[1]!) > a ? int.parse(m[1]!) : a);
  Future<void> ctl(WidgetTester t, String tip) async { if (!pl(t).ui) { await t.tapAt(const Offset(200, 200)); await t.pump(const Duration(milliseconds: 500)); } await t.tap(find.byTooltip(tip).first); await t.pump(const Duration(milliseconds: 600)); }

  scenario('kayit: tek baglantiyla izlenirken kaydedilir, kayit oynar ve silinir', (t) async {
    final a = await ready(t, user: 'tek'); expect(a.oneLine, isTrue); await nav(t, 'Canlı TV'); await tap(t, find.text('TRT 1 HD')); await playing(t, 'canli');
    await ctl(t, 'Kaydet'); await see(t, find.textContaining('Program bitene kadar')); await shot(t, '20-kayit-secenek'); await tap(t, find.textContaining('Ben durdurana kadar')); await wait(t, () => a.recorder.on, 'kayit basladi'); await playing(t, 'kayit surerken izleme');
    await t.pump(const Duration(seconds: 5)); if (!pl(t).ui) await t.tapAt(const Offset(200, 200)); await shot(t, '21-kayit'); expect(most(await log(t)), 1, reason: 'sunucu hep tek baglanti gormeli');
    pl(t).go(1); await see(t, find.text('Kaydı durdur ve izle')); await shot(t, '22-tek-baglanti'); expect(a.recorder.on, isTrue); pl(t).go(-1); await playing(t, 'kayittaki kanala donus');
    await back(t); expect(find.textContaining('Kaydediliyor: TRT 1 HD'), findsOneWidget); final s0 = a.recorder.secs; await wait(t, () => a.recorder.secs > s0 + 3, 'oynatici kapaliyken kayit surer'); await shot(t, '23-serit');
    await tap(t, find.byTooltip('Kaydı durdur')); await wait(t, () => !a.recorder.on, 'durdu'); final s = a.library.items.single; expect(s.secs, greaterThan(8)); expect(await a.library.file(s).length(), s.bytes); await wait(t, () => a.relay.hubs.isEmpty, 'baglanti birakildi');
    await tap(t, find.byTooltip('İndirilenler ve kayıtlar')); await see(t, find.byType(LibraryScreen)); await shot(t, '24-kitaplik'); await tap(t, find.textContaining('TRT 1 HD')); await playing(t, 'kayit oynar'); expect(pl(t).p.state.duration.inSeconds, inInclusiveRange(s.secs - 3, s.secs + 3)); await pl(t).p.seek(const Duration(seconds: 6)); await wait(t, () => pl(t).p.state.position.inSeconds >= 6, 'kayitta sarma'); await back(t);
    await tap(t, find.byTooltip('Seçenekler')); await tap(t, find.text('Sil')); await tap(t, find.widgetWithText(FilledButton, 'Sil')); await see(t, find.text('Henüz bir şey yok')); expect(a.library.file(s).existsSync(), isFalse); await back(t);
  }, timeout: const Timeout(Duration(minutes: 3)));

  scenario('goruntu: yayin bilgisi nedeni gosterir, yol degisince kaldigi yerden tek baglantiyla surer', (t) async {
    final a = await ready(t, user: 'tek'); a.canView = true; await a.set(view: 0); await nav(t, 'Canlı TV'); await tap(t, find.text('TRT 1 HD')); await playing(t, 'canli');
    await ctl(t, 'Seçenekler'); await tap(t, find.textContaining('Yayın bilgisi')); await see(t, find.textContaining('Sonuç: ')); expect(find.textContaining('H264 640×360'), findsOneWidget); expect(find.textContaining('Arabellek:'), findsOneWidget); await t.pump(const Duration(seconds: 6)); await shot(t, '40-bilgi');
    final old = pl(t).p; await ctl(t, 'Seçenekler'); await tap(t, find.text('🎛️  Görüntü yolu: Yazılım')); await wait(t, () => !identical(pl(t).p, old), 'yeni oynatici'); await playing(t, 'yol degisti'); expect(a.view, 3); expect(pl(t).view, 3); expect(most(await log(t)), 1, reason: 'yol degisirken de tek baglanti'); await back(t);
    await nav(t, 'Filmler'); await tap(t, find.text('Şampiyon')); await tap(t, find.text('Oynat')); await playing(t, 'film'); await pl(t).p.seek(const Duration(seconds: 40)); await wait(t, () => pl(t).p.state.position > const Duration(seconds: 41), 'sarma');
    final film = pl(t).p; await ctl(t, 'Seçenekler'); await tap(t, find.text('🎛️  Görüntü yolu: Uyumlu')); await wait(t, () => !identical(pl(t).p, film), 'yeni oynatici'); await wait(t, () => pl(t).started && pl(t).p.state.position > const Duration(seconds: 39), 'film kaldigi yerden'); expect(pl(t).p.state.position, lessThan(const Duration(seconds: 60)));
    await a.set(view: 0);
  }, timeout: const Timeout(Duration(minutes: 2)));

  scenario('yansit: cihaza baglan, kanal, film, burada devam et', (t) async {
    final tv = await FakeCast.start(); final a = await ready(t); await nav(t, 'Canlı TV'); await tap(t, find.text('TRT 1 HD')); await playing(t, 'canli'); await ctl(t, 'Televizyona yansıt'); await see(t, find.text('IP adresiyle bağlan')); await t.pump(const Duration(seconds: 1)); await shot(t, '25-cihaz-sec');
    await tap(t, find.text('IP adresiyle bağlan')); await t.enterText(find.byType(TextField).last, '127.0.0.1:${tv.port}'); await tap(t, find.widgetWithText(FilledButton, 'Bağlan')); await see(t, find.byType(CastScreen)); await wait(t, () => a.cast.playing, 'televizyonda oynuyor', secs: 30); await shot(t, '26-yansitma');
    expect(tv.problem, ''); expect(tv.media!['streamType'], 'LIVE'); expect(most(await log(t)), 1, reason: 'telefondaki izleme kapanip tek baglantiyla yansitilmali'); expect(find.byType(PlayerScreen), findsNothing);
    a.casting.go(1); await wait(t, () => a.cast.media?.title == 'Kanal D HD' && a.cast.playing && !a.casting.loading, 'kanal degisti', secs: 30); await wait(t, () => a.relay.hubs.length == 1, 'eski kanal birakildi'); await back(t); expect(find.textContaining('Kanal D HD'), findsWidgets); await shot(t, '27-serit-yansitma');
    await nav(t, 'Filmler'); await tap(t, find.text('Şampiyon')); await tap(t, find.text('Oynat')); await see(t, find.byType(CastScreen)); await wait(t, () => tv.media!['streamType'] == 'BUFFERED' && a.cast.playing, 'film televizyonda'); expect('${tv.media!['contentId']}', '$mock/movie/azad/gizli1/501.mkv'); expect(tv.media!['contentType'], 'video/x-matroska'); await wait(t, () => a.relay.hubs.isEmpty, 'canli birakildi');
    a.cast.seek(40); await wait(t, () => tv.pos == 40, 'sarma'); await t.pump(const Duration(seconds: 1)); await shot(t, '28-film-yansitma'); await tap(t, find.text('Burada devam et')); await playing(t, 'burada', secs: 30); expect(tv.launched, isFalse); expect(pl(t).p.state.position.inSeconds, greaterThan(34)); await back(t); await tv.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  scenario('indir: film, duraklat-surdur, cevrimdisi oynat, sezon', (t) async {
    final a = await ready(t); expect(a.downloads.ok, isTrue); await nav(t, 'Filmler'); await tap(t, find.text('Dağ')); await see(t, find.text('İndir')); await shot(t, '29-film-dugmeler'); await tap(t, find.text('İndir')); final k = 'movie:502';
    await wait(t, () => (a.downloads.forKey(k)?.progress ?? 0) > .25, 'ilerleme', secs: 30); await back(t); await tap(t, find.byTooltip('İndirilenler ve kayıtlar')); await see(t, find.text('İndiriliyor')); await shot(t, '30-indiriliyor');
    await tap(t, find.byTooltip('Duraklat')); await wait(t, () => a.downloads.forKey(k)?.state == JobState.paused, 'duraklatildi'); await t.pump(const Duration(seconds: 1)); await tap(t, find.byTooltip('Sürdür')); await wait(t, () => a.library.forKey(k) != null, 'tamam', secs: 40); expect(await log(t), matches(RegExp(r'502\.mkv .*RANGE=bytes=[1-9]'))); final s = a.library.forKey(k)!; expect(a.library.file(s).lengthSync(), File(Platform.environment['AZD_MEDIA']!).lengthSync()); expect(a.library.file(s).readAsBytesSync(), File(Platform.environment['AZD_MEDIA']!).readAsBytesSync(), reason: 'surdurulen dosya birebir ayni');
    final n = '/502.mkv'.allMatches(await log(t)).length; await tap(t, find.text('Dağ')); await playing(t, 'indirilen oynar'); await pl(t).p.seek(const Duration(seconds: 30)); await wait(t, () => pl(t).p.state.position.inSeconds > 31, 'sarma'); expect('/502.mkv'.allMatches(await log(t)).length, n, reason: 'cihazdan oynamali'); await back(t); await back(t); expect(a.historyOf(k)!.pos, greaterThan(28));
    await nav(t, 'Diziler'); await tap(t, find.text('Kuruluş')); await tap(t, find.text('Sezonu indir')); await tap(t, find.widgetWithText(FilledButton, 'İndir')); final eps = a.library.items; await wait(t, () => a.library.items.where((e) => e.seriesId == '701').length >= 2 && a.downloads.jobs.isEmpty, 'sezon indi (${eps.length})', secs: 40); await shot(t, '31-sezon'); await back(t);
    for (final e in a.library.items.toList()) { await a.library.remove(e); }
  }, timeout: const Timeout(Duration(minutes: 3)));

  scenario('vpn: liste, afis, canli, film, kayit ve indirme tunelden gecer', (t) async {
    final conf = File(Platform.environment['AZD_WG']!).readAsStringSync(), port = Uri.parse(mock).port; (await SharedPreferences.getInstance()).clear(); final a = await boot(t); await see(t, find.text('Bağlan'));
    final p = Profile(id: 'v', name: 'Tünel', type: SourceType.xtream, server: 'http://10.9.0.1:$port', username: 'azad', password: 'gizli1'); // bu adres yalniz tunelin icinde var
    a.vpn.confs = [VpnConf('Ev', conf)]; await a.vpn.start(); expect(await a.vpn.settle(), isTrue, reason: a.vpn.error); await a.saveVpn(); await a.addProfile(p); await see(t, find.byType(Shell), secs: 25); expect(a.catalog.live, hasLength(411));
    await nav(t, 'Canlı TV'); await tap(t, find.text('TRT 1 HD')); await playing(t, 'canli tunelden'); await ctl(t, 'Kaydet'); await tap(t, find.textContaining('Ben durdurana kadar')); await playing(t, 'kayit tunelden'); await wait(t, () => a.recorder.secs > 3, 'kayit'); await a.recorder.stop(); await back(t);
    await nav(t, 'Filmler'); await tap(t, find.text('Şampiyon')); await tap(t, find.text('Oynat')); await playing(t, 'film tunelden'); await pl(t).p.seek(const Duration(seconds: 40)); await wait(t, () => pl(t).p.state.position.inSeconds > 41, 'sarma'); await back(t); await tap(t, find.text('İndir')); await wait(t, () => a.library.forKey('movie:501') != null, 'indirme tunelden', secs: 40); await back(t);
    await nav(t, 'Ayarlar'); await tap(t, find.text('VPN')); await see(t, find.text('Bağlı')); await t.pump(const Duration(seconds: 1)); await shot(t, '32-vpn'); expect(a.vpn.rx, greaterThan(1000000));
    final bad = conf.replaceFirst(RegExp(r'Endpoint = .*'), 'Endpoint = 127.0.0.1:9'); a.vpn.confs = [...a.vpn.confs, VpnConf('Bozuk', bad)]; a.vpn.sel = 1; await a.vpn.start(); final n = (await log(t)).length;
    await wait(t, () => a.vpn.state == VpnState.noReply, 'yanitsiz sunucu', secs: 20); await shot(t, '33-vpn-yanitsiz'); await expectLater(a.source!.load(refresh: true).timeout(const Duration(seconds: 6)), throwsA(anything)); expect((await log(t)).length, n, reason: 'tunel yokken istek cikmamali');
    await a.vpn.stop(); await back(t); for (final e in a.library.items.toList()) { await a.library.remove(e); } await a.secrets.write('vpn', null);
  }, timeout: const Timeout(Duration(minutes: 3)));

  scenario('hiz: internet ve sunucu olculur', (t) async {
    await ready(t); await nav(t, 'Ayarlar'); await shot(t, '34-ayarlar'); await tap(t, find.text('Hız testi')); await tap(t, find.text('Ölçümü başlat')); await t.pump(const Duration(seconds: 4)); await shot(t, '35-hiz'); final s = t.state<SpeedState>(find.byType(SpeedScreen)); await wait(t, () => !s.running, 'bitti', secs: 60); await shot(t, '36-hiz-sonuc');
    expect((s.netErr, s.srvErr), (null, null)); expect(s.net.down, greaterThan(50)); expect(s.net.up, greaterThan(5)); expect(s.srvOk, isTrue); expect(s.srv.down, greaterThan(20)); await back(t);
  }, timeout: const Timeout(Duration(minutes: 2)));
}

Future<void> showSched(WidgetTester t) => t.tap(find.byTooltip('Program akışı').first);
