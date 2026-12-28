# Sleepify Telefon Sunucusu (arka planda çalışır; Sleepify arayüzü başlatır)
# Telefonun tarayıcısına küçük bir sayfa sunar, indirmeleri izler, hazır birkaç komutu çalıştırır.
$ErrorActionPreference = 'Continue'
$Script:Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $Script:Dir 'SleepifyShared.ps1'), [Text.Encoding]::UTF8)))
$Script:OcrFile = Join-Path $Script:Dir 'SleepifyOcr.ps1'
. ([scriptblock]::Create([IO.File]::ReadAllText($Script:OcrFile, [Text.Encoding]::UTF8)))
$Script:Engine = Join-Path (Join-Path $Script:Dir 'Engine') 'Sleep_Mode_3_0.ps1'
$Script:PhoneDir = Join-Path $Script:Dir 'phone'
$Script:Version = '1.3'

function Write-ServerLog([string]$m) {
    try { Add-Content -LiteralPath (Join-Path (Get-SleepifyData) 'server.log') -Value ('{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m) -Encoding UTF8 } catch { }
}

# ================================================================ Tek kopya + pid
$Script:Mutex = $null
try {
    $created = $false
    $Script:Mutex = New-Object System.Threading.Mutex($true, 'Global\Sleepify_Server', [ref]$created)
    if (-not $created) { Write-ServerLog 'Zaten çalışıyor, çıkılıyor.'; exit 0 }
}
catch { }

$Script:Cfg = Get-PhoneConfig
if (-not $Script:Cfg['Enabled']) { Write-ServerLog 'Telefon erişimi kapalı, çıkılıyor.'; exit 0 }
if (-not $Script:Cfg['PinHash']) { Write-ServerLog 'PIN ayarlanmamış, çıkılıyor.'; exit 0 }
$Port = [int]$Script:Cfg['Port']
try {
    $me = Get-Process -Id $PID
    Set-Content -LiteralPath (Join-Path (Get-SleepifyData) 'server.pid') -Value ('{0};{1}' -f $PID, $me.StartTime.Ticks) -Encoding ASCII
}
catch { }

# ================================================================ İndirme okuyucuları
function New-DlItem([string]$id, [string]$app, [string]$name, [string]$state) {
    return @{ id = $id; app = $app; name = $name; state = $state; percent = $null; done = $null; total = $null; speed = $null; eta = $null; approx = $false; note = ''; needsActivity = $false }
}
function Get-Int64Field($h, [string]$k) {
    $v = [int64]0
    if ($h.ContainsKey($k)) { [void][int64]::TryParse([string]$h[$k], [ref]$v) }
    return $v
}
$Script:ProcNames = @{}; $Script:ProcAt = [DateTime]::MinValue
function Update-ProcSnapshot {
    $h = @{}
    foreach ($p in [Diagnostics.Process]::GetProcesses()) {
        try { $h[$p.ProcessName.ToLowerInvariant()] = $true } catch { }
        try { $p.Dispose() } catch { }
    }
    $Script:ProcNames = $h; $Script:ProcAt = [DateTime]::UtcNow
}
function Test-ProcessRunning([string[]]$names) {
    if (([DateTime]::UtcNow - $Script:ProcAt).TotalSeconds -gt 5) { Update-ProcSnapshot }
    foreach ($n in $names) { if ($Script:ProcNames.ContainsKey($n.ToLowerInvariant())) { return $true } }
    return $false
}
function Get-DirSize([string]$p, [int]$budgetMs = 3000) {
    $t = [int64]0
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $di = New-Object IO.DirectoryInfo($p)
        foreach ($f in $di.EnumerateFiles('*', [IO.SearchOption]::AllDirectories)) {
            $t += $f.Length
            if ($sw.ElapsedMilliseconds -gt $budgetMs) { return [int64]-1 }
        }
    }
    catch { }
    return $t
}

# ---- Steam: steamapps\appmanifest_*.acf dosyaları
function Get-SteamRoot {
    if ($env:SLEEPIFY_STEAM) { return $env:SLEEPIFY_STEAM }
    try {
        $p = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath
        if ($p) { return ($p -replace '/', '\') }
    }
    catch { }
    return $null
}
function Get-SteamLibraries([string]$root) {
    $libs = New-Object System.Collections.Generic.List[string]
    # Aynı kütüphane kayıt defterinde küçük harf/eğik çizgiyle, libraryfolders.vdf içinde büyük harf/ters eğik çizgiyle yazılabilir: aynı sayılmalı
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $main = Join-Path $root 'steamapps'
    if (Test-Path -LiteralPath $main) { $libs.Add($main); [void]$seen.Add((($main -replace '/', '\').TrimEnd('\'))) }
    $vdf = Join-Path $main 'libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        try {
            $txt = [IO.File]::ReadAllText($vdf)
            foreach ($m in [regex]::Matches($txt, '"path"\s+"([^"]+)"')) {
                $p = Join-Path ($m.Groups[1].Value -replace '\\\\', '\') 'steamapps'
                if ((Test-Path -LiteralPath $p) -and $seen.Add((($p -replace '/', '\').TrimEnd('\')))) { $libs.Add($p) }
            }
        }
        catch { }
    }
    return $libs
}
function Read-Acf([string]$path) {
    try {
        $h = @{}
        foreach ($line in [IO.File]::ReadAllLines($path)) {
            if ($line -match '^\s*"(\w+)"\s+"([^"]*)"') { if (-not $h.ContainsKey($Matches[1])) { $h[$Matches[1]] = $Matches[2] } }
        }
        return $h
    }
    catch { return $null }
}
# Steam bazı indirmelerde BytesDownloaded değerini hiç yazmaz (hep 0 kalır). O durumda ilerleme, indirme sürerken ağdan gelen veriyle tahmin edilir.
$Script:SteamEst = @{}                       # appid -> @{ est = tahmini inen bayt; lastBdl = son görülen BytesDownloaded }
$Script:SteamNetAppId = $null                # şu an ağ verisinin sayıldığı Steam oyunu
$Script:SteamNetUntil = [DateTime]::MinValue # bu zamana kadar sayım geçerli (yenileme gelmezse kendiliğinden durur)
function Get-SteamDownloads {
    $root = Get-SteamRoot
    if (-not $root -or -not (Test-Path -LiteralPath $root)) { return @() }
    $out = @()
    $seenIds = @{}; $anyDl = $false
    $activeMask = 256 + 1024 + 524288 + 1048576 + 2097152 + 4194304
    foreach ($lib in (Get-SteamLibraries $root)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $lib -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue)) {
            $h = Read-Acf $f.FullName
            if (-not $h -or -not $h.ContainsKey('appid')) { continue }
            $sf = Get-Int64Field $h 'StateFlags'
            $btd = Get-Int64Field $h 'BytesToDownload'; $bdl = Get-Int64Field $h 'BytesDownloaded'
            $bts = Get-Int64Field $h 'BytesToStage'; $bst = Get-Int64Field $h 'BytesStaged'
            $isActive = (($sf -band $activeMask) -ne 0)
            $isPaused = (($sf -band 512) -ne 0)
            $isQueued = ((($sf -band 2) -ne 0) -and -not $isActive -and -not $isPaused -and ($btd -gt 0))
            if (-not ($isActive -or $isPaused -or $isQueued)) { continue }
            if ($btd -le 0 -and $bts -le 0 -and -not $isPaused) { continue }
            $name = $h['name']; if (-not $name) { $name = 'Steam oyunu ' + $h['appid'] }
            if ($isPaused) { $st = 'paused' } elseif ($isActive) { $st = 'downloading' } else { $st = 'queued' }
            $it = New-DlItem ('steam:' + $h['appid']) 'Steam' $name $st
            if (($sf -band (2097152 + 4194304)) -ne 0 -and $bts -gt 0) {
                $it.state = 'staging'; $it.id = ('steam:' + $h['appid'] + ':stage'); $it.done = $bst; $it.total = $bts; $it.note = 'Dosyalar diske yazılıyor'
            }
            elseif ($btd -gt 0) {
                $it.done = $bdl; $it.total = $btd
                if ($st -eq 'downloading') {
                    $aid = [string]$h['appid']
                    if (-not $Script:SteamEst.ContainsKey($aid)) { $Script:SteamEst[$aid] = @{ est = [double]$bdl; lastBdl = [int64]$bdl } }
                    $e = $Script:SteamEst[$aid]
                    # Steam gerçek bir değer yazdıysa tahmini ona hizala
                    if ($bdl -gt 0 -and $bdl -ne $e.lastBdl) { $e.est = [double]$bdl; $e.lastBdl = [int64]$bdl }
                    $Script:SteamNetAppId = $aid; $Script:SteamNetUntil = [DateTime]::UtcNow.AddSeconds(130); $anyDl = $true
                    $estDone = [Math]::Min([double]$e.est, 0.99 * [double]$btd)
                    if ($bdl -le 0 -or $estDone -gt $bdl) { $it.done = [int64]$estDone; $it.approx = $true }
                }
            }
            if ($it.approx) { $it.note = 'Steam yüzdeyi yazmıyor; ağ trafiğinden tahmin ediliyor' }
            elseif ($it.state -eq 'downloading') { $it.note = 'Steam ilerlemeyi birkaç saniyede bir yazar; çubuk adım adım ilerleyebilir' }
            $seenIds[[string]$h['appid']] = $true
            $out += , $it
        }
    }
    if (-not $anyDl) { $Script:SteamNetAppId = $null }
    foreach ($k in @($Script:SteamEst.Keys)) { if (-not $seenIds.ContainsKey($k)) { $Script:SteamEst.Remove($k) } }
    return $out
}

# ---- qBittorrent: Web Arayüzü API'si
$Script:QbWeb = $null
$Script:QbOk = $false
function Invoke-QbApi([string]$path, [string]$method, $body) {
    $c = $Script:Cfg
    $url = ([string]$c['QbUrl']).TrimEnd('/')
    if (-not $Script:QbWeb) { $Script:QbWeb = New-Object Microsoft.PowerShell.Commands.WebRequestSession }
    $hdr = @{ Referer = $url }
    $p = @{ Uri = ($url + $path); Method = $method; WebSession = $Script:QbWeb; Headers = $hdr; TimeoutSec = 3; ErrorAction = 'Stop' }
    if ($body) { $p['Body'] = $body }
    return (Invoke-RestMethod @p)
}
function Connect-Qb {
    $c = $Script:Cfg
    if (-not $c['QbUrl']) { return $false }
    $Script:QbWeb = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    try {
        $r = Invoke-QbApi '/api/v2/auth/login' 'Post' @{ username = [string]$c['QbUser']; password = (Unprotect-Secret ([string]$c['QbPass'])) }
        if ([string]$r -match 'Ok') { $Script:QbOk = $true; return $true }
    }
    catch { }
    $Script:QbOk = $false
    return $false
}
function Get-QbDownloads {
    $c = $Script:Cfg
    if (-not $c['QbUrl']) { return @() }
    if (-not (Test-ProcessRunning @('qbittorrent'))) { if (-not $env:SLEEPIFY_QBTEST) { return @() } }
    $list = $null
    try { $list = Invoke-QbApi '/api/v2/torrents/info?filter=all' 'Get' $null }
    catch {
        if (Connect-Qb) { try { $list = Invoke-QbApi '/api/v2/torrents/info?filter=all' 'Get' $null } catch { } }
    }
    if ($null -eq $list) {
        $it = New-DlItem 'qb:webui' 'qBittorrent' 'qBittorrent çalışıyor' 'unknown'
        $it.note = 'İlerleme okunamadı. qBittorrent > Seçenekler > Web Arayüzü açık olmalı; adres/kullanıcı/parola Sleepify > Telefon sayfasında girilmeli.'
        return @($it)
    }
    $out = @()
    foreach ($t in @($list)) {
        if ([double]$t.progress -ge 1) { continue }
        $s = [string]$t.state
        if ($s -match 'error|missing') { continue }
        if ($s -match 'paused|stopped') { $st = 'paused' } elseif ($s -match 'queued') { $st = 'queued' } elseif ($s -match 'stalled') { $st = 'stalled' } else { $st = 'downloading' }
        $it = New-DlItem ('qb:' + $t.hash) 'qBittorrent' ([string]$t.name) $st
        $it.total = [int64]$t.size; $it.done = [int64]([double]$t.size * [double]$t.progress)
        $it.speed = [double]$t.dlspeed
        if ([int64]$t.eta -lt 8640000 -and [int64]$t.eta -gt 0) { $it.eta = [int64]$t.eta }
        $out += , $it
    }
    return $out
}
function Suspend-QbTorrents {
    try {
        try { [void](Invoke-QbApi '/api/v2/torrents/pause' 'Post' @{ hashes = 'all' }) }
        catch { [void](Invoke-QbApi '/api/v2/torrents/stop' 'Post' @{ hashes = 'all' }) }
        return $true
    }
    catch { return $false }
}

# ---- Epic Games: manifest + klasör boyutu (tahmini)
$Script:EpicSizeCache = @{}
function Get-EpicDownloads {
    if ($env:SLEEPIFY_EPIC) { $man = $env:SLEEPIFY_EPIC }
    elseif ($env:ProgramData) { $man = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests' }
    else { return @() }
    if (-not (Test-Path -LiteralPath $man)) { return @() }
    if (-not $env:SLEEPIFY_EPIC -and -not (Test-ProcessRunning @('EpicGamesLauncher'))) { return @() }
    $out = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $man -Filter '*.item' -ErrorAction SilentlyContinue)) {
        try {
            $j = Get-Content -Raw -LiteralPath $f.FullName -Encoding UTF8 | ConvertFrom-Json
            if (-not $j.bIsIncompleteInstall) { continue }
            $loc = [string]$j.InstallLocation; $total = [int64]$j.InstallSize
            $id = 'epic:' + $j.AppName
            $c = $Script:EpicSizeCache[$id]
            if (-not $c -or ([DateTime]::UtcNow - $c.t).TotalSeconds -gt 15) {
                $sz = Get-DirSize $loc 2500
                if ($sz -lt 0) { if ($c) { $sz = [int64]$c.size } else { $sz = [int64]0 } }
                $c = @{ t = [DateTime]::UtcNow; size = $sz }
                $Script:EpicSizeCache[$id] = $c
            }
            $it = New-DlItem $id 'Epic Games' ([string]$j.DisplayName) 'downloading'
            $it.total = $total; $it.done = [int64]$c.size; $it.approx = $true
            if ($total -gt 0 -and $it.done -gt $total) { $it.done = [int64]($total * 0.99) }
            $it.note = 'Epic ilerleme paylaşmaz; klasör boyutundan tahmin ediliyor'
            $out += , $it
        }
        catch { }
    }
    return $out
}

# ---- Microsoft Store / Xbox / Windows Update: Teslimat İyileştirme
function Get-DoDownloadsLive {
    if (-not $Script:OnWindows) { return @() }
    if (-not (Get-Command Get-DeliveryOptimizationStatus -ErrorAction SilentlyContinue)) { return @() }
    $items = @()
    try { $items = @(Get-DeliveryOptimizationStatus -ErrorAction Stop) } catch { return @() }
    $size = [int64]0; $got = [int64]0; $n = 0
    foreach ($i in $items) {
        $fs = [int64]0; $td = [int64]0
        if ($i.PSObject.Properties['FileSize']) { $fs = [int64]$i.FileSize }
        if ($i.PSObject.Properties['TotalBytesDownloaded']) { $td = [int64]$i.TotalBytesDownloaded }
        else {
            # Özellik adı sürüme göre değişebilir: BytesFrom* alanlarını topla
            foreach ($pr in $i.PSObject.Properties) { if ($pr.Name -like 'BytesFrom*' -and $null -ne $pr.Value) { try { $td += [int64]$pr.Value } catch { } } }
        }
        if ($fs -le 0 -or $td -ge $fs) { continue }
        $size += $fs; $got += $td; $n++
    }
    if ($n -eq 0) { return @() }
    $label = 'Microsoft Store / Windows Update'
    if (Test-ProcessRunning @('XboxPcApp', 'GamingApp', 'XboxApp')) { $label = 'Xbox uygulaması / Microsoft Store' }
    $it = New-DlItem 'do:all' 'Xbox / Store' $label 'downloading'
    $it.total = $size; $it.done = $got; $it.needsActivity = $true
    $it.note = "Windows oyun adını vermiyor; $n dosya toplamı gösteriliyor"
    return @($it)
}

# ---- Xbox uygulaması: XboxGames\<Oyun> klasörünün büyümesi (toplam boyut paylaşılmaz, yüzde yok)
$Script:XboxSeen = @{}; $Script:XboxSize = @{}
$Script:XboxNames = @{}
function Get-XboxTitleName([string]$dir) {
    # Klasör adı çoğu zaman geçici bir GUID olur; gerçek ad içerideki yapılandırma dosyalarından okunmaya çalışılır
    $content = Join-Path $dir 'Content'
    $files = @((Join-Path $content 'MicrosoftGame.config'), (Join-Path $dir 'MicrosoftGame.config'), (Join-Path $content 'AppxManifest.xml'), (Join-Path $dir 'AppxManifest.xml'))
    $idName = $null
    foreach ($f in $files) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        try {
            $t = [IO.File]::ReadAllText($f)
            if ($t -match 'DefaultDisplayName="([^"]+)"' -and $Matches[1] -notmatch '^ms-resource') { return $Matches[1] }
            if ($t -match '<DisplayName>([^<]+)</DisplayName>' -and $Matches[1] -notmatch '^ms-resource') { return $Matches[1] }
            if (-not $idName -and $t -match '<Identity[^>]*\sName="([^"]+)"') { $idName = $Matches[1] }
        }
        catch { }
    }
    return $idName
}
function Get-XboxGamesDownloads {
    $roots = @()
    if ($env:SLEEPIFY_XBOX) { foreach ($r in ($env:SLEEPIFY_XBOX -split ';')) { if ($r) { $roots += $r } } }
    else {
        if (-not $Script:OnWindows) { return @() }
        if (-not (Test-ProcessRunning @('XboxPcApp', 'GamingApp', 'XboxApp', 'GamingServices'))) { return @() }
        foreach ($drv in [IO.DriveInfo]::GetDrives()) {
            if ($drv.DriveType -eq 'Fixed' -and $drv.IsReady) { $roots += (Join-Path $drv.Name 'XboxGames') }
        }
    }
    $out = @(); $now = [DateTime]::UtcNow
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $recent = $d.LastWriteTime
            $content = Join-Path $d.FullName 'Content'
            if (Test-Path -LiteralPath $content) { $cw = (Get-Item -LiteralPath $content).LastWriteTime; if ($cw -gt $recent) { $recent = $cw } }
            if (([DateTime]::Now - $recent).TotalSeconds -gt 300) { continue }   # uzun süredir değişmeyen klasörleri hiç tarama
            $id = 'xbox:' + $d.FullName
            $c = $Script:XboxSize[$id]
            if (-not $c -or ($now - $c.t).TotalSeconds -gt 15) {
                $sz = Get-DirSize $d.FullName 2000
                $c = @{ t = $now; size = $sz }; $Script:XboxSize[$id] = $c
            }
            $seen = $Script:XboxSeen[$id]
            if (-not $seen) { $seen = @{ size = $c.size; changedAt = [DateTime]::MinValue }; $Script:XboxSeen[$id] = $seen }
            elseif ($c.size -gt $seen.size) { $seen.size = $c.size; $seen.changedAt = $now }
            if (([DateTime]::Now - $recent).TotalSeconds -le 60) { $seen.changedAt = $now }
            if (($now - $seen.changedAt).TotalSeconds -gt 60) { continue }
            $title = $Script:XboxNames[$id]
            if (-not $title) { $title = Get-XboxTitleName $d.FullName; if ($title) { $Script:XboxNames[$id] = $title } }
            $isGuid = ($d.Name -match '^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$')
            if ($title) { $shown = $title } elseif ($isGuid) { $shown = 'Xbox oyunu (adı henüz okunamadı)' } else { $shown = $d.Name }
            $it = New-DlItem $id 'Xbox uygulaması' $shown 'downloading'
            if ($c.size -ge 0) { $it.done = [int64]$c.size }
            $it.approx = $true
            $it.note = 'Xbox uygulaması toplam boyutu paylaşmıyor; yüzde yok. Klasörün büyümesinden okunuyor'
            if (-not $title -and $isGuid) { $it.note += ('. Klasör: ' + $d.Name) }
            $out += , $it
        }
    }
    return $out
}

$Script:DoCache = @{ t = [DateTime]::MinValue; items = @() }
function Get-DoDownloads {
    if (([DateTime]::UtcNow - $Script:DoCache.t).TotalSeconds -gt 30) {
        $Script:DoCache = @{ t = [DateTime]::UtcNow; items = @(Get-DoDownloadsLive) }
    }
    return $Script:DoCache.items
}

# ---- Tarayıcıların toplam boyut kayıtları (yüzde için)
# Yarım dosyada toplam boyut yazmaz. Chromium tabanlılar bunu "History" veritabanında, Firefox "downloads.json" içinde tutar.
$Script:SqliteLib = 'winsqlite3'            # Windows 10/11 ile birlikte gelir
$Script:SizeMap = @{}                       # yarım dosya yolu -> @{ total; name }
$Script:SizeTry = @{}                       # yarım dosya yolu -> @{ n; at }
$Script:PartSeen = @{}                      # yarım dosya yolu -> @{ len; at }

function Get-ChromiumProfileDirs {
    $roots = @()
    if ($env:LOCALAPPDATA) {
        foreach ($r in 'Google\Chrome', 'Google\Chrome Beta', 'Google\Chrome Dev', 'Google\Chrome SxS', 'Microsoft\Edge', 'Microsoft\Edge Beta', 'Microsoft\Edge Dev', 'BraveSoftware\Brave-Browser', 'Vivaldi', 'Yandex\YandexBrowser', 'Chromium') {
            $roots += (Join-Path $env:LOCALAPPDATA ($r + '\User Data'))
        }
    }
    if ($env:APPDATA) {
        $roots += (Join-Path $env:APPDATA 'Opera Software\Opera Stable')
        $roots += (Join-Path $env:APPDATA 'Opera Software\Opera GX Stable')
    }
    foreach ($r in $roots) {
        if (-not (Test-Path -LiteralPath $r)) { continue }
        if (Test-Path -LiteralPath (Join-Path $r 'History')) { $r }     # Opera: profil kökün kendisi olabilir
        foreach ($s in @(Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue)) {
            if (Test-Path -LiteralPath (Join-Path $s.FullName 'History')) { $s.FullName }
        }
    }
}
function Get-FirefoxProfileDirs {
    if (-not $env:APPDATA) { return }
    foreach ($r in 'Mozilla\Firefox\Profiles', 'Waterfox\Profiles', 'librewolf\Profiles', 'zen\Profiles') {
        $p = Join-Path $env:APPDATA $r
        if (Test-Path -LiteralPath $p) { foreach ($s in @(Get-ChildItem -LiteralPath $p -Directory -ErrorAction SilentlyContinue)) { $s.FullName } }
    }
}
# Tarayıcı dosyayı açık tutarken de okunabilsin
function Copy-SharedFile([string]$src, [string]$dst) {
    $in = [IO.File]::Open($src, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]'ReadWrite, Delete'))
    try {
        $o = [IO.File]::Create($dst)
        try { $in.CopyTo($o) } finally { $o.Dispose() }
    }
    finally { $in.Dispose() }
}
function Initialize-Sqlite {
    if ('SleepifySqlite' -as [type]) { return }
    $code = @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class SleepifySqlite {
    const string L = "$($Script:SqliteLib)";
    [DllImport(L)] static extern int sqlite3_open_v2(byte[] file, out IntPtr db, int flags, IntPtr vfs);
    [DllImport(L)] static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int n, out IntPtr st, IntPtr tail);
    [DllImport(L)] static extern int sqlite3_step(IntPtr st);
    [DllImport(L)] static extern IntPtr sqlite3_column_text(IntPtr st, int i);
    [DllImport(L)] static extern int sqlite3_column_bytes(IntPtr st, int i);
    [DllImport(L)] static extern int sqlite3_finalize(IntPtr st);
    [DllImport(L)] static extern int sqlite3_close(IntPtr db);
    static byte[] Z(string s) { return Encoding.UTF8.GetBytes(s + "\0"); }
    static string Col(IntPtr st, int i) {
        IntPtr p = sqlite3_column_text(st, i);
        if (p == IntPtr.Zero) return "";
        byte[] b = new byte[sqlite3_column_bytes(st, i)];
        Marshal.Copy(p, b, 0, b.Length);
        return Encoding.UTF8.GetString(b);
    }
    public static List<string[]> Query(string file, string sql, int cols) {
        var rows = new List<string[]>();
        IntPtr db = IntPtr.Zero, st = IntPtr.Zero;
        try {
            if (sqlite3_open_v2(Z(file), out db, 2, IntPtr.Zero) != 0) return rows;
            if (sqlite3_prepare_v2(db, Z(sql), -1, out st, IntPtr.Zero) != 0) return rows;
            while (sqlite3_step(st) == 100) {
                var r = new string[cols];
                for (int i = 0; i < cols; i++) r[i] = Col(st, i);
                rows.Add(r);
            }
        }
        finally {
            if (st != IntPtr.Zero) sqlite3_finalize(st);
            if (db != IntPtr.Zero) sqlite3_close(db);
        }
        return rows;
    }
}
"@
    Add-Type -TypeDefinition $code
}
function Read-ChromiumSizes([string]$profileDir) {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('slp_' + [Guid]::NewGuid().ToString('N'))
    try {
        [void][IO.Directory]::CreateDirectory($tmp)
        foreach ($n in 'History', 'History-journal', 'History-wal') {
            $src = Join-Path $profileDir $n
            if (Test-Path -LiteralPath $src) { Copy-SharedFile $src (Join-Path $tmp $n) }
        }
        Initialize-Sqlite
        # state: 1 = tamamlandı, 2 = iptal
        $sql = 'SELECT current_path, target_path, total_bytes FROM downloads WHERE total_bytes > 0 AND state NOT IN (1,2) ORDER BY id'
        foreach ($r in [SleepifySqlite]::Query((Join-Path $tmp 'History'), $sql, 3)) {
            $name = ''; if ($r[1]) { $name = [IO.Path]::GetFileName($r[1]) }
            if ($r[0]) { $Script:SizeMap[$r[0].ToLowerInvariant()] = @{ total = [int64]$r[2]; name = $name } }
        }
    }
    catch { Write-ServerLog ('Tarayıcı geçmişi okunamadı: ' + $_.Exception.Message) }
    finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}
function Read-FirefoxSizes {
    foreach ($prof in @(Get-FirefoxProfileDirs)) {
        $file = Join-Path $prof 'downloads.json'
        if (-not (Test-Path -LiteralPath $file)) { continue }
        try {
            $j = Get-Content -Raw -LiteralPath $file -Encoding UTF8 | ConvertFrom-Json
            foreach ($e in @($j.list)) {
                $part = [string]$e.target.partFilePath
                if ($part -and $e.totalBytes -gt 0) {
                    $Script:SizeMap[$part.ToLowerInvariant()] = @{ total = [int64]$e.totalBytes; name = [IO.Path]::GetFileName([string]$e.target.path) }
                }
            }
        }
        catch { }                                   # dosya o an yazılıyor olabilir, sonraki turda okunur
    }
}
# Toplamı henüz bilinmeyen yarım dosyalar için kayıtları oku (geçmiş kopyalamak pahalı, bu yüzden seyrek)
function Update-SizeMap([string[]]$paths) {
    $now = [DateTime]::UtcNow
    $chromium = $false; $firefox = $false
    foreach ($p in $paths) {
        $key = $p.ToLowerInvariant()
        if ($Script:SizeMap.ContainsKey($key)) { continue }
        if ($key.EndsWith('.part')) { $firefox = $true; continue }
        if (-not ($key.EndsWith('.crdownload') -or $key.EndsWith('.opdownload'))) { continue }
        $t = $Script:SizeTry[$key]
        if (-not $t) { $t = @{ n = 0; at = [DateTime]::MinValue } }
        $wait = 5; if ($t.n -ge 6) { $wait = 60 }
        if (($now - $t.at).TotalSeconds -ge $wait) {
            $chromium = $true
            $Script:SizeTry[$key] = @{ n = $t.n + 1; at = $now }
        }
    }
    if ($firefox) { Read-FirefoxSizes }
    if ($chromium) { foreach ($prof in @(Get-ChromiumProfileDirs)) { Read-ChromiumSizes $prof } }
}

# ---- Tarayıcı ve diğer indiricilerin yarım dosyaları (.crdownload, .part ...)
$Script:PartExt = @{ 'crdownload' = 'Chrome / Edge / Brave'; 'opdownload' = 'Opera'; 'part' = 'Firefox / diğer'; '!ut' = 'uTorrent'; '!bt' = 'BitTorrent'; 'fdmdownload' = 'Free Download Manager'; '!qB' = 'qBittorrent' }
function Get-DownloadDirs {
    $dirs = New-Object System.Collections.Generic.List[string]
    if ($env:SLEEPIFY_DOWNLOADS) { foreach ($d in ($env:SLEEPIFY_DOWNLOADS -split ';')) { if ($d) { $dirs.Add($d) } }; return $dirs }
    try {
        $k = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction Stop).'{374DE290-123F-4565-9164-ACA4A5BF8F3A}'
        if ($k) { $dirs.Add([Environment]::ExpandEnvironmentVariables($k)) }
    }
    catch { }
    if ($env:USERPROFILE) { $d = Join-Path $env:USERPROFILE 'Downloads'; if (-not $dirs.Contains($d)) { $dirs.Add($d) } }
    $prefs = @(Get-ChromiumProfileDirs | ForEach-Object { Join-Path $_ 'Preferences' })
    foreach ($p in $prefs) {
        try {
            if (Test-Path -LiteralPath $p) {
                $j = Get-Content -Raw -LiteralPath $p -Encoding UTF8 | ConvertFrom-Json
                $d = [string]$j.download.default_directory
                if ($d -and -not $dirs.Contains($d)) { $dirs.Add($d) }
            }
        }
        catch { }
    }
    # Firefox'ta farklı klasöre inen dosyalar
    foreach ($prof in @(Get-FirefoxProfileDirs)) {
        try {
            $f = Join-Path $prof 'downloads.json'
            if (Test-Path -LiteralPath $f) {
                foreach ($e in @((Get-Content -Raw -LiteralPath $f -Encoding UTF8 | ConvertFrom-Json).list)) {
                    $part = [string]$e.target.partFilePath
                    if ($part) { $d = [IO.Path]::GetDirectoryName($part); if ($d -and -not $dirs.Contains($d)) { $dirs.Add($d) } }
                }
            }
        }
        catch { }
    }
    return $dirs
}
function Get-PartFileDownloads {
    $found = @(); $now = [DateTime]::UtcNow
    foreach ($d in (Get-DownloadDirs)) {
        if (-not (Test-Path -LiteralPath $d)) { continue }
        foreach ($ext in $Script:PartExt.Keys) {
            if ($ext -eq '!qB' -and $Script:QbOk) { continue }
            try {
                foreach ($f in @(Get-ChildItem -LiteralPath $d -Filter ('*.' + $ext) -File -ErrorAction SilentlyContinue)) {
                    # Windows, açık duran dosyanın boyutunu/tarihini klasör listesinde geç günceller: dosyayı açıp gerçek boyutu oku
                    $len = [int64]$f.Length
                    try {
                        $h = [IO.File]::Open($f.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]'ReadWrite, Delete'))
                        try { $len = $h.Length } finally { $h.Dispose() }
                    }
                    catch { }
                    $age = ([DateTime]::Now - $f.LastWriteTime).TotalSeconds
                    $seen = $Script:PartSeen[$f.FullName]
                    if (-not $seen) { $Script:PartSeen[$f.FullName] = @{ len = $len; at = [DateTime]::MinValue } }
                    elseif ($seen.len -ne $len) { $Script:PartSeen[$f.FullName] = @{ len = $len; at = $now } }
                    $since = ($now - $Script:PartSeen[$f.FullName].at).TotalSeconds
                    if ($since -lt $age) { $age = $since }
                    if ($age -gt 600) { continue }
                    $found += , @{ path = $f.FullName; name = [IO.Path]::GetFileNameWithoutExtension($f.Name); ext = $ext; len = $len; age = $age }
                }
            }
            catch { }
        }
    }
    # Biten indirmelerin kayıtlarını unut (aynı ad başka boyutla tekrar inebilir)
    $alive = @{}; foreach ($x in $found) { $alive[$x.path.ToLowerInvariant()] = $true }
    foreach ($map in $Script:SizeMap, $Script:SizeTry) {
        foreach ($k in @($map.Keys)) { if (-not $alive.ContainsKey($k)) { $map.Remove($k) } }
    }
    if ($found.Count -gt 0) { Update-SizeMap @($found | ForEach-Object { $_.path }) }

    $out = @()
    foreach ($x in $found) {
        $st = 'stalled'; if ($x.age -le 30) { $st = 'downloading' }
        $it = New-DlItem ('file:' + $x.path) $Script:PartExt[$x.ext] $x.name $st
        $it.done = $x.len
        $info = $Script:SizeMap[$x.path.ToLowerInvariant()]
        if ($info -and $info.total -ge $x.len) {
            $it.total = $info.total
            if ($info.name) { $it.name = $info.name }     # "Unconfirmed 1234" yerine gerçek dosya adı
        }
        else { $it.note = 'Toplam boyut henüz okunamadı (gizli sekme, desteklenmeyen uygulama veya sunucu boyut vermiyor)' }
        $out += , $it
    }
    return $out
}

