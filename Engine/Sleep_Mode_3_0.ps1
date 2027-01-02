<#
.SYNOPSIS
    SLEEP MODE 3.0 - Akıllı indirme ve güç tasarruf sistemi (Windows 11)

.DESCRIPTION
    - Windows Away Mode KULLANMAZ.
    - Gerçek uyku yerine "düşük güç tüketimli çalışma" durumu sağlar:
        * Geçici bir güç planı oluşturur (mevcut planın kopyası), orijinal plana dokunmaz.
        * Ekranı kapatır, otomatik uykuyu geçici olarak engeller (SystemRequired güç isteği).
        * İşlemci üst sınırını düşürür, Wi-Fi güç tasarrufunu "maksimum performans"a alır.
        * Korunan (indirme) uygulamalarına dokunmaz; diğer kullanıcı uygulamalarını
          Verimlilik Modu (EcoQoS) + düşük öncelik ile sınırlar. Hiçbir işlemi ZORLA KAPATMAZ.
    - Çıkışta (CTRL+C), Restore.cmd ile veya yeniden başlatmada her şey geri yüklenir.

    Parametreler (hepsi isteğe bağlı):
      -Auto                  Soru sormadan çalış (algılanan tüm indirme uygulamaları korunur).
      -FinishAction          Ask | None | Sleep | Hibernate | Shutdown  (indirme bitince ne yapılsın)
      -DisplayOffMinutes     Ekranın kapanma süresi (dk). Varsayılan 1.
      -CpuMaxPercent         İşlemci üst sınırı (%30-100). Varsayılan 70.
      -EppPercent            Enerji/Performans tercihi (0=performans, 100=tasarruf). Varsayılan 75.
      -IdleMinutes           Ağ bu kadar dk boşta kalırsa "indirme bitti" sayılır. Varsayılan 15.
      -IdleKBps              "Boşta" eşiği (KB/sn). Varsayılan 50.
      -NoLimit               Diğer uygulamaları sınırlama.
      -KeepLidAction         Kapak kapatma eylemini değiştirme.
      -KeepBoost             İşlemci turbo/boost modunu kapatma.
      -ExtraProtect / -Unprotect  (Sleepify) Korunacak / korunmayacak işlem adları, virgülle.
      -Restore               Her şeyi geri yükle ve çık.
#>
[CmdletBinding()]
param(
    [switch]$Restore,
    [switch]$Watchdog,
    [int]$WatchPid = 0,
    [switch]$Auto,
    [switch]$Quiet,
    [switch]$NoLimit,
    [switch]$KeepLidAction,
    [switch]$KeepBoost,
    [switch]$KeepScreenOn,       # Sleepify: ekranı karartma / kapatma
    [ValidateSet('Ask', 'None', 'Sleep', 'Hibernate', 'Shutdown')][string]$FinishAction = 'Ask',
    [ValidateRange(1, 60)][int]$DisplayOffMinutes = 1,
    [ValidateRange(30, 100)][int]$CpuMaxPercent = 70,
    [ValidateRange(0, 100)][int]$EppPercent = 75,
    [ValidateRange(3, 240)][int]$IdleMinutes = 15,
    [ValidateRange(1, 10000)][int]$IdleKBps = 50,
    [string]$ExtraProtect = '',   # Sleepify: korunacak ek işlem adları (virgülle, .exe olmadan)
    [string]$Unprotect = ''       # Sleepify: korumadan çıkarılacak işlem adları (virgülle)
)

$ErrorActionPreference = 'Stop'

# ------------------------------------------------------------------------------
#  SABİTLER
# ------------------------------------------------------------------------------
$Script:AppName         = 'SLEEP MODE 3.0'
$Script:DataDir         = Join-Path $env:ProgramData 'SleepMode3'
$Script:StateFile       = Join-Path $Script:DataDir 'state.json'
$Script:LogFile         = Join-Path $Script:DataDir 'sleepmode3.log'
$Script:InstalledScript = Join-Path $Script:DataDir 'Sleep_Mode_3_0.ps1'
$Script:TaskName        = 'SleepMode3_AutoRestore'
$Script:TempScheme      = 'b3a30000-0003-4000-8000-00000000a003'
$Script:BalancedScheme  = '381b4222-f694-41f0-9685-ff5bb260df2e'
$Script:TickSeconds     = 30
$Script:ScanSeconds     = 120
$Script:ReqHandle       = [IntPtr]::Zero
$Script:Limited         = @{}
$Script:State           = $null
$Script:ExitCode        = 0

# Bilinen indirme / oyun platformu uygulamaları (işlem adları .exe olmadan).
# İstersen buraya kendi uygulamalarını ekleyebilirsin.
$Script:KnownApps = [ordered]@{
    'Steam'                     = @('steam', 'steamwebhelper', 'steamservice')
    'Epic Games Launcher'       = @('EpicGamesLauncher', 'EpicWebHelper')
    'Xbox uygulaması'           = @('XboxPcApp', 'GamingApp', 'XboxApp')
    'Microsoft Store'           = @('WinStore.App', 'StoreExperienceHost')
    'Google Chrome'             = @('chrome')
    'Microsoft Edge'            = @('msedge')
    'Mozilla Firefox'           = @('firefox')
    'Opera / Opera GX'          = @('opera')
    'Brave'                     = @('brave')
    'Vivaldi'                   = @('vivaldi')
    'Internet Download Manager' = @('IDMan', 'IEMonitor')
    'Free Download Manager'     = @('fdm')
    'JDownloader'               = @('JDownloader2')
    'qBittorrent'               = @('qbittorrent')
    'uTorrent / BitTorrent'     = @('utorrent', 'bittorrent')
    'Deluge'                    = @('deluge', 'deluge-gtk')
    'Transmission'              = @('transmission-qt')
    'aria2 / Motrix'            = @('aria2c', 'Motrix')
    'Battle.net'                = @('Battle.net')
    'EA app'                    = @('EADesktop', 'EABackgroundService')
    'Ubisoft Connect'           = @('UbisoftConnect', 'upc', 'UplayWebCore')
    'GOG Galaxy'                = @('GalaxyClient')
}

# Asla sınırlanmayacak / listelenmeyecek işlemler (küçük harf).
$Script:ExcludeNames = @{}
foreach ($n in @('system', 'idle', 'registry', 'smss', 'csrss', 'wininit', 'winlogon', 'services', 'lsass',
        'svchost', 'fontdrvhost', 'dwm', 'explorer', 'sihost', 'ctfmon', 'taskhostw', 'runtimebroker',
        'shellexperiencehost', 'startmenuexperiencehost', 'searchhost', 'searchindexer', 'textinputhost',
        'conhost', 'openconsole', 'windowsterminal', 'wt', 'cmd', 'powershell', 'pwsh', 'audiodg',
        'msmpeng', 'mpdefendercoreservice', 'nissrv', 'securityhealthservice', 'securityhealthsystray',
        'wmiprvse', 'dllhost', 'spoolsv', 'lockapp', 'taskmgr', 'smartscreen', 'backgroundtaskhost',
        'applicationframehost', 'systemsettings', 'useroobebroker', 'wlanext', 'msedgewebview2', 'sleepify')) {
    $Script:ExcludeNames[$n] = $true
}

