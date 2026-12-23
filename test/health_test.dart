import 'package:azd_iptv/core/health.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Stall run(Health h, int from, int n, {bool starving = false, int perSec = 0, double fps = 50}) { var v = Stall.none; for (var i = 0; i < n; i++) { v = h.add(sec: from + i, starving: starving, drops: (i + 1) * perSec, fps: fps); } return v; }
  test('akici yayin: takilma yok', () { final h = Health(); expect(run(h, 0, 60), Stall.none); expect(h.loss, 0); expect(h.stalls, 0); });
  test('acilistaki doldurma ve ilk atlanan kareler sayilmaz', () { final h = Health(); run(h, 0, 5, starving: true); expect(h.stalls, 0); for (var i = 0; i < 4; i++) { h.add(sec: 5 + i, starving: false, drops: 40 * (i + 1), fps: 50); } for (var i = 0; i < 20; i++) { expect(h.add(sec: 9 + i, starving: false, drops: 160, fps: 50), Stall.none); } });
  test('kare atlama: goruntu yetismiyor', () { final h = Health(); expect(run(h, 0, 11, perSec: 15), Stall.none); expect(run(h, 11, 12, perSec: 15), Stall.render); expect(h.loss, closeTo(.3, .05)); });
  test('tek tuk atlanan kare neden sayilmaz', () { final h = Health(); expect(run(h, 0, 40, perSec: 2), Stall.none); });
  test('ikinci beklemede: veri gec geliyor; uzun sure sorunsuzsa duzelir', () { final h = Health(); run(h, 0, 10); run(h, 10, 2, starving: true); expect(h.stalls, 1); expect(run(h, 12, 10), Stall.none); run(h, 22, 2, starving: true); expect(run(h, 24, 10), Stall.net); expect(h.stalls, 2); expect(run(h, 34, 90), Stall.none); });
  // Oykunucude goruldu: cihaz hem kare atliyor hem beklemeye dusuyordu, sonuc yalniz interneti sucluyordu.
  test('beklemelerin arasinda kare de atlaniyorsa suc yalniz internete atilmaz', () { final h = Health(); var d = 0, v = Stall.none; for (var i = 0; i < 60; i++) { final wait = i % 12 > 9; if (!wait) d += 4; v = h.add(sec: i, starving: wait, drops: d, fps: 50); } expect(h.stalls, greaterThan(2)); expect(v, Stall.both); });
  test('olcum gecikiyorsa cihaz zorlaniyor; duraklatma gecikme sayilmaz', () {
    Stall go(bool pause) { final h = Health(); var v = Stall.none; for (var i = 0; i < 24; i++) { if (pause) h.skip(); v = h.add(sec: i * 3, starving: i % 8 == 7, drops: 0, fps: 50); } return v; }
    expect(go(false), Stall.both); expect(go(true), Stall.net);
  });
  test('sirada denenmemis yol, hepsi denendiyse en iyisi', () { expect(nextView({1: .4}), 2); expect(nextView({1: .4, 2: .5}), 3); expect(nextView({1: .4, 2: .12, 3: .3}), 2); });
}