# ---- Tarayıcı eklentisinden gelen canlı bilgi (chrome-eklentisi klasörü)
$Script:Ext = @{}                           # tarayıcı profili -> @{ at; items }
function Get-ExtDownloads {
    foreach ($k in @($Script:Ext.Keys)) {
        if (([DateTime]::UtcNow - $Script:Ext[$k].at).TotalSeconds -gt 45) { $Script:Ext.Remove($k); continue }
        foreach ($d in $Script:Ext[$k].items) {
            $st = 'downloading'; if ($d.paused) { $st = 'paused' }
            $name = [string]$d.name; if (-not $name) { $name = 'İndirme' }
            $it = New-DlItem ('ext:' + $k + ':' + $d.id) 'Tarayıcı' $name $st
            $it.done = [int64]$d.done
            if ($d.total -gt 0) { $it.total = [int64]$d.total }
            else { $it.note = 'Site dosya boyutunu bildirmiyor; yüzde yok' }
            $it
        }
    }
}
# Eklentinin bildirdiği indirme, yarım dosyadan okunanla iki kez görünmesin
function Remove-ExtDuplicates($items) {
    $list = New-Object System.Collections.ArrayList
    foreach ($i in $items) { [void]$list.Add($i) }
    foreach ($e in @($items | Where-Object { ([string]$_.id).StartsWith('ext:') })) {
        $twin = $list | Where-Object { ([string]$_.id) -match '^file:.*\.(crdownload|opdownload)$' } |
            Sort-Object { [Math]::Abs([double]$_.done - [double]$e.done) } | Select-Object -First 1
        if ($twin) { $list.Remove($twin) }
    }
    return $list.ToArray()
}

