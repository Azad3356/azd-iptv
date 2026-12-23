# AZD IPTV

Android telefon/tablet, Android TV ve iPhone/iPad için IPTV oynatıcı. Tek kod tabanı (Flutter), video motoru libmpv.

**Yalnızca oynatıcıdır; içinde kanal ya da liste yoktur.** Kendi aboneliğinin bilgileriyle giriş yaparsın.

## Özellikler

- **Giriş:** Xtream Codes, M3U adresi, M3U dosyası; birden çok liste. `get.php` bağlantısı kendiliğinden Xtream hesabına çevrilir.
- **Canlı TV:** kategoriler, favoriler, son izlenenler, şimdi/sıradaki program, numarayla kanal seçme.
- **Yayın akışı (EPG):** kanal bazında gün gün akış ve zaman çizelgesi; XMLTV (`.xml` / `.xml.gz`).
- **Arşiv (catch-up):** arşivi olan kanallarda geçmiş programı izleme.
- **Film ve dizi:** afiş, özet, sezon/bölüm, kaldığı yerden devam, sonraki bölüme geçme, sıralama.
- **Oynatıcı:** ses ve altyazı seçimi, görüntü oranı, hız, uyku zamanlayıcısı, ekran kilidi, kaydırarak kanal/ses.
- **Dayanıklılık:** kanal açılmazsa diğer biçim (TS ↔ HLS) denenir, kopan yayın yeniden bağlanır.
- **Çoklu ekran:** aynı anda 2 ya da 4 kanal (aboneliğinin bağlantı sınırı izin veriyorsa).
- **Ebeveyn kilidi:** 4 haneli PIN; kategoriye uzun basarak kilitle (kumandada Tamam tuşunu basılı tut).
- **Arama:** kanal, film ve dizide birlikte; Türkçe harf duyarsız.

## 1.1 ile gelenler

- **Televizyona yansıtma (Chromecast):** oynatıcıda ve ana ekranda yansıtma düğmesi; cihaz kendiliğinden bulunur ya da IP adresiyle eklenir. Duraklatma, sarma, kanal değiştirme ve ses telefondan yönetilir; "Burada devam et" yayını telefona geri alır.
- **AirPlay (yalnızca iPhone/iPad):** yayın Apple'ın oynatıcısında açılır, oradaki AirPlay düğmesiyle Apple TV'ye ya da AirPlay destekli televizyona gönderilir.
- **Küçük pencere (PiP):** başka uygulamaya geçince görüntü köşede oynamaya devam eder (Android 8+, iPhone).
- **Kayıt:** canlı yayını durdurana kadar, program bitene kadar ya da süreyle kaydet. İzleme ve kayıt **tek bağlantı** kullanır; tek bağlantılı abonelikte de çalışır.
- **İndirme:** film, bölüm ya da bütün sezon; duraklat/sürdür, çevrimdışı izle.
- **Harici oynatıcı:** VLC, MX Player, Infuse, nPlayer, Outplayer…
- **VPN:** uygulama içi WireGuard. Kendi VPN hizmetinin `.conf` dosyasını eklersin. Yalnızca bu uygulamayı kapsar; VPN açıkken bağlantı koparsa yayın durur, kendi adresinle devam etmez.
- **Hız testi:** internetin ve yayın sunucunun hızı ayrı ayrı.

### Bilinen sınırlar

- Uygulama VPN sunucusu sunmaz; WireGuard destekleyen bir hizmet (ya da kendi sunucun) gerekir.
- Canlı yayın Chromecast'e telefon üzerinden gider: telefon Wi-Fi'de, uygulama açık kalmalı.
- Chromecast ve Apple'ın oynatıcısı her biçimi açmaz (ör. MKV, bazı HEVC ve MP2 ses). Uygulamanın kendi oynatıcısında bu sınır yoktur; iPhone'da böyle bir film için Denetim Merkezi'ndeki **Ekran Yansıtma** kullanılabilir.
- iPhone'da kayıt, uygulama arka plandayken de sürer; uygulama yukarı kaydırılıp kapatılırsa durur.
- Kayıt ve indirme yalnızca izleme hakkın olan içerik ve kişisel kullanım içindir.

## Android'e kurma

1. `AZD-IPTV-1.1.0.apk` dosyasını telefona aktar ve dokun. Eski sürümü silme; üstüne kurulur, listelerin kalır.
2. Android "bilinmeyen kaynak" için izin isterse o uygulamaya izin ver.
3. Play Protect uyarırsa: uygulama mağazada olmadığı için uyarır. **Yine de yükle**.

Android TV: APK'yı USB bellekle ya da "Send files to TV" gibi bir uygulamayla aktar.

## iPhone'a kurma

Apple, IPA'nın yalnızca macOS'ta derlenmesine izin verir. `.github/workflows/build.yml` bunu GitHub'ın Mac makinesinde yapar:

1. Bu klasörü bir GitHub deposuna yükle.
2. **Actions → Uygulamayi derle → Run workflow** (varsayılan: yalnızca iOS).
3. Bitince alttaki **Artifacts** bölümünden `AZD-IPTV-iOS` dosyasını indir, içinden `.ipa` çıkar.
4. Windows'ta **Sideloadly** ya da **AltStore** ile kendi Apple hesabınla imzalayıp yükle.

Ücretsiz Apple hesabıyla kurulan uygulama **7 günde bir** yenilenmelidir. Ücretli geliştirici hesabında (yıllık 99 $) süre 1 yıldır ve TestFlight kullanılabilir.

## Geliştirme

```bash
vpn/build.sh android         # uygulama içi VPN kitaplığı (Go ve Android NDK gerekir)
flutter pub get
flutter test                 # ayrıştırıcı, aktarıcı, kayıt ve yansıtma testleri
flutter build apk --release --target-platform android-arm,android-arm64
```

- `lib/core/`: Xtream API, M3U ve XMLTV ayrıştırıcıları, uygulama durumu
- `lib/core/relay.dart`, `ts.dart`: tek bağlantıyı oynatıcı, kayıt ve yansıtma arasında paylaştıran aktarıcı
- `lib/ui/`: ekranlar ve oynatıcı
- `vpn/`: WireGuard (wireguard-go) kitaplığı; `ios/Runner/AzdNative.swift` ve `android/.../MainActivity.kt`: sisteme özgü bölümler
- `integration_test/`: sahte sunucuya karşı uçtan uca test (sunucu: `tool/mock_server.py`)

**İmza anahtarı:** `android/azd-iptv.jks` ve `android/key.properties`. Güncellemeler aynı anahtarla imzalanmalıdır; ikisini sakla, kimseyle paylaşma ve GitHub'a yükleme (`.gitignore` bunları zaten dışarıda bırakır).

## Gizlilik

Kullanıcı adı ve şifre cihazın güvenli deposunda (Android Keystore / iOS Keychain) durur. Uygulama yalnızca senin yazdığın sunucuya, hız testinde ve VPN çıkış adresini gösterirken de Cloudflare'e bağlanır. Çoğu IPTV sunucusu şifresiz HTTP kullanır; bu, sağlayıcının tercihidir.
