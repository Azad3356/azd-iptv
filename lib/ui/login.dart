import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../core/models.dart';
import '../core/xtream.dart';
import 'common.dart';

class Brand extends StatelessWidget {
  final double size;
  const Brand({super.key, this.size = 30});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: size * 1.3, height: size * 1.3, decoration: BoxDecoration(color: kAccent, borderRadius: BorderRadius.circular(size * .34)), child: Icon(Icons.live_tv_rounded, color: const Color(0xFF1B1200), size: size * .8)),
        SizedBox(width: size * .4), Text.rich(TextSpan(children: [const TextSpan(text: 'AZD'), TextSpan(text: ' IPTV', style: TextStyle(color: kAccent, fontSize: size * .86))]), style: TextStyle(fontSize: size * .86, fontWeight: FontWeight.w800, letterSpacing: .3))]);
}

class ProfilesScreen extends StatelessWidget {
  const ProfilesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (app.profiles.isEmpty) return const AddProfileScreen(first: true);
    return Scaffold(body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(20), children: [
      const Center(child: Brand(size: 34)), const SizedBox(height: 28), const Text('Oynatma listelerin', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)), const SizedBox(height: 10),
      for (final (i, p) in app.profiles.indexed) Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(children: [
        Expanded(child: Tap(autofocus: i == 0, color: kCard, onTap: () => app.open(p), child: Padding(padding: const EdgeInsets.all(16), child: Row(children: [
          CircleAvatar(backgroundColor: const Color(0x33FFB224), child: Icon(p.type == SourceType.xtream ? Icons.dns_rounded : Icons.playlist_play_rounded, color: kAccent)), const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)), Text(p.type == SourceType.xtream ? 'Xtream · ${p.username}' : p.type == SourceType.m3uUrl ? 'M3U adresi' : 'M3U dosyası', style: const TextStyle(color: kMuted, fontSize: 13))]))])))),
        IconButton(tooltip: 'Sil', icon: const Icon(Icons.delete_outline, color: kMuted), onPressed: () async {
          final ok = await showDialog<bool>(context: context, builder: (d) => AlertDialog(title: Text('"${p.name}" silinsin mi?'), content: const Text('Bu listenin favorileri ve izleme geçmişi de silinir.'), actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Sil'))]));
          if (ok == true) await app.removeProfile(p);
        })])),
      const SizedBox(height: 8), OutlinedButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AddProfileScreen())), icon: const Icon(Icons.add), label: const Text('Yeni liste ekle')),
    ])))));
  }
}

class AddProfileScreen extends StatefulWidget {
  final bool first;
  const AddProfileScreen({super.key, this.first = false});
  @override State<AddProfileScreen> createState() => _AddState();
}
class _AddState extends State<AddProfileScreen> {
  SourceType type = SourceType.xtream;
  final name = TextEditingController(), server = TextEditingController(), user = TextEditingController(), pass = TextEditingController(), m3u = TextEditingController(), epg = TextEditingController();
  String? fileName, fileText, err; bool busy = false, show = false;
  @override void dispose() { for (final c in [name, server, user, pass, m3u, epg]) { c.dispose(); } super.dispose(); }

