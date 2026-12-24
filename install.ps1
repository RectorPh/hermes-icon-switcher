# Install Hermes Icon Switcher on Windows: change the icon of the Hermes desktop app from inside Hermes.
# No admin rights. Safe to re-run (updates the files, keeps the icon in use and your own icons).
#
#   powershell -ExecutionPolicy Bypass -File install.ps1                    # install, start with apollo-sun-mono
#   powershell -ExecutionPolicy Bypass -File install.ps1 -Icon zeus-storm   # start with another icon
#   powershell -ExecutionPolicy Bypass -File install.ps1 -NoShortcut        # do not create a Desktop shortcut
#   powershell -ExecutionPolicy Bypass -File install.ps1 -List | -Uninstall
param([string]$Icon = '', [switch]$NoShortcut, [switch]$List, [switch]$Uninstall)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$App = Join-Path $env:LOCALAPPDATA 'HermesIconSwitcher'
$Icons = Join-Path $App 'icons'
$StateFile = Join-Path $App 'state.json'
$HermesHome = if ($env:HERMES_HOME) { $env:HERMES_HOME } else { Join-Path $env:LOCALAPPDATA 'hermes' }
$PluginDir = Join-Path $HermesHome 'desktop-plugins\icon-switcher'
$Data = Join-Path $env:APPDATA 'Hermes\plugin-files\data\icon-switcher'
$Startup = Join-Path ([Environment]::GetFolderPath('Startup')) 'Hermes Icon Switcher.lnk'
$Desktop = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Hermes.lnk'
$PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$WScript = Join-Path $env:SystemRoot 'System32\wscript.exe'
$Utf8 = New-Object Text.UTF8Encoding $false
$Shell = New-Object -ComObject WScript.Shell

function Stop-Watcher {
  $s = Join-Path $App 'HermesIcon.ps1'
  if (Test-Path -LiteralPath $s) { & $PowerShell -NoProfile -ExecutionPolicy Bypass -File $s -Stop }
}

if ($Uninstall) {
  Stop-Watcher
  if (Test-Path -LiteralPath $StateFile) {
    $j = [IO.File]::ReadAllText($StateFile, $Utf8) | ConvertFrom-Json
    if ($j.shortcuts) {
      foreach ($p in $j.shortcuts.PSObject.Properties) {
        if (Test-Path -LiteralPath $p.Name) { $l = $Shell.CreateShortcut($p.Name); $l.IconLocation = [string]$p.Value; $l.Save() }
      }
    }
  }
  if ((Test-Path -LiteralPath $Desktop) -and $Shell.CreateShortcut($Desktop).Description -eq 'Hermes (Icon Switcher)') { Remove-Item -LiteralPath $Desktop -Force }
  foreach ($p in $Startup, $PluginDir, $Data, $App) {
    if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force; Write-Output "removed $p" }
  }
  Write-Output 'Done. Hermes has its original icon again.'
  return
}