# ------------------------------------------------------------------------------
#  C# YARDIMCILARI (P/Invoke) - Away Mode (istek tipi 2) KASITLI OLARAK YOK
# ------------------------------------------------------------------------------
$Script:NativeCode = @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class SM3Native
{
    [StructLayout(LayoutKind.Sequential)]
    private struct REASON_CONTEXT
    {
        public uint Version;
        public uint Flags;
        public IntPtr SimpleReasonString;
        public IntPtr Pad1;
        public IntPtr Pad2;
        public IntPtr Pad3;
    }

    private const int POWER_REQUEST_SYSTEM_REQUIRED = 1;
    private const int POWER_REQUEST_EXECUTION_REQUIRED = 3;
    // POWER_REQUEST_AWAY_MODE_REQUIRED (2) bilerek HICBIR YERDE kullanilmaz.

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr PowerCreateRequest(ref REASON_CONTEXT Context);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PowerSetRequest(IntPtr PowerRequest, int RequestType);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PowerClearRequest(IntPtr PowerRequest, int RequestType);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CloseHandle(IntPtr Handle);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, IntPtr lParam,
        uint flags, uint timeout, out UIntPtr result);

    [DllImport("powrprof.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.U1)]
    private static extern bool SetSuspendState([MarshalAs(UnmanagedType.U1)] bool hibernate,
        [MarshalAs(UnmanagedType.U1)] bool forceCritical, [MarshalAs(UnmanagedType.U1)] bool disableWakeEvent);

    [DllImport("powrprof.dll")]
    private static extern int CallNtPowerInformation(int level, IntPtr input, uint inputLen, byte[] output, uint outputLen);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetStdHandle(int nStdHandle);

    [DllImport("kernel32.dll")]
    private static extern bool GetConsoleMode(IntPtr hConsole, out uint mode);

    [DllImport("kernel32.dll")]
    private static extern bool SetConsoleMode(IntPtr hConsole, uint mode);

    // SystemRequired (+ en iyi caba ExecutionRequired) guc istegi: otomatik uykuyu ve islem askiya almayi engeller.
    public static IntPtr StartRequest(string reason)
    {
        IntPtr text = Marshal.StringToHGlobalUni(reason);
        try
        {
            REASON_CONTEXT ctx = new REASON_CONTEXT();
            ctx.Version = 0;   // POWER_REQUEST_CONTEXT_VERSION
            ctx.Flags = 1;     // POWER_REQUEST_CONTEXT_SIMPLE_STRING
            ctx.SimpleReasonString = text;

            IntPtr h = PowerCreateRequest(ref ctx);
            if (h == IntPtr.Zero || h == new IntPtr(-1))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "PowerCreateRequest basarisiz.");

            if (!PowerSetRequest(h, POWER_REQUEST_SYSTEM_REQUIRED))
            {
                int err = Marshal.GetLastWin32Error();
                CloseHandle(h);
                throw new Win32Exception(err, "PowerSetRequest(SystemRequired) basarisiz.");
            }
            PowerSetRequest(h, POWER_REQUEST_EXECUTION_REQUIRED); // desteklenmiyorsa sessizce gecilir
            return h;
        }
        finally
        {
            Marshal.FreeHGlobal(text);
        }
    }

    public static void StopRequest(IntPtr h)
    {
        if (h != IntPtr.Zero && h != new IntPtr(-1))
        {
            PowerClearRequest(h, POWER_REQUEST_SYSTEM_REQUIRED);
            PowerClearRequest(h, POWER_REQUEST_EXECUTION_REQUIRED);
            CloseHandle(h);
        }
    }

    public static void MonitorOff()
    {
        UIntPtr result;
        // HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, 2 = ekrani kapat; SMTO_ABORTIFHUNG
        SendMessageTimeout(new IntPtr(0xFFFF), 0x0112, new UIntPtr(0xF170), new IntPtr(2), 2, 2000, out result);
    }

    public static bool Suspend()
    {
        return SetSuspendState(false, false, false);
    }

    public static void DisableQuickEdit()
    {
        IntPtr h = GetStdHandle(-10);
        uint mode;
        if (!GetConsoleMode(h, out mode)) return;
        mode &= ~0x0040u;  // ENABLE_QUICK_EDIT_MODE kapat (secim yapinca pencere donmasin)
        mode |= 0x0080u;   // ENABLE_EXTENDED_FLAGS
        SetConsoleMode(h, mode);
    }

    // SYSTEM_POWER_CAPABILITIES (SystemPowerCapabilities = 4)
    public static byte[] GetPowerCaps()
    {
        int[] sizes = new int[] { 76, 80, 128 };
        for (int i = 0; i < sizes.Length; i++)
        {
            byte[] buf = new byte[sizes[i]];
            int status = CallNtPowerInformation(4, IntPtr.Zero, 0, buf, (uint)buf.Length);
            if (status == 0) return buf;
        }
        return null;
    }
}

public static class SM3Proc
{
    [StructLayout(LayoutKind.Sequential)]
    private struct PROCESS_POWER_THROTTLING_STATE
    {
        public uint Version;
        public uint ControlMask;
        public uint StateMask;
    }

    private const uint ACCESS = 0x0200 | 0x1000; // PROCESS_SET_INFORMATION | PROCESS_QUERY_LIMITED_INFORMATION
    private const int ProcessPowerThrottling = 4;

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint access, bool inherit, int pid);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CloseHandle(IntPtr h);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint GetPriorityClass(IntPtr h);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetPriorityClass(IntPtr h, uint priorityClass);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetProcessInformation(IntPtr h, int infoClass,
        ref PROCESS_POWER_THROTTLING_STATE info, int size);

    public static uint GetPriority(int pid)
    {
        IntPtr h = OpenProcess(ACCESS, false, pid);
        if (h == IntPtr.Zero) return 0;
        try { return GetPriorityClass(h); }
        finally { CloseHandle(h); }
    }

    // EcoQoS (Verimlilik Modu) acar ve istenirse onceligi dusurur.
    public static bool Limit(int pid, uint newPriority)
    {
        IntPtr h = OpenProcess(ACCESS, false, pid);
        if (h == IntPtr.Zero) return false;
        try
        {
            bool okPrio = false;
            if (newPriority != 0) okPrio = SetPriorityClass(h, newPriority);
            PROCESS_POWER_THROTTLING_STATE s = new PROCESS_POWER_THROTTLING_STATE();
            s.Version = 1;
            s.ControlMask = 1; // PROCESS_POWER_THROTTLING_EXECUTION_SPEED
            s.StateMask = 1;
            bool okEco = SetProcessInformation(h, ProcessPowerThrottling, ref s, Marshal.SizeOf(typeof(PROCESS_POWER_THROTTLING_STATE)));
            return okPrio || okEco;
        }
        finally { CloseHandle(h); }
    }

    // Onceligi eski haline getirir, EcoQoS'u sistemin kararina birakir.
    public static bool Unlimit(int pid, uint originalPriority)
    {
        IntPtr h = OpenProcess(ACCESS, false, pid);
        if (h == IntPtr.Zero) return false;
        try
        {
            bool okPrio = false;
            if (originalPriority != 0) okPrio = SetPriorityClass(h, originalPriority);
            PROCESS_POWER_THROTTLING_STATE s = new PROCESS_POWER_THROTTLING_STATE();
            s.Version = 1;
            s.ControlMask = 0;
            s.StateMask = 0;
            bool okEco = SetProcessInformation(h, ProcessPowerThrottling, ref s, Marshal.SizeOf(typeof(PROCESS_POWER_THROTTLING_STATE)));
            return okPrio || okEco;
        }
        finally { CloseHandle(h); }
    }
}
'@