# ---- Okunamayan uygulamalar: yalnızca ağ etkinliği varken "çalışıyor" notu
$Script:Unreadable = [ordered]@{
    'Battle.net' = @('Battle.net'); 'EA app' = @('EADesktop'); 'Ubisoft Connect' = @('UbisoftConnect', 'upc')
    'GOG Galaxy' = @('GalaxyClient'); 'Internet Download Manager' = @('IDMan'); 'JDownloader' = @('JDownloader2')
    'Free Download Manager' = @('fdm'); 'aria2 / Motrix' = @('aria2c', 'Motrix'); 'Deluge' = @('deluge', 'deluge-gtk')
    'Transmission' = @('transmission-qt'); 'uTorrent / BitTorrent' = @('utorrent', 'bittorrent')
}
function Get-UnreadableApps($haveApps, [double]$netBps) {
    $out = @()
    $netMin = 200KB; if ($env:SLEEPIFY_NETMIN) { $netMin = [double]$env:SLEEPIFY_NETMIN }
    if ($netBps -lt $netMin) { return $out }
    $names = @()
    foreach ($label in $Script:Unreadable.Keys) { if (Test-ProcessRunning $Script:Unreadable[$label]) { $names += $label } }
    if (Test-ProcessRunning @('EpicGamesLauncher')) { $names += 'Epic Games Launcher' }
    if (Test-ProcessRunning @('XboxPcApp', 'GamingApp', 'XboxApp')) { $names += 'Xbox uygulaması' }
    if ($names.Count -eq 0) { return $out }
    $it = New-DlItem 'run:net' 'Ağ etkinliği' 'Bir indirme sürüyor olabilir' 'running'
    $it.note = ('Ağ trafiği var ama hangi uygulamadan geldiği ve ilerleme okunamadı. Açık olan indirme uygulamaları: ' + ($names -join ', ') + '. Trafik uygulamalara ayrılamadığı için bunlardan hangisinin indirdiği bilinmiyor.')
    $out += , $it
    return $out
}

