# Xbox/Store indirmesi Sleepify'da gorunmuyorsa: indirme SURERKEN calistir. Windows'un hangi bilgiyi verdigini toplar.
$out = Join-Path ([Environment]::GetFolderPath('Desktop')) 'sleepify_xbox_tani.txt'
$r = New-Object System.Collections.Generic.List[string]
$r.Add('== Tarih: ' + (Get-Date).ToString('s'))
$r.Add('== Teslimat Iyilestirme (Get-DeliveryOptimizationStatus), ilk 6 kayit')
try { $r.Add((Get-DeliveryOptimizationStatus -ErrorAction Stop | Select-Object -First 6 | Format-List * | Out-String)) } catch { $r.Add('HATA: ' + $_.Exception.Message) }
$r.Add('== XboxGames klasorleri')
foreach ($d in [IO.DriveInfo]::GetDrives()) {
    if ($d.DriveType -eq 'Fixed' -and $d.IsReady) {
        $p = Join-Path $d.Name 'XboxGames'
        if (Test-Path $p) {
            $r.Add($p); $r.Add((Get-ChildItem $p -Directory | Select-Object Name, LastWriteTime | Format-Table -AutoSize | Out-String))
            foreach ($sub in @(Get-ChildItem $p -Directory)) {
                $r.Add('-- Icerik: ' + $sub.FullName)
                try { $r.Add((Get-ChildItem $sub.FullName -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 40 FullName, Length | Format-Table -AutoSize -Wrap | Out-String)) } catch { }
                foreach ($cf in 'Content\MicrosoftGame.config', 'MicrosoftGame.config', 'Content\AppxManifest.xml') {
                    $fp = Join-Path $sub.FullName $cf
                    if (Test-Path $fp) { $r.Add('-- ' + $fp); $r.Add((Get-Content $fp -TotalCount 25 | Out-String)) }
                }
            }
        }
    }
}
$r.Add('== Ilgili surecler')
$r.Add((Get-Process | Where-Object { $_.ProcessName -match 'Xbox|Gaming|Epic|Store' } | Select-Object ProcessName, Id | Format-Table -AutoSize | Out-String))
$r | Set-Content -LiteralPath $out -Encoding UTF8
Start-Process notepad.exe $out
