import 'dart:io';
import 'package:flutter/services.dart';

/// Android (MainActivity.kt) ve iOS (AzdNative.swift) tarafindaki islevler. Masaustunde (test) sessizce yoktur.
class Native {
  static const _c = MethodChannel('azd/native');
  static final pip = ValueChannel(); // kucuk pencere acik mi
  static void Function()? onPipToggle;
  static void Function(Map)? onApple; // {olay: pip|kapandi|hata, konum, sure}
  static bool pipOk = false;

  /// Yalniz denemeler icin: telefon tarafinin yerine gecer.
  static Object? Function(String, Object?)? fake;
  static Future<T?> _call<T>(String m, [Object? a]) async { if (fake != null) return fake!(m, a) as T?; if (!Platform.isAndroid && !Platform.isIOS) return null; try { return await _c.invokeMethod<T>(m, a); } on MissingPluginException { return null; } on PlatformException { return null; } }
  static Future<void> init() async {
    _c.setMethodCallHandler((c) async { switch (c.method) { case 'pip': pip.value = c.arguments == true; case 'pipToggle': onPipToggle?.call(); case 'apple': onApple?.call(c.arguments as Map); } });
    if (Platform.isAndroid) pipOk = await _call<bool>('pipSupported') ?? false;
  }

  // --- Android kucuk pencere
  static Future<bool> enterPip() async => await _call<bool>('pipEnter') ?? false;
  /// Oynatma surerken ana ekrana donulurse kucuk pencereye gecilsin.
  static Future<void> pipState({required bool auto, required bool playing, int w = 16, int h = 9}) async { if (Platform.isAndroid) await _call<void>('pipState', {'auto': auto, 'playing': playing, 'w': w, 'h': h}); }

  // --- uzun isler (kayit, canli yansitma) ekran kapaliyken de sursun
  static final _alive = <String, String>{};
  static Future<void> keepAlive(String? text, {String tag = 'kayit'}) { text == null ? _alive.remove(tag) : _alive[tag] = text; return _call<void>('keepAlive', _alive.isEmpty ? null : _alive.values.join(' · ')); }

  // --- harici oynatici
  static Future<bool> androidExternal(String url, String title, Map<String, String> headers, int posMs) async => await _call<bool>('external', {'url': url, 'title': title, 'headers': headers, 'pos': posMs}) ?? false;
  static Future<bool> androidExternalFile(String path, String title) async => await _call<bool>('external', {'path': path, 'title': title}) ?? false;
  static Future<bool> canOpen(String url) async => await _call<bool>('canOpen', url) ?? false;
  static Future<bool> open(String url) async => await _call<bool>('open', url) ?? false;
  static Future<void> share(String path) => _call<void>('share', path);

  // --- iOS sistem oynaticisi (AirPlay ve kucuk pencere)
  static Future<bool> applePlay({required String url, required String title, String sub = '', double start = 0, bool live = false, Map<String, String> headers = const {}}) async => await _call<bool>('applePlay', {'url': url, 'title': title, 'sub': sub, 'start': start, 'live': live, 'headers': headers}) ?? false;

  static Future<void> appleStop() => _call<void>('appleStop');

  static Future<String?> vpn(String m, [String? a]) => _call<String>(m, a);
}
class ValueChannel { bool _v = false; final _l = <void Function(bool)>{}; bool get value => _v; set value(bool x) { if (x == _v) return; _v = x; for (final f in _l.toList()) { f(x); } } void add(void Function(bool) f) => _l.add(f); void remove(void Function(bool) f) => _l.remove(f); }

/// iOS'ta adres semasiyla acilabilen oynaticilar.
String _q(String u) => Uri.encodeComponent(u);
final iosPlayers = <(String, String, String Function(String))>[
  ('VLC', 'vlc-x-callback://', (u) => 'vlc-x-callback://x-callback-url/stream?url=${_q(u)}'),
  ('Infuse', 'infuse://', (u) => 'infuse://x-callback-url/play?url=${_q(u)}'),
  ('nPlayer', 'nplayer-http://', (u) => 'nplayer-$u'),
  ('Outplayer', 'outplayer://', (u) => 'outplayer://$u'),
];
