import 'dart:typed_data';

/// Kendi basina oynayabilen bir yayin parcasi (PAT + PMT + anahtar kare ile baslar).
class Seg {
  final int seq; final Uint8List bytes; final double secs; final bool disc; // disc: oncekiyle zaman cizgisi kopuk
  const Seg(this.seq, this.bytes, this.secs, this.disc);
}

/// Surekli MPEG-TS akisini anahtar karelerden parcalara boler. Yeniden kodlama yoktur; paketler oldugu gibi kalir.
class TsCutter {
  final double target;
  final void Function(Seg) onSeg;
  TsCutter(this.onSeg, {this.target = 3});

  static const _video = {0x01, 0x02, 0x10, 0x1b, 0x24}, _audio = {0x03, 0x04, 0x0f, 0x11, 0x81, 0x87, 0x06};
  Uint8List _rest = Uint8List(0);
  Uint8List? _pat, _pmtPkt;
  int _pmt = -1, _lead = -1, _type = 0, _seq = 0, _seen = 0;
  bool _pes = false, _hasVideo = false, _disc = false, _open = false;
  int? _start, _last; // PTS (90 kHz)
  final _cur = BytesBuilder(copy: true);
  int _frame = 0; // _cur icinde son goruntu karesinin basladigi yer

  /// true: bu veri MPEG-TS degil.
  bool get notTs => _seen > 188 * 400 && _pmt < 0;
  bool get radio => _pmtPkt != null && !_hasVideo;
  int get videoType => _hasVideo ? _type : 0;
  /// Oynaticiya hemen verilebilecek, yarim kalmis son parca.
  Uint8List get tail => _open ? _cur.toBytes() : Uint8List(0);

  void add(List<int> chunk) {
    _seen += chunk.length;
    final d = _rest.isEmpty && chunk is Uint8List ? chunk : (Uint8List(_rest.length + chunk.length)..setAll(0, _rest)..setAll(_rest.length, chunk));
    var i = 0, from = 0;
    void flush(int to) { if (_open && to > from) _cur.add(Uint8List.sublistView(d, from, to)); from = to; }
    while (i + 188 <= d.length) {
      if (d[i] != 0x47 || (i + 188 < d.length && d[i + 188] != 0x47)) { // esleme kaybi: iki art arda isaret bul
        flush(i); var j = i + 1;
        while (j < d.length && !(d[j] == 0x47 && (j + 188 >= d.length || d[j + 188] == 0x47))) { j++; }
        i = from = j; continue;
      }
      _pes = false;
      if (_cutBefore(d, i)) { flush(i); _emit(); from = i; _open = true; _cur.add(_pat!); _cur.add(_pmtPkt!); }
      if (_pes && _open) { flush(i); _frame = _cur.length; }
      i += 188;
    }
    if (i > d.length) i = d.length;
    flush(i);
    _rest = Uint8List.fromList(Uint8List.sublistView(d, i));
  }

  /// Baglanti koptu/yenilendi: zaman damgalari bastan baslayabilir.
  void breakLine() { _rest = Uint8List(0); if (_open) { _trim(); _emit(); _open = false; } _start = _last = null; _disc = true; }
  void finish() { if (_open) { _trim(); _emit(); _open = false; _disc = true; } }

  /// Akis karenin ortasinda kesildi: sonu gelmemis kareyi at, yoksa kayitta bozuk goruntu olur.
  void _trim() { if (_frame <= 0 || _frame >= _cur.length) return; final b = _cur.takeBytes(); _cur.add(Uint8List.sublistView(b, 0, _frame)); }

  void _emit() {
    if (_cur.length > 188 * 3) {
      final a = _start, b = _last; var s = a == null || b == null ? 0.0 : (b - a) / 90000;
      if (s <= 0 || s > 60) s = target;
      onSeg(Seg(_seq++, _cur.takeBytes(), s, _disc)); _disc = false;
    } else { _cur.clear(); }
    _start = _last; _frame = 0;
  }

