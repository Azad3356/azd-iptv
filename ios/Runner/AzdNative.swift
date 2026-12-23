import AVFoundation
import AVKit
import Flutter
import UIKit

/// Dart tarafindaki lib/core/native.dart ile konusur: AirPlay + kucuk pencere (sistem oynaticisi),
/// harici uygulamalar, paylasma, arka planda acik kalma ve uygulama ici VPN.
final class AzdNative: NSObject, AVPlayerViewControllerDelegate {
  static var shared: AzdNative?
  private let ch: FlutterMethodChannel
  private var vc: AVPlayerViewController?
  private var player: AVPlayer?
  private var obs: [NSKeyValueObservation] = []
  private var ticker: Any?
  private var inPip = false, done = false
  private var silence: AVAudioPlayer?
  private let vpnQueue = DispatchQueue(label: "azd.vpn")

  static func register(_ m: FlutterBinaryMessenger) { shared = AzdNative(m) }
  private init(_ m: FlutterBinaryMessenger) {
    ch = FlutterMethodChannel(name: "azd/native", binaryMessenger: m)
    super.init()
    ch.setMethodCallHandler { [weak self] c, r in self?.call(c, r) }
  }

  private func call(_ c: FlutterMethodCall, _ r: @escaping FlutterResult) {
    switch c.method {
    case "canOpen": r((c.arguments as? String).flatMap(URL.init(string:)).map(UIApplication.shared.canOpenURL) ?? false)
    case "open":
      guard let u = (c.arguments as? String).flatMap(URL.init(string:)) else { r(false); return }
      UIApplication.shared.open(u, options: [:]) { r($0) }
    case "share": share(c.arguments as? String); r(nil)
    case "applePlay": r(play(c.arguments as? [String: Any] ?? [:]))
    case "appleStop": finish(nil); r(nil)
    case "keepAlive": keepAlive(c.arguments as? String); r(nil)
    case "AzdVpnStart":
      let conf = c.arguments as? String ?? ""
      vpnQueue.async { let s = conf.withCString { p in Self.take(AzdVpnStart(UnsafeMutablePointer(mutating: p))) }; DispatchQueue.main.async { r(s) } }
    case "AzdVpnStatus": vpnQueue.async { let s = Self.take(AzdVpnStatus()); DispatchQueue.main.async { r(s) } }
    case "AzdVpnStop": vpnQueue.async { AzdVpnStop(); DispatchQueue.main.async { r("{}") } }
    case "AzdVpnBump": vpnQueue.async { AzdVpnBump(); DispatchQueue.main.async { r("{}") } }
    default: r(FlutterMethodNotImplemented)
    }
  }
  private static func take(_ p: UnsafeMutablePointer<CChar>?) -> String? { guard let p = p else { return nil }; defer { AzdVpnFree(p) }; return String(cString: p) }

  private var top: UIViewController? {
    let w = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
    var v = (w.first { $0.isKeyWindow } ?? w.first)?.rootViewController
    while let n = v?.presentedViewController, !n.isBeingDismissed { v = n }
    return v
  }