$Tmp = Join-Path ([IO.Path]::GetTempPath()) ('hermes-icon-switcher-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $Tmp | Out-Null
function Get-Repo([string]$name) {
  Invoke-WebRequest -UseBasicParsing "https://github.com/RectorPh/$name/archive/refs/heads/main.zip" -OutFile (Join-Path $Tmp "$name.zip")
  Expand-Archive -LiteralPath (Join-Path $Tmp "$name.zip") -DestinationPath $Tmp -Force
  return (Join-Path $Tmp "$name-main")
}
try {
  if (-not $List -and -not (Test-Path -LiteralPath $HermesHome -PathType Container)) {
    throw "Hermes home not found: $HermesHome (install and open Hermes first, or set HERMES_HOME)."
  }
  Write-Output 'Downloading the icon library ...'
  $pack = Join-Path (Get-Repo 'hermes-god-icons') 'ico'
  if ($List) { Get-ChildItem -LiteralPath $pack -Filter *.ico | ForEach-Object { $_.BaseName }; return }
  if ($Icon -and -not (Test-Path -LiteralPath (Join-Path $pack "$Icon.ico")) -and -not (Test-Path -LiteralPath (Join-Path $Icons "$Icon.ico"))) {
    throw "Unknown icon '$Icon'. List the names with -List."
  }
  $src = $PSScriptRoot
  if (-not $src -or -not (Test-Path -LiteralPath (Join-Path $src 'HermesIcon.ps1'))) { $src = Get-Repo 'hermes-icon-switcher' }

  Stop-Watcher
  New-Item -ItemType Directory -Force -Path $Icons, $PluginDir | Out-Null
  Copy-Item -Path (Join-Path $pack '*.ico') -Destination $Icons -Force
  Copy-Item -LiteralPath (Join-Path $src 'HermesIcon.ps1') -Destination $App -Force
  Copy-Item -LiteralPath (Join-Path $src 'desktop-plugins\icon-switcher\plugin.js') -Destination $PluginDir -Force
  Write-Output "icons   $(@(Get-ChildItem -LiteralPath $Icons -Filter *.ico).Count)"
  Write-Output 'plugin  icon-switcher'

  # First install: start with the default icon. Later runs keep the choice unless -Icon is given.
  $state = [ordered]@{ mode = 'default'; name = ''; shortcuts = @{} }
  if (Test-Path -LiteralPath $StateFile) {
    $j = [IO.File]::ReadAllText($StateFile, $Utf8) | ConvertFrom-Json
    $state.mode = $j.mode; $state.name = $j.name
    if ($j.shortcuts) { $state.shortcuts = $j.shortcuts }
  } elseif (-not $Icon) { $Icon = 'apollo-sun-mono' }
  if ($Icon) { $state.mode = 'custom'; $state.name = $Icon }
  [IO.File]::WriteAllText($StateFile, ($state | ConvertTo-Json -Depth 4), $Utf8)

  if (-not $NoShortcut -and -not (Test-Path -LiteralPath $Desktop)) {
    $id = (Get-StartApps | Where-Object { $_.AppID -like 'NousResearch.Hermes*' } | Select-Object -First 1).AppID
    if ($id) {
      $l = $Shell.CreateShortcut($Desktop)
      $l.TargetPath = Join-Path $env:WINDIR 'explorer.exe'
      $l.Arguments = "shell:AppsFolder\$id"
      $l.Description = 'Hermes (Icon Switcher)'
      $l.Save()
      Write-Output 'shortcut Desktop\Hermes'
    } else { Write-Output 'shortcut skipped: no Hermes app in the Start menu' }
  }

  # A .vbs starter keeps the console window from flashing at sign-in.
  $vbs = Join-Path $App 'HermesIcon.vbs'
  $code = @'
dir = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & dir & "\HermesIcon.ps1""", 0, False
'@
  [IO.File]::WriteAllText($vbs, $code, [Text.Encoding]::ASCII)
  $l = $Shell.CreateShortcut($Startup)
  $l.TargetPath = $WScript; $l.Arguments = '"' + $vbs + '"'; $l.Description = 'Hermes Icon Switcher'; $l.Save()
  $status = Join-Path $Data 'status.json'
  if (Test-Path -LiteralPath $status) { Remove-Item -LiteralPath $status -Force }
  Start-Process -FilePath $WScript -ArgumentList ('"' + $vbs + '"')
  foreach ($i in 1..80) { if (Test-Path -LiteralPath $status) { break }; Start-Sleep -Milliseconds 500 }
  if (-not (Test-Path -LiteralPath $status)) { throw "The background watcher did not start. Log: $App\watcher.log" }
  Write-Output "watcher running, icon: $($state.mode) $($state.name)"
  Write-Output ''
  Write-Output 'Done. The taskbar icon of an open Hermes window changes within a second or two.'
  Write-Output 'Pick another one in Hermes: Ctrl+K -> type "icon".'
} finally { Remove-Item -LiteralPath $Tmp -Recurse -Force -ErrorAction SilentlyContinue }