  bool _cutBefore(Uint8List d, int i) {
    final pid = (d[i + 1] & 0x1f) << 8 | d[i + 2], pusi = d[i + 1] & 0x40 != 0, afc = d[i + 3] >> 4 & 3;
    if (afc == 0 || afc == 2) return false;
    var p = i + 4, rai = false; final end = i + 188;
    if (afc == 3) { final l = d[p]; rai = l > 0 && d[p + 1] & 0x40 != 0; p += l + 1; if (p >= end) return false; }
    if (!pusi) return false;
    if (pid == 0) { _readPat(d, p, end); _pat = Uint8List.fromList(Uint8List.sublistView(d, i, end)); return false; }
    if (pid == _pmt) { _readPmt(d, p, end); _pmtPkt = Uint8List.fromList(Uint8List.sublistView(d, i, end)); return false; }
    if (pid != _lead || _pat == null || _pmtPkt == null) return false;
    _pes = true; final t = _pts(d, p, end);
    if (t != null) {
      if (_last != null && (t - _last!).abs() > 90000 * 10) { // zaman atlamasi (33 bit sarma dahil)
        if (_open) { _emit(); _open = false; } _disc = true; _start = null;
      }
      _last = t; _start ??= t;
    }
    final key = !_hasVideo || rai || _isKey(d, p, end), el = _last == null || _start == null ? 0.0 : (_last! - _start!) / 90000;
    if (!_open) { if (key) { _start = _last; return true; } return false; }
    return (key && el >= target) || el >= 15 || _cur.length > 24 << 20;
  }

  void _readPat(Uint8List d, int p, int end) {
    p += d[p] + 1; if (p + 12 > end || d[p] != 0) return;
    final n = ((d[p + 1] & 0x0f) << 8 | d[p + 2]) - 9;
    for (var q = p + 8; q + 4 <= end && q < p + 8 + n; q += 4) { if (d[q] << 8 | d[q + 1] case final prog when prog != 0) { _pmt = (d[q + 2] & 0x1f) << 8 | d[q + 3]; return; } }
  }
  void _readPmt(Uint8List d, int p, int end) {
    p += d[p] + 1; if (p + 12 > end || d[p] != 2) return;
    final last = p + 3 + ((d[p + 1] & 0x0f) << 8 | d[p + 2]) - 4; var q = p + 12 + ((d[p + 10] & 0x0f) << 8 | d[p + 11]), v = -1, vt = 0, a = -1, at = 0;
    while (q + 5 <= end && q < last) {
      final t = d[q], pid = (d[q + 1] & 0x1f) << 8 | d[q + 2];
      if (v < 0 && _video.contains(t)) { v = pid; vt = t; } else if (a < 0 && _audio.contains(t)) { a = pid; at = t; }
      q += 5 + ((d[q + 3] & 0x0f) << 8 | d[q + 4]);
    }
    _hasVideo = v >= 0; _lead = v >= 0 ? v : a; _type = v >= 0 ? vt : at;
  }
  static int? _pts(Uint8List d, int p, int end) {
    if (p + 14 > end || d[p] != 0 || d[p + 1] != 0 || d[p + 2] != 1 || d[p + 7] & 0x80 == 0) return null;
    return (d[p + 9] >> 1 & 7) << 30 | d[p + 10] << 22 | (d[p + 11] >> 1) << 15 | d[p + 12] << 7 | d[p + 13] >> 1;
  }
  bool _isKey(Uint8List d, int p, int end) {
    for (var q = p + 6; q + 4 < end; q++) {
      if (d[q] != 0 || d[q + 1] != 0 || d[q + 2] != 1) continue;
      final n = d[q + 3];
      if (_type == 0x1b) { final t = n & 0x1f; if (t == 5 || t == 7) return true; }
      else if (_type == 0x24) { final t = n >> 1 & 0x3f; if (t >= 16 && t <= 21 || t == 32 || t == 33) return true; }
      else if (n == 0xb3 || n == 0xb8 || n == 0xb0) { return true; } // MPEG-2 dizi/GOP, MPEG-4 VOS
    }
    return false;
  }
}