# ---- Hız / kalan süre takibi
$Script:Hist = @{}
$Script:SlowLogAt = [DateTime]::MinValue
$Script:LastRefreshMs = 0
$Script:Cache = @{ time = [DateTime]::MinValue; items = @() }
$Script:LastRequest = [DateTime]::MinValue
function Update-Items($items) {
    $now = [DateTime]::UtcNow
    $result = @()
    foreach ($it in $items) {
        $prev = $Script:Hist[$it.id]
        $provided = ($null -ne $it.speed)
        if ($null -ne $it.done) {
            if ($prev) {
                $dt = ($now - $prev.t).TotalSeconds
                $d = [double]($it.done - $prev.done); if ($d -lt 0) { $d = 0 }
                # Değişim yoksa ve son ölçümden bu yana az zaman geçtiyse ölçümü uzat (Steam/Epic veriyi parça parça yazar)
                if ($dt -ge 2 -and ($d -gt 0 -or $dt -ge 12)) {
                    $inst = $d / $dt
                    $sp = $inst; if ($prev.speed -ne $null -and $prev.speed -gt 0) { $sp = 0.6 * $prev.speed + 0.4 * $inst }
                    $chg = $prev.changedAt; if ($d -gt 0) { $chg = $now }
                    $Script:Hist[$it.id] = @{ t = $now; done = $it.done; speed = $sp; changedAt = $chg }
                    $prev = $Script:Hist[$it.id]
                }
            }
            else {
                $Script:Hist[$it.id] = @{ t = $now; done = $it.done; speed = $null; changedAt = $now }
                $prev = $Script:Hist[$it.id]
            }
            if (-not $provided -and $prev.speed -ne $null -and $it.state -in 'downloading', 'staging') { $it.speed = [Math]::Round($prev.speed) }
            if ($it.needsActivity) {
                if (($now - $prev.changedAt).TotalSeconds -gt 180 -or $null -eq $prev.speed) { continue }
            }
        }
        if ($null -ne $it.total -and $it.total -gt 0 -and $null -ne $it.done) {
            $it.percent = [Math]::Round([Math]::Min(100.0, 100.0 * $it.done / $it.total), 1)
            if ($null -eq $it.eta -and $it.speed -gt 1024 -and $it.state -in 'downloading', 'staging') { $it.eta = [int64](($it.total - $it.done) / $it.speed) }
        }
        $it.Remove('needsActivity')
        $result += , $it
    }
    return $result
}
# ---- OCR takibi (seçiliyse klasik okuyucular çalışmaz)
$Script:OcrAt = [DateTime]::MinValue
$Script:OcrState = @{ sig = ''; value = $null; reason = 'İlk okuma bekleniyor.'; goodAt = [DateTime]::MinValue; full = 0 }
function Update-Ocr {
    $Script:OcrAt = [DateTime]::UtcNow
    if ((Get-SleepifySettings)['TrackMethod'] -ne 'Ocr') { $Script:OcrState.sig = ''; return }
    $cfg = Get-OcrConfig
    $sig = ''; if ($cfg) { $sig = '{0}|{1}|{2}|{3}|{4}|{5}' -f $cfg.Process, $cfg.Title, $cfg.X, $cfg.Y, $cfg.W, $cfg.H }
    if ($sig -ne $Script:OcrState.sig) { $Script:OcrState = @{ sig = $sig; value = $null; reason = ''; goodAt = [DateTime]::MinValue; full = 0 } }
    if (-not $cfg) { $Script:OcrState.reason = 'OCR kurulumu tamamlanmadı. PC''de Telefon erişimi sayfasından pencere ve alan seç.'; return }
    $r = Read-OcrOnce $cfg
    $Script:OcrState.reason = $r.reason
    if ($r.ok) {
        $Script:OcrState.value = $r.value; $Script:OcrState.goodAt = [DateTime]::UtcNow
        if ($r.value -eq 100) { $Script:OcrState.full++ } else { $Script:OcrState.full = 0 }
    }
    else { $Script:OcrState.full = 0 }
}
function Get-OcrItem {
    if ($Script:OcrAt -eq [DateTime]::MinValue -or -not $Script:OcrState.sig) { Update-Ocr }
    $cfg = Get-OcrConfig
    $name = 'OCR takibi'; if ($cfg) { $name = [string]$cfg.Title }
    $st = 'downloading'; if ($Script:OcrState.reason) { $st = 'stalled' }; if ($null -eq $Script:OcrState.value) { $st = 'unknown' }
    $it = New-DlItem 'ocr:1' 'OCR takibi' $name $st
    $it.percent = $Script:OcrState.value
    $it.note = $Script:OcrState.reason
    if ($Script:OcrState.reason -and $null -ne $Script:OcrState.value) { $it.note += ' Son okunan değer gösteriliyor.' }
    if ($Script:OcrState.full -ge 2) { $it.note = 'Yüzde 100 okundu: indirme tamamlanmış görünüyor.' }
    $it.Remove('needsActivity')
    return $it
}
function Get-AllDownloads {
    if ((Get-SleepifySettings)['TrackMethod'] -eq 'Ocr') { return @(Get-OcrItem) }
    $items = @()
    foreach ($fn in 'Get-SteamDownloads', 'Get-QbDownloads', 'Get-EpicDownloads', 'Get-XboxGamesDownloads', 'Get-DoDownloads', 'Get-PartFileDownloads', 'Get-ExtDownloads') {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        try { $items += @(& $fn) } catch { Write-ServerLog ("$fn hata: " + $_.Exception.Message) }
        if ($sw.ElapsedMilliseconds -gt 1500 -and ([DateTime]::UtcNow - $Script:SlowLogAt).TotalSeconds -gt 60) {
            $Script:SlowLogAt = [DateTime]::UtcNow
            Write-ServerLog ("YAVAŞ okuyucu: $fn " + $sw.ElapsedMilliseconds + ' ms')
        }
    }
    # Aynı kimlikli indirme yalnızca bir kez gösterilsin
    $uniq = @{}; $dedup = @()
    foreach ($i in $items) { if (-not $uniq.ContainsKey([string]$i.id)) { $uniq[[string]$i.id] = $true; $dedup += , $i } }
    $items = @(Remove-ExtDuplicates $dedup)
    $items = @(Update-Items $items)
    $have = @($items | ForEach-Object { $_.app })
    $activeRead = @($items | Where-Object { $_.state -eq 'downloading' -or $_.state -eq 'staging' })
    if ($activeRead.Count -eq 0) {
        try { foreach ($u in @(Get-UnreadableApps $have $Script:NetBps)) { [void]$u.Remove('needsActivity'); $items += , $u } } catch { }
    }
    $order = @{ downloading = 0; staging = 1; stalled = 2; queued = 3; paused = 4; running = 5; unknown = 6 }
    return @($items | Sort-Object { $order[[string]$_.state] }, { $_.name })
}
function Refresh-Downloads {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $Script:Cfg = Get-PhoneConfig
    $Script:Cache = @{ time = [DateTime]::UtcNow; items = (Get-AllDownloads) }
    $Script:LastRefreshMs = $sw.ElapsedMilliseconds
}

