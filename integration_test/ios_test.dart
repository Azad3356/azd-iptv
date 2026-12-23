// iPhone benzeticisinde deneme (GitHub'daki Mac'te):  flutter test integration_test/ios_test.dart -d <benzetici> --dart-define=AZD_WG=/yol/istemci.conf
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:azd_iptv/core/app_state.dart';
import 'package:azd_iptv/core/models.dart';
import 'package:azd_iptv/core/native.dart';
import 'package:azd_iptv/core/vpn.dart';
import 'package:azd_iptv/main.dart';
import 'package:azd_iptv/ui/home.dart';
import 'package:azd_iptv/ui/launch.dart';
import 'package:azd_iptv/ui/player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

const panel = 'http://127.0.0.1:9100', wg = String.fromEnvironment('AZD_WG');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive; MediaKit.ensureInitialized();
  // Ekran gizliyken (Apple oynaticisi onde ya da uygulama arkada) Flutter kare cizmez; pump hic donmez. O zaman yalniz sure beklenir.
  Future<void> wait(WidgetTester t, bool Function() ok, String what, {int secs = 40, bool hidden = false}) async { final e = DateTime.now().add(Duration(seconds: secs)); while (!ok()) { if (DateTime.now().isAfter(e)) fail('Zaman aşımı: $what'); await (hidden ? Future.delayed(const Duration(milliseconds: 100)) : t.pump(const Duration(milliseconds: 100))); } debugPrint('TAMAM: $what'); }
  Future<void> shown(WidgetTester t, String what) async { await wait(t, () => SchedulerBinding.instance.framesEnabled, what, hidden: true); await t.pump(const Duration(milliseconds: 500)); }
  Future<AppState> boot(WidgetTester t, String server) async { (await SharedPreferences.getInstance()).clear(); final a = AppState(secrets: PrefSecrets()); await t.pumpWidget(AzdApp(a)); await a.init(); await t.pump(); if (server.contains('10.9')) { a.vpn.confs = [VpnConf('Ev', File(wg).readAsStringSync())]; await a.vpn.start(); expect(a.vpn.error, null); expect(await a.vpn.settle(15), isTrue, reason: 'el sikisma'); debugPrint('TAMAM: VPN el sikisti'); } await a.addProfile(Profile(id: 'p', name: 'Mini', type: SourceType.xtream, server: server, username: 'azad', password: 'x')); await wait(t, () => find.byType(Shell).evaluate().isNotEmpty, 'ana ekran'); return a; }
  Future<String> ask(String w) async { final c = HttpClient(); try { return await utf8.decodeStream(await (await c.getUrl(Uri.parse('$panel/$w'))).close()); } finally { c.close(); } }
  PlayerScreenState pl(WidgetTester t) => t.state<PlayerScreenState>(find.byType(PlayerScreen));

  /// Sistem oynaticisi gercekten ilerliyor mu: 10 sn'de bir gelen konum olayina bakar. ends: sonuna gelince kendi kapanmali.
  Future<void> apple(WidgetTester t, AppState a, String what, Future<void> Function() start, double least, {bool ends = false}) async {
    final old = Native.onApple; Map? last; Native.onApple = (m) { last = m; debugPrint('apple: $m'); old?.call(m); };
    try {
      await start(); await wait(t, () => last != null && (last!['olay'] == 'hata' || (last!['konum'] as num) >= least), what, secs: 60, hidden: true); expect(last!['olay'], isNot('hata'));
      if (ends) await wait(t, () => last!['olay'] == 'kapandi', '$what: bitince kapandi', hidden: true);
    } finally { await a.apple.stop(); Native.onApple = old; }
    await shown(t, '$what: uygulamaya donuldu'); expect(a.apple.on, isFalse);
  }

  testWidgets('VPN: panele yalniz tunelden ulasilir ve yayin oynar', (t) async {
    final a = await boot(t, 'http://10.9.0.1:9100'); final c = t.element(find.byType(Shell)); playLive(c, a.live, 0); await wait(t, () => find.byType(PlayerScreen).evaluate().isNotEmpty && pl(t).started, 'yayin tunelden oynadi'); await a.vpn.poll(); expect(a.vpn.rx, greaterThan(100000)); Navigator.of(c).pop(); await t.pump(const Duration(seconds: 1)); await a.vpn.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('canli yayin, kayit ve Apple oynaticisi', (t) async {
    final a = await boot(t, panel); final c = t.element(find.byType(Shell)); playLive(c, a.live, 0); await wait(t, () => find.byType(PlayerScreen).evaluate().isNotEmpty && pl(t).started, 'canli yayin acildi');
    final h = await a.hub(a.live[1]); await a.recorder.start(h, key: 'x', title: 'Kayıt'); await wait(t, () => a.recorder.secs > 6, 'kayit ilerliyor'); final s = await a.recorder.stop(); expect(s!.bytes, greaterThan(50000)); expect(a.library.file(s).path, contains('/Documents/AZD IPTV/'));
    Navigator.of(c).pop(); await t.pump(const Duration(seconds: 1)); h.close();
    await apple(t, a, 'canli yayin Apple oynaticisinda', () async { await a.apple.open(ch: a.live[0]); await Future.delayed(const Duration(seconds: 2)); expect(await ask('acik'), '1'); }, 9);
    await Future.delayed(const Duration(seconds: 1)); expect(await ask('acik'), '0', reason: 'kapaninca sunucu baglantisi birakilmali');
    await apple(t, a, 'kayit Apple oynaticisinda', () => a.apple.open(v: VodItem(title: 'Kayıt', url: '', saved: s)), 5, ends: true);
    await apple(t, a, 'film Apple oynaticisinda', () => a.apple.open(v: VodItem(title: 'Film', url: a.source!.movieUrl(a.movies.first))), 9, ends: true);
    playLive(c, a.live, 1); await wait(t, () => find.byType(PlayerScreen).evaluate().isNotEmpty && pl(t).started, 'Apple oynaticisindan sonra kendi oynaticimiz'); Navigator.of(c).pop(); await t.pump(const Duration(seconds: 1));
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('arka plan: baska uygulamaya gecince kayit surer', (t) async {
    final a = await boot(t, panel); final h = await a.hub(a.live[0]); await a.recorder.start(h, key: 'y', title: 'Arka plan'); await wait(t, () => a.recorder.secs > 3, 'kayit basladi');
    var bad = 0, last = DateTime.now(); final tick = Timer.periodic(const Duration(seconds: 1), (_) { final n = DateTime.now(); if (n.difference(last).inSeconds > 5) bad++; last = n; });
    unawaited(ask('arkaplan')); await wait(t, () => !SchedulerBinding.instance.framesEnabled, 'uygulama arkada', hidden: true); final at = a.recorder.secs; await Future.delayed(const Duration(seconds: 45)); final grew = a.recorder.secs - at; debugPrint('TAMAM: arkada 45 sn, kayit $grew sn uzadi, $bad duraklama');
    unawaited(ask('one')); await shown(t, 'one geri geldi'); tick.cancel(); final s = await a.recorder.stop(); expect(bad, 0); expect(grew, greaterThan(38)); expect(s!.secs, greaterThan(40));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
