# Hermes Icon Switcher (Windows): gives the running Hermes desktop app the icon the user picked.
# Runs hidden from the Startup folder. Hermes ships as a signed MSIX package, so its files cannot be changed;
# this sets the icon on the open windows instead (WM_SETICON + a per-window AppUserModelID, which makes the
# taskbar use the window icon rather than the package icon). It also sets the icon of the Desktop shortcut.
#
#   HermesIcon.ps1            watch (one instance)
#   HermesIcon.ps1 -Stop      give the windows their original icon back and end the watcher
#
# Talks to the "icon-switcher" desktop plugin through its data folder:
#   request.json  plugin -> watcher   {id, action: use|add|delete|reset, name, png}
#   status.json   watcher -> plugin   {ok, code, id, mode, current, at}
#   lib-<name>.png                    thumbnails of the icon library
param([switch]$Stop)
$ErrorActionPreference = 'Stop'

$App = Join-Path $env:LOCALAPPDATA 'HermesIconSwitcher'
$Icons = Join-Path $App 'icons'
$StateFile = Join-Path $App 'state.json'
$LogFile = Join-Path $App 'watcher.log'
$Data = Join-Path $env:APPDATA 'Hermes\plugin-files\data\icon-switcher'
$NamePattern = '^[a-z0-9][a-z0-9-]{0,47}$'
$Aumid = 'Local.HermesIconSwitcher'
$Utf8 = New-Object Text.UTF8Encoding $false

if ($Stop) {
  $ev = $null
  if ([Threading.EventWaitHandle]::TryOpenExisting('Local\HermesIconSwitcherStop', [ref]$ev)) {
    [void]$ev.Set()
    foreach ($i in 1..40) {
      $m = $null
      if (-not [Threading.Mutex]::TryOpenExisting('Local\HermesIconSwitcher', [ref]$m)) { break }
      $m.Dispose(); Start-Sleep -Milliseconds 250
    }
    $ev.Dispose()
  }
  exit 0
}

