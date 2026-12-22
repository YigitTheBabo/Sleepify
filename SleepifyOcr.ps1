# Sleepify OCR takibi (arayüz ve telefon sunucusu kullanır). Görüntüler yalnızca bellekte tutulur.
$Script:OcrReady = $false
$Script:OcrError = ''

function Initialize-SleepifyOcr {
    if ($Script:OcrReady) { return $true }
    try {
        Add-Type -AssemblyName System.Drawing
        Add-Type -AssemblyName System.Runtime.WindowsRuntime
        if (-not ('SlpOcrWin' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class SlpOcrWin
{
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr p);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextLength(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    public static List<IntPtr> Windows()
    {
        List<IntPtr> list = new List<IntPtr>();
        EnumWindows(delegate (IntPtr h, IntPtr p) { if (IsWindowVisible(h) && GetWindowTextLength(h) > 0) list.Add(h); return true; }, IntPtr.Zero);
        return list;
    }
    public static string Title(IntPtr h) { StringBuilder s = new StringBuilder(GetWindowTextLength(h) + 1); GetWindowText(h, s, s.Capacity); return s.ToString(); }
    public static RECT Rect(IntPtr h) { RECT r; GetWindowRect(h, out r); return r; }
    public static int Pid(IntPtr h) { uint p; GetWindowThreadProcessId(h, out p); return (int)p; }
}
'@
        }
        [void][SlpOcrWin]::SetProcessDPIAware()
        [void][Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
        [void][Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType = WindowsRuntime]
        [void][Windows.Graphics.Imaging.SoftwareBitmap, Windows.Foundation, ContentType = WindowsRuntime]
        [void][Windows.Media.Ocr.OcrResult, Windows.Foundation, ContentType = WindowsRuntime]
        $Script:OcrAsTask = [System.WindowsRuntimeSystemExtensions].GetMethods() |
            Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } |
            Select-Object -First 1
        $Script:OcrEngine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
        if ($null -eq $Script:OcrEngine) { $Script:OcrError = 'Windows OCR dil bileşeni bulunamadı.'; return $false }
        $Script:OcrReady = $true
        return $true
    }
    catch { $Script:OcrError = $_.Exception.Message; return $false }
}

function Get-OcrWindows {
    foreach ($h in [SlpOcrWin]::Windows()) {
        if ([SlpOcrWin]::IsIconic($h)) { $small = $true } else { $small = $false }
        $r = [SlpOcrWin]::Rect($h)
        if (-not $small -and (($r.Right - $r.Left) -lt 200 -or ($r.Bottom - $r.Top) -lt 150)) { continue }
        $pn = ''
        try { $pn = (Get-Process -Id ([SlpOcrWin]::Pid($h)) -ErrorAction Stop).ProcessName } catch { continue }
        $t = [SlpOcrWin]::Title($h)
        if ($pn -in 'explorer', 'TextInputHost', 'NVIDIA Overlay' -and $t -in 'Program Manager', 'Windows Giriş Deneyimi') { continue }
        if ($t -eq 'Sleepify' -or $t -like 'NVIDIA GeForce Overlay*') { continue }
        [pscustomobject]@{ Handle = $h; Process = $pn; Title = $t; Minimized = $small; Area = ($r.Right - $r.Left) * ($r.Bottom - $r.Top) }
    }
}

function Find-OcrWindow($cfg) {
    $all = @(Get-OcrWindows | Where-Object { $_.Process -eq $cfg.Process })
    $same = @($all | Where-Object { $_.Title -eq $cfg.Title })
    if ($same.Count -gt 0) { $all = $same }
    return ($all | Sort-Object Minimized, @{ Expression = 'Area'; Descending = $true } | Select-Object -First 1)
}

function Get-OcrWindowBitmap($handle) {
    $r = [SlpOcrWin]::Rect($handle)
    $bmp = New-Object System.Drawing.Bitmap -ArgumentList ($r.Right - $r.Left), ($r.Bottom - $r.Top)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $dc = $g.GetHdc()
        try { $ok = [SlpOcrWin]::PrintWindow($handle, $dc, [uint32]2) } finally { $g.ReleaseHdc($dc) }
    }
    finally { $g.Dispose() }
    if (-not $ok) { $bmp.Dispose(); throw 'Pencere görüntüsü alınamadı.' }
    return $bmp
}

# Alan, pencere boyutuna oranla (0..1) saklanır
function Get-OcrCrop($bmp, $cfg) {
    $x = [int]($bmp.Width * [double]$cfg.X); $y = [int]($bmp.Height * [double]$cfg.Y)
    $w = [Math]::Max(8, [int]($bmp.Width * [double]$cfg.W)); $h = [Math]::Max(8, [int]($bmp.Height * [double]$cfg.H))
    $w = [Math]::Min($w, $bmp.Width - $x); $h = [Math]::Min($h, $bmp.Height - $y)
    return $bmp.Clone((New-Object System.Drawing.Rectangle -ArgumentList $x, $y, $w, $h), $bmp.PixelFormat)
}