function Initialize-Native {
    if ('SM3Native' -as [type]) { return }
    Add-Type -TypeDefinition $Script:NativeCode -Language CSharp
}

# ------------------------------------------------------------------------------
#  GENEL YARDIMCILAR
# ------------------------------------------------------------------------------
function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    try {
        if (-not (Test-Path -LiteralPath $Script:DataDir)) {
            New-Item -ItemType Directory -Path $Script:DataDir -Force | Out-Null
        }
        if ((Test-Path -LiteralPath $Script:LogFile) -and ((Get-Item -LiteralPath $Script:LogFile).Length -gt 1MB)) {
            Move-Item -LiteralPath $Script:LogFile -Destination ($Script:LogFile + '.old') -Force
        }
        $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
        Add-Content -LiteralPath $Script:LogFile -Value $line -Encoding UTF8
    }
    catch { }
}

function Say {
    param([string]$Text = '', [string]$Color = 'Gray')
    if ($Text -ne '') { Write-Log $Text }
    if (-not $Quiet) { Write-Host $Text -ForegroundColor $Color }
}

function Read-Timed {
    param([string]$Prompt, [int]$Seconds = 90)
    Write-Host -NoNewline $Prompt
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        while (-not [Console]::KeyAvailable) {
            if ($sw.Elapsed.TotalSeconds -ge $Seconds) {
                Write-Host ''
                Write-Host '  (süre doldu, varsayılan seçenek kullanılıyor)' -ForegroundColor DarkGray
                return ''
            }
            Start-Sleep -Milliseconds 200
        }
    }
    catch { }
    return (Read-Host)
}

function ConvertTo-IndexList {
    param([string]$Text, [int]$Max)
    $res = @()
    foreach ($t in ($Text -split '[,;\s]+')) {
        $n = 0
        if ([int]::TryParse($t, [ref]$n) -and $n -ge 1 -and $n -le $Max) {
            if ($res -notcontains $n) { $res += $n }
        }
    }
    return , $res
}

# ------------------------------------------------------------------------------
#  POWERCFG YARDIMCILARI
# ------------------------------------------------------------------------------
function Invoke-PowerCfg {
    param([string[]]$CmdArgs)
    $ErrorActionPreference = 'Continue'   # native stderr çıktısı PS 5.1'de hata fırlatmasın
    $out = & powercfg.exe @CmdArgs 2>&1
    $code = $LASTEXITCODE
    $text = ($out | ForEach-Object { "$_" }) -join "`n"
    return [pscustomobject]@{ ExitCode = $code; Output = $text }
}

function Get-ActiveSchemeInfo {
    $r = Invoke-PowerCfg -CmdArgs @('/getactivescheme')
    $m = [regex]::Match($r.Output, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}')
    if (-not $m.Success) { return $null }
    $name = ''
    $nm = [regex]::Match($r.Output, '\((.+)\)\s*$')
    if ($nm.Success) { $name = $nm.Groups[1].Value }
    return [pscustomobject]@{ Guid = $m.Value.ToLowerInvariant(); Name = $name }
}

function Test-SchemeExists {
    param([string]$Guid)
    if ([string]::IsNullOrEmpty($Guid)) { return $false }
    $r = Invoke-PowerCfg -CmdArgs @('/list')
    return ($r.Output -match [regex]::Escape($Guid))
}

function Test-SettingSupported {
    param([string]$Scheme, [string]$Sub, [string]$Setting)
    $r = Invoke-PowerCfg -CmdArgs @('/qh', $Scheme, $Sub, $Setting)
    return (($r.ExitCode -eq 0) -and ($r.Output -match '0x[0-9a-fA-F]{8}'))
}

function Get-SettingValues {
    param([string]$Scheme, [string]$Sub, [string]$Setting)
    $r = Invoke-PowerCfg -CmdArgs @('/qh', $Scheme, $Sub, $Setting)
    if ($r.ExitCode -ne 0) { return $null }
    $m = [regex]::Matches($r.Output, '0x[0-9a-fA-F]{8}')
    if ($m.Count -lt 2) { return $null }
    $ac = [Convert]::ToUInt32($m[$m.Count - 2].Value.Substring(2), 16)
    $dc = [Convert]::ToUInt32($m[$m.Count - 1].Value.Substring(2), 16)
    return [pscustomobject]@{ AC = [int64]$ac; DC = [int64]$dc }
}

function Set-PowerSetting {
    param([string]$Scheme, [string]$Sub, [string]$Setting, [int64]$Value)
    $a = Invoke-PowerCfg -CmdArgs @('/setacvalueindex', $Scheme, $Sub, $Setting, [string]$Value)
    $d = Invoke-PowerCfg -CmdArgs @('/setdcvalueindex', $Scheme, $Sub, $Setting, [string]$Value)
    return (($a.ExitCode -eq 0) -and ($d.ExitCode -eq 0))
}

function Get-PowerCaps {
    $b = $null
    try { $b = [SM3Native]::GetPowerCaps() } catch { }
    if ($null -eq $b) { return $null }
    $hib = ($b[8] -ne 0)
    try {
        $v = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -ErrorAction Stop).HibernateEnabled
        $hib = ($v -eq 1)
    }
    catch { }
    return [pscustomobject]@{
        S3            = ($b[5] -ne 0)
        ModernStandby = ($b[20] -ne 0)
        Hibernate     = $hib
        Lid           = ($b[2] -ne 0)
    }
}

# ------------------------------------------------------------------------------
#  DURUM DOSYASI (state.json)
# ------------------------------------------------------------------------------
function Save-State {
    if ($null -eq $Script:State) { return }
    $limited = @()
    foreach ($k in $Script:Limited.Keys) {
        $v = $Script:Limited[$k]
        $limited += [pscustomobject]@{ Pid = [int]$k; Name = $v.Name; Start = [int64]$v.Start; Prio = [int64]$v.Prio }
    }
    $Script:State['Limited'] = $limited
    $json = $Script:State | ConvertTo-Json -Depth 6
    $tmp = $Script:StateFile + '.tmp'
    Set-Content -LiteralPath $tmp -Value $json -Encoding UTF8
    Move-Item -LiteralPath $tmp -Destination $Script:StateFile -Force
}

function Read-State {
    if (-not (Test-Path -LiteralPath $Script:StateFile)) { return $null }
    try {
        return (Get-Content -LiteralPath $Script:StateFile -Raw -Encoding UTF8 | ConvertFrom-Json)
    }
    catch {
        Write-Log ('state.json okunamadı: ' + $_.Exception.Message) 'WARN'
        return [pscustomobject]@{ Corrupt = $true }
    }
}