$created = $false
$Mutex = New-Object Threading.Mutex($true, 'Local\HermesIconSwitcher', [ref]$created)
if (-not $created) { exit 0 }
$StopEvent = New-Object Threading.EventWaitHandle($false, [Threading.EventResetMode]::ManualReset, 'Local\HermesIconSwitcherStop')

Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class HermesIconWin {
  [StructLayout(LayoutKind.Sequential, Pack = 4)] struct PKEY { public Guid fmtid; public uint pid; }
  [StructLayout(LayoutKind.Sequential)] struct PV { public ushort vt; ushort r1, r2, r3; public IntPtr p; IntPtr p2; }
  [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPropertyStore {
    [PreserveSig] int GetCount(out uint c);
    [PreserveSig] int GetAt(uint i, out PKEY k);
    [PreserveSig] int GetValue(ref PKEY k, out PV v);
    [PreserveSig] int SetValue(ref PKEY k, ref PV v);
    [PreserveSig] int Commit();
  }
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("shell32.dll")] static extern int SHGetPropertyStoreForWindow(IntPtr h, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore s);
  [DllImport("shell32.dll")] static extern void SHChangeNotify(int ev, uint flags, IntPtr a, IntPtr b);
  [DllImport("ole32.dll")] static extern int PropVariantClear(ref PV v);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint c);
  [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr h);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, IntPtr l, uint f, uint t, out IntPtr r);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadImage(IntPtr i, string n, uint t, int x, int y, uint f);
  [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr h);
  [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint a, bool b, uint pid);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, uint f, StringBuilder s, ref uint n);

  class Tag { public IntPtr Small0, Big0, Small, Big; public string Ico; public uint Dpi; }
  static readonly IntPtr Busy = new IntPtr(-1);
  static readonly Dictionary<IntPtr, Tag> tags = new Dictionary<IntPtr, Tag>();
  static readonly PKEY idKey = new PKEY { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 };

  static string PathOf(uint pid) {
    IntPtr h = OpenProcess(0x1000, false, pid);
    if (h == IntPtr.Zero) return "";
    var b = new StringBuilder(1024); uint n = 1024;
    bool ok = QueryFullProcessImageName(h, 0, b, ref n);
    CloseHandle(h);
    return ok ? b.ToString() : "";
  }
  // Hermes' own exe: the MSIX package, or a build from source under hermes-agent\apps\desktop.
  static bool IsHermes(string p) {
    string s = p.ToLowerInvariant();
    if (!s.EndsWith(".exe") || !s.Substring(s.LastIndexOf('\\') + 1).StartsWith("hermes")) return false;
    return s.Contains("\\nousresearch.hermes") || s.Contains("\\apps\\desktop\\release\\") || s.Contains("\\programs\\hermes");
  }
  static List<IntPtr> Windows() {
    var l = new List<IntPtr>();
    var known = new Dictionary<uint, bool>();
    EnumWindows(delegate(IntPtr h, IntPtr x) {
      if (!IsWindowVisible(h) || GetWindow(h, 4) != IntPtr.Zero || (GetWindowLong(h, -20) & 0x80) != 0) return true;
      var c = new StringBuilder(64); GetClassName(h, c, 64);
      if (c.ToString() != "Chrome_WidgetWin_1") return true;
      uint pid; GetWindowThreadProcessId(h, out pid);
      bool ok;
      if (!known.TryGetValue(pid, out ok)) { ok = IsHermes(PathOf(pid)); known[pid] = ok; }
      if (ok) l.Add(h);
      return true;
    }, IntPtr.Zero);
    return l;
  }
  static IPropertyStore Store(IntPtr h) {
    Guid g = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"); IPropertyStore s;
    return SHGetPropertyStoreForWindow(h, ref g, out s) == 0 ? s : null;
  }
  static string GetId(IntPtr h) {
    var s = Store(h); if (s == null) return "";
    PKEY k = idKey; PV v; s.GetValue(ref k, out v);
    string t = v.vt == 31 ? Marshal.PtrToStringUni(v.p) : "";
    PropVariantClear(ref v); Marshal.ReleaseComObject(s); return t;
  }
  static void SetId(IntPtr h, string id) {
    var s = Store(h); if (s == null) return;
    PKEY k = idKey; PV v = new PV();
    if (id != null) { v.vt = 31; v.p = Marshal.StringToCoTaskMemUni(id); }
    s.SetValue(ref k, ref v); s.Commit(); PropVariantClear(ref v); Marshal.ReleaseComObject(s);
  }
  static IntPtr GetIcon(IntPtr h, int which) { IntPtr r; return SendMessageTimeout(h, 0x7F, (IntPtr)which, IntPtr.Zero, 2, 500, out r) == IntPtr.Zero ? Busy : r; }
  static void SetIcon(IntPtr h, int which, IntPtr icon) { IntPtr r; SendMessageTimeout(h, 0x80, (IntPtr)which, icon, 2, 500, out r); }

  // Returns how many windows were changed; an unchanged window costs two reads.
  public static int Apply(string ico, string aumid) {
    Forget();
    int n = 0;
    foreach (IntPtr h in Windows()) {
      Tag t; bool known = tags.TryGetValue(h, out t);
      uint dpi = Math.Max(96, GetDpiForWindow(h));
      IntPtr big = GetIcon(h, 1);
      if (big == Busy) continue;   // the app does not answer; next round
      if (known && t.Ico == ico && t.Dpi == dpi && big == t.Big && GetId(h) == aumid) continue;
      IntPtr s = LoadImage(IntPtr.Zero, ico, 1, (int)(16 * dpi / 96), (int)(16 * dpi / 96), 0x10);
      IntPtr b = LoadImage(IntPtr.Zero, ico, 1, (int)(48 * dpi / 96), (int)(48 * dpi / 96), 0x10);
      if (s == IntPtr.Zero || b == IntPtr.Zero) throw new Exception("cannot load " + ico);
      if (!known) {
        t = new Tag { Small0 = GetIcon(h, 0), Big0 = big };
        if (t.Small0 == Busy) t.Small0 = IntPtr.Zero;
        tags[h] = t;
      }
      IntPtr s1 = t.Small, b1 = t.Big;
      SetIcon(h, 0, s); SetIcon(h, 1, b);
      if (GetId(h) != aumid) SetId(h, aumid);
      t.Small = s; t.Big = b; t.Ico = ico; t.Dpi = dpi;
      if (s1 != IntPtr.Zero) DestroyIcon(s1);
      if (b1 != IntPtr.Zero) DestroyIcon(b1);
      n++;
    }
    return n;
  }
  public static void Restore() {
    foreach (var e in tags) {
      if (IsWindow(e.Key)) { SetIcon(e.Key, 0, e.Value.Small0); SetIcon(e.Key, 1, e.Value.Big0); SetId(e.Key, null); }
      DestroyIcon(e.Value.Small); DestroyIcon(e.Value.Big);
    }
    tags.Clear();
  }
  static void Forget() {
    var gone = new List<IntPtr>();
    foreach (var e in tags) if (!IsWindow(e.Key)) gone.Add(e.Key);
    foreach (var h in gone) { DestroyIcon(tags[h].Small); DestroyIcon(tags[h].Big); tags.Remove(h); }
  }
  public static void RefreshShell() { SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero); }
}
'@

