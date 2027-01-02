# Sleepify.exe olusturucu: tum uygulamayi TEK bir exe icine gomer.
# Windows'un icindeki C# derleyicisini (csc.exe) kullanir, ek program gerekmez.
$ErrorActionPreference = 'Stop'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$exe = Join-Path $dir 'Sleepify.exe'
$tmp = Join-Path $env:TEMP ('SleepifyBuild_' + [Guid]::NewGuid().ToString('N'))
$code = 0

# Exe'nin icine gomulecek dosyalar
$files = @(
    'Sleepify.ps1', 'SleepifyShared.ps1', 'SleepifyOcr.ps1', 'Sleepify_Server.ps1', 'Sleepify_Bekci.ps1',
    'Engine\Sleep_Mode_3_0.ps1',
    'assets\sleepify.ico',
    'phone\index.html', 'phone\manifest.webmanifest', 'phone\icon-192.png', 'phone\icon-512.png',
    'Restore.cmd', 'Sleepify_Hata_Ayiklama.cmd', 'Telefon_Sunucu_Hata_Ayiklama.cmd',
    'Xbox_Tani.cmd', 'Xbox_Tani.ps1', 'README.md',
    'chrome-eklentisi\manifest.json', 'chrome-eklentisi\background.js'
)

$src = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using System.Management.Automation;
using System.Management.Automation.Runspaces;

// Sleepify.exe: gomulu dosyalari Program Files\Sleepify klasorune acar ve
// arayuzu kendi islemi icinde calistirir. Program Files'a yalnizca yonetici
// yazabildigi icin, yonetici olarak calisan betikler sonradan degistirilemez.
public static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        try
        {
            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Sleepify");
            Extract(dir);
            CopySelf(dir);

            // Acil geri yukleme: Sleepify.exe /restore
            if (args.Length > 0 && args[0].TrimStart('/', '-').ToLowerInvariant() == "restore")
            {
                string engine = Path.Combine(dir, "Engine", "Sleep_Mode_3_0.ps1");
                ProcessStartInfo psi = new ProcessStartInfo("powershell.exe",
                    "-NoLogo -NoProfile -ExecutionPolicy Bypass -File \"" + engine + "\" -Restore");
                psi.UseShellExecute = false;
                using (Process p = Process.Start(psi)) { p.WaitForExit(); return p.ExitCode; }
            }

            // powershell.exe -ExecutionPolicy Bypass ile ayni etki (yalnizca bu islem icin)
            Environment.SetEnvironmentVariable("PSExecutionPolicyPreference", "Bypass");

            using (Runspace rs = RunspaceFactory.CreateRunspace())
            {
                rs.ApartmentState = ApartmentState.STA;
                rs.ThreadOptions = PSThreadOptions.UseCurrentThread;
                rs.Open();
                rs.SessionStateProxy.SetVariable("SleepifyDir", dir);
                using (PowerShell ps = PowerShell.Create())
                {
                    ps.Runspace = rs;
                    ps.AddScript(File.ReadAllText(Path.Combine(dir, "Sleepify.ps1"), Encoding.UTF8));
                    ps.Invoke();
                    if (ps.HadErrors && ps.Streams.Error.Count > 0)
                    {
                        ShowError("Sleepify hata verdi:\n\n" + ps.Streams.Error[0].ToString());
                        return 2;
                    }
                }
            }
        }
        catch (Exception ex)
        {
            ShowError("Sleepify başlatılamadı:\n\n" + ex.Message);
            return 3;
        }
        return 0;
    }

    static void ShowError(string message)
    {
        MessageBox.Show(message, "Sleepify", MessageBoxButtons.OK, MessageBoxIcon.Error);
    }

    static void Extract(string dir)
    {
        Assembly asm = Assembly.GetExecutingAssembly();
        foreach (string name in asm.GetManifestResourceNames())
        {
            if (!name.StartsWith("app/")) continue;
            string target = Path.Combine(dir, name.Substring(4).Replace('/', Path.DirectorySeparatorChar));
            byte[] data;
            using (Stream s = asm.GetManifestResourceStream(name))
            using (MemoryStream ms = new MemoryStream())
            {
                s.CopyTo(ms);
                data = ms.ToArray();
            }
            if (File.Exists(target) && Same(File.ReadAllBytes(target), data)) continue;
            Directory.CreateDirectory(Path.GetDirectoryName(target));
            File.WriteAllBytes(target, data);
        }
    }

    // Kisayol ve otomatik baslatma icin sabit bir kopya
    static void CopySelf(string dir)
    {
        string self = Assembly.GetExecutingAssembly().Location;
        string target = Path.Combine(dir, "Sleepify.exe");
        if (string.Equals(self, target, StringComparison.OrdinalIgnoreCase)) return;
        try { File.Copy(self, target, true); }
        catch (IOException) { }   // kopya su an calisiyorsa dokunma
        catch (UnauthorizedAccessException) { }
    }

    static bool Same(byte[] a, byte[] b)
    {
        if (a.Length != b.Length) return false;
        for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) return false;
        return true;
    }
}
'@

