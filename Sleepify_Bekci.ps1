# Sleepify bekçisi: telefon erişimi açık olduğu sürece sunucuyu ayakta tutar.
$ErrorActionPreference = 'Continue'
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $Dir 'SleepifyShared.ps1'), [Text.Encoding]::UTF8)))
$Server = Join-Path $Dir 'Sleepify_Server.ps1'

function Write-BekciLog([string]$m) {
    try { Add-Content -LiteralPath (Join-Path (Get-SleepifyData) 'server.log') -Value ('{0}  BEKÇİ: {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m) -Encoding UTF8 } catch { }
}

$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Global\Sleepify_Bekci', [ref]$created)
if (-not $created) { exit 0 }

function Get-Server {
    try {
        $parts = ((Get-Content -LiteralPath (Join-Path (Get-SleepifyData) 'server.pid') -Raw -ErrorAction Stop).Trim()) -split ';'
        $p = Get-Process -Id ([int]$parts[0]) -ErrorAction Stop
        if ([Math]::Abs($p.StartTime.Ticks - [int64]$parts[1]) -lt 20000000) { return $p }
    }
    catch { }
    return $null
}
function Test-Server([int]$port) {
    try {
        $rq = [Net.HttpWebRequest]::Create("http://127.0.0.1:$port/ping")
        $rq.Proxy = $null; $rq.Timeout = 10000; $rq.KeepAlive = $false
        $rq.GetResponse().Close()
        return $true
    }
    catch { return $false }
}

$fails = 0; $off = 0
while ($true) {
    Start-Sleep -Seconds 5
    $cfg = Get-PhoneConfig
    # Ayar dosyası tam yazılırken okunmuş olabilir: üç kez üst üste "kapalı" görülmeden çıkma
    if (-not $cfg['Enabled']) { $off++; if ($off -ge 3) { break }; continue }
    $off = 0
    $p = Get-Server
    if ($p) {
        if (Test-Server ([int]$cfg['Port'])) { $fails = 0; continue }
        $fails++
        if ($fails -lt 5) { continue }
        Write-BekciLog 'Sunucu cevap vermiyor, yeniden başlatılıyor.'
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; $p.WaitForExit(5000) | Out-Null } catch { Write-BekciLog $_.Exception.Message }
    }
    else { Write-BekciLog 'Sunucu kapanmış, yeniden başlatılıyor.' }
    $fails = 0
    $sp = @{ FilePath = (Get-Process -Id $PID).Path; ArgumentList = ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $Server) }
    if ($Script:OnWindows) { $sp['WindowStyle'] = 'Hidden' }
    try { Start-Process @sp } catch { Write-BekciLog $_.Exception.Message }
    Start-Sleep -Seconds 15
}