function Log([string]$m) {
  try {
    if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 200KB) { Remove-Item -LiteralPath $LogFile -Force }
    [IO.File]::AppendAllText($LogFile, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $m + "`r`n", $Utf8)
  } catch {}
}
function Write-Atomic([string]$path, [string]$text) {
  $tmp = "$path.tmp"
  [IO.File]::WriteAllText($tmp, $text, $Utf8)
  Move-Item -LiteralPath $tmp -Destination $path -Force
}
function Ico-Path([string]$name) { return (Join-Path $Icons "$name.ico") }

# state.json: {mode: custom|default, name, shortcuts: {<lnk path>: <original icon>}}
$State = @{ mode = 'default'; name = ''; shortcuts = @{} }
function Load-State {
  if (-not (Test-Path -LiteralPath $StateFile)) { return }
  try {
    $j = [IO.File]::ReadAllText($StateFile, $Utf8) | ConvertFrom-Json
    if ([string]$j.name -match $NamePattern) { $State.name = [string]$j.name }
    if ($j.mode -eq 'custom' -and $State.name) { $State.mode = 'custom' }
    if ($j.shortcuts) { foreach ($p in $j.shortcuts.PSObject.Properties) { $State.shortcuts[$p.Name] = [string]$p.Value } }
  } catch { Log "state.json unreadable: $($_.Exception.Message)" }
}
function Save-State { Write-Atomic $StateFile ($State | ConvertTo-Json -Depth 4) }

function Write-Status([bool]$ok, [string]$code, [string]$id) {
  $s = [ordered]@{ ok = $ok; code = $code; id = $id; mode = $State.mode; current = $State.name; at = (Get-Date).ToString('o') }
  Write-Atomic (Join-Path $Data 'status.json') ($s | ConvertTo-Json -Compress)
}

# The library holds ICO files made of PNG frames; a thumbnail is one frame, copied without decoding.
function Get-IcoFrame([string]$path, [int]$want) {
  $b = [IO.File]::ReadAllBytes($path)
  $best = $null; $bestSize = 0
  for ($i = 0; $i -lt [BitConverter]::ToUInt16($b, 4); $i++) {
    $o = 6 + 16 * $i
    $w = [int]$b[$o]; if ($w -eq 0) { $w = 256 }
    $len = [BitConverter]::ToInt32($b, $o + 8); $off = [BitConverter]::ToInt32($b, $o + 12)
    if ($b[$off] -ne 0x89) { continue }
    if ($null -eq $best -or [Math]::Abs($w - $want) -lt [Math]::Abs($bestSize - $want)) {
      $best = New-Object byte[] $len; [Array]::Copy($b, $off, $best, 0, $len); $bestSize = $w
    }
  }
  return , $best
}
function Write-Ico([byte[]]$png, [string]$dest) {
  $src = [Drawing.Image]::FromStream((New-Object IO.MemoryStream(, $png)))
  $frames = @()
  try {
    if ($src.Width -gt 2048 -or $src.Height -gt 2048) { throw 'image too large' }
    foreach ($size in 16, 24, 32, 48, 64, 128, 256) {
      $bmp = New-Object Drawing.Bitmap($size, $size, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
      $g = [Drawing.Graphics]::FromImage($bmp)
      $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'; $g.CompositingQuality = 'HighQuality'
      $g.DrawImage($src, 0, 0, $size, $size); $g.Dispose()
      $ms = New-Object IO.MemoryStream
      $bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
      $frames += , @($size, $ms.ToArray())
    }
  } finally { $src.Dispose() }
  $out = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $out
  $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$frames.Count)
  $off = 6 + 16 * $frames.Count
  foreach ($f in $frames) {
    $dim = [byte]($f[0] % 256)
    $w.Write($dim); $w.Write($dim); $w.Write([byte]0); $w.Write([byte]0); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([int]$f[1].Length); $w.Write([int]$off); $off += $f[1].Length
  }
  foreach ($f in $frames) { $w.Write([byte[]]$f[1]) }
  $w.Flush(); [IO.File]::WriteAllBytes($dest, $out.ToArray())
}

function Sync-Library {
  $have = @{}
  foreach ($f in Get-ChildItem -LiteralPath $Icons -Filter *.ico) {
    if ($f.BaseName -notmatch $NamePattern) { continue }
    $have[$f.BaseName] = $true
    $png = Join-Path $Data "lib-$($f.BaseName).png"
    if ((Test-Path -LiteralPath $png) -and (Get-Item -LiteralPath $png).LastWriteTimeUtc -ge $f.LastWriteTimeUtc) { continue }
    try {
      $bytes = Get-IcoFrame $f.FullName 128
      if ($bytes) { [IO.File]::WriteAllBytes($png, $bytes) }
    } catch { Log "thumbnail $($f.Name): $($_.Exception.Message)" }
  }
  foreach ($f in Get-ChildItem -LiteralPath $Data -Filter 'lib-*.png') {
    if (-not $have[$f.BaseName.Substring(4)]) { Remove-Item -LiteralPath $f.FullName -Force }
  }
}