  // MARK: sistem oynaticisi
  private func play(_ a: [String: Any]) -> Bool {
    guard let s = a["url"] as? String, let u = URL(string: s), let top = top else { return false }
    finish(nil) // onceki kucuk pencere aciksa kapat
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    try? AVAudioSession.sharedInstance().setActive(true)
    let item = AVPlayerItem(url: u)
    item.externalMetadata = [Self.meta(.commonIdentifierTitle, a["title"] as? String ?? ""), Self.meta(.iTunesMetadataTrackSubTitle, a["sub"] as? String ?? "")]
    let p = AVPlayer(playerItem: item), v = AVPlayerViewController(), start = a["start"] as? Double ?? 0
    p.allowsExternalPlayback = true; p.usesExternalPlaybackWhileExternalScreenIsActive = true
    v.player = p; v.delegate = self; v.allowsPictureInPicturePlayback = true; v.canStartPictureInPictureAutomaticallyFromInline = true
    player = p; vc = v; done = false; inPip = false
    obs = [item.observe(\.status) { [weak self, weak p] i, _ in
      DispatchQueue.main.async {
        guard let self = self, let p = p, self.player === p else { return }
        if i.status == .failed { self.finish("hata") } else if i.status == .readyToPlay, start > 1 { p.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
      }
    }]
    ticker = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main) { [weak self] _ in self?.send("konum") }
    NotificationCenter.default.addObserver(self, selector: #selector(ended), name: .AVPlayerItemDidPlayToEndTime, object: item)
    top.present(v, animated: true) { p.play() }
    return true
  }
  private static func meta(_ k: AVMetadataIdentifier, _ v: String) -> AVMetadataItem { let m = AVMutableMetadataItem(); m.identifier = k; m.value = v as NSString; m.extendedLanguageTag = "und"; return m }
  @objc private func ended() { DispatchQueue.main.async { self.finish("kapandi") } }
  private func send(_ e: String) {
    let t = player?.currentTime().seconds ?? 0, d = player?.currentItem?.duration.seconds ?? 0
    ch.invokeMethod("apple", arguments: ["olay": e, "konum": t.isFinite ? t : 0, "sure": d.isFinite ? d : 0])
  }
  private func finish(_ e: String?) {
    guard let p = player, !done else { return }
    done = true; if let e = e { send(e) }
    if let t = ticker { p.removeTimeObserver(t) }; ticker = nil; obs = []
    NotificationCenter.default.removeObserver(self, name: .AVPlayerItemDidPlayToEndTime, object: nil)
    p.pause(); p.replaceCurrentItem(with: nil)
    if let v = vc, v.presentingViewController != nil { v.dismiss(animated: true) }
    player = nil; vc = nil; inPip = false
  }

  // Oynatici elle kapatildi (kucuk pencereye gecis degil).
  func playerViewController(_ v: AVPlayerViewController, willEndFullScreenPresentationWithAnimationCoordinator c: UIViewControllerTransitionCoordinator) {
    c.animate(alongsideTransition: nil) { [weak self] x in if !x.isCancelled, let self = self, !self.inPip { self.finish("kapandi") } }
  }
  func playerViewControllerWillStartPictureInPicture(_ v: AVPlayerViewController) { inPip = true; send("pip") }
  func playerViewController(_ v: AVPlayerViewController, failedToStartPictureInPictureWithError e: Error) { inPip = false }
  func playerViewControllerDidStopPictureInPicture(_ v: AVPlayerViewController) { if inPip { finish("kapandi") } }
  func playerViewController(_ v: AVPlayerViewController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler h: @escaping (Bool) -> Void) {
    inPip = false
    guard v.presentingViewController == nil, let t = top else { h(true); return }
    t.present(v, animated: true) { h(true) }
  }

  // MARK: paylas
  private func share(_ path: String?) {
    guard let path = path, let t = top else { return }
    let a = UIActivityViewController(activityItems: [URL(fileURLWithPath: path)], applicationActivities: nil)
    a.popoverPresentationController?.sourceView = t.view
    a.popoverPresentationController?.sourceRect = CGRect(x: t.view.bounds.midX, y: t.view.bounds.midY, width: 1, height: 1)
    t.present(a, animated: true)
  }

  // MARK: kayit/yansitma surerken arka planda acik kal (sessiz ses calar; digerlerinin sesini kesmez)
  private func keepAlive(_ text: String?) {
    guard text != nil else { silence?.stop(); silence = nil; return }
    if silence != nil { return }
    if player == nil { try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers]); try? AVAudioSession.sharedInstance().setActive(true) }
    silence = try? AVAudioPlayer(data: Self.wav()); silence?.numberOfLoops = -1; silence?.volume = 0.01; silence?.play()
  }
  private static func wav() -> Data {
    let n = 8000; var d = Data()
    func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
    d.append(contentsOf: Array("RIFF".utf8)); u32(36 + n * 2); d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(8000); u32(16000); u16(2); u16(16)
    d.append(contentsOf: Array("data".utf8)); u32(n * 2); d.append(Data(count: n * 2)); return d
  }
}
