// iPhone benzeticisinde deneme (GitHub'daki Mac'te):  flutter test integration_test/ios_test.dart -d <benzetici> --dart-define=AZD_WG=/yol/istemci.conf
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
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

const panel = 'http://127.0.0.1:9100', wg = String.fromEnvironment('AZD_WG');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive; MediaKit.ensureInitialized();
  Future<void> wait(WidgetTester t, bool Function() ok, String what, {int secs = 40}) async { final e = DateTime.now().add(Duration(seconds: secs)); while (!ok()) { if (DateTime.now().isAfter(e)) fail('Zaman aşımı: $what'); await t.pump(const Duration(milliseconds: 100)); } debugPrint('TAMAM: $what'); }
  Future<AppState> boot(WidgetTester t, String server) async { (await SharedPreferences.getInstance()).clear(); final a = AppState(secrets: PrefSecrets()); await t.pumpWidget(AzdApp(a)); await a.init(); await t.pump(); if (server.contains('10.9')) { a.vpn.confs = [VpnConf('Ev', File(wg).readAsStringSync())]; await a.vpn.start(); expect(a.vpn.error, null); expect(await a.vpn.settle(15), isTrue, reason: 'el sikisma'); debugPrint('TAMAM: VPN el sikisti'); } await a.addProfile(Profile(id: 'p', name: 'Mini', type: SourceType.xtream, server: server, username: 'azad', password: 'x')); await wait(t, () => find.byType(Shell).evaluate().isNotEmpty, 'ana ekran'); return a; }
  Future<int> open() async { final c = HttpClient(); final r = await (await c.getUrl(Uri.parse('$panel/acik'))).close(); final n = int.parse(await utf8.decodeStream(r)); c.close(); return n; }
  PlayerScreenState pl(WidgetTester t) => t.state<PlayerScreenState>(find.byType(PlayerScreen));

  /// Sistem oynaticisi gercekten ilerliyor mu: 10 sn'de bir gelen konum olayina bakar.
  Future<void> apple(WidgetTester t, AppState a, String what, Future<void> Function() start, double least) async {
    final old = Native.onApple; Map? last; Native.onApple = (m) { last = m; debugPrint('apple: $m'); old?.call(m); }; await start(); await wait(t, () => last != null && (last!['olay'] == 'hata' || (last!['konum'] as num) >= least), what, secs: 60); expect(last!['olay'], isNot('hata')); Native.onApple = old;
  }

  testWidgets('canli yayin, kayit, Apple oynaticisi ve arka planda acik kalma', (t) async {
    final a = await boot(t, panel); final c = t.element(find.byType(Shell)); playLive(c, a.live, 0); await wait(t, () => find.byType(PlayerScreen).evaluate().isNotEmpty && pl(t).started, 'canli yayin acildi');
    final h = await a.hub(a.live[1]); await a.recorder.start(h, key: 'x', title: 'Kayıt'); await wait(t, () => a.recorder.secs > 6, 'kayit ilerliyor'); final s = await a.recorder.stop(); expect(s!.bytes, greaterThan(50000)); expect(a.library.file(s).path, contains('/Documents/AZD IPTV/'));
    Navigator.of(c).pop(); await t.pump(const Duration(seconds: 1)); h.close();
    await a.apple.open(ch: a.live[0]).then((_) {}); Map? m; final o = Native.onApple; Native.onApple = (x) { m = x; debugPrint('apple: $x'); o?.call(x); };
    await wait(t, () => m != null && (m!['olay'] == 'hata' || (m!['konum'] as num) > 5), 'canli yayin Apple oynaticisinda', secs: 60); expect(m!['olay'], isNot('hata')); expect(await open(), 1); Native.onApple = o;
    await apple(t, a, 'kayit Apple oynaticisinda', () => a.apple.open(v: VodItem(title: 'Kayıt', url: '', saved: s)), 5);
    await apple(t, a, 'film Apple oynaticisinda', () => a.apple.open(v: VodItem(title: 'Film', url: a.source!.movieUrl(a.movies.first))), 9);
  }, timeout: const Timeout(Duration(minutes: 6)));

  testWidgets('VPN: panele yalniz tunelden ulasilir ve yayin oynar', (t) async {
    final a = await boot(t, 'http://10.9.0.1:9100'); playLive(t.element(find.byType(Shell)), a.live, 0); await wait(t, () => find.byType(PlayerScreen).evaluate().isNotEmpty && pl(t).started, 'yayin tunelden oynadi'); await a.vpn.poll(); expect(a.vpn.rx, greaterThan(100000)); await a.vpn.stop();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
