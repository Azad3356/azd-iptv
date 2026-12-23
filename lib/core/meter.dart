import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:media_kit/media_kit.dart';

typedef _GetC = Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>);
typedef _FreeC = Void Function(Pointer<Void>);

/// Video motorunun degerlerini AYRI bir is parcaciginda okur. mpv_get_property motor yanit verene kadar bekletir;
/// arayuzden cagrilirsa ekran donar, goruntu dogrudan yoldayken de motorla karsilikli kilitlenir.
class Meter {
  static Future<SendPort>? _port; static final _busy = <int, Future<void>>{}; static final _closed = <int>{};

  static Future<Map<String, String>> read(Player p, List<String> names) async {
    if (p.platform is! NativePlayer) return const {};
    final h = await p.handle; if (_closed.contains(h) || _busy.containsKey(h)) return const {};
    final done = Completer<void>(), reply = Completer<Map<String, String>>(), r = ReceivePort(); _busy[h] = done.future;
    r.listen((m) { r.close(); _busy.remove(h); done.complete(); if (!reply.isCompleted) reply.complete((m as Map).cast<String, String>()); });
    (await (_port ??= _start())).send((h, names, r.sendPort));
    // Motor takildiysa okuyan is parcacigi da bekler: onu birak, siradaki okuma yenisini acsin.
    return reply.future.timeout(const Duration(seconds: 3), onTimeout: () { _port = null; return const {}; });
  }

  /// Suren okuma bitmeden motoru yok etme (en cok 3 sn bekler).
  static Future<void> dispose(Player p) async {
    try { if (p.platform is NativePlayer) { final h = await p.handle; _closed.add(h); await _busy[h]?.timeout(const Duration(seconds: 3), onTimeout: () {}); Timer(const Duration(seconds: 30), () => _closed.remove(h)); } } finally { await p.dispose(); }
  }

  static Future<SendPort> _start() async { final r = ReceivePort(); await Isolate.spawn(_run, r.sendPort, debugName: 'olcum'); return await r.first as SendPort; }
  static void _run(SendPort out) {
    DynamicLibrary? lib;
    for (final n in Platform.isIOS || Platform.isMacOS ? ['Mpv.framework/Mpv'] : ['libmpv.so', 'libmpv.so.2', 'libmpv.so.1']) { try { lib = DynamicLibrary.open(n); break; } catch (_) {} }
    final get = lib?.lookupFunction<_GetC, _GetC>('mpv_get_property_string'), free = lib?.lookupFunction<_FreeC, void Function(Pointer<Void>)>('mpv_free');
    final r = ReceivePort(); out.send(r.sendPort);
    r.listen((m) {
      final (int h, List<String> names, SendPort to) = m as (int, List<String>, SendPort); final v = <String, String>{};
      if (get != null && free != null) for (final n in names) { final k = n.toNativeUtf8(), x = get(Pointer.fromAddress(h), k); calloc.free(k); if (x != nullptr) { v[n] = x.toDartString(); free(x.cast()); } }
      to.send(v);
    });
  }
}
