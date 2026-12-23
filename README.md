SLEEPIFY 1.2
============
Indirmeler surerken ekrani kapatip bilgisayari dusuk guc tuketimli calisir halde birakan
arayuzlu uygulama. Asil isi Engine\Sleep_Mode_3_0.ps1 (Sleep Mode 3.0) yapar.
1.1 ile telefondan izleme ve kontrol eklendi.
Duzeltme: Telefon sunucusu hafifletildi (islemci kullanimi dusuruldu, yavas okuyucular sayfayi bekletmiyor).
Duzeltme: Yanlis 'Epic indiriyor' karti duzeltildi; Xbox uygulamasi indirmeleri icin yedek okuyucu eklendi. Xbox_Tani.cmd: Xbox indirmesi gorunmuyorsa calistirip cikan dosyayi paylas.

KULLANIM
1) Klasoru bir yere cikar (ZIP icinden calistirma).
2) Sleepify.cmd dosyasina cift tikla, UAC penceresinde "Evet" de.
3) .exe uzantılı bir dosya istiyorsanız klasördeki Build_EXE.cmd dosyasını açınız
4) Ayarlar / Uygulamalar sayfalarindan istedigini sec, Ana sayfada "Baslat"a bas.
5) Durdurmak icin "Durdur ve geri yukle". Arayuz acilmazsa Sleepify_Hata_Ayiklama.cmd ile hatayi gor,
   gerekirse Restore.cmd calistir.
Not: Diger hesaba gecerken "Oturumu kapat" yapma; "Kullanici degistir" kullan.

GOREV CUBUGUNDA SLEEPIFY SIMGESI ICIN (.exe)
Build_EXE.cmd dosyasina bir kez cift tikla. Klasorde Sleepify.exe olusur; bundan sonra onu ac.
Sleepify.exe ayni klasorde kalmali.

TELEFON ERISIMI (yeni)
1) Sleepify > Telefon sayfasinda bir PIN belirle (en az 6 karakter) ve "PIN'i kaydet"e bas.
2) "Telefon erisimini ac" anahtarini ac. (Guvenlik duvari kurali eklenir, sunucu arka planda baslar.)
3) Ayni Wi-Fi'deki telefonun tarayicisinda sayfadaki adresi ac (ornek http://192.168.1.20:8765),
   PIN ile gir. Istersen sayfayi ana ekrana ekle.
4) Peki telefon erişimi özelliği ne işe yarar? Telefon erişimi özelliği bilgisayarınızda bir internet sunucusu açar ve siteye giriş yapabilmek için bilgisayar ile
aynı Wİ-Fİ ağında olmanız gerekir sitenin linki uygulamadaki telefon bölümünde verilir. Web sitesinde indirme yapılan uygulamaların ismi ve nerelerden indirildiği yazar
bazı uygulamalarda indirilen uygulamaların indirilme yüzdesi telefon web sitesinde yazmayabilir bu durumlarda OCR indirme takibini kullanabilirsiniz fakat bu yöntem gereğinden fazla
elektrik kullanabileceği için ayarlardan maksimum tasarruf modunu seçmeniz önerilir. OCR indirme takibi modunda sleepify aktifleştirildiğinde ekran kapanmaz ekranı kapatmak için
monitörünüzün gücünü kapatmanız önerilir.
6) Farkli agdan baglanmak icin PC ve telefona Tailscale kur; 100.x adresiyle ac. Modemde port acma.
Telefonda: Ana sayfa (durum), Indirmeler (ilerleme/hiz/tahmini kalan sure), Kontrol, Bilgi.
Kontrol: Sleepify'i baslat/durdur, "Bilgisayari ac" (indirmelere dokunmadan normal moda don),
"Indirmeleri durdur ve normal moda don", "Indirmeleri durdur ve bilgisayari kapat" (60 sn, iptal edilebilir).
Indirme ilerlemesi: Steam, qBittorrent (Web Arayuzu acik olmali), Epic (tahmini), Xbox/Microsoft Store
(toplam), tarayici indirmeleri (yuzde yok). Okunamayan uygulamalar icin sadece "calisiyor" notu gorunur.
Sunucu sorunlari: Telefon_Sunucu_Hata_Ayiklama.cmd veya %ProgramData%\Sleepify\server.log
Dikkat: Ayni agda trafik sifrelenmez (http). Herkese acik Wi-Fi'de kullanma. PC kapaliysa/uykudaysa ulasilamaz.
Boyut: yaklasik 250 KB. Kurulum yok; silmek icin once telefon erisimini kapat, sonra klasoru sil.
Windows 10/11 + Windows PowerShell 5.1 gerekir. Telefon web surumunde bazi teknik ve basit hatalar olabilir,
ilerleyen guncellemelerde duzeltilecektir. (tailscale özelliği test edilmemiştir)


## 1.2'de yeni gelen özellikler!
- OCR indirme takibi: Telefon erisimi sayfasindan sec, pencereyi ve yuzde alanini ciz. 10 saniyede bir okunur, goruntu kaydedilmez.
- Davranis: "Sleepify acikken ekrani karart" secenegi. OCR takibinde ekran acik kalir (daha fazla elektrik harcayabilir).
- artık kullanıcılar isteğe bağlı olarak zip'in içerisindeki Build_EXE.cmd dosyasını kullanarak uygulamanın uzantısını .exe formatına çevirebilirler ve .exe dosyasını uygulamanın kendi klasöründen çıkartıp kullanabilirler
- maksimum tasarruf ve diğer profillerdeki sorunlar düzeltildi ve uygulamadaki diğer buglar fixlendi
  
[Sleepify 1.2 İndir](https://github.com/YigitTheBabo/Sleepify/raw/refs/heads/main/Sleepify1.2.zip)
