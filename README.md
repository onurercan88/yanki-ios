# yanki-ios

YANKI'nin iPhone derlemesi. Oyunun kaynağı burada değildir: Windows'ta Unity'nin ürettiği Xcode projesi her seferinde bir
"release" olarak yüklenir, `iOS` iş akışı onu GitHub'ın Mac'inde derler.

- **check**: yalnızca derler. Hesap ve anahtar gerekmez.
- **testflight**: derler, imzalar, App Store Connect'e yollar. `test-` ile başlayan paketler "yalnızca iç test" olarak gider. Önce `TEAM_ID` ve `BUNDLE_ID` değişkenleri ile `ASC_KEY_P8`,
  `ASC_KEY_ID`, `ASC_ISSUER_ID` sırları tanımlanmalıdır (Settings > Secrets and variables > Actions).

Adımların tamamı oyunun deposunda, `Docs/IOS_RELEASE.md` dosyasındadır.