# ---- Ağ hızı örneklemesi
$Script:NetHist = New-Object System.Collections.Generic.List[int]
$Script:NetBps = 0.0; $Script:LastBytes = $null; $Script:LastNet = [DateTime]::MinValue
function Get-NetBytes {
    $t = [int64]0
    foreach ($n in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($n.OperationalStatus -eq 'Up' -and $n.NetworkInterfaceType -ne 'Loopback' -and $n.NetworkInterfaceType -ne 'Tunnel') {
            try { $t += $n.GetIPv4Statistics().BytesReceived } catch { }
        }
    }
    return $t
}
function Sample-Net {
    $now = [DateTime]::UtcNow; $b = Get-NetBytes
    if ($null -ne $Script:LastBytes) {
        $dt = ($now - $Script:LastNet).TotalSeconds
        if ($dt -gt 0.5) {
            $d = $b - $Script:LastBytes; if ($d -lt 0) { $d = 0 }
            $Script:NetBps = $d / $dt
            if ($Script:SteamNetAppId -and $Script:SteamNetUntil -gt $now -and $Script:SteamEst.ContainsKey($Script:SteamNetAppId)) {
                $se = $Script:SteamEst[$Script:SteamNetAppId]; $se.est = [double]$se.est + [double]$d
            }
            $Script:NetHist.Add([int]([Math]::Round($Script:NetBps / 1024)))
            while ($Script:NetHist.Count -gt 360) { $Script:NetHist.RemoveAt(0) }
        }
    }
    $Script:LastBytes = $b; $Script:LastNet = $now
}