# Hermes shortcuts on the Desktop and (source installs) in the Start menu.
function Update-Shortcuts {
  $sh = New-Object -ComObject WScript.Shell
  $changed = $false
  foreach ($dir in 'Desktop', 'Programs') {
    $p = Join-Path ([Environment]::GetFolderPath($dir)) 'Hermes.lnk'
    if (-not (Test-Path -LiteralPath $p)) { continue }
    try {
      $l = $sh.CreateShortcut($p)
      if ($State.mode -eq 'custom') {
        $want = (Ico-Path $State.name) + ',0'
        if (-not $State.shortcuts.ContainsKey($p)) { $State.shortcuts[$p] = [string]$l.IconLocation }
      } elseif ($State.shortcuts.ContainsKey($p)) { $want = $State.shortcuts[$p] } else { continue }
      if ($l.IconLocation -ne $want) { $l.IconLocation = $want; $l.Save(); $changed = $true }
    } catch { Log "shortcut ${p}: $($_.Exception.Message)" }
  }
  if ($changed) { [HermesIconWin]::RefreshShell() }
}

function Use-Icon([string]$name) {
  $State.mode = 'custom'; $State.name = $name
  Update-Shortcuts; Save-State
  [void][HermesIconWin]::Apply((Ico-Path $name), $Aumid)
}
function Reset-Icon {
  $State.mode = 'default'; $State.name = ''
  Update-Shortcuts; Save-State
  [HermesIconWin]::Restore()
}

function Handle-Request($r) {
  $name = [string]$r.name
  if ($r.action -ne 'reset' -and $name -notmatch $NamePattern) { return 'bad-name' }
  switch ([string]$r.action) {
    'use' {
      if (-not (Test-Path -LiteralPath (Ico-Path $name))) { return 'not-found' }
      Use-Icon $name; return 'used'
    }
    'add' {
      $image = [string]$r.png   # not $data: variable names ignore case, and $Data is the plugin folder
      if (-not $image.StartsWith('data:image/png;base64,')) { return 'bad-image' }
      $base = $name; $i = 2
      while (Test-Path -LiteralPath (Ico-Path $name)) { $name = $base.Substring(0, [Math]::Min($base.Length, 44)) + "-$i"; $i++ }
      try { Write-Ico ([Convert]::FromBase64String($image.Substring(22))) (Ico-Path $name) } catch { Log "add: $($_.Exception.Message)"; return 'bad-image' }
      Sync-Library; Use-Icon $name; return 'used'
    }
    'delete' {
      if (-not $name.StartsWith('my-')) { return 'not-yours' }
      if ($State.mode -eq 'custom' -and $State.name -eq $name) { Reset-Icon }
      $f = Ico-Path $name
      if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force }
      Sync-Library; return 'deleted'
    }
    'reset' { Reset-Icon; return 'reset' }
  }
  return 'bad-action'
}

try {
  New-Item -ItemType Directory -Force -Path $Icons, $Data | Out-Null
  Load-State
  if ($State.mode -eq 'custom' -and -not (Test-Path -LiteralPath (Ico-Path $State.name))) { $State.mode = 'default'; $State.name = '' }
  Sync-Library; Update-Shortcuts; Save-State
  Write-Status $true 'started' ''
  Log "started: $($State.mode) $($State.name)"
  $request = Join-Path $Data 'request.json'
  $bad = 0; $lastError = ''
  while (-not $StopEvent.WaitOne(700)) {
    try {
      if (Test-Path -LiteralPath $request) {
        $r = $null
        try { $r = [IO.File]::ReadAllText($request, $Utf8) | ConvertFrom-Json } catch {}
        if ($r -and $r.action) {
          $bad = 0
          Remove-Item -LiteralPath $request -Force
          try { $code = Handle-Request $r } catch { Log "request: $($_.Exception.Message)"; $code = 'failed' }
          Write-Status ($code -in 'used', 'deleted', 'reset') $code ([string]$r.id)
          Log "$($r.action) $($r.name) -> $code"
        } elseif (++$bad -gt 8) { $bad = 0; Remove-Item -LiteralPath $request -Force }   # unreadable for 5 s: drop it
      }
      if ($State.mode -eq 'custom') { [void][HermesIconWin]::Apply((Ico-Path $State.name), $Aumid) }
      $lastError = ''
    } catch {
      if ($_.Exception.Message -ne $lastError) { $lastError = $_.Exception.Message; Log "loop: $lastError" }
    }
  }
  Log 'stopped'
} finally {
  # The icon handles belong to this process: hand the windows their own icons back before it ends.
  try { [HermesIconWin]::Restore() } catch {}
  $StopEvent.Dispose(); $Mutex.ReleaseMutex(); $Mutex.Dispose()
}
