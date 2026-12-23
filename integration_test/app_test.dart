// Sahte sunucuya karsi uctan uca test (Linux penceresinde gercek libmpv ile oynatir).
//   AZD_MOCK=http://127.0.0.1:9100 AZD_SHOTS=/klasor flutter test integration_test -d linux
import 'dart:io';
import 'package:azd_iptv/core/app_state.dart';
import 'package:azd_iptv/main.dart';
import 'package:azd_iptv/ui/common.dart';
import 'package:azd_iptv/ui/home.dart';
import 'package:azd_iptv/ui/player.dart';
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  MediaKit.ensureInitialized();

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
  Future<AppState> ready(WidgetTester t) async { (await SharedPreferences.getInstance()).clear(); final a = await boot(t); await see(t, find.text('Bağlan')); await login(t, 'gizli1'); await see(t, find.byType(Shell), secs: 25); return a; }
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
}

Future<void> showSched(WidgetTester t) => t.tap(find.byTooltip('Program akışı').first);