function Wait-OcrTask($op, [type]$type) {
    $t = $Script:OcrAsTask.MakeGenericMethod($type).Invoke($null, @($op))
    if (-not $t.Wait(8000)) { throw 'OCR zaman aşımı.' }
    return $t.Result
}

function Read-OcrText($src) {
    $max = [double][Windows.Media.Ocr.OcrEngine]::MaxImageDimension
    $scale = [Math]::Min(3.0, $max / [Math]::Max($src.Width, $src.Height))
    $pad = 20
    $nw = [int]($src.Width * $scale); $nh = [int]($src.Height * $scale)
    if ([Math]::Max($nw, $nh) + 2 * $pad -gt $max) { $pad = 0 }
    $big = New-Object System.Drawing.Bitmap -ArgumentList ($nw + 2 * $pad), ([Math]::Max(40, $nh + 2 * $pad))
    $ms = New-Object System.IO.MemoryStream
    try {
        $g = [System.Drawing.Graphics]::FromImage($big)
        $g.Clear($src.GetPixel(0, 0))
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($src, $pad, $pad, $nw, $nh)
        $g.Dispose()
        $big.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $ms.Position = 0
        $ras = [System.IO.WindowsRuntimeStreamExtensions]::AsRandomAccessStream($ms)
        $dec = Wait-OcrTask ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($ras)) ([Windows.Graphics.Imaging.BitmapDecoder])
        $sb = Wait-OcrTask ($dec.GetSoftwareBitmapAsync([Windows.Graphics.Imaging.BitmapPixelFormat]::Bgra8, [Windows.Graphics.Imaging.BitmapAlphaMode]::Premultiplied)) ([Windows.Graphics.Imaging.SoftwareBitmap])
        try { $res = Wait-OcrTask ($Script:OcrEngine.RecognizeAsync($sb)) ([Windows.Media.Ocr.OcrResult]) } finally { $sb.Dispose() }
        return [string]$res.Text
    }
    finally { $big.Dispose(); $ms.Dispose() }
}

# Yalnızca % işaretli, 0..100 arası tek bir değer kabul edilir
function Get-OcrPercent([string]$text) {
    $vals = @()
    foreach ($m in [regex]::Matches($text, '%\s?(\d{1,3}(?:[.,]\d+)?)(?!\d)|(?<![\d.,%])(\d{1,3}(?:[.,]\d+)?)\s?%')) {
        $s = $m.Groups[1].Value; if (-not $s) { $s = $m.Groups[2].Value }
        $v = [double]::Parse($s.Replace(',', '.'), [Globalization.CultureInfo]::InvariantCulture)
        if ($v -le 100) { $vals += [int][Math]::Floor($v) }
    }
    $u = @($vals | Sort-Object -Unique)
    if ($u.Count -eq 1) { return @{ ok = $true; value = $u[0]; reason = '' } }
    if ($u.Count -gt 1) { return @{ ok = $false; value = $null; reason = 'Alanda birden fazla farklı yüzde var; alanı daralt.' } }
    return @{ ok = $false; value = $null; reason = 'Alanda geçerli bir yüzde okunamadı.' }
}

# Tek okuma: pencereyi bul, seçili alanı kes, oku, görüntüleri hemen bırak
function Read-OcrOnce($cfg) {
    if (-not (Initialize-SleepifyOcr)) { return @{ ok = $false; value = $null; reason = 'OCR çalışmıyor: ' + $Script:OcrError } }
    $win = Find-OcrWindow $cfg
    if (-not $win) { return @{ ok = $false; value = $null; reason = 'Seçilen pencere bulunamadı (uygulama kapalı olabilir).' } }
    if ($win.Minimized) { return @{ ok = $false; value = $null; reason = 'Seçilen pencere simge durumunda; okumak için pencereyi aç.' } }
    $full = $null; $crop = $null
    try {
        $full = Get-OcrWindowBitmap $win.Handle
        $crop = Get-OcrCrop $full $cfg
        return (Get-OcrPercent (Read-OcrText $crop))
    }
    catch { return @{ ok = $false; value = $null; reason = 'OCR hatası: ' + $_.Exception.Message } }
    finally { if ($crop) { $crop.Dispose() }; if ($full) { $full.Dispose() } }
}

function Get-OcrConfig {
    $f = Join-Path (Get-SleepifyData) 'ocr.json'
    try {
        if (Test-Path -LiteralPath $f) {
            $j = Get-Content -Raw -LiteralPath $f -Encoding UTF8 | ConvertFrom-Json
            if ($j.Process -and [double]$j.W -gt 0 -and [double]$j.H -gt 0) { return $j }
        }
    }
    catch { }
    return $null
}
function Save-OcrConfig($cfg) {
    ($cfg | ConvertTo-Json) | Set-Content -LiteralPath (Join-Path (Get-SleepifyData) 'ocr.json') -Encoding UTF8
}
