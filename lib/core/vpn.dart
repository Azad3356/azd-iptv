import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'native.dart';

/// Uygulama ici WireGuard. Sistem VPN'i degildir: yalniz AZD IPTV'nin trafigini tasir, izin istemez.
/// Acikken tunel calismiyorsa istekler DISARI KACMAZ, hata verir.
class VpnConf { final String name, conf; const VpnConf(this.name, this.conf); Map toJson() => {'n': name, 'c': conf}; factory VpnConf.of(Map j) => VpnConf('${j['n']}', '${j['c']}'); }

String _ffi(String fn, [String? arg]) {
  final l = DynamicLibrary.open(Platform.environment['AZD_VPN_LIB'] ?? 'libazdvpn.so'), free = l.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('AzdVpnFree');
  Pointer<Utf8> r;
  if (arg != null) { final a = arg.toNativeUtf8(); try { r = l.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>), Pointer<Utf8> Function(Pointer<Utf8>)>(fn)(a); } finally { malloc.free(a); } }
  else if (fn == 'AzdVpnStatus') { r = l.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(fn)(); }
  else { l.lookupFunction<Void Function(), void Function()>(fn)(); return '{}'; }
  final s = r.toDartString(); free(r); return s;
}

enum VpnState { off, connecting, on, noReply, failed }

class Vpn extends ChangeNotifier {
  bool enabled = false; int port = 0, rx = 0, tx = 0; DateTime? handshake; String? error; List<VpnConf> confs = []; int sel = 0;
  Timer? _t; DateTime _since = DateTime.now(); int _no = 0;
  VoidCallback? onRoute; // yol degisti: acik baglantilar yenilenmeli

  VpnConf? get current => sel >= 0 && sel < confs.length ? confs[sel] : null;
  VpnState get state { if (!enabled) return VpnState.off; if (error != null) return VpnState.failed; final h = handshake; if (port > 0 && h != null && DateTime.now().difference(h).inSeconds < 200) return VpnState.on; return DateTime.now().difference(_since).inSeconds < 12 ? VpnState.connecting : VpnState.noReply; }

  /// Vekil: kapaliyken null. Acik ama tunel yoksa calismayan bir porta yonlendirir (sizinti olmasin).
  int? get proxyPort => !enabled ? null : port > 0 ? port : 1;
  String proxyFor(Uri u) { final h = u.host; return proxyPort == null || h == '127.0.0.1' || h == 'localhost' || h == '::1' ? 'DIRECT' : 'PROXY 127.0.0.1:$proxyPort'; }

  static Future<Map> _native(String fn, [String? arg]) async {
    final s = Platform.isIOS ? await Native.vpn(fn, arg) ?? '{"error":"VPN modülü yüklenemedi."}' : await Isolate.run(() => _ffi(fn, arg));
    return jsonDecode(s) as Map;
  }
  Future<void> start() async {
    final c = current; if (c == null) return; final no = ++_no;
    enabled = true; error = null; port = 0; handshake = null; rx = tx = 0; _since = DateTime.now(); notifyListeners();
    try { final r = await _native('AzdVpnStart', c.conf); if (no != _no) return; if (r['error'] != null) { error = '${r['error']}'; } else { port = (r['port'] as num).toInt(); } } catch (_) { if (no != _no) return; error = 'VPN modülü bu cihazda çalışmadı.'; }
    onRoute?.call(); notifyListeners(); _t?.cancel(); if (error == null) _t = Timer.periodic(const Duration(seconds: 2), (_) => poll());
  }
  Future<void> stop() async { _no++; enabled = false; port = 0; handshake = null; error = null; _t?.cancel(); notifyListeners(); onRoute?.call(); try { await _native('AzdVpnStop'); } catch (_) {} }
  Future<void> poll() async {
    if (!enabled || port == 0) return; final was = state;
    try { final r = await _native('AzdVpnStatus'); final h = (r['handshake'] as num? ?? 0).toInt(); if (h > 0) handshake = DateTime.fromMillisecondsSinceEpoch(h * 1000); final a = (r['rx'] as num? ?? 0).toInt(), b = (r['tx'] as num? ?? 0).toInt(); if (a != rx || b != tx || was != state) { rx = a; tx = b; notifyListeners(); } } catch (_) {}
  }
  /// Uygulama one geldi: iOS askidayken soketleri kapatmis olabilir.
  Future<void> revive() async {
    if (!enabled || error != null && port == 0) { if (enabled) await start(); return; }
    try { (await Socket.connect('127.0.0.1', port, timeout: const Duration(seconds: 1))).destroy(); await _native('AzdVpnBump'); } catch (_) { await start(); }
  }
  /// Sunucu el sikisana kadar bekler (en cok [secs]).
  Future<bool> settle([int secs = 8]) async { for (var i = 0; i < secs * 4 && enabled && error == null; i++) { await poll(); if (state == VpnState.on) return true; await Future.delayed(const Duration(milliseconds: 250)); } return state == VpnState.on; }
}

/// Uygulamadaki tum Dart HTTP isteklerini (liste, EPG, afis, aktarici) VPN'e yonlendirir.
class VpnOverrides extends HttpOverrides {
  final Vpn vpn; VpnOverrides(this.vpn);
  @override HttpClient createHttpClient(SecurityContext? context) => super.createHttpClient(context)..findProxy = vpn.proxyFor;
}
