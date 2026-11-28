# 👀 Köşe Yardımcısı

Hüseyin Abi'nin bilgisayarının sol üst köşesinde duran, Jarvis tarzı sohbet kankası.

- **Beyni bilgisayarda:** Ollama ile yerel çalışır, sunucu beklemez, takılmaz.
- **Kendi kendini günceller:** Her açılışta bu repoya bakar, yeni sürüm varsa indirir.
- **Veri kaybı yok:** Sohbet geçmişi ve ayarlar `%APPDATA%\AbiJarvis` içinde durur, güncelleme dokunmaz.
- **Güvenli güncelleme:** İnen dosya kontrol edilir, eski sürüm yedeklenir; yeni sürüm açılmazsa eskiye döner.

## Kurulum
1. Repoyu ZIP olarak indir (Code → Download ZIP) ve bir klasöre çıkar.
2. `AbiJarvis.bat` dosyasına çift tıkla.

## Kullanım
- Fareyle gözlerin üstüne gel → büyür. Tıkla → sohbet açılır. Enter gönder, Esc kapat.
- Tam ekran video/oyunda kendini gizler.
- Sağ tık: Sohbeti temizle · Windows açılınca başlat · Güncellemeleri kontrol et · Kapat

## Yeni sürüm yayınlamak
1. `AbiJarvis.ps1` dosyasını değiştir (en alttaki `# ==SON==` satırı kalmalı).
2. `surum.txt` içindeki numarayı artır (ör. 1.1.0 → 1.2.0).
3. Push et. Bilgisayardaki program bir sonraki açılışta kendini günceller.

## Dosyalar
| Dosya | Görevi |
|---|---|
| `AbiJarvis.bat` | Çift tıklanan dosya |
| `Baslat.ps1` | Güncelleme kontrolü + başlatma |
| `AbiJarvis.ps1` | Asıl program (gözler + sohbet) |
| `surum.txt` | Sürüm numarası |
