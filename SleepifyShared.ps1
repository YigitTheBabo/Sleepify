# Sleepify ortak fonksiyonlar (arayüz ve telefon sunucusu bu dosyayı kullanır).
# Doğrudan çalıştırılmaz; diğer betikler içine yükler.

$Script:OnWindows = ($PSVersionTable.PSEdition -ne 'Core') -or ($IsWindows -eq $true)

function Get-SleepifyData {
    if ($env:SLEEPIFY_DATA) { $r = $env:SLEEPIFY_DATA } else { $r = Join-Path $env:ProgramData 'Sleepify' }
    if (-not (Test-Path -LiteralPath $r)) { New-Item -ItemType Directory -Path $r -Force | Out-Null }
    return $r
}
function Get-EngineData {
    if ($env:SLEEPIFY_ENGINEDATA) { return $env:SLEEPIFY_ENGINEDATA }
    return (Join-Path $env:ProgramData 'SleepMode3')
}

# Bilinen indirme uygulamaları (etiket -> işlem adları)
$Script:Known = [ordered]@{
    'Steam' = @('steam', 'steamwebhelper', 'steamservice')
    'Epic Games Launcher' = @('EpicGamesLauncher', 'EpicWebHelper')
    'Xbox uygulaması' = @('XboxPcApp', 'GamingApp', 'XboxApp')
    'Microsoft Store' = @('WinStore.App', 'StoreExperienceHost')
    'Google Chrome' = @('chrome')
    'Microsoft Edge' = @('msedge')
    'Mozilla Firefox' = @('firefox')
    'Opera / Opera GX' = @('opera')
    'Brave' = @('brave')
    'Vivaldi' = @('vivaldi')
    'Internet Download Manager' = @('IDMan', 'IEMonitor')
    'Free Download Manager' = @('fdm')
    'JDownloader' = @('JDownloader2')
    'qBittorrent' = @('qbittorrent')
    'uTorrent / BitTorrent' = @('utorrent', 'bittorrent')
    'Deluge' = @('deluge', 'deluge-gtk')
    'Transmission' = @('transmission-qt')
    'aria2 / Motrix' = @('aria2c', 'Motrix')
    'Battle.net' = @('Battle.net')
    'EA app' = @('EADesktop', 'EABackgroundService')
    'Ubisoft Connect' = @('UbisoftConnect', 'upc', 'UplayWebCore')
    'GOG Galaxy' = @('GalaxyClient')
}