$manifest = @'
<?xml version="1.0" encoding="utf-8"?>
<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v2">
    <security><requestedPrivileges xmlns="urn:schemas-microsoft-com:asm.v3">
      <requestedExecutionLevel level="requireAdministrator" uiAccess="false"/>
    </requestedPrivileges></security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application><supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/></application>
  </compatibility>
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings><dpiAware xmlns="http://schemas.microsoft.com/SMI/2005/WindowsSettings">true</dpiAware></windowsSettings>
  </application>
</assembly>
'@

try {
    foreach ($f in $files) {
        if (-not (Test-Path -LiteralPath (Join-Path $dir $f))) { throw "Eksik dosya: $f (ZIP'i once tamamen bir klasore cikar)" }
    }

    $csc = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (-not (Test-Path -LiteralPath $csc)) { $csc = Join-Path $env:windir 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
    if (-not (Test-Path -LiteralPath $csc)) { throw 'csc.exe bulunamadi (.NET Framework 4 gerekli).' }

    if (Test-Path -LiteralPath $exe) {
        try { Remove-Item -LiteralPath $exe -Force }
        catch { throw 'Eski Sleepify.exe silinemedi. Sleepify aciksa kapatip tekrar dene.' }
    }

    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    $cs  = Join-Path $tmp 'Sleepify.cs'
    $mf  = Join-Path $tmp 'Sleepify.manifest'
    $rsp = Join-Path $tmp 'build.rsp'
    Set-Content -LiteralPath $cs -Value $src -Encoding UTF8
    Set-Content -LiteralPath $mf -Value $manifest -Encoding UTF8

    $lines = @(
        '/nologo', '/target:winexe', '/platform:anycpu', '/optimize+',
        ('/out:"{0}"' -f $exe),
        ('/win32icon:"{0}"' -f (Join-Path $dir 'assets\sleepify.ico')),
        ('/win32manifest:"{0}"' -f $mf),
        '/reference:System.dll',
        '/reference:System.Windows.Forms.dll',
        ('/reference:"{0}"' -f [psobject].Assembly.Location)
    )
    foreach ($f in $files) {
        $lines += ('/resource:"{0}",app/{1}' -f (Join-Path $dir $f), $f.Replace('\', '/'))
    }
    $lines += ('"{0}"' -f $cs)
    Set-Content -LiteralPath $rsp -Value $lines -Encoding UTF8

    & $csc "@$rsp"
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exe)) { throw 'Derleme basarisiz (ustteki hata satirlarina bak).' }

    Write-Host ''
    Write-Host 'TAMAM: Sleepify.exe olusturuldu.' -ForegroundColor Green
    Write-Host $exe
    Write-Host 'Bu dosya tek basina calisir; istedigin yere tasiyabilirsin.'
}
catch {
    Write-Host ''
    Write-Host ('HATA: ' + $_.Exception.Message) -ForegroundColor Red
    $code = 1
}
finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
exit $code
