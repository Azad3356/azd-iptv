import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:background_downloader/background_downloader.dart' as dl;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'native.dart';
import 'relay.dart';
import 'ts.dart';
import 'vpn.dart';

/// Cihazda duran bir kayit ya da indirilmis film/bolum.
class Saved {
  final String id, title, sub, image, key, seriesId, itemId, file, cat; // cat: ebeveyn kilidi icin "live:9"
  final bool rec; final int bytes, secs, at;
  const Saved({required this.id, required this.title, this.sub = '', this.image = '', this.key = '', this.seriesId = '', this.itemId = '', required this.file, this.cat = '', this.rec = false, this.bytes = 0, this.secs = 0, required this.at});
  String get ext => file.split('.').last.toLowerCase();
  Map<String, dynamic> toJson() => {'i': id, 't': title, 'u': sub, 'g': image, 'k': key, 's': seriesId, 'm': itemId, 'f': file, 'c': cat, 'r': rec, 'b': bytes, 'd': secs, 'a': at};
  factory Saved.fromJson(Map j) => Saved(id: '${j['i']}', title: '${j['t']}', sub: '${j['u'] ?? ''}', image: '${j['g'] ?? ''}', key: '${j['k'] ?? ''}', seriesId: '${j['s'] ?? ''}', itemId: '${j['m'] ?? ''}', file: '${j['f']}', cat: '${j['c'] ?? ''}', rec: j['r'] == true, bytes: (j['b'] as num? ?? 0).toInt(), secs: (j['d'] as num? ?? 0).toInt(), at: (j['a'] as num? ?? 0).toInt());
  Saved sized(int b, int s) => Saved(id: id, title: title, sub: sub, image: image, key: key, seriesId: seriesId, itemId: itemId, file: file, cat: cat, rec: rec, bytes: b, secs: s, at: at);
}
String safeName(String s) { final t = s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f#%]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim(); final u = t.isEmpty ? 'video' : t; return u.length > 80 ? u.substring(0, 80).trim() : u; }

class Library extends ChangeNotifier {
  static const folder = 'AZD IPTV'; late Directory dir; List<Saved> items = [];
  File get _ix => File('${dir.path}/kitaplik.json');
  File file(Saved s) => File('${dir.path}/${s.file}');
  // iOS: Dosyalar uygulamasinda gorunsun diye Belgeler; Android: uygulamanin kendi alani.
  static dl.BaseDirectory get base => Platform.isIOS ? dl.BaseDirectory.applicationDocuments : dl.BaseDirectory.applicationSupport;
  Future<void> init() async {
    dir = Directory('${(Platform.isIOS ? await getApplicationDocumentsDirectory() : await getApplicationSupportDirectory()).path}/$folder'); await dir.create(recursive: true);
    try { items = [for (final j in jsonDecode(await _ix.readAsString()) as List) Saved.fromJson(j as Map)]; } catch (_) { items = []; }
    items = [for (final s in items) if (await file(s).exists()) s.rec && s.bytes == 0 ? await _recover(s) : s]; // kayit sirasinda kapanmis olabilir
    notifyListeners();
  }
  Future<Saved> _recover(Saved s) async { var t = 0.0; try { for (final l in await File('${file(s).path}.idx').readAsLines()) { t += double.tryParse(l.split(' ').first) ?? 0; } } catch (_) {} return s.sized(await file(s).length(), t.round()); }
  Future<void> _q = Future.value();
  Future<void> save() { final t = jsonEncode([for (final s in items) s.toJson()]); return _q = _q.then((_) async { final f = File('${_ix.path}.yeni'); await f.writeAsString(t, flush: true); await f.rename(_ix.path); }).catchError((_) {}); }
  void put(Saved s) { items = [s, ...items.where((e) => e.id != s.id)]; unawaited(save()); notifyListeners(); }
  Saved? forKey(String key) => items.where((e) => !e.rec && e.key == key).firstOrNull;
  Future<void> remove(Saved s, {bool delete = true}) async { items = items.where((e) => e.id != s.id).toList(); await save(); notifyListeners(); if (delete) { for (final p in [file(s).path, '${file(s).path}.idx']) { try { await File(p).delete(); } catch (_) {} } } }
  int get bytes => items.fold(0, (a, b) => a + b.bytes);
}

/// Canli yayin kaydi: yayini yeniden kodlamadan, izleme ile AYNI baglanti uzerinden dosyaya yazar.
class Recorder extends ChangeNotifier {
  final Library lib; final Relay relay; Recorder(this.lib, this.relay);
  LiveHub? hub; Saved? item; String? chKey; DateTime? until, began; double secs = 0; int bytes = 0; String? error;
  RandomAccessFile? _f; IOSink? _ix; Future<void> _w = Future.value(); Timer? _t; bool _stopping = false;
  bool get on => hub != null;

  Future<void> start(LiveHub h, {required String key, required String title, String sub = '', String image = '', String cat = '', DateTime? until}) async {
    if (on) await stop();
    String two(int x) => '$x'.padLeft(2, '0');
    final n = DateTime.now(), id = 'k${n.millisecondsSinceEpoch}', name = '${safeName(title)} ${n.year}-${two(n.month)}-${two(n.day)} ${two(n.hour)}.${two(n.minute)}.${two(n.second)}.ts';
    final s = Saved(id: id, title: title, sub: sub, image: image, file: name, cat: cat, rec: true, at: n.millisecondsSinceEpoch);
    _f = await lib.file(s).open(mode: FileMode.write); _ix = File('${lib.file(s).path}.idx').openWrite();
    hub = h; item = s; chKey = key; this.until = until; began = n; secs = 0; bytes = 0; error = null; _stopping = false; lib.put(s);
    h.tap(_seg); h.addListener(_hub); _t = Timer.periodic(const Duration(seconds: 1), (_) { final u = this.until; if (u != null && DateTime.now().isAfter(u)) { unawaited(stop()); } else { notifyListeners(); } });
    unawaited(Native.keepAlive('Kaydediliyor: $title')); notifyListeners();
  }
  void _hub() { if (hub?.closed ?? false) { error = hub?.error ?? 'Yayın kesildi.'; unawaited(stop()); } }
  void _seg(Seg s) {
    final f = _f, ix = _ix; if (f == null || ix == null) return;
    final at = bytes; bytes += s.bytes.length; secs += s.secs; ix.write('${s.secs.toStringAsFixed(3)} ${s.bytes.length} $at ${s.disc && at > 0 ? 1 : 0}\n');
    _w = _w.then((_) => f.writeFrom(s.bytes)).then((_) {}, onError: (_) { error = 'Kayıt yazılamadı. Cihazda yer kalmamış olabilir.'; unawaited(stop()); });
  }
  Future<Saved?> stop() async {
    final h = hub, s = item; if (h == null || s == null || _stopping) return null; _stopping = true; _t?.cancel(); h.removeListener(_hub);
    if (!h.closed) h.cutter.finish(); // yarim parcayi da yaz
    h.untap(_seg); final f = _f, ix = _ix; _f = null; _ix = null; try { await _w; } catch (_) {} try { await f?.close(); await ix?.close(); } catch (_) {}
    hub = null; item = null; chKey = null; until = null; unawaited(Native.keepAlive(null)); Saved? out;
    if (bytes == 0) { await lib.remove(s); error ??= 'Yayın alınamadığı için kayıt oluşmadı.'; } else { out = s.sized(bytes, secs.round()); lib.put(out); }
    notifyListeners(); return out;
  }
}

enum JobState { waiting, running, paused, failed }
class Job { final dl.DownloadTask task; final Saved item; JobState state; double progress, speed; int size; String? why; Job(this.task, this.item, this.state, {this.progress = 0, this.speed = 0, this.size = 0}); }

/// Film ve bolum indirme. Isletim sisteminin indirme hizmetiyle calisir; uygulama arka plandayken de surer.
class Downloads extends ChangeNotifier {
  static const group = 'azd'; final Library lib; final Vpn vpn; Downloads(this.lib, this.vpn);
  final jobs = <String, Job>{}; final _held = <String>{}; dl.FileDownloader get _d => dl.FileDownloader(); bool ok = false;
  Future<void> init() async {
    try {
      await proxy(); await _d.configure(globalConfig: [(dl.Config.holdingQueue, (1, null, null)), (dl.Config.checkAvailableSpace, 200)], androidConfig: [(dl.Config.useCacheDir, dl.Config.never), (dl.Config.runInForeground, dl.Config.always)]);
      _d.configureNotificationForGroup(group, running: const dl.TaskNotification('{displayName}', 'İndiriliyor · {progress}'), complete: const dl.TaskNotification('{displayName}', 'İndirildi'), error: const dl.TaskNotification('{displayName}', 'İndirilemedi'), paused: const dl.TaskNotification('{displayName}', 'Duraklatıldı'), progressBar: true);
      await _d.trackTasksInGroup(group); await _d.resetUpdates(); _d.updates.listen(_update);
      for (final r in await _d.database.allRecords(group: group)) {
        final t = r.task; if (t is! dl.DownloadTask) continue; final s = _item(t); if (s == null) continue;
        if (r.status == dl.TaskStatus.complete) { await _done(t, s); continue; }
        if (r.status == dl.TaskStatus.canceled) { await _d.database.deleteRecordWithId(t.taskId); continue; }
        jobs[t.taskId] = Job(t, s, _st(r.status), progress: max(0, r.progress), size: max(0, r.expectedFileSize));
      }
      await _d.start(); ok = true;
    } catch (e) { if (kDebugMode) debugPrint('indirme hizmeti: $e'); }
    notifyListeners();
  }
  Future<void> proxy() async { final p = vpn.proxyPort; try { await _d.configure(globalConfig: (dl.Config.proxy, p == null ? false : ('127.0.0.1', p))); } catch (_) {} }
  static Saved? _item(dl.Task t) { try { return Saved.fromJson(jsonDecode(t.metaData) as Map); } catch (_) { return null; } }
  static JobState _st(dl.TaskStatus s) => switch (s) { dl.TaskStatus.running => JobState.running, dl.TaskStatus.paused => JobState.paused, dl.TaskStatus.enqueued || dl.TaskStatus.waitingToRetry => JobState.waiting, _ => JobState.failed };

  Job? forKey(String key) => jobs.values.where((j) => j.item.key == key).firstOrNull;
  Future<bool> add({required String url, required Map<String, String> headers, required String title, String sub = '', String image = '', required String key, String itemId = '', String seriesId = '', String cat = '', required String ext}) async {
    if (lib.forKey(key) != null || forKey(key) != null) return true;
    final p = dl.PermissionType.notifications; try { if (await _d.permissions.status(p) != dl.PermissionStatus.granted) await _d.permissions.request(p); } catch (_) {}
    final id = 'i${DateTime.now().microsecondsSinceEpoch}', e = RegExp(r'^[a-z0-9]{2,4}$').hasMatch(ext.toLowerCase()) ? ext.toLowerCase() : 'mp4', name = '${safeName(sub.isEmpty ? title : '$title $sub')} $id.$e';
    final s = Saved(id: id, title: title, sub: sub, image: image, key: key, itemId: itemId, seriesId: seriesId, cat: cat, file: name, at: DateTime.now().millisecondsSinceEpoch);
    final t = dl.DownloadTask(taskId: id, url: url, headers: headers, filename: name, directory: Library.folder, baseDirectory: Library.base, group: group, updates: dl.Updates.statusAndProgress, allowPause: true, retries: 4, metaData: jsonEncode(s.toJson()), displayName: sub.isEmpty ? title : '$title · $sub');
    jobs[id] = Job(t, s, JobState.waiting); notifyListeners();
    if (await _d.enqueue(t)) return true; jobs.remove(id); notifyListeners(); return false;
  }
  Future<void> _update(dl.TaskUpdate u) async {
    final t = u.task; if (t is! dl.DownloadTask || t.group != group) return; final s = _item(t); if (s == null) return; final j = jobs[t.taskId];
    switch (u) {
      case dl.TaskProgressUpdate(): if (j != null && u.progress >= 0) { j.progress = u.progress; j.speed = u.hasNetworkSpeed ? u.networkSpeed : 0; if (u.hasExpectedFileSize) j.size = u.expectedFileSize; }
      case dl.TaskStatusUpdate():
        if (u.status == dl.TaskStatus.complete) { await _done(t, s); }
        else if (u.status == dl.TaskStatus.canceled) { jobs.remove(t.taskId); await _d.database.deleteRecordWithId(t.taskId); }
        else { final n = j ?? (jobs[t.taskId] = Job(t, s, JobState.waiting)); n.state = _st(u.status); n.speed = 0; n.why = n.state != JobState.failed ? null : u.responseStatusCode == 404 || u.status == dl.TaskStatus.notFound ? 'Dosya sunucuda yok.' : (u.responseStatusCode ?? 0) >= 400 ? 'Sunucu reddetti (${u.responseStatusCode}).' : u.exception is dl.TaskFileSystemException ? 'Cihazda yeterli yer yok.' : 'Bağlantı koptu.'; }
    }
    notifyListeners();
  }
  Future<void> _done(dl.DownloadTask t, Saved s) async {
    jobs.remove(t.taskId); final f = lib.file(s); final n = await f.exists() ? await f.length() : 0;
    if (n > 0) lib.put(s.sized(n, 0)); await _d.database.deleteRecordWithId(t.taskId);
  }
  Future<void> pause(Job j) async { if (!await _d.pause(j.task)) j.why = 'Bu sunucu duraklatmayı desteklemiyor.'; notifyListeners(); }
  Future<void> resume(Job j) async { j.why = null; if (j.state == JobState.paused && await _d.resume(j.task)) return; j.state = JobState.waiting; j.progress = 0; notifyListeners(); await _d.enqueue(j.task); }
  Future<void> cancel(Job j) async { jobs.remove(j.task.taskId); notifyListeners(); await _d.cancelTaskWithId(j.task.taskId); await _d.database.deleteRecordWithId(j.task.taskId); }
  /// Tek baglantili aboneliklerde izleme baslayinca indirme bekler, bitince surer.
  Future<void> hold() async { for (final j in jobs.values.toList()) { if (j.state == JobState.running && await _d.pause(j.task)) _held.add(j.task.taskId); } }
  Future<void> release() async { final h = _held.toList(); _held.clear(); for (final id in h) { final j = jobs[id]; if (j != null && j.state == JobState.paused) await _d.resume(j.task); } }
  /// Android: Filmler/AZD IPTV klasorune tasir (Galeri ve diger uygulamalar gorur).
  Future<bool> export(Saved s) async {
    final p = dl.PermissionType.androidSharedStorage; try { if (await _d.permissions.status(p) != dl.PermissionStatus.granted) await _d.permissions.request(p); } catch (_) {}
    final r = await _d.moveFileToSharedStorage(lib.file(s).path, dl.SharedStorage.video, directory: Library.folder, mimeType: Relay.mime(s.ext)); if (r == null) return false; await lib.remove(s); return true;
  }
}
