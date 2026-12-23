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

## Bu sürümde olmayanlar

Chromecast, küçük pencerede oynatma (PiP), yayın kaydı / indirme, harici oynatıcıya gönderme, VPN ve hız testi. VLC, MX Player gibi uygulamalara gerek yoktur; TS, HLS, MKV ve MP4 uygulamanın içinde oynar.

## Android'e kurma

1. `AZD-IPTV-1.0.0.apk` dosyasını telefona aktar ve dokun.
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
flutter pub get
flutter test                 # ayrıştırıcı testleri
flutter build apk --release --target-platform android-arm,android-arm64
```

- `lib/core/`: Xtream API, M3U ve XMLTV ayrıştırıcıları, uygulama durumu
- `lib/ui/`: ekranlar ve oynatıcı
- `integration_test/`: sahte sunucuya karşı uçtan uca test (sunucu: `tool/mock_server.py`)

**İmza anahtarı:** `android/azd-iptv.jks` ve `android/key.properties`. Güncellemeler aynı anahtarla imzalanmalıdır; ikisini sakla, kimseyle paylaşma ve GitHub'a yükleme (`.gitignore` bunları zaten dışarıda bırakır).

## Gizlilik

Kullanıcı adı ve şifre cihazın güvenli deposunda (Android Keystore / iOS Keychain) durur. Uygulama yalnızca senin yazdığın sunucuya bağlanır. Çoğu IPTV sunucusu şifresiz HTTP kullanır; bu, sağlayıcının tercihidir.