# ------------------------------------------------------------------------------
#  İŞLEM TARAMA / SINIRLAMA
# ------------------------------------------------------------------------------
function Get-ProcessMap {
    $map = @{}
    foreach ($c in (Get-CimInstance -ClassName Win32_Process -Property ProcessId, ParentProcessId, Name)) {
        $nm = ([string]$c.Name).ToLowerInvariant() -replace '\.exe$', ''
        $map[[int]$c.ProcessId] = [pscustomobject]@{ Ppid = [int]$c.ParentProcessId; Name = $nm }
    }
    return $map
}

# Korunan adlara sahip işlemler + onların alt işlemleri (ör. Steam'in indirdiği kurulum yardımcıları)
function Get-ProtectedPids {
    param($Map, $Names)
    $set = @{}
    foreach ($procId in @($Map.Keys)) {
        $cur = $procId
        $depth = 0
        while ($cur -and $depth -lt 12 -and $Map.ContainsKey($cur)) {
            if ($Names.ContainsKey($Map[$cur].Name)) { $set[$procId] = $true; break }
            $cur = $Map[$cur].Ppid
            $depth++
        }
    }
    return $set
}

function Update-ProcessLimits {
    if ($NoLimit) { return 0 }
    $map = Get-ProcessMap
    $prot = Get-ProtectedPids -Map $map -Names $Script:ProtectedNames
    $alive = @{}
    $count = 0
    foreach ($p in (Get-Process)) {
        $procId = $p.Id
        $alive[$procId] = $true
        if ($procId -le 4 -or $procId -eq $PID) { continue }
        if ($Script:Limited.ContainsKey($procId)) { continue }
        if ($prot.ContainsKey($procId)) { continue }
        if ($p.SessionId -ne $Script:MySession) { continue }
        $name = $p.ProcessName.ToLowerInvariant()
        if ($Script:ExcludeNames.ContainsKey($name)) { continue }
        $path = $null
        try { $path = $p.Path } catch { }
        if ([string]::IsNullOrEmpty($path)) { continue }
        if ($path.StartsWith($env:windir, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $ticks = 0L
        try { $ticks = $p.StartTime.Ticks } catch { continue }
        $orig = [SM3Proc]::GetPriority($procId)
        if ($orig -eq 0) { continue }
        $target = $orig
        if (($orig -eq 0x20) -or ($orig -eq 0x8000) -or ($orig -eq 0x80)) { $target = 0x4000 }
        if ([SM3Proc]::Limit($procId, [uint32]$target)) {
            $Script:Limited[$procId] = @{ Name = $name; Start = $ticks; Prio = [int64]$orig }
            $count++
        }
    }
    foreach ($k in @($Script:Limited.Keys)) {
        if (-not $alive.ContainsKey($k)) { $Script:Limited.Remove($k) }
    }
    if ($count -gt 0) {
        $names = ($Script:Limited.Values | ForEach-Object { $_.Name } | Sort-Object -Unique) -join ', '
        Write-Log ("Yeni sınırlanan işlem: $count (toplam $($Script:Limited.Count)). Uygulamalar: $names")
        Save-State
    }
    return $count
}

function Restore-ProcessLimits {
    param($Entries)
    $restored = 0
    foreach ($e in $Entries) {
        try {
            $p = Get-Process -Id ([int]$e.Pid) -ErrorAction Stop
            if ($p.StartTime.Ticks -ne [int64]$e.Start) { continue }   # PID başka bir işleme geçmiş
            if ([SM3Proc]::Unlimit([int]$e.Pid, [uint32][int64]$e.Prio)) { $restored++ }
        }
        catch { }
    }
    return $restored
}

# ------------------------------------------------------------------------------
#  GERİ YÜKLEME (tek ve idempotent yol)
# ------------------------------------------------------------------------------
function Unregister-RestoreTask {
    try {
        if (Get-ScheduledTask -TaskName $Script:TaskName -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $Script:TaskName -Confirm:$false -ErrorAction Stop
        }
    }
    catch { Write-Log ('Zamanlanmış görev silinemedi: ' + $_.Exception.Message) 'WARN' }
}

function Invoke-Restore {
    $st = Read-State
    $tempExists = Test-SchemeExists $Script:TempScheme
    $active = Get-ActiveSchemeInfo
    $taskExists = $false
    try { $taskExists = [bool](Get-ScheduledTask -TaskName $Script:TaskName -ErrorAction SilentlyContinue) } catch { }

    if (($null -eq $st) -and (-not $tempExists) -and (-not $taskExists)) {
        Say 'Geri yüklenecek bir şey yok: Sleep Mode 3.0 ayarı bulunamadı.' Green
        return
    }

    $origScheme = $null; $limited = @(); $mainPid = 0; $mainStart = 0L
    if ($st -and -not $st.Corrupt) {
        $origScheme = [string]$st.OriginalScheme
        if ($st.Limited) { $limited = @($st.Limited) }
        if ($st.MainPid) { $mainPid = [int]$st.MainPid }
        if ($st.MainStart) { $mainStart = [int64]$st.MainStart }
    }
    Write-Log ('Geri yükleme başlıyor. Orijinal plan: ' + $origScheme)

    # 1) İşlem sınırlarını geri al
    if ($limited.Count -gt 0) {
        try {
            Initialize-Native
            $n = Restore-ProcessLimits -Entries $limited
            Say "  İşlem sınırları kaldırıldı ($n işlem)." Gray
        }
        catch { Say ('  Uyarı: işlem sınırları geri alınamadı: ' + $_.Exception.Message) Yellow }
    }

    # 2) Güç planını geri yükle ve geçici planı sil
    if ($tempExists -or ($active -and $active.Guid -eq $Script:TempScheme)) {
        $target = $null
        if (Test-SchemeExists $origScheme) { $target = $origScheme }
        elseif (Test-SchemeExists $Script:BalancedScheme) { $target = $Script:BalancedScheme }
        else {
            $r = Invoke-PowerCfg -CmdArgs @('/list')
            foreach ($m in [regex]::Matches($r.Output, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}')) {
                if ($m.Value.ToLowerInvariant() -ne $Script:TempScheme) { $target = $m.Value; break }
            }
        }
        if ($target) {
            $r1 = Invoke-PowerCfg -CmdArgs @('/setactive', $target)
            if ($r1.ExitCode -eq 0) {
                Say "  Güç planı geri yüklendi: $target" Gray
            }
            else {
                Say ('  HATA: güç planı geri yüklenemedi: ' + $r1.Output) Red
            }
        }
        if ($tempExists) {
            $r2 = Invoke-PowerCfg -CmdArgs @('/delete', $Script:TempScheme)
            if ($r2.ExitCode -ne 0) { Say ('  Uyarı: geçici güç planı silinemedi: ' + $r2.Output) Yellow }
        }
    }

    # 3) Durum dosyasını ve başlangıç görevini temizle
    if (Test-Path -LiteralPath $Script:StateFile) { Remove-Item -LiteralPath $Script:StateFile -Force -ErrorAction SilentlyContinue }
    Unregister-RestoreTask

    # 4) Başka bir işlemde çalışan ana Sleep Mode penceresini kapat (güç isteği süreçle birlikte kalkar)
    if ($mainPid -gt 0 -and $mainPid -ne $PID) {
        try {
            $mp = Get-Process -Id $mainPid -ErrorAction Stop
            if ($mp.StartTime.Ticks -eq $mainStart) { Stop-Process -Id $mainPid -Force -ErrorAction SilentlyContinue }
        }
        catch { }
    }

    Say 'Sleep Mode 3.0 ayarları geri yüklendi. Normal güç davranışı geçerli.' Green
    Write-Log 'Geri yükleme tamamlandı.'
}

# ------------------------------------------------------------------------------
#  YÖNETİCİ KONTROLÜ / OTOMATİK YÜKSELTME
# ------------------------------------------------------------------------------
if (-not (Test-Admin)) {
    Write-Host "$($Script:AppName): yönetici izni gerekiyor, UAC penceresi açılıyor..." -ForegroundColor Yellow
    $argList = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath))
    foreach ($key in $PSBoundParameters.Keys) {
        $val = $PSBoundParameters[$key]
        if ($val -is [switch]) { if ($val.IsPresent) { $argList += "-$key" } }
        else { $argList += "-$key"; $argList += "$val" }
    }
    try {
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs | Out-Null
        exit 10
    }
    catch {
        Write-Host 'HATA: Yönetici izni verilmedi. Dosyaya sağ tıklayıp "Yönetici olarak çalıştır" seçeneğini kullan.' -ForegroundColor Red
        exit 1
    }
}