# ================================================================ Komutlar
$Script:ShutdownAt = $null
function Start-Hidden([string]$exe, [string]$argline) {
    if (-not $Script:OnWindows) { return $null }
    return (Start-Process -FilePath $exe -ArgumentList $argline -WindowStyle Hidden -PassThru)
}
function Invoke-Restore([int]$waitSec) {
    $sf = Join-Path (Get-EngineData) 'state.json'
    if (-not (Test-Path -LiteralPath $sf)) { return 'Sleepify zaten kapalıydı.' }
    $p = Start-Hidden 'powershell.exe' ('-NoLogo -NoProfile -ExecutionPolicy Bypass -File "{0}" -Restore -Quiet' -f $Script:Engine)
    if ($p) { [void]$p.WaitForExit($waitSec * 1000) } else { return '(test modu: geri yükleme çalıştırılmadı)' }
    return 'Güç ayarları geri yüklendi.'
}
function Wake-Display {
    if (-not $Script:OnWindows) { return }
    try {
        Add-Type -Namespace SleepifyNative -Name Win -ErrorAction SilentlyContinue -MemberDefinition @'
[DllImport("user32.dll")] public static extern void mouse_event(uint f, int dx, int dy, uint d, UIntPtr e);
[DllImport("user32.dll", CharSet = CharSet.Auto)] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);
'@
        [void][SleepifyNative.Win]::PostMessage([IntPtr]0xFFFF, 0x0112, [IntPtr]0xF170, [IntPtr](-1))
        [SleepifyNative.Win]::mouse_event(1, 1, 0, 0, [UIntPtr]::Zero)
        [SleepifyNative.Win]::mouse_event(1, -1, 0, 0, [UIntPtr]::Zero)
        [void][SleepifyNative.Win]::SetThreadExecutionState([uint32]2147483650)
        [void][SleepifyNative.Win]::SetThreadExecutionState([uint32]2147483649)
    }
    catch { Write-ServerLog ('Ekran uyandırma hatası: ' + $_.Exception.Message) }
}
function Stop-DownloadApps {
    $report = @()
    if (-not $Script:OnWindows) { return @(@{ app = 'Test'; result = 'Test modu: hiçbir uygulamaya dokunulmadı' }) }
    $before = @{}
    # qBittorrent: API ile duraklat, olmazsa pencereyi kapat
    if (Test-ProcessRunning @('qbittorrent')) {
        if (Suspend-QbTorrents) { $report += @{ app = 'qBittorrent'; result = 'Tüm torrentler duraklatıldı' } }
        else {
            foreach ($p in @(Get-Process -Name 'qbittorrent' -ErrorAction SilentlyContinue)) { if ($p.MainWindowHandle -ne 0) { [void]$p.CloseMainWindow() } }
            $report += @{ app = 'qBittorrent'; result = 'Web Arayüzüne ulaşılamadı; kapatma isteği gönderildi' }
        }
    }
    # Steam: kendi kapatma komutu
    if (Test-ProcessRunning @('steam')) {
        $exe = $null; try { $exe = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamExe } catch { }
        if ($exe -and (Test-Path -LiteralPath $exe)) { [void](Start-Process -FilePath $exe -ArgumentList '-shutdown' -WindowStyle Hidden); $before['Steam'] = @('steam'); $report += @{ app = 'Steam'; result = 'Kapatma komutu gönderildi' } }
        else { $report += @{ app = 'Steam'; result = 'Steam yolu bulunamadı, dokunulmadı' } }
    }
    # Diğer indirme uygulamaları: nazik kapatma isteği (tarayıcılara dokunulmaz)
    $targets = [ordered]@{
        'Epic Games' = @('EpicGamesLauncher'); 'Xbox uygulaması' = @('XboxPcApp', 'GamingApp', 'XboxApp'); 'Battle.net' = @('Battle.net')
        'EA app' = @('EADesktop'); 'Ubisoft Connect' = @('UbisoftConnect', 'upc'); 'GOG Galaxy' = @('GalaxyClient')
        'Internet Download Manager' = @('IDMan'); 'JDownloader' = @('JDownloader2'); 'Free Download Manager' = @('fdm')
        'aria2 / Motrix' = @('Motrix'); 'uTorrent / BitTorrent' = @('utorrent', 'bittorrent'); 'Deluge' = @('deluge', 'deluge-gtk'); 'Transmission' = @('transmission-qt')
    }
    foreach ($label in $targets.Keys) {
        $sent = $false
        foreach ($n in $targets[$label]) {
            foreach ($p in @(Get-Process -Name $n -ErrorAction SilentlyContinue)) {
                if ($p.MainWindowHandle -ne 0) { try { [void]$p.CloseMainWindow(); $sent = $true } catch { } }
            }
        }
        if ($sent) { $before[$label] = $targets[$label]; $report += @{ app = $label; result = 'Kapatma isteği gönderildi' } }
        elseif (Test-ProcessRunning $targets[$label]) { $report += @{ app = $label; result = 'Penceresi yok (arka planda); kapatılamadı' } }
    }
    # Tarayıcı indirmesi var mı? (sekmeleri kaybetmemek için kapatılmaz)
    $browserDl = @(Get-PartFileDownloads | Where-Object { $_.state -eq 'downloading' })
    if ($browserDl.Count -gt 0) { $report += @{ app = 'Tarayıcı'; result = 'Tarayıcı indirmesi var; sekmeleri kaybetmemek için dokunulmadı, tarayıcıdan iptal et' } }
    # 8 sn bekle, hâlâ çalışanları bildir
    Start-Sleep -Seconds 8
    foreach ($label in $before.Keys) {
        if (Test-ProcessRunning $before[$label]) {
            foreach ($r in $report) { if ($r.app -eq $label) { $r.result += ' ... ama hâlâ çalışıyor (arka plana inmiş olabilir, indirme sürebilir)' } }
        }
        else { foreach ($r in $report) { if ($r.app -eq $label) { $r.result += ' ... kapandı' } } }
    }
    if ($report.Count -eq 0) { $report += @{ app = 'Uygulamalar'; result = 'Durdurulacak bir indirme uygulaması çalışmıyordu' } }
    return $report
}
function Set-Profile([string]$name) {
    $c = Get-SleepifySettings
    switch ($name) {
        'balanced' { $c['DisplayOff'] = 1; $c['CpuMax'] = 70; $c['Epp'] = 75; $c['DisableBoost'] = $true }
        'saver' { $c['DisplayOff'] = 1; $c['CpuMax'] = 50; $c['Epp'] = 90; $c['DisableBoost'] = $true }
        'fast' { $c['DisplayOff'] = 1; $c['CpuMax'] = 100; $c['Epp'] = 50; $c['DisableBoost'] = $false }
        default { return $false }
    }
    Save-SleepifySettings $c
    return $true
}
$Script:RiskyCmds = @('stopdl_normal', 'stopdl_shutdown')
function Invoke-Cmd([string]$name, [string]$value) {
    $active = [bool](Get-EngineState)
    switch ($name) {
        'start' {
            if ($active) { return @{ ok = $false; message = 'Sleepify zaten aktif.' } }
            $c = Get-SleepifySettings
            $p = Start-Hidden 'powershell.exe' (Build-EngineArgs $Script:Engine $c)
            Write-PhoneAction 'Sleepify başlatıldı'
            if (-not $p) { return @{ ok = $true; message = '(test modu: motor başlatılmadı)' } }
            return @{ ok = $true; message = 'Sleepify başlatılıyor. Ekran kısa süre içinde kapanır.' }
        }
        'stop' {
            if (-not $active) { return @{ ok = $false; message = 'Sleepify zaten kapalı.' } }
            $m = Invoke-Restore 25
            Wake-Display
            Write-PhoneAction 'Sleepify durduruldu ve geri yüklendi'
            return @{ ok = $true; message = $m }
        }
        'wake' {
            $m = Invoke-Restore 25
            Wake-Display
            Write-PhoneAction 'Bilgisayar açıldı (indirmelere dokunulmadı)'
            return @{ ok = $true; message = "$m Ekran açıldı. İndirmeler devam ediyor." }
        }
        'stopdl_normal' {
            $rep = Stop-DownloadApps
            $m = Invoke-Restore 25
            Wake-Display
            Write-PhoneAction 'İndirmeler durduruldu, normal moda dönüldü'
            return @{ ok = $true; message = "İndirmeleri durdurma isteği gönderildi. $m"; report = @($rep) }
        }
        'stopdl_shutdown' {
            $rep = Stop-DownloadApps
            $m = Invoke-Restore 25
            if ($Script:OnWindows) { [void](Start-Process -FilePath 'shutdown.exe' -ArgumentList '/s /t 60 /c "Sleepify: telefondan kapatma istendi. Iptal icin telefondan Kapanmayi iptal et"' -WindowStyle Hidden) }
            $Script:ShutdownAt = Get-Date
            Write-PhoneAction 'İndirmeler durduruldu, bilgisayar 60 sn içinde kapanacak'
            return @{ ok = $true; message = "$m Bilgisayar 60 saniye içinde kapanacak."; report = @($rep) }
        }
        'cancel_shutdown' {
            if ($Script:OnWindows) { [void](Start-Process -FilePath 'shutdown.exe' -ArgumentList '/a' -WindowStyle Hidden -Wait) }
            $Script:ShutdownAt = $null
            Write-PhoneAction 'Kapanma iptal edildi'
            return @{ ok = $true; message = 'Kapanma iptal edildi (kapanma zaten başladıysa iptal edilemeyebilir).' }
        }
        'set_finish' {
            if ($value -notin 'None', 'Sleep', 'Hibernate', 'Shutdown') { return @{ ok = $false; message = 'Geçersiz seçenek.' } }
            $c = Get-SleepifySettings; $c['FinishAction'] = $value; Save-SleepifySettings $c
            Write-PhoneAction ('Bitince eylemi: ' + $value)
            $m = 'Kaydedildi.'; if ($active) { $m = 'Kaydedildi. Çalışan oturumu değiştirmez; bir sonraki başlatmada geçerli.' }
            return @{ ok = $true; message = $m }
        }
        'set_profile' {
            if (-not (Set-Profile $value)) { return @{ ok = $false; message = 'Geçersiz profil.' } }
            Write-PhoneAction ('Profil: ' + $value)
            $m = 'Profil kaydedildi.'; if ($active) { $m = 'Profil kaydedildi. Çalışan oturumu değiştirmez; bir sonraki başlatmada geçerli.' }
            return @{ ok = $true; message = $m }
        }
        'restart_server' {
            $Script:RestartRequested = $true
            Write-PhoneAction 'Telefon sunucusu yeniden başlatıldı'
            return @{ ok = $true; message = 'Site yeniden başlatılıyor, birkaç saniye bekle.' }
        }
        default { return @{ ok = $false; message = 'Bilinmeyen komut.' } }
    }
}

