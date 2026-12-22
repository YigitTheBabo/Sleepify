# Sleepify.exe oluşturucu: Windows'un içindeki derleyiciyi kullanır, ek program gerekmez.
$ErrorActionPreference = 'Stop'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ico = Join-Path $dir 'assets\sleepify.ico'
$exe = Join-Path $dir 'Sleepify.exe'
$mf  = Join-Path $env:TEMP 'Sleepify.manifest'

try {
    if (-not (Test-Path -LiteralPath (Join-Path $dir 'Sleepify.ps1'))) { throw 'Sleepify.ps1 bulunamadı. Bu dosyayı Sleepify klasöründe çalıştır.' }
    if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe -Force }

    @'
<?xml version="1.0" encoding="utf-8"?>
<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v2">
    <security><requestedPrivileges xmlns="urn:schemas-microsoft-com:asm.v3">
      <requestedExecutionLevel level="requireAdministrator" uiAccess="false"/>
    </requestedPrivileges></security>
  </trustInfo>
</assembly>
'@ | Set-Content -LiteralPath $mf -Encoding UTF8

    $src = @'
using System;
using System.IO;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using System.Management.Automation;
using System.Management.Automation.Runspaces;

// Sleepify.exe: Sleepify.ps1 arayüzünü kendi işlemi içinde çalıştırır.
// Böylece görev çubuğunda PowerShell değil Sleepify simgesi görünür.
public static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        string script = Path.Combine(dir, "Sleepify.ps1");
        if (!File.Exists(script))
        {
            MessageBox.Show("Sleepify.ps1 bulunamadı:\n" + script + "\n\nSleepify.exe dosyasını klasörden ayırma.", "Sleepify", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        try
        {
            using (Runspace rs = RunspaceFactory.CreateRunspace())
            {
                rs.ApartmentState = ApartmentState.STA;
                rs.ThreadOptions = PSThreadOptions.UseCurrentThread;
                rs.Open();
                rs.SessionStateProxy.SetVariable("SleepifyDir", dir.TrimEnd('\\'));
                using (PowerShell ps = PowerShell.Create())
                {
                    ps.Runspace = rs;
                    ps.AddScript(File.ReadAllText(script, Encoding.UTF8));
                    ps.Invoke();
                    if (ps.HadErrors && ps.Streams.Error.Count > 0)
                    {
                        MessageBox.Show("Sleepify hata verdi:\n\n" + ps.Streams.Error[0].ToString(), "Sleepify", MessageBoxButtons.OK, MessageBoxIcon.Error);
                        return 2;
                    }
                }
            }
        }
        catch (Exception ex)
        {
            MessageBox.Show("Sleepify başlatılamadı:\n\n" + ex.Message, "Sleepify", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 3;
        }
        return 0;
    }
}
'@

    Add-Type -AssemblyName System.Windows.Forms
    $cp = New-Object System.CodeDom.Compiler.CompilerParameters
    $cp.GenerateExecutable = $true
    $cp.OutputAssembly = $exe
    $cp.CompilerOptions = '/target:winexe /win32icon:"{0}" /win32manifest:"{1}"' -f $ico, $mf
    [void]$cp.ReferencedAssemblies.Add('System.dll')
    [void]$cp.ReferencedAssemblies.Add([System.Linq.Enumerable].Assembly.Location)   # System.Core.dll
    [void]$cp.ReferencedAssemblies.Add([psobject].Assembly.Location)
    [void]$cp.ReferencedAssemblies.Add([System.Windows.Forms.Form].Assembly.Location)
    $res = (New-Object Microsoft.CSharp.CSharpCodeProvider).CompileAssemblyFromSource($cp, $src)
    if ($res.Errors.HasErrors) { throw (($res.Errors | ForEach-Object { $_.ToString() }) -join "`n") }

    if (-not (Test-Path -LiteralPath $exe)) { throw 'Sleepify.exe oluşturulamadı.' }
    Write-Host ''
    Write-Host 'TAMAM: Sleepify.exe oluşturuldu.' -ForegroundColor Green
    Write-Host $exe
    Write-Host 'Artık Sleepify.exe dosyasına çift tıklayarak açabilirsin (klasörden ayırma).'
}
catch {
    Write-Host ''
    Write-Host ('HATA: ' + $_.Exception.Message) -ForegroundColor Red
}