# ------------------------------------------------------------------------------
#  ÖZEL MODLAR: -Watchdog ve -Restore
# ------------------------------------------------------------------------------
if ($Watchdog) {
    # Ana pencere beklenmedik şekilde kapanırsa (X tuşu, çökme) ayarları geri yükler.
    try {
        $wp = Get-Process -Id $WatchPid -ErrorAction Stop
        $wp.WaitForExit()
    }
    catch { }
    Start-Sleep -Seconds 3
    $st = Read-State
    if ($st -and [int]$st.MainPid -eq $WatchPid) {
        Write-Log 'Ana pencere beklenmedik şekilde kapandı; ayarlar otomatik geri yükleniyor (watchdog).' 'WARN'
        try { Invoke-Restore } catch { Write-Log ('Watchdog geri yükleme hatası: ' + $_.Exception.Message) 'ERROR' }
    }
    exit 0
}

if ($Restore) {
    try { $Host.UI.RawUI.WindowTitle = 'SLEEP MODE 3.0 - GERİ YÜKLEME' } catch { }
    Say ''
    Say '=== SLEEP MODE 3.0 - Geri yükleme ===' Cyan
    try { Invoke-Restore } catch {
        Say ('HATA: ' + $_.Exception.Message) Red
        $Script:ExitCode = 1
    }
    exit $Script:ExitCode
}

# ==============================================================================
#                                ANA AKIŞ
# ==============================================================================
try { $Host.UI.RawUI.WindowTitle = 'SLEEP MODE 3.0' } catch { }
Say ''
Say '=== SLEEP MODE 3.0 başlatılıyor ===' Cyan

try { Initialize-Native }
catch {
    Say ('HATA: yardımcı kod derlenemedi: ' + $_.Exception.Message) Red
    Say 'PowerShell kısıtlı dil modunda (ConstrainedLanguage) olabilir.' Red
    exit 1
}
try { [SM3Native]::DisableQuickEdit() } catch { }
$Script:MySession = (Get-Process -Id $PID).SessionId

# ---- [1/5] Kontroller ---------------------------------------------------------
Say '[1/5] Sistem kontrol ediliyor...' White
$build = 0
try { $build = [int](Get-CimInstance Win32_OperatingSystem).BuildNumber } catch { }
if ($build -ge 22000) { Say "  Windows 11 (derleme $build) - uygun." Gray }
else { Say "  Uyarı: Windows 11 algılanmadı (derleme $build). Devam ediliyor ama test edilmemiştir." Yellow }

$caps = Get-PowerCaps
if ($caps) {
    $sleepType = 'Uyku desteği algılanamadı'
    if ($caps.ModernStandby) { $sleepType = 'Modern Bekleme (S0)' }
    elseif ($caps.S3) { $sleepType = 'Klasik uyku (S3)' }
    Say ("  Uyku türü: $sleepType; hazırda bekletme: " + $(if ($caps.Hibernate) { 'açık' } else { 'kapalı/desteklenmiyor' }) + '; kapak: ' + $(if ($caps.Lid) { 'var' } else { 'yok' })) Gray
    if ($caps.ModernStandby) {
        Say '  Not: Modern Bekleme sistemlerinde ekran kapalıyken Windows uygulamaları kısıtlayabilir.' Yellow
        Say '       Sleep Mode 3.0 bunu güç isteğiyle azaltır ama garanti edemez; ilk gece kısa test yap.' Yellow
    }
}
else {
    Say '  Uyku/donanım yetenekleri okunamadı; yalnızca doğrulanabilen ayarlar kullanılacak.' Yellow
}

$active = Get-ActiveSchemeInfo
if ($null -eq $active) { Say 'HATA: etkin güç planı okunamadı (powercfg çalışmıyor).' Red; exit 1 }

# Önceki oturumdan kalıntı var mı?
if ((Test-Path -LiteralPath $Script:StateFile) -or (Test-SchemeExists $Script:TempScheme)) {
    Say '  Önceki oturumdan kalan ayarlar bulundu, önce geri yükleniyor...' Yellow
    Invoke-Restore
    $active = Get-ActiveSchemeInfo
}
Say ("  Mevcut güç planın: " + $active.Name + ' (' + $active.Guid + ')') Gray

# ---- [2/5] Uygulama seçimi ----------------------------------------------------
Say '[2/5] İndirme uygulamaları taranıyor...' White
$map = Get-ProcessMap
$runningNames = @{}
foreach ($v in $map.Values) { $runningNames[$v.Name] = $true }

$detected = @()
foreach ($label in $Script:KnownApps.Keys) {
    $procs = $Script:KnownApps[$label]
    $running = @($procs | Where-Object { $runningNames.ContainsKey($_.ToLowerInvariant()) })
    if ($running.Count -gt 0) { $detected += [pscustomobject]@{ Label = $label; Procs = $procs } }
}

$Script:ProtectedNames = @{}
foreach ($label in $Script:KnownApps.Keys) {
    foreach ($n in $Script:KnownApps[$label]) { $Script:ProtectedNames[$n.ToLowerInvariant()] = $label }
}

# Sleepify arayüzünden gelen seçimler
foreach ($n in @($Unprotect -split '[,;]' | ForEach-Object { $_.Trim().ToLowerInvariant() -replace '\.exe$', '' } | Where-Object { $_ })) {
    if ($Script:ProtectedNames.ContainsKey($n)) { $Script:ProtectedNames.Remove($n); Say ('  Korunmayacak: ' + $n) Yellow }
}
foreach ($n in @($ExtraProtect -split '[,;]' | ForEach-Object { $_.Trim().ToLowerInvariant() -replace '\.exe$', '' } | Where-Object { $_ })) {
    $Script:ProtectedNames[$n] = 'Kullanıcı seçimi'; Say ('  Korunacak: ' + $n) Green
}