# ---------------------------------------------------------------- Ayarlar
function Get-SleepifySettings {
    $d = [ordered]@{
        Theme = 'Dark'; FinishAction = 'None'; DisplayOff = 1; CpuMax = 70; Epp = 75
        IdleMinutes = 15; IdleKBps = 50; LimitOthers = $true; DisableBoost = $true; LidNothing = $true
        Unprotected = @(); ExtraProtect = ''; DarkScreen = $true; TrackMethod = 'Classic'; DarkBeforeOcr = $true
    }
    $f = Join-Path (Get-SleepifyData) 'settings.json'
    try {
        if (Test-Path -LiteralPath $f) {
            $j = Get-Content -Raw -LiteralPath $f -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in @($d.Keys)) { if ($null -ne $j.$k) { $d[$k] = $j.$k } }
        }
    }
    catch { }
    return $d
}
function Save-SleepifySettings($cfg) {
    $f = Join-Path (Get-SleepifyData) 'settings.json'
    ($cfg | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $f -Encoding UTF8
}

# Motor için komut satırı argümanları (arayüzdeki Başlat ile aynı)
function Build-EngineArgs($engine, $c) {
    $a = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "{0}" -Auto -FinishAction {1} -DisplayOffMinutes {2} -CpuMaxPercent {3} -EppPercent {4} -IdleMinutes {5} -IdleKBps {6}' -f $engine, $c['FinishAction'], [int]$c['DisplayOff'], [int]$c['CpuMax'], [int]$c['Epp'], [int]$c['IdleMinutes'], [int]$c['IdleKBps']
    if (-not $c['DarkScreen'] -or $c['TrackMethod'] -eq 'Ocr') { $a += ' -KeepScreenOn' }
    if (-not $c['LimitOthers']) { $a += ' -NoLimit' }
    if (-not $c['DisableBoost']) { $a += ' -KeepBoost' }
    if (-not $c['LidNothing']) { $a += ' -KeepLidAction' }
    $un = @(); foreach ($l in @($c['Unprotected'])) { if ($Script:Known.Contains([string]$l)) { $un += $Script:Known[[string]$l] } }
    if ($un.Count -gt 0) { $a += (' -Unprotect "{0}"' -f ($un -join ',')) }
    $ex = ([string]$c['ExtraProtect']).Trim()
    if ($ex) { $a += (' -ExtraProtect "{0}"' -f ($ex -replace '"', '')) }
    return $a
}

function Get-EngineState {
    $sf = Join-Path (Get-EngineData) 'state.json'
    if (-not (Test-Path -LiteralPath $sf)) { return $null }
    try {
        $st = Get-Content -Raw -LiteralPath $sf -Encoding UTF8 | ConvertFrom-Json
        $p = Get-Process -Id ([int]$st.MainPid) -ErrorAction SilentlyContinue
        if ($p -and [Math]::Abs($p.StartTime.Ticks - [int64]$st.MainStart) -lt 20000000) { return $st }
    }
    catch { }
    return $null
}

# ---------------------------------------------------------------- Telefon ayarları ve PIN
function Get-PhoneConfig {
    $c = @{ Enabled = $false; Port = 8765; PinSalt = ''; PinHash = ''; QbUrl = 'http://127.0.0.1:8080'; QbUser = ''; QbPass = ''; AutoStart = $false }
    $f = Join-Path (Get-SleepifyData) 'phone.json'
    try {
        if (Test-Path -LiteralPath $f) {
            $j = Get-Content -Raw -LiteralPath $f -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in @($c.Keys)) { if ($null -ne $j.$k) { $c[$k] = $j.$k } }
        }
    }
    catch { }
    return $c
}
function Save-PhoneConfig($c) {
    $f = Join-Path (Get-SleepifyData) 'phone.json'
    ($c | ConvertTo-Json -Depth 3) | Set-Content -LiteralPath $f -Encoding UTF8
}

function Get-PinHash([string]$pin, [byte[]]$salt) {
    $d = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($pin, $salt, 100000)
    try { return [Convert]::ToBase64String($d.GetBytes(32)) } finally { $d.Dispose() }
}
function Set-PhonePin([string]$pin) {
    $salt = New-Object byte[] 16
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    $rng.GetBytes($salt); $rng.Dispose()
    $c = Get-PhoneConfig
    $c['PinSalt'] = [Convert]::ToBase64String($salt)
    $c['PinHash'] = Get-PinHash $pin $salt
    Save-PhoneConfig $c
}
function Test-PhonePin([string]$pin, $c) {
    if (-not $c['PinHash'] -or -not $c['PinSalt'] -or -not $pin) { return $false }
    $h = Get-PinHash $pin ([Convert]::FromBase64String([string]$c['PinSalt']))
    $a = [Text.Encoding]::UTF8.GetBytes($h); $b = [Text.Encoding]::UTF8.GetBytes([string]$c['PinHash'])
    if ($a.Length -ne $b.Length) { return $false }
    $diff = 0
    for ($i = 0; $i -lt $a.Length; $i++) { $diff = $diff -bor ($a[$i] -bxor $b[$i]) }
    return ($diff -eq 0)
}

# qBittorrent parolası: Windows'ta DPAPI ile yalnızca bu kullanıcı çözebilir
function Protect-Secret([string]$plain) {
    if (-not $plain) { return '' }
    if ($Script:OnWindows) { return (ConvertFrom-SecureString (ConvertTo-SecureString $plain -AsPlainText -Force)) }
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($plain))
}
function Unprotect-Secret([string]$enc) {
    if (-not $enc) { return '' }
    try {
        if ($Script:OnWindows) {
            $ss = ConvertTo-SecureString $enc
            $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)
            try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
        }
        return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($enc))
    }
    catch { return '' }
}

function Write-PhoneAction([string]$text) {
    try { Add-Content -LiteralPath (Join-Path (Get-SleepifyData) 'phone_actions.log') -Value ('{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $text) -Encoding UTF8 } catch { }
}