# ================================================================ Güvenlik
$Script:Tokens = @{}
$Script:Fails = @{}
function New-Token {
    $b = New-Object byte[] 32
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider; $rng.GetBytes($b); $rng.Dispose()
    return (($b | ForEach-Object { $_.ToString('x2') }) -join '')
}
function Test-Auth($ctx) {
    $h = $ctx.Request.Headers['Authorization']
    if ($h -and $h.StartsWith('Bearer ')) {
        $t = $h.Substring(7)
        if ($Script:Tokens.ContainsKey($t)) {
            if ($Script:Tokens[$t] -gt (Get-Date)) { return $true }
            $Script:Tokens.Remove($t)
        }
    }
    return $false
}
function Test-PinLockout([string]$ip, [string]$pin) {
    if (-not $pin) { return @{ ok = $false; code = 400; message = 'PIN gerekli.' } }
    $f = $Script:Fails[$ip]
    if ($f -and $f.until -gt (Get-Date)) {
        return @{ ok = $false; code = 429; message = ('Çok fazla yanlış deneme. {0} sn sonra tekrar dene.' -f [int]($f.until - (Get-Date)).TotalSeconds) }
    }
    $cfg = Get-PhoneConfig
    if (Test-PhonePin $pin $cfg) { $Script:Fails.Remove($ip); return @{ ok = $true } }
    if (-not $f) { $f = @{ count = 0; until = [DateTime]::MinValue } }
    $f.count++
    if ($f.count -ge 5) { $f.count = 0; $f.until = (Get-Date).AddMinutes(5); Write-PhoneAction ("$ip için 5 yanlış PIN: 5 dk kilit") }
    $Script:Fails[$ip] = $f
    Start-Sleep -Milliseconds 800
    return @{ ok = $false; code = 401; message = 'PIN yanlış.' }
}

# ================================================================ HTTP
function Send-Response($ctx, [int]$code, [string]$type, [byte[]]$bytes) {
    $r = $ctx.Response
    $r.StatusCode = $code; $r.ContentType = $type; $r.ContentLength64 = $bytes.Length
    $r.Headers.Add('Cache-Control', 'no-store'); $r.Headers.Add('X-Content-Type-Options', 'nosniff')
    $r.Close($bytes, $false)   # beklemeden gönder
}
function Send-Json($ctx, [int]$code, $obj) {
    $json = ConvertTo-Json -InputObject $obj -Depth 8 -Compress
    Send-Response $ctx $code 'application/json; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes($json))
}
function Read-Body($ctx) {
    $req = $ctx.Request
    if ($req.ContentLength64 -gt 4096) { return $null }
    $sr = New-Object IO.StreamReader($req.InputStream, [Text.Encoding]::UTF8)
    try { $t = $sr.ReadToEnd() } finally { $sr.Dispose() }
    if (-not $t) { return (New-Object psobject) }
    if ($t.Length -gt 4096) { return $null }
    try { return (ConvertFrom-Json $t) } catch { return $null }
}
function Get-UptimeSeconds($st) {
    try {
        $s = $st.Started
        if ($s -isnot [datetime]) { $s = [datetime]::Parse([string]$s, [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind') }
        return [int](((Get-Date) - $s).TotalSeconds)
    }
    catch { return $null }
}
function Get-StatusObject {
    $st = Get-EngineState
    $set = Get-SleepifySettings
    $pending = $false
    if ($Script:ShutdownAt -and ((Get-Date) - $Script:ShutdownAt).TotalSeconds -lt 75) { $pending = $true }
    return @{
        pc = [Environment]::MachineName; version = $Script:Version; serverTime = (Get-Date).ToString('o')
        sleepify = @{ active = [bool]$st; uptimeSec = $(if ($st) { Get-UptimeSeconds $st } else { $null }); finishAction = [string]$set['FinishAction'] }
        shutdownPending = $pending
        net = @{ bps = [Math]::Round($Script:NetBps); history = @($Script:NetHist.ToArray()) }
        downloads = @($Script:Cache.items)
        downloadsAt = $Script:Cache.time.ToString('o')
    }
}
function Get-StaticFile([string]$path) {
    switch ($path) {
        '/' { return @('index.html', 'text/html; charset=utf-8') }
        '/index.html' { return @('index.html', 'text/html; charset=utf-8') }
        '/manifest.webmanifest' { return @('manifest.webmanifest', 'application/manifest+json') }
        '/icon-192.png' { return @('icon-192.png', 'image/png') }
        '/icon-512.png' { return @('icon-512.png', 'image/png') }
    }
    return $null
}
# Bilgi menüsündeki kullanım paneli. CIM sınıf adları Windows dilinden bağımsızdır.
$Script:SysData = [hashtable]::Synchronized(@{ cpu = $null; gpu = $null; mem = $null; memUsed = $null; memTotal = $null; disk = $null; diskUsed = $null; diskTotal = $null; wanted = [int64]0 })
$Script:SysJob = $null
# Tek bir arka plan döngüsü: son 15 sn içinde panel istendiyse ölçer, istenmediyse bekler
$Script:SysProbe = {
    param($u, $log)
    $seen = @{}
    function Note($err) {
        $t = $err.Exception.Message
        if (-not $seen[$t]) { $seen[$t] = $true; try { Add-Content -LiteralPath $log -Value ('{0}  Sistem ölçümü: {1}' -f (Get-Date -Format 's'), $t) -Encoding UTF8 } catch { } }
    }
    while (-not $u.stop) {
        if (([DateTime]::UtcNow.Ticks - $u.wanted) -lt 150000000) {
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $u.memTotal = [int64]$os.TotalVisibleMemorySize * 1024
        $u.memUsed = $u.memTotal - [int64]$os.FreePhysicalMemory * 1024
        $u.mem = [int](100 * $u.memUsed / $u.memTotal)
    }
    catch { Note $_ }
    try {
        $l = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'" -ErrorAction Stop
        $u.diskTotal = [int64]$l.Size; $u.diskUsed = [int64]$l.Size - [int64]$l.FreeSpace
    }
    catch { Note $_ }
    try {
        $c = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'" -ErrorAction Stop
        $u.cpu = [Math]::Min(100, [int]$c.PercentProcessorUtility)
    }
    catch {
        try { $u.cpu = [int](Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction Stop).PercentProcessorTime } catch { Note $_ }
    }
    try {
        $all = @(Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction Stop)
        $d = $all | Where-Object { $_.Name -like "*$($env:SystemDrive)*" } | Select-Object -First 1
        if (-not $d) { $d = $all | Where-Object { $_.Name -eq '_Total' } }
        $u.disk = [int][Math]::Max(0, 100 - [Math]::Min(100, [double]$d.PercentIdleTime))
    }
    catch { Note $_ }
    try {
        # Görev Yöneticisi gibi: her GPU motorunda işlemlerin toplamı, sonra en yoğun motor
        $sum = @{}
        foreach ($g in @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -Filter 'UtilizationPercentage > 0' -ErrorAction Stop)) {
            $k = $g.Name -replace '^pid_\d+_', ''
            $sum[$k] = [double]$sum[$k] + [double]$g.UtilizationPercentage
        }
        $max = 0; foreach ($v in $sum.Values) { if ($v -gt $max) { $max = $v } }
        $u.gpu = [int][Math]::Min(100, $max)
    }
    catch { Note $_ }
        }
        Start-Sleep -Seconds 3
    }
}
function Get-SystemUsage {
    $Script:SysData.wanted = [DateTime]::UtcNow.Ticks
    if ($Script:SysJob -and $Script:SysJob.handle.IsCompleted) { $Script:SysJob.ps.Dispose(); $Script:SysJob = $null }
    if ($Script:OnWindows -and -not $Script:SysJob) {
        $ps = [powershell]::Create()
        [void]$ps.AddScript($Script:SysProbe.ToString()).AddArgument($Script:SysData).AddArgument((Join-Path (Get-SleepifyData) 'server.log'))
        $Script:SysJob = @{ ps = $ps; handle = $ps.BeginInvoke() }
    }
    $o = $Script:SysData.Clone(); $o.Remove('wanted')
    return $o
}

function Handle-Request($ctx) {
    $prevRequest = $Script:LastRequest
    $Script:LastRequest = Get-Date
    $req = $ctx.Request; $path = $req.Url.AbsolutePath; $m = $req.HttpMethod
    $ip = $req.RemoteEndPoint.Address.ToString()

    if ($path -eq '/ping' -and $m -eq 'GET') {
        # Bekçinin yoklaması "telefon bakıyor" sayılmasın
        $Script:LastRequest = $prevRequest
        Send-Json $ctx 200 @{ ok = $true }
        return
    }
    if ($m -eq 'GET') {
        $sf = Get-StaticFile $path
        if ($sf) {
            $fp = Join-Path $Script:PhoneDir $sf[0]
            if (Test-Path -LiteralPath $fp) { Send-Response $ctx 200 $sf[1] ([IO.File]::ReadAllBytes($fp)); return }
        }
    }
    if ($path -eq '/api/ext' -and $m -eq 'POST') {
        # Yalnızca bu bilgisayardaki tarayıcı eklentisi (web sayfaları Origin değerini taklit edemez)
        $origin = [string]$req.Headers['Origin']
        if (-not [Net.IPAddress]::IsLoopback($req.RemoteEndPoint.Address) -or $origin -notmatch '^chrome-extension://') { Send-Json $ctx 403 @{ error = 'İzin yok.' }; return }
        if ($req.ContentLength64 -lt 0 -or $req.ContentLength64 -gt 65536) { Send-Json $ctx 400 @{ error = 'Geçersiz istek.' }; return }
        $sr = New-Object IO.StreamReader($req.InputStream, [Text.Encoding]::UTF8)
        try { $b = ConvertFrom-Json $sr.ReadToEnd() } finally { $sr.Dispose() }
        if ($b.instance) { $Script:Ext[[string]$b.instance] = @{ at = [DateTime]::UtcNow; items = @($b.items) } }
        # Eklenti istekleri "telefon bakıyor" sayılmasın
        $Script:LastRequest = $prevRequest
        Send-Json $ctx 200 @{ ok = $true }
        return
    }
    if ($path -eq '/api/login' -and $m -eq 'POST') {
        $b = Read-Body $ctx
        if ($null -eq $b -or -not $b.pin) { Send-Json $ctx 400 @{ error = 'PIN gerekli.' }; return }
        $r = Test-PinLockout $ip ([string]$b.pin)
        if (-not $r.ok) { Send-Json $ctx $r.code @{ error = $r.message }; return }
        $tok = New-Token; $Script:Tokens[$tok] = (Get-Date).AddHours(12)
        Write-PhoneAction ("Telefon girişi: $ip")
        Send-Json $ctx 200 @{ token = $tok; expiresInSec = 43200 }
        return
    }
    if ($path.StartsWith('/api/')) {
        if (-not (Test-Auth $ctx)) { Send-Json $ctx 401 @{ error = 'Giriş gerekli.' }; return }
        if ($path -eq '/api/status' -and $m -eq 'GET') {
            # Yenileme yavaşsa istek beklemesin: eski veriyle hemen cevap ver, yenileme arka plandaki döngüde yapılır
            if ($Script:Cache.time -eq [DateTime]::MinValue -or ((([DateTime]::UtcNow - $Script:Cache.time).TotalSeconds -gt 3) -and $Script:LastRefreshMs -lt 800)) { Refresh-Downloads }
            Send-Json $ctx 200 (Get-StatusObject); return
        }
        if ($path -eq '/api/system' -and $m -eq 'GET') { Send-Json $ctx 200 (Get-SystemUsage); return }
        if ($path -eq '/api/actions' -and $m -eq 'GET') {
            $lf = Join-Path (Get-SleepifyData) 'phone_actions.log'; $lines = @()
            if (Test-Path -LiteralPath $lf) { $lines = @(Get-Content -LiteralPath $lf -Tail 15 -Encoding UTF8) }
            Send-Json $ctx 200 @{ lines = $lines }; return
        }
        if ($path -eq '/api/cmd' -and $m -eq 'POST') {
            $b = Read-Body $ctx
            if ($null -eq $b -or -not $b.cmd) { Send-Json $ctx 400 @{ error = 'Geçersiz istek.' }; return }
            $cmd = [string]$b.cmd
            if ($Script:RiskyCmds -contains $cmd) {
                $r = Test-PinLockout $ip ([string]$b.pin)
                if (-not $r.ok) { Send-Json $ctx $r.code @{ error = $r.message }; return }
            }
            $res = Invoke-Cmd $cmd ([string]$b.value)
            Refresh-Downloads
            Send-Json $ctx 200 $res; return
        }
    }
    Send-Json $ctx 404 @{ error = 'Bulunamadı.' }
}

# ================================================================ Ana döngü
# Yeniden başlatmada açık telefon oturumları yeni sürece ortam değişkeniyle devredilir (diske yazılmaz)
$Script:RestartRequested = $false
if ($env:SLEEPIFY_SESSIONS) {
    foreach ($x in ($env:SLEEPIFY_SESSIONS -split ';')) { $p = $x -split '\|'; if ($p.Count -eq 2) { $Script:Tokens[$p[0]] = [datetime]::new([int64]$p[1]) } }
    Remove-Item Env:SLEEPIFY_SESSIONS
}
function Restart-Server {
    Start-Sleep -Milliseconds 800
    $listener.Close()
    try { $Script:Mutex.ReleaseMutex(); $Script:Mutex.Dispose() } catch { }
    $env:SLEEPIFY_SESSIONS = (@($Script:Tokens.Keys | ForEach-Object { '{0}|{1}' -f $_, $Script:Tokens[$_].Ticks }) -join ';')
    $a = @{ FilePath = (Get-Process -Id $PID).Path; PassThru = $true; ArgumentList = ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $Script:Dir 'Sleepify_Server.ps1')) }
    if ($Script:OnWindows) { $a['WindowStyle'] = 'Hidden' }
    try {
        $np = Start-Process @a
        # Bekçi ikinci bir kopya açmasın diye yeni sürecin kimliği hemen yazılır
        Set-Content -LiteralPath (Join-Path (Get-SleepifyData) 'server.pid') -Value ('{0};{1}' -f $np.Id, $np.StartTime.Ticks) -Encoding ASCII
    }
    catch { Write-ServerLog ('Yeniden başlatılamadı: ' + $_.Exception.Message) }
    [Environment]::Exit(0)
}