if ($detected.Count -eq 0) {
    Say '  Çalışan bilinen bir indirme uygulaması bulunamadı.' Yellow
    Say '  (Bilinen uygulamalar yine de korunur; sonradan açılırlarsa dokunulmaz.)' Gray
}
else {
    Say '  Çalışan indirme uygulamaları:' Gray
    for ($i = 0; $i -lt $detected.Count; $i++) { Say ('   [{0}] {1}' -f ($i + 1), $detected[$i].Label) White }
    if (-not $Auto) {
        $ans = Read-Timed -Prompt '  Hepsini korumak için Enter; yalnızca bazılarını korumak için numara yaz (örn: 1,3): ' -Seconds 90
        $sel = ConvertTo-IndexList -Text $ans -Max $detected.Count
        if ($sel.Count -gt 0) {
            for ($i = 0; $i -lt $detected.Count; $i++) {
                if ($sel -notcontains ($i + 1)) {
                    foreach ($n in $detected[$i].Procs) { $Script:ProtectedNames.Remove($n.ToLowerInvariant()) }
                    Say ('  Korunmayacak: ' + $detected[$i].Label) Yellow
                }
            }
        }
    }
}

# Bilinmeyen ama açık pencereli uygulamalar: ek koruma / kapatma seçimi
$closeTargets = @()
if (-not $Auto) {
    $prot = Get-ProtectedPids -Map $map -Names $Script:ProtectedNames
    $others = @()
    $seen = @{}
    foreach ($p in (Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle })) {
        $nm = $p.ProcessName.ToLowerInvariant()
        if ($seen.ContainsKey($nm) -or $p.Id -eq $PID -or $p.SessionId -ne $Script:MySession) { continue }
        if ($Script:ExcludeNames.ContainsKey($nm) -or $prot.ContainsKey($p.Id)) { continue }
        $pth = $null; try { $pth = $p.Path } catch { }
        if ([string]::IsNullOrEmpty($pth) -or $pth.StartsWith($env:windir, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $seen[$nm] = $true
        $title = $p.MainWindowTitle
        if ($title.Length -gt 50) { $title = $title.Substring(0, 50) + '...' }
        $others += [pscustomobject]@{ Name = $nm; Title = $title }
        if ($others.Count -ge 25) { break }
    }
    if ($others.Count -gt 0) {
        Say '  Diğer açık uygulamalar (indirme yapıyor olabilir mi?):' Gray
        for ($i = 0; $i -lt $others.Count; $i++) { Say ('   [{0}] {1}  -  {2}' -f ($i + 1), $others[$i].Name, $others[$i].Title) White }
        $ans = Read-Timed -Prompt '  İndirme yapanları KORUMAK için numara yaz (Enter = hiçbiri): ' -Seconds 60
        $sel = ConvertTo-IndexList -Text $ans -Max $others.Count
        foreach ($i in $sel) {
            $Script:ProtectedNames[$others[$i - 1].Name] = 'Kullanıcı seçimi'
            Say ('  Korunacak: ' + $others[$i - 1].Name) Green
        }
        $rest = @(); for ($i = 0; $i -lt $others.Count; $i++) { if ($sel -notcontains ($i + 1)) { $rest += $others[$i] } }
        if ($rest.Count -gt 0) {
            $ans = Read-Timed -Prompt '  Nazikçe KAPATILMASINI istediklerinin numarasını yaz (Enter = hiçbiri, sadece sınırlanır): ' -Seconds 60
            $sel2 = ConvertTo-IndexList -Text $ans -Max $others.Count
            foreach ($i in $sel2) { if ($sel -notcontains $i) { $closeTargets += $others[$i - 1].Name } }
        }
    }
}

# ---- Bitiş eylemi -------------------------------------------------------------
$finish = $FinishAction
if ($finish -eq 'Ask') {
    $finish = 'None'
    if (-not $Auto) {
        $opts = @(@{ Key = 'None'; Text = 'Hiçbir şey yapma (düşük güç modunda kal, ben kapatırım)' })
        if ((-not $caps) -or $caps.S3 -or $caps.ModernStandby) { $opts += @{ Key = 'Sleep'; Text = 'İndirmeler bitince uykuya geç' } }
        if ($caps -and $caps.Hibernate) { $opts += @{ Key = 'Hibernate'; Text = 'İndirmeler bitince hazırda beklet' } }
        $opts += @{ Key = 'Shutdown'; Text = 'İndirmeler bitince bilgisayarı kapat (60 sn uyarı verir)' }
        Say '  İndirmeler bitince ne yapılsın?' Gray
        for ($i = 0; $i -lt $opts.Count; $i++) { Say ('   [{0}] {1}' -f ($i + 1), $opts[$i].Text) White }
        $ans = Read-Timed -Prompt '  Seçimin (Enter = 1): ' -Seconds 60
        $sel = ConvertTo-IndexList -Text $ans -Max $opts.Count
        if ($sel.Count -gt 0) { $finish = $opts[$sel[0] - 1].Key }
    }
}

# ---- [3/5] Yedekleme ve güvenlik ağı -----------------------------------------
Say '[3/5] Mevcut ayarlar kaydediliyor...' White
$mainStart = (Get-Process -Id $PID).StartTime.Ticks
$Script:State = [ordered]@{
    Version        = 3
    Started        = (Get-Date).ToString('o')
    OriginalScheme = $active.Guid
    OriginalName   = $active.Name
    TempScheme     = $Script:TempScheme
    MainPid        = $PID
    MainStart      = $mainStart
    Changes        = @()
    Limited        = @()
}
if (-not (Test-Path -LiteralPath $Script:DataDir)) { New-Item -ItemType Directory -Path $Script:DataDir -Force | Out-Null }
Save-State

# Script'in bir kopyasını sabit bir yere koy (klasör silinse bile yeniden başlatmada geri yükleme çalışsın)
try {
    if ((Resolve-Path -LiteralPath $PSCommandPath).Path -ne $Script:InstalledScript) {
        Copy-Item -LiteralPath $PSCommandPath -Destination $Script:InstalledScript -Force
    }
}
catch { Say ('Uyarı: script kopyalanamadı: ' + $_.Exception.Message) Yellow }

# Yeniden başlatmada otomatik geri yükleme görevi
try {
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoLogo -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Restore -Quiet' -f $Script:InstalledScript)
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $tsettings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -StartWhenAvailable
    Register-ScheduledTask -TaskName $Script:TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $tsettings -Force | Out-Null
    Say '  Yeniden başlatma güvenliği: otomatik geri yükleme görevi kaydedildi.' Gray
}
catch {
    Say ('  Uyarı: otomatik geri yükleme görevi kaydedilemedi: ' + $_.Exception.Message) Yellow
    Say '  Bilgisayar yeniden başlarsa Restore.cmd dosyasını çalıştırmayı unutma.' Yellow
}

# Pencere beklenmedik kapanırsa geri yükleyen gizli bekçi süreç
try {
    $wdArgs = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $Script:InstalledScript), '-Watchdog', '-WatchPid', "$PID")
    Start-Process -FilePath 'powershell.exe' -ArgumentList $wdArgs -WindowStyle Hidden | Out-Null
}
catch { Say ('  Uyarı: bekçi süreç başlatılamadı: ' + $_.Exception.Message) Yellow }

