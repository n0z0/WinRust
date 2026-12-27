# Folder windows during an update, on a throwaway machine: two windows, one with two tabs, are there again afterwards.
param([string]$Part)
$ErrorActionPreference = 'Stop'
$script:bad = @(); $script:seen = @(); $script:good = 0
trap { Write-Host "::error title=windows::$_ (line $($_.InvocationInfo.ScriptLineNumber))%0A$($bad -join '%0A')%0A$($seen -join '%0A')"; exit 1 }
Add-Type @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class E {
  delegate bool Each(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each f, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static string Title(IntPtr h) { var s = new StringBuilder(400); GetWindowText(h, s, 400); return s.ToString(); }
  public static int Owner(IntPtr h) { uint p; GetWindowThreadProcessId(h, out p); return (int)p; }
  public static IntPtr[] All(string cls) { var v = new List<IntPtr>(); EnumWindows((h, l) => { var s = new StringBuilder(80); GetClassName(h, s, 80); if (IsWindowVisible(h) && (cls == "" || s.ToString() == cls)) v.Add(h); return true; }, IntPtr.Zero); return v.ToArray(); }
}
'@
$new = "$PSScriptRoot\..\plugin-launcher.exe"
$own = "$env:APPDATA\rust-explorer"; $kept = "$own\kept-tabs"
$a, $b, $c = 'C:\satu', 'C:\dua', 'C:\tiga'
New-Item -ItemType Directory $a, $b, $c, $own -Force | Out-Null
Set-Content "$own\single-window" 1
function Until($s, $what) { $t = [Diagnostics.Stopwatch]::StartNew(); while (-not (& $what) -and $t.Elapsed.TotalSeconds -lt $s) { Start-Sleep -Milliseconds 200 }; [bool](& $what) }
function Titles { (@([E]::All('RustExplorer') | ForEach-Object { [E]::Title($_) }) | Sort-Object) -join ' | ' }
function Screen { (@([E]::All('') | ForEach-Object { [E]::Title($_) } | Where-Object { $_ }) | Select-Object -First 12) -join ' | ' }
function Pids { (@([E]::All('RustExplorer') | ForEach-Object { [E]::Owner($_) }) | Sort-Object) -join ',' }
function Check($ok, $what) { if ($ok) { $script:good++; $script:seen += "ok $what"; Write-Host "ok   $what" } else { $script:bad += $what; Write-Host "FAIL $what" } }
function Launcher { $o = "$env:TEMP\out.txt"; $p = Start-Process $new $args -PassThru -NoNewWindow -RedirectStandardOutput $o; $null = $p.Handle
    # not -Wait: that waits for the programs it opens, too
    if (-not $p.WaitForExit(240000)) { Stop-Process $p -Force; throw "$args does not end; there is: $(Screen)" }
    $script:said = "exit $($p.ExitCode): $((Get-Content $o -Raw))"; Write-Host "$args -> $said"; $p.ExitCode }
# what each window has open, by the list it writes itself
function Tabs {
    if (Test-Path $kept) { Remove-Item $kept -Recurse -Force }
    foreach ($h in [E]::All('RustExplorer')) { $null = [E]::SendMessage($h, 0x16, [IntPtr]1, [IntPtr]1) }
    $v = @(Get-ChildItem $kept -Filter *.txt -ErrorAction SilentlyContinue | ForEach-Object { (Get-Content $_.FullName -Encoding UTF8) -join ',' }) | Sort-Object
    if (Test-Path $kept) { Remove-Item $kept -Recurse -Force }
    $v -join ' / '
}
function Scenario($name, $exe, $what) {
    Get-Process rust-explorer, rs-files -ErrorAction SilentlyContinue | Where-Object MainWindowTitle | Stop-Process -Force; Start-Sleep 1
    Start-Process $exe $a; if (-not (Until 30 { (Titles) -eq $a })) { Check $false "$name`: no window; there is: $(Screen)"; return }
    Start-Process $exe $b; $null = Until 15 { (Titles) -eq $b }
    Start-Process $exe "--new-window $c"; $null = Until 15 { [E]::All('RustExplorer').Count -eq 2 }; Start-Sleep 2
    $before, $old = (Tabs), (Pids)
    Check ($before -eq "*$c / $a,*$b" -or $before -eq " $a,*$b / *$c") "$name`: open before: $before"
    & $what
    $null = Until 30 { [E]::All('RustExplorer').Count -ge 2 -and (Pids) -ne $old }; Start-Sleep 4
    $left = Test-Path $kept; $after = Tabs
    Check ($after -eq $before) "$name`: open after: $after"
    Check (-not (@((Pids) -split ',') | Where-Object { ($old -split ',') -contains $_ })) "$name`: new programs, $old before, $(Pids) after"
    Check (-not $left) "$name`: no list is left"
}
function Touch($exe) { Start-Sleep 2; $f = "$exe.copy"; Copy-Item $exe $f; Move-Item $exe "$exe.old" -Force; Move-Item $f $exe; (Get-Item $exe).LastWriteTime = Get-Date }

if ($Part -eq 'app') {
    if ((Launcher install rust-explorer-app --yes) -ne 0) { throw $said }
    $app = "$env:ProgramFiles\winrust-files\rs-files.exe"
    Scenario 'file manager, update' $app { if ((Launcher update rust-explorer-app --yes) -ne 0) { throw $said } }
    Scenario 'file manager, restart' $app { Touch $app; if ((Launcher autoupdate restart all) -ne 0) { throw $said } }
} else {
    if ((Launcher install topbar rust-explorer --yes) -ne 0) { throw $said }
    Start-Sleep 8
    $shell = "$env:ProgramFiles\rust-explorer\rust-explorer.exe"
    Scenario 'shell, update' $shell { if ((Launcher update rust-explorer --yes) -ne 0) { throw $said } }
    Scenario 'shell, restart' $shell { Touch $shell; if ((Launcher autoupdate restart all) -ne 0) { throw $said } }
}
Write-Host "::notice title=what was seen ($Part)::$($seen -join '%0A')"
Write-Host "::notice title=windows::$good checks ok, $($bad.Count) not"
if ($bad) { Write-Host "::error title=windows::$($bad -join '%0A')"; exit 1 }
