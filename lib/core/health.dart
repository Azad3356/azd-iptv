/// Takilmanin nedenini ayirir: veri mi gelmiyor (net), cihaz goruntuyu mu yetistiremiyor (render), ikisi birden mi (both)?
enum Stall { none, net, render, both }

class Health {
  static const window = 8, limit = .10;
  final _loss = <double>[], _at = <int>[], _lag = <int>[], _recent = <(int, double)>[];
  int _last = -1, _calm = 0, _prev = -1; bool _starved = false;
  int stalls = 0, dropped = 0;
  /// Son [window] saniyede atlanan karelerin orani (0..1).
  double get loss => _loss.isEmpty ? 0 : _loss.reduce((a, b) => a + b) / _loss.length;
  bool get full => _loss.length >= window;
  /// Son 90 saniyede (beklemelerin arasinda da) atlanan karelerin orani.
  double get recent => _recent.length < 5 ? 0 : _recent.fold(0.0, (a, e) => a + e.$2) / _recent.length;
  /// Cihazin kendisi zorlaniyor mu: kare atliyor ya da saniyelik olcum bile gecikiyor.
  bool get strained => recent > limit / 2 || _lag.length >= 3;
  void restart() { _loss.clear(); _recent.clear(); _lag.clear(); _last = _prev = -1; _calm = 0; _starved = false; }
  /// Olcum bilerek durdu (duraklatma, arka plan): aradaki bosluk gecikme sayilmasin.
  void skip() => _prev = -1;
  /// Saniyede bir cagrilir. [drops]: oynaticinin toplam atlanan kare sayaci.
  Stall add({required int sec, required bool starving, required int drops, required double fps}) {
    if (_prev >= 0 && sec - _prev >= 3) _lag.add(sec); _prev = sec;
    if (starving) { if (!_starved && _calm > 0) { stalls++; _at.add(sec); } _starved = true; _calm = 0; _loss.clear(); _last = drops; }
    else {
      _starved = false; _calm++; final d = _last < 0 || drops < _last ? 0 : drops - _last; _last = drops;
      // Acilisin ve her beklemenin hemen ardindaki kareler olagan olarak atlanir; onlari sayma.
      if (_calm > 4) { dropped += d; final r = (d / (fps < 5 ? 25 : fps)).clamp(0, 1).toDouble(); _recent.add((sec, r)); _loss.add(r); if (_loss.length > window) _loss.removeAt(0); }
    }
    _at.removeWhere((t) => sec - t > 90); _lag.removeWhere((t) => sec - t > 90); _recent.removeWhere((e) => sec - e.$1 > 90);
    if (full && loss > limit) return Stall.render;
    return _at.length < 2 ? Stall.none : strained ? Stall.both : Stall.net;
  }
}

/// Android'de goruntunun cozulme yolu. 0: kendiliginden sec.
/// (mpv'nin mediacodec_embed yolu bilerek yok: cozucu yanit vermeyince motor ve arayuz birlikte kilitleniyor.)
const viewNames = {0: 'Otomatik', 1: 'Standart', 2: 'Uyumlu', 3: 'Yazılım'};
/// Cozucu; null: kitapligin varsayilani (donanim, kopyasiz).
String? viewDecoder(int v) => switch (v) { 2 => 'mediacodec-copy', 3 => 'no', _ => null };
/// Denenenlerin kare kaybina gore siradaki yol; hepsi denendiyse en iyisi.
int nextView(Map<int, double> tried) { for (final v in const [1, 2, 3]) { if (!tried.containsKey(v)) return v; } return (tried.entries.toList()..sort((a, b) => a.value.compareTo(b.value))).first.key; }