# ---- [4/5] Güç planı ve güç isteği -------------------------------------------
$finishNow = $false
$limitCount = 0
$applied = @()
try {
    Say '[4/5] Düşük güç tüketimli çalışma uygulanıyor...' White

    $r = Invoke-PowerCfg -CmdArgs @('/duplicatescheme', $active.Guid, $Script:TempScheme)
    if ($r.ExitCode -ne 0) { throw ('Geçici güç planı oluşturulamadı: ' + $r.Output) }
    [void](Invoke-PowerCfg -CmdArgs @('/changename', $Script:TempScheme, 'SLEEP MODE 3.0 (geçici)', 'Sleep Mode 3.0 tarafından oluşturuldu. Restore.cmd ile silinir.'))

    $PS = '54533251-82be-4824-96c1-47b60b740d00'   # İşlemci güç yönetimi
    $items = @(
        @{ Label = 'Ekranı kapatma süresi (sn)';       Sub = '7516b95f-f776-4464-8c53-06167f40cc99'; Set = '3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e'; Value = $(if ($KeepScreenOn) { 0 } else { $DisplayOffMinutes * 60 }) },
        @{ Label = 'Otomatik uyku (sn, 0=asla)';       Sub = '238c9fa8-0aad-41ed-83f4-97be242c8f20'; Set = '29f6c1db-86da-48c5-9fdb-f2b67b1f44da'; Value = 0 },
        @{ Label = 'Otomatik hazırda bekletme (0=asla)'; Sub = '238c9fa8-0aad-41ed-83f4-97be242c8f20'; Set = '9d7815a6-7ee4-497e-8888-515a05f02364'; Value = 0 },
        @{ Label = 'İşlemci en yüksek durumu (%)';     Sub = $PS; Set = 'bc5038f7-23e0-4960-96da-33abaf5935ec'; Value = $CpuMaxPercent },
        @{ Label = 'İşlemci en düşük durumu (%)';      Sub = $PS; Set = '893dee8e-2bef-41e0-89c6-b55d0929964c'; Value = 5 },
        @{ Label = 'İşlemci enerji tercihi (EPP)';     Sub = $PS; Set = '36687f9e-e3a5-4dbf-b1dc-15eb381c6863'; Value = $EppPercent },
        @{ Label = 'Wi-Fi güç tasarrufu (0=maks. performans)'; Sub = '19cbb8fa-5279-450e-9fac-8a3d5fedd0c1'; Set = '12bbebe6-58d6-4636-95bb-3217ef867c1a'; Value = 0 }
    )
    if (-not $KeepBoost) {
        $items += @{ Label = 'İşlemci turbo/boost (0=kapalı)'; Sub = $PS; Set = 'be337238-0d82-4146-a960-4f3749d470c7'; Value = 0 }
    }
    # Sleepify maksimum tasarruf (işlemci %30 + EPP 100): ek kısıtlamalar
    if ($CpuMaxPercent -le 30 -and $EppPercent -ge 100) {
        $items += @{ Label = 'P-çekirdek en yüksek durumu (%)'; Sub = $PS; Set = 'bc5038f7-23e0-4960-96da-33abaf5935ed'; Value = 30 }
        $items += @{ Label = 'Etkin çekirdek üst sınırı (%)'; Sub = $PS; Set = 'ea062031-0e34-4ff1-9b6d-eb1059334028'; Value = 50 }
        $items += @{ Label = 'Soğutma ilkesi (0=pasif)'; Sub = $PS; Set = '94d3a615-a899-4ac5-ae2b-e4d8f634367f'; Value = 0 }
        $items += @{ Label = 'PCI Express güç tasarrufu (2=maks.)'; Sub = '501a4d13-42af-4429-9fd1-a8218c268e20'; Set = 'ee12f906-d277-404b-b6da-e5fa1a576df5'; Value = 2 }
        $items += @{ Label = 'Ekran parlaklığı (%)'; Sub = '7516b95f-f776-4464-8c53-06167f40cc99'; Set = 'aded5e82-b909-4619-9949-f5d71dac0bcb'; Value = 5 }
    }
    if ((-not $KeepLidAction) -and $caps -and $caps.Lid) {
        $items += @{ Label = 'Kapak kapanınca (0=hiçbir şey yapma)'; Sub = '4f971e89-eebd-4455-a8de-9e59040e7347'; Set = '5ca83367-6e45-459f-a27b-476b1d01c936'; Value = 0 }
    }

    foreach ($it in $items) {
        if (-not (Test-SettingSupported -Scheme $Script:TempScheme -Sub $it.Sub -Setting $it.Set)) {
            Say ('  Atlandı (bu donanım/Windows desteklemiyor): ' + $it.Label) DarkGray
            continue
        }
        $prev = Get-SettingValues -Scheme $active.Guid -Sub $it.Sub -Setting $it.Set
        if (Set-PowerSetting -Scheme $Script:TempScheme -Sub $it.Sub -Setting $it.Set -Value $it.Value) {
            $pv = '?'
            if ($prev) { $pv = "$($prev.AC)" ; if ($prev.AC -ne $prev.DC) { $pv = "$($prev.AC)/$($prev.DC)" } }
            Say ('  {0}: {1} -> {2}' -f $it.Label, $pv, $it.Value) Gray
            $applied += [pscustomobject]@{ Label = $it.Label; PrevAC = $(if ($prev) { $prev.AC } else { $null }); PrevDC = $(if ($prev) { $prev.DC } else { $null }); New = $it.Value }
        }
        else {
            Say ('  Uygulanamadı: ' + $it.Label) Yellow
        }
    }
    $Script:State['Changes'] = $applied
    Save-State

    $r = Invoke-PowerCfg -CmdArgs @('/setactive', $Script:TempScheme)
    if ($r.ExitCode -ne 0) { throw ('Geçici güç planı etkinleştirilemedi: ' + $r.Output) }
    $chk = Get-ActiveSchemeInfo
    if ((-not $chk) -or ($chk.Guid -ne $Script:TempScheme)) { throw 'Güç planı değişikliği doğrulanamadı.' }

    # Otomatik uykuyu engelleyen güç isteği (Away Mode DEĞİL)
    $Script:ReqHandle = [SM3Native]::StartRequest('SLEEP MODE 3.0 - indirmeler ve arka plan uygulamaları çalışmaya devam etsin')
    $rq = Invoke-PowerCfg -CmdArgs @('/requests')
    if ($rq.Output -match 'SLEEP MODE 3\.0') { Say '  Güç isteği doğrulandı (powercfg /requests).' Gray }
    else { Say '  Uyarı: güç isteği powercfg /requests çıktısında görülemedi; ilk gece test etmeni öneririm.' Yellow }

    # Diğer uygulamaları nazikçe kapat (yalnızca kullanıcı seçtiyse) ve sınırla
    foreach ($nm in $closeTargets) {
        foreach ($p in @(Get-Process -Name $nm -ErrorAction SilentlyContinue)) {
            try { [void]$p.CloseMainWindow() } catch { }
        }
        Write-Log "Kapatma isteği gönderildi: $nm"
    }
    if ($closeTargets.Count -gt 0) { Start-Sleep -Seconds 5 }

    if (-not $NoLimit) {
        $limitCount = Update-ProcessLimits
    }
    Save-State

    # ---- [5/5] Etkin ----------------------------------------------------------
    Say ''
    Say '============================================================' Green
    Say '                    SLEEP MODE 3.0 AKTİF' Green
    Say '============================================================' Green
    Say '[5/5] Durum:' White
    Say ('  Ekran:            ' + $(if ($KeepScreenOn) { 'açık kalacak' } else { "$DisplayOffMinutes dk hareketsizlikte kapanır (şimdi de kapatılacak)" })) Gray
    Say ('  İşlemci üst sınır: %' + $CpuMaxPercent + $(if ($KeepBoost) { '' } else { ', turbo kapalı' })) Gray
    Say ('  Sınırlanan işlem: ' + $limitCount + $(if ($NoLimit) { ' (-NoLimit)' } else { ' (Verimlilik Modu + düşük öncelik)' })) Gray
    $prLabels = @($Script:ProtectedNames.Values | Sort-Object -Unique)
    Say ('  Korunan uygulama grupları: ' + $prLabels.Count + ' (indirme uygulamalarına dokunulmaz)') Gray
    $fa = @{ None = 'yok'; Sleep = 'uykuya geç'; Hibernate = 'hazırda beklet'; Shutdown = 'bilgisayarı kapat' }
    Say ('  İndirme bitince:  ' + $fa[$finish] + $(if ($finish -ne 'None') { " (ağ $IdleMinutes dk boşta kalırsa)" } else { '' })) Gray
    Say '  Normal moda dönmek için: bu pencerede CTRL+C veya Restore.cmd' Cyan
    if ($caps -and $caps.Lid -and -not $KeepLidAction) {
        Say '  Kapak kapatma artık uyutmaz: laptopu havalandırması açık bir yerde tut.' Yellow
    }
    Say '  Bu pencereyi kapatma (küçültebilirsin); içine tıklamana gerek yok.' Gray
    Say ''
    if (-not $KeepScreenOn) {
        Say '  Ekran 5 saniye içinde kapanacak...' Gray
        Start-Sleep -Seconds 5
        [SM3Native]::MonitorOff()
    }

    # ---- Bekleme döngüsü -------------------------------------------------------
    function Get-NetBytes {
        $sum = [int64]0
        foreach ($n in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($n.OperationalStatus -ne 'Up') { continue }
            if ($n.NetworkInterfaceType -eq 'Loopback' -or $n.NetworkInterfaceType -eq 'Tunnel') { continue }
            try { $sum += $n.GetIPv4Statistics().BytesReceived } catch { }
        }
        return $sum
    }

    $startTime = Get-Date
    $lastTime = $startTime
    $lastBytes = Get-NetBytes
    $idleSec = 0.0
    $sinceScan = 0
    $sinceLog = 0
    $seenActivity = $false
    $netWarned = $false
    $planWarned = $false
    $activityThreshold = [double]($IdleKBps * 4 * 1024)

    while ($true) {
        Start-Sleep -Seconds $Script:TickSeconds

        if (-not (Test-Path -LiteralPath $Script:StateFile)) {
            Write-Log 'Durum dosyası silinmiş (harici geri yükleme); çıkılıyor.'
            break
        }

        $now = Get-Date
        $dt = [Math]::Max(($now - $lastTime).TotalSeconds, 1)
        $lastTime = $now
        $bytes = Get-NetBytes
        $delta = $bytes - $lastBytes
        $lastBytes = $bytes
        if ($delta -ge 0) {
            $rate = $delta / $dt
            if ($rate -ge $activityThreshold) { $seenActivity = $true }
            if ($rate -lt ($IdleKBps * 1024)) { $idleSec += $dt } else { $idleSec = 0.0 }
        }

        $sinceScan += $dt
        $sinceLog += $dt
        if ($sinceScan -ge $Script:ScanSeconds) {
            $sinceScan = 0
            try { [void](Update-ProcessLimits) } catch { Write-Log ('Tarama hatası: ' + $_.Exception.Message) 'WARN' }

            if (-not [Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable()) {
                if (-not $netWarned) { Write-Log 'UYARI: ağ bağlantısı kesildi.' 'WARN'; $netWarned = $true }
            }
            elseif ($netWarned) { Write-Log 'Ağ bağlantısı geri geldi.'; $netWarned = $false }

            $cur = Get-ActiveSchemeInfo
            if ($cur -and $cur.Guid -ne $Script:TempScheme -and -not $planWarned) {
                Write-Log ('UYARI: etkin güç planı dışarıdan değiştirildi: ' + $cur.Guid) 'WARN'
                $planWarned = $true
            }
        }
        if ($sinceLog -ge 600) {
            $sinceLog = 0
            Write-Log ('Durum: ağ hızı ~{0:N0} KB/sn, boşta {1:N0} dk, sınırlanan işlem {2}' -f ($delta / $dt / 1024), ($idleSec / 60), $Script:Limited.Count)
        }

        if ($finish -ne 'None' -and $seenActivity -and ($now - $startTime).TotalMinutes -ge 5 -and $idleSec -ge ($IdleMinutes * 60)) {
            Write-Log "Ağ $IdleMinutes dk boşta kaldı; indirmeler bitti kabul ediliyor."
            $finishNow = $true
            break
        }
    }
}
catch {
    $Script:ExitCode = 1
    Say ''
    Say ('HATA: ' + $_.Exception.Message) Red
    Say 'Yapılan değişiklikler geri alınıyor...' Yellow
}
finally {
    try { if ($Script:ReqHandle -ne [IntPtr]::Zero) { [SM3Native]::StopRequest($Script:ReqHandle); $Script:ReqHandle = [IntPtr]::Zero } } catch { }
    Say ''
    Say 'Ayarlar geri yükleniyor...' Yellow
    try { Invoke-Restore }
    catch {
        Say ('HATA: geri yükleme sırasında sorun oluştu: ' + $_.Exception.Message) Red
        Say 'Restore.cmd dosyasını yönetici olarak çalıştır; yeniden başlatmada da otomatik denenir.' Red
        $Script:ExitCode = 1
    }
}

if ($finishNow) {
    switch ($finish) {
        'Sleep' { Say 'İndirmeler bitti: uykuya geçiliyor...' Cyan; Start-Sleep -Seconds 5; [void][SM3Native]::Suspend() }
        'Hibernate' { Say 'İndirmeler bitti: hazırda bekletiliyor...' Cyan; Start-Sleep -Seconds 5; & shutdown.exe /h }
        'Shutdown' { Say 'İndirmeler bitti: bilgisayar 60 sn içinde kapanacak. İptal için: shutdown /a' Cyan; & shutdown.exe /s /t 60 /c 'SLEEP MODE 3.0: indirmeler bitti, 60 sn icinde kapanacak. Iptal: shutdown /a' }
    }
}
exit $Script:ExitCode