$bind = '+'; if ($env:SLEEPIFY_BIND) { $bind = $env:SLEEPIFY_BIND }
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add(('http://{0}:{1}/' -f $bind, $Port))
try { $listener.Start() }
catch { Write-ServerLog ('Başlatılamadı (port dolu veya izin yok): ' + $_.Exception.Message); exit 2 }
Write-ServerLog ("Sunucu başladı: port $Port")
# Sunucu açıkken PC kendiliğinden uykuya geçmesin (ekran yine kapanabilir)
try {
    Add-Type -Namespace SleepifyNative -Name Awake -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
    [void][SleepifyNative.Awake]::SetThreadExecutionState([uint32]2147483649)
}
catch { Write-ServerLog ('Uyku engeli kurulamadı: ' + $_.Exception.Message) }
Sample-Net
$ar = $listener.BeginGetContext($null, $null)
try {
    $bk = @{ FilePath = (Get-Process -Id $PID).Path; ArgumentList = ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $Script:Dir 'Sleepify_Bekci.ps1')) }
    if ($Script:OnWindows) { $bk['WindowStyle'] = 'Hidden' }
    Start-Process @bk
}
catch { Write-ServerLog ('Bekçi başlatılamadı: ' + $_.Exception.Message) }
while ($listener.IsListening) {
    $tick = [DateTime]::UtcNow
    if ($ar.AsyncWaitHandle.WaitOne(1000)) {
        $ctx = $null
        try { $ctx = $listener.EndGetContext($ar); Handle-Request $ctx }
        catch {
            Write-ServerLog ('İstek hatası: ' + $_.Exception.Message)
            if ($ctx) { try { Send-Json $ctx 500 @{ error = 'Sunucu hatası.' } } catch { try { $ctx.Response.Abort() } catch { } } }
        }
        $ar = $listener.BeginGetContext($null, $null)
    }
    if (([DateTime]::UtcNow - $Script:LastNet).TotalSeconds -ge 4.5) { Sample-Net }
    if (([DateTime]::UtcNow - $Script:OcrAt).TotalSeconds -ge 10) {
        try { Update-Ocr; if ($Script:OcrState.sig -or (Get-SleepifySettings)['TrackMethod'] -eq 'Ocr') { Refresh-Downloads } } catch { Write-ServerLog ('OCR hatası: ' + $_.Exception.Message) }
    }
    $viewer = (((Get-Date) - $Script:LastRequest).TotalSeconds -lt 120)
    $age = ([DateTime]::UtcNow - $Script:Cache.time).TotalSeconds
    if (($viewer -and $age -gt 5) -or $age -gt 120) { try { Refresh-Downloads } catch { Write-ServerLog ('Yenileme hatası: ' + $_.Exception.Message) } }
    $busySec = ([DateTime]::UtcNow - $tick).TotalSeconds
    if ($busySec -gt 6) { Write-ServerLog ('Sunucu {0:N0} sn meşgul kaldı (istek, OCR ya da indirme taraması).' -f $busySec) }
    if ($Script:RestartRequested) { Restart-Server }
}
