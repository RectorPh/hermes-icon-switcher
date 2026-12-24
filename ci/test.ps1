# End to end on a clean Windows with the real Hermes MSIX: install, click icons in the real page, look at the taskbar.
$ErrorActionPreference = 'Continue'; $ProgressPreference = 'SilentlyContinue'
$out = "$pwd\out"; New-Item -ItemType Directory -Force $out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$script:fails = 0
function Check($c, $m) { if ($c) { Write-Host "PASS $m" } else { Write-Host "FAIL $m"; $script:fails++ } }
function Shot($n) {
  $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $m = New-Object Drawing.Bitmap $b.Width, $b.Height
  $g = [Drawing.Graphics]::FromImage($m); $g.CopyFromScreen(0, 0, 0, 0, $m.Size); $m.Save("$out\$n.png"); $g.Dispose(); $m.Dispose()
}
function Installer { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File install.ps1 @args 2>&1 | Out-String | Write-Host }
function Cdp { $r = (& node ci\cdp.mjs @args 2>&1 | Out-String).Trim(); Write-Host "cdp $($args -join ' '): $r"; return $r }
$App = "$env:LOCALAPPDATA\HermesIconSwitcher"; $Data = "$env:APPDATA\Hermes\plugin-files\data\icon-switcher"
function State { Get-Content "$App\state.json" -Raw | ConvertFrom-Json }
function Lnk { (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Hermes.lnk')) }
function Hermes-Main { Get-Process 'Hermes*' -ErrorAction SilentlyContinue | Where-Object MainWindowTitle | Select-Object -First 1 }
(New-Object -ComObject Shell.Application).MinimizeAll()

$x = Invoke-RestMethod https://hermes-assets.nousresearch.com/releases/win32/stable/stable.appinstaller
if ($x -isnot [xml]) { $x = [xml]($x.TrimStart([char]0xFEFF)) }
Invoke-WebRequest -UseBasicParsing $x.AppInstaller.MainBundle.Uri -OutFile "$env:TEMP\h.msixbundle"
Add-AppxPackage "$env:TEMP\h.msixbundle"
$pkg = Get-AppxPackage NousResearch.Hermes* | Select-Object -First 1
Write-Host "Hermes package $($pkg.Version)"
$exe = (Get-ChildItem "$($pkg.InstallLocation)\app" -Filter 'Hermes*.exe' | Select-Object -First 1).FullName
Start-Process $exe -ArgumentList '--remote-debugging-port=9222'
foreach ($i in 1..40) { if ((Test-Path "$env:LOCALAPPDATA\hermes") -and (Hermes-Main)) { break }; Start-Sleep 5 }
Start-Sleep 40
Cdp skip | Out-Null
Start-Sleep 3; Shot '1-original'

Installer
Check ($LASTEXITCODE -eq 0) 'installer exit 0'
Check ((State).name -eq 'apollo-sun-mono') 'starts with the default icon'
Check (@(Get-ChildItem $Data -Filter 'lib-*.png').Count -eq 70) 'library has 70 thumbnails'
Check ((Lnk).IconLocation -like '*apollo-sun-mono.ico,0') 'Desktop shortcut icon'
Start-Sleep 12; Shot '2-installed'

$r = Cdp open
Check ($r -match 'tiles=70') 'page shows 70 icons'
if ($r -notmatch 'tiles=70') {
  Get-ChildItem "$env:LOCALAPPDATA\hermes\desktop-plugins" -Recurse | Select-Object -Expand FullName | Write-Host
  Get-ChildItem "$env:LOCALAPPDATA\hermes\logs" -Filter *.log -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "== $($_.Name)"; Get-Content $_.FullName -Tail 40 | Write-Host }
}
Start-Sleep 1; Shot '3-page'
Cdp click zeus | Out-Null; Start-Sleep 3; Shot '4-zeus'
Check ((State).name -eq 'zeus') 'click zeus'
Check ((Lnk).IconLocation -like '*zeus.ico,0') 'shortcut follows'
Cdp upload | Out-Null; Start-Sleep 4; Shot '5-own-image'
Check ((State).name -eq 'my-anh-cua-toi') 'own image, Vietnamese file name'
Cdp button Xo | Out-Null; Start-Sleep 3; Shot '6-deleted'
Check ((State).mode -eq 'default' -and -not (Test-Path "$App\icons\my-anh-cua-toi.ico")) 'deleting the own image goes back to the original'
[IO.File]::WriteAllText("$Data\request.json", '{"id":"t1","action":"use","name":"..\\..\\evil"}'); Start-Sleep 3
Check ((Get-Content "$Data\status.json" -Raw | ConvertFrom-Json).code -eq 'bad-name') 'a path as name is refused'

# A second install keeps the choice, and the icon comes back after Hermes restarts.
Cdp click apollo-lyre | Out-Null; Start-Sleep 3
Installer
Check ((State).name -eq 'apollo-lyre') 're-install keeps the choice'
$w = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object CommandLine -like '*HermesIcon.ps1*')
Check ($w.Count -eq 1) "one watcher ($($w.Count))"
if ($w) {
  $p = Get-Process -Id $w[0].ProcessId; $c0 = $p.TotalProcessorTime.TotalSeconds; Start-Sleep 20; $p.Refresh()
  Write-Host ('watcher: {0:N1}% of one core, {1:N0} MB' -f (($p.TotalProcessorTime.TotalSeconds - $c0) / 20 * 100), ($p.WorkingSet64 / 1MB))
}
$old = (Hermes-Main).Id
& taskkill.exe /PID $old /T /F | Out-Null
Start-Sleep 5
Start-Process explorer.exe "shell:AppsFolder\$((Get-StartApps | Where-Object AppID -like 'NousResearch.Hermes*' | Select-Object -First 1).AppID)"
foreach ($i in 1..40) { $h = Hermes-Main; if ($h -and $h.Id -ne $old) { break }; Start-Sleep 3 }
Start-Sleep 20; Shot '7-restarted'

Installer -Uninstall
Start-Sleep 3; Shot '8-uninstalled'
Check (-not (Test-Path $App) -and -not (Test-Path "$env:LOCALAPPDATA\hermes\desktop-plugins\icon-switcher")) 'uninstall removes everything'
if ($fails) { Write-Host "$fails FAILED"; exit 1 }
Write-Host 'ALL PASS'; exit 0
