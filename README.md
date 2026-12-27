SLEEPIFY 1.2
============
Windows'da bir oyun veya uygulama indirirken windows'ta düşük bir güç planı kopyası oluşturur ve ekranı kapatır bu sayede oyun indirirken hem elektrikten tasarruf etmiş olursunuz hemde windowsun ayarlarıyla
uğraşmadan tek tıkla kendi güç planınıza geri geçebilirsiniz ayrıca indirme bittiğinde napılacağını seçebilirsiniz indirme bittiğinde oyunu başlatabilir (donanım desteklerse) hiçbirşey yapmayabilir, bilgisayarı kapatabilir
veya uyku moduna geçebilir. Ayrıca uygulamadan telefon erişimini açarak size verilen localhost linkinden bilgisayar ile aynı wi-fi ağında olmanız şartıyla (aynı wifi ağında değilseniz uygun zamanda
tailscale kurabilirsiniz fakat bu test edilmemiştir) telefonunuzdan web sitesine girebilir ve indirmelerin yüzdelerine bakabilirsiniz veya bilgisayarınızı sleepify modundan çıkartabilir
yada direkt kapatabilirsiniz Sleepify ile oyun indirmek için bilgisayarınızı açık tutmak zorunda kalmazsınız
KULLANIM
1) ZİP içindeki klasörü biryere taşı veya kopyala (ZİP içerisinden çalışmaz)
2) Sleepify.cmd dosyasina cift tikla, UAC penceresinde "Evet" de.
3) Ayarlar / Uygulamalar sayfalarindan istedigini sec, Ana sayfada "Baslat"a bas.
4) Durdurmak icin "Durdur ve geri yukle". Arayuz acilmazsa Sleepify_Hata_Ayiklama.cmd ile hatayi gor,
   gerekirse Restore.cmd calistir.
Not: Diger hesaba gecerken "Oturumu kapat" yapma; "Kullanici degistir" kullan.

TEK DOSYALIK .exe OLUSTURMA (isteğe bağlı)
Build_EXE.cmd dosyasina bir kez cift tikla. Klasorde Sleepify.exe olusur. Bu dosya tek basina calisir,
istedigin yere tasiyabilirsin. Acilista dosyalarini C:\Program Files\Sleepify klasorune cikarir.
Acil geri yukleme: Sleepify.exe /restore (veya o klasordeki Restore.cmd).
Silmek icin: once telefon erisimini kapat ve geri yukleme yap, sonra Program Files\Sleepify klasorunu sil.

TELEFON ERISIMI NASIL KULLANILIR
1) Sleepify > Telefon sayfasinda bir PIN belirle (en az 6 karakter) ve "PIN'i kaydet"e bas.
2) "Telefon erisimini ac" anahtarini ac. (Guvenlik duvari kurali eklenir, sunucu arka planda baslar.)
3) Ayni Wi-Fi'deki telefonun tarayicisinda sayfadaki adresi ac (ornek http://192.168.1.20:8765),
   PIN ile gir. Istersen sayfayi ana ekrana ekle.
4) Farkli agdan baglanmak icin PC ve telefona Tailscale kur; 100.x adresiyle ac. Modemde port acma.
Telefonda: Ana sayfa (durum), Indirmeler (ilerleme/hiz/tahmini kalan sure), Kontrol, Bilgi.
Kontrol: Sleepify'i baslat/durdur, "Bilgisayari ac" (indirmelere dokunmadan normal moda don),
"Indirmeleri durdur ve normal moda don", "Indirmeleri durdur ve bilgisayari kapat" (60 sn, iptal edilebilir).
Indirme ilerlemesi: Steam, qBittorrent (Web Arayuzu acik olmali), Epic (tahmini), Xbox/Microsoft Store
(toplam), tarayici indirmeleri (Chrome, Edge, Brave, Opera, Vivaldi, Yandex, Firefox: yuzdeli; gizli sekme haric). Okunamayan uygulamalar icin sadece "calisiyor" notu gorunur.
Sunucu sorunlari: Telefon_Sunucu_Hata_Ayiklama.cmd veya %ProgramData%\Sleepify\server.log
Dikkat: Ayni agda trafik sifrelenmez (http). Herkese acik Wi-Fi'de kullanma. PC kapaliysa/uykudaysa ulasilamaz.
Boyut: yaklasik 250 KB. Kurulum yok; silmek icin once telefon erisimini kapat, sonra klasoru sil.
Windows 10/11 + Windows PowerShell 5.1 gerekir. Telefon web surumunde bazi teknik ve basit hatalar olabilir,
ilerleyen guncellemelerde duzeltilecektir.


## 1.2
- OCR indirme takibi: Telefon erisimi sayfasindan sec, pencereyi ve yuzde alanini ciz. 10 saniyede bir okunur, goruntu kaydedilmez.
- Davranis: "Sleepify acikken ekrani karart" secenegi. OCR takibinde ekran acik kalir (daha fazla elektrik harcayabilir).
- Eğer chorme kullanıyorsanız uzantılar menüsüne girin sağ üstten geliştirici modunu aç tuşuna tıklayın sol üstten paketlenmemiş öğe yükleye basın ardından
sleepify klasörünün içine girip chorme eklentisi klasörünü seçin bu sayede web sitesinden chorme tarafından indirilen dosyaların yüzdelerini görebilirsiniz.

[Sleepify 1.2 indir](https://github.com/YigitTheBabo/Sleepify/raw/refs/heads/main/Sleepify1.2.zip)