  Future<void> _file() async {
    try {
      final r = await FilePicker.pickFiles(type: FileType.any);
      if (r.isEmpty || r.first.path == null) return;
      final b = await File(r.first.path!).readAsBytes();
      setState(() { fileName = r.first.name; fileText = utf8.decode(b, allowMalformed: true); err = null; });
    } catch (_) { setState(() => err = 'Dosya açılamadı.'); }
  }
  Future<void> _save() async {
    final app = AppScope.read(context);
    String? e;
    if (type == SourceType.xtream) { if (XtreamApi.normalize(server.text).isEmpty) { e = 'Sunucu adresini yaz. Örnek: http://sunucu.com:8080'; } else if (user.text.trim().isEmpty || pass.text.isEmpty) { e = 'Kullanıcı adı ve şifreyi yaz.'; } }
    if (type == SourceType.m3uUrl && !m3u.text.trim().startsWith('http')) e = 'M3U adresi http:// ya da https:// ile başlamalı.';
    if (type == SourceType.m3uFile && fileText == null) e = 'Önce bir M3U dosyası seç.';
    if (e != null) { setState(() => err = e); return; }
    setState(() { busy = true; err = null; });
    final def = type == SourceType.m3uFile ? fileName! : Uri.tryParse(type == SourceType.xtream ? XtreamApi.normalize(server.text) : m3u.text.trim())?.host ?? 'Listem';
    try {
      await app.addProfile(Profile(id: 'p${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}', name: name.text.trim().isEmpty ? def : name.text.trim(), type: type, server: server.text.trim(), username: user.text.trim(), password: pass.text.trim(),
          m3u: m3u.text.trim(), epgUrl: epg.text.trim()), fileText: type == SourceType.m3uFile ? fileText : null);
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (x) { if (mounted) setState(() { busy = false; err = Net.explain(x).message; }); }
  }
  Widget _tf(TextEditingController c, String l, {String? hint, bool secret = false, TextInputType? kb, bool last = false}) => Padding(padding: const EdgeInsets.only(bottom: 12), child: TextField(controller: c, enabled: !busy, obscureText: secret && !show, autocorrect: false, enableSuggestions: false, keyboardType: kb,
      textInputAction: last ? TextInputAction.done : TextInputAction.next, onSubmitted: last ? (_) => _save() : null, decoration: InputDecoration(labelText: l, hintText: hint, suffixIcon: secret ? IconButton(tooltip: show ? 'Gizle' : 'Göster', icon: Icon(show ? Icons.visibility_off : Icons.visibility), onPressed: () => setState(() => show = !show)) : null)));
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Scaffold(appBar: widget.first ? null : AppBar(title: const Text('Liste ekle')), body: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.first) ...[const Center(child: Brand(size: 36)), const SizedBox(height: 10), const Text('Kendi IPTV aboneliğinin bilgileriyle giriş yap.', textAlign: TextAlign.center, style: TextStyle(color: kMuted)), const SizedBox(height: 24)],
      SegmentedButton<SourceType>(segments: const [ButtonSegment(value: SourceType.xtream, label: Text('Xtream')), ButtonSegment(value: SourceType.m3uUrl, label: Text('M3U adresi')), ButtonSegment(value: SourceType.m3uFile, label: Text('M3U dosyası'))],
          selected: {type}, showSelectedIcon: false, onSelectionChanged: busy ? null : (s) => setState(() { type = s.first; err = null; })),
      const SizedBox(height: 18), _tf(name, 'Liste adı (isteğe bağlı)', hint: 'Ev'),
      if (type == SourceType.xtream) ...[_tf(server, 'Sunucu adresi', hint: 'http://sunucu.com:8080', kb: TextInputType.url), _tf(user, 'Kullanıcı adı'), _tf(pass, 'Şifre', secret: true, last: true)],
      if (type == SourceType.m3uUrl) ...[_tf(m3u, 'M3U adresi', hint: 'http://…/get.php?username=…', kb: TextInputType.url), _tf(epg, 'EPG adresi (isteğe bağlı)', hint: 'http://…/epg.xml.gz', kb: TextInputType.url, last: true)],
      if (type == SourceType.m3uFile) ...[OutlinedButton.icon(onPressed: busy ? null : _file, icon: const Icon(Icons.folder_open), label: Text(fileName ?? 'M3U dosyası seç', overflow: TextOverflow.ellipsis)), const SizedBox(height: 12), _tf(epg, 'EPG adresi (isteğe bağlı)', kb: TextInputType.url, last: true)],
      if (err != null) Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0x33FF5252), borderRadius: BorderRadius.circular(10)), child: Text(err!, style: const TextStyle(color: Color(0xFFFFB4AB)))),
      FilledButton(onPressed: busy ? null : _save, child: busy ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5)), const SizedBox(width: 12), Flexible(child: Text(app.step.isEmpty ? 'Bağlanıyor…' : app.step, overflow: TextOverflow.ellipsis))]) : const Text('Bağlan')),
      const SizedBox(height: 14), const Text('AZD IPTV yalnızca bir oynatıcıdır; içinde hazır kanal ya da liste yoktur.', textAlign: TextAlign.center, style: TextStyle(color: kMuted, fontSize: 12.5)),
    ]))))));
  }
}
