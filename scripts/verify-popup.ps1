# Verification for the dsh-ping popup host (Windows PowerShell 5.1).
# Starts popup.ps1 muted, sends three project reminders, checks the stack
# geometry, proves WM_CLOSE is ignored, and checks that a duplicate project
# while a toast is visible is suppressed. Closes the middle toast through UI
# Automation and checks that the toast above it slides down into the gap.
# Adds a fourth project: it must be queued (never a fourth visible toast);
# duplicates for visible and queued projects must be dropped. A dismiss action
# drops a queued toast before it is shown, and closing a visible toast promotes
# the next queued one. Clicking 查看 emits an open request on stdout, closes
# that toast and lets the remaining one reflow. After a project's toast is
# dismissed, that project may notify again; a dismiss action then closes that
# visible toast and reflows the rest. Finally closes everything and checks
# that the host exits after stdin ends.
$ErrorActionPreference = 'Stop'
$rootDir = Split-Path $PSScriptRoot -Parent
$popupScript = Join-Path $rootDir 'popup.ps1'
$chime = Join-Path $rootDir 'assets\chime.wav'
# A is sent first -> ends on top
$entries = @(
  [ordered]@{ title = '验证弹窗 A'; id = 'session-A'; project = 'proj-a' },
  [ordered]@{ title = '验证弹窗 B'; id = 'session-B'; project = 'proj-b' },
  [ordered]@{ title = '验证弹窗 C'; id = 'session-C'; project = 'proj-c' }
)
$titles = @($entries | ForEach-Object { $_.title })
$duplicateA = [ordered]@{ title = '验证弹窗 A2'; id = 'session-A2'; project = 'proj-a' }
$dEntry = [ordered]@{ title = '验证弹窗 D'; id = 'session-D'; project = 'proj-d' }
$eEntry = [ordered]@{ title = '验证弹窗 E'; id = 'session-E'; project = 'proj-e' }
$fEntry = [ordered]@{ title = '验证弹窗 F'; id = 'session-F'; project = 'proj-f' }
$duplicateD = [ordered]@{ title = '验证弹窗 D2'; id = 'session-D2'; project = 'proj-d' }
$duplicateE = [ordered]@{ title = '验证弹窗 E2'; id = 'session-E2'; project = 'proj-e' }

Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class PingWin {
  public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int max);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
  [DllImport("user32.dll", EntryPoint="SystemParametersInfo", SetLastError=true)] public static extern bool GetWorkArea(uint action, uint param, out RECT rect, uint winIni);
  [DllImport("user32.dll", EntryPoint="SystemParametersInfo", SetLastError=true)] public static extern bool SetWorkArea(uint action, uint param, ref RECT rect, uint winIni);
  public struct RECT { public int L, T, R, B; }
  // Window rect in WPF device-independent units at the window's DPI, no
  // matter which DPI awareness context the test thread happened to have
  // (UI Automation calls can switch it mid-test on scaled displays).
  public static RECT GetWindowRectDip(IntPtr h) {
    IntPtr old = SetThreadDpiAwarenessContext(new IntPtr(-4)); // PER_MONITOR_AWARE_V2
    RECT r;
    GetWindowRect(h, out r);
    if (old != IntPtr.Zero) SetThreadDpiAwarenessContext(old);
    uint dpi = GetDpiForWindow(h);
    if (dpi == 0) dpi = 96;
    double scale = dpi / 96.0;
    r.L = (int)Math.Round(r.L / scale);
    r.T = (int)Math.Round(r.T / scale);
    r.R = (int)Math.Round(r.R / scale);
    r.B = (int)Math.Round(r.B / scale);
    return r;
  }
  public static IntPtr Find(string title) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => {
      if (!IsWindowVisible(h)) return true;
      var sb = new StringBuilder(512); GetWindowText(h, sb, 512);
      if (sb.ToString() == title) { found = h; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
}
"@

function Get-Rect([string]$Title) {
  $h = [PingWin]::Find($Title)
  if ($h -eq [IntPtr]::Zero) { throw "window not found: $Title" }
  return [PingWin]::GetWindowRectDip($h)
}

function Find-Button([string]$Title, [string]$ButtonName) {
  $h = [PingWin]::Find($Title)
  if ($h -eq [IntPtr]::Zero) { throw "window not found: $Title" }
  $ui = [System.Windows.Automation.AutomationElement]::FromHandle($h)
  $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $ButtonName)
  $btn = $ui.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
  if ($null -eq $btn) { throw "button [$ButtonName] not found: $Title" }
  return $btn
}

function Invoke-Button([string]$Title, [string]$ButtonName) {
  $helper = Join-Path $PSScriptRoot 'invoke-toast-button.ps1'
  $output = & powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $helper -Title $Title -Button $ButtonName 2>&1
  if ($LASTEXITCODE -ne 0) { throw "invoke failed for [$Title] / [$ButtonName]: $output" }
}

function Send-Entry($Stream, $Entry) {
  $line = (ConvertTo-Json -InputObject $Entry -Compress) + "`n"
  $bytes = [Text.Encoding]::UTF8.GetBytes($line)
  $Stream.Write($bytes, 0, $bytes.Length)
  $Stream.Flush()
}

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = 'powershell.exe'
$psi.Arguments = '-NoLogo -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $popupScript + '"'
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $true
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.EnvironmentVariables['DSH_PING_CHIME'] = $chime
$psi.EnvironmentVariables['DSH_PING_SOUND'] = '0'

$proc = [System.Diagnostics.Process]::Start($psi)
try {
  $stdin = $proc.StandardInput.BaseStream
  Send-Entry $stdin $entries[0]
  Start-Sleep -Milliseconds 150
  Send-Entry $stdin $entries[1]
  Start-Sleep -Milliseconds 150

  # A2 shares proj-a with the visible A. With only two windows visible a
  # missing dedupe would show it immediately; it must be ignored instead.
  Send-Entry $stdin $duplicateA
  Start-Sleep -Milliseconds 500
  if ([PingWin]::Find($duplicateA.title) -ne [IntPtr]::Zero) {
    throw 'a duplicate project toast appeared while the first one was still visible'
  }
  'same-project reminder while visible suppressed: pass'

  Send-Entry $stdin $entries[2]

  # Wait for all three windows, then let slide/fade animations settle.
  $deadline = (Get-Date).AddSeconds(15)
  while ((Get-Date) -lt $deadline) {
    if ($proc.HasExited) { throw "popup host exited early ($($proc.ExitCode)): $($proc.StandardError.ReadToEnd())" }
    $all = $true
    foreach ($t in $titles) { if ([PingWin]::Find($t) -eq [IntPtr]::Zero) { $all = $false } }
    if ($all) { break }
    Start-Sleep -Milliseconds 150
  }
  foreach ($t in $titles) { if ([PingWin]::Find($t) -eq [IntPtr]::Zero) { throw "toast not found: $t" } }
  Start-Sleep -Milliseconds 700

  $a1 = Get-Rect $titles[0]   # top
  $b1 = Get-Rect $titles[1]   # middle
  $c1 = Get-Rect $titles[2]   # bottom (newest)
  "initial stack: A.T=$($a1.T) B.T=$($b1.T) C.T=$($c1.T)  (L=$($a1.L), width=$($a1.R - $a1.L))"

  $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  if ([Math]::Abs(($b1.T - $a1.T) - 158) -gt 3) { throw "A/B spacing is not 158: $($b1.T - $a1.T)" }
  if ([Math]::Abs(($c1.T - $b1.T) - 158) -gt 3) { throw "B/C spacing is not 158: $($c1.T - $b1.T)" }
  if (($c1.B -gt $wa.Bottom + 2) -or ($c1.R -gt $wa.Right + 2)) { throw "stack is outside the bottom-right work area" }
  if ($a1.L -lt ($wa.Right - 600)) { throw "stack is not at the right edge: L=$($a1.L) workarea=$($wa.Right)" }
  'stack geometry: pass'

  # Regression: a remote session can change the display/work area while the
  # long-lived popup host keeps running. The stack must follow the new work
  # area instead of staying at the coordinates cached at startup.
  $origArea = New-Object 'PingWin+RECT'
  if ([PingWin]::GetWorkArea(0x0030, 0, [ref]$origArea, 0)) {
    $shrunk = New-Object 'PingWin+RECT'
    $shrunk.L = $origArea.L
    $shrunk.T = $origArea.T
    $shrunk.R = $origArea.L + 1000
    $shrunk.B = $origArea.T + 700
    $shrunkApplied = $false
    try {
      $shrunkApplied = [PingWin]::SetWorkArea(0x002F, 0, [ref]$shrunk, 0)
      if ($shrunkApplied) {
        Start-Sleep -Milliseconds 900
        $aS = Get-Rect $titles[0]; $cS = Get-Rect $titles[2]
        "after work-area shrink: A.T=$($aS.T) C.T=$($cS.T) C.R=$($cS.R) C.B=$($cS.B) (new work area right=$($shrunk.R) bottom=$($shrunk.B))"
        if ($cS.R -gt $shrunk.R + 2 -or $cS.B -gt $shrunk.B + 2) { throw 'toast stayed outside the shrunk work area' }
        if ([Math]::Abs($cS.R - ($shrunk.R - 2)) -gt 3) { throw "toast is not anchored to the new right edge: R=$($cS.R)" }
        if ([Math]::Abs($cS.B - ($shrunk.B - 2)) -gt 3) { throw "toast is not anchored to the new bottom edge: B=$($cS.B)" }
        'follows work-area change: pass'
      } else {
        'follows work-area change: SKIPPED (SPI_SETWORKAREA unavailable)'
      }
    } finally {
      if ($shrunkApplied) {
        [void][PingWin]::SetWorkArea(0x002F, 0, [ref]$origArea, 0)
        Start-Sleep -Milliseconds 900
        $aR = Get-Rect $titles[0]; $cR = Get-Rect $titles[2]
        "after work-area restore: A.T=$($aR.T) C.T=$($cR.T) C.R=$($cR.R) C.B=$($cR.B)"
        if ([Math]::Abs($cR.R - ($origArea.R - 2)) -gt 3 -or [Math]::Abs($cR.B - ($origArea.B - 2)) -gt 3) { throw 'toast did not return to the restored work area' }
      }
    }
  } else {
    'follows work-area change: SKIPPED (SPI_GETWORKAREA unavailable)'
  }

  # 查看 must sit to the left of 关闭.
  $viewRect = (Find-Button $titles[0] '查看').Current.BoundingRectangle
  $closeRect = (Find-Button $titles[0] '关闭').Current.BoundingRectangle
  "buttons on top toast: 查看 [$([int]$viewRect.Left)..$([int]$viewRect.Right)]  关闭 [$([int]$closeRect.Left)..$([int]$closeRect.Right)]"
  if ($viewRect.Right -gt $closeRect.Left + 1) { throw '查看 is not to the left of 关闭' }
  'button order (查看 left of 关闭): pass'

  # WM_CLOSE must be ignored.
  $hB = [PingWin]::Find($titles[1])
  [void][PingWin]::PostMessage($hB, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
  Start-Sleep -Milliseconds 800
  if ([PingWin]::Find($titles[1]) -eq [IntPtr]::Zero) { throw 'WM_CLOSE closed the toast; it must stay open' }
  'WM_CLOSE ignored: pass'

  # Close the middle toast; the top toast must fall into its slot.
  Invoke-Button $titles[1] '关闭'
  Start-Sleep -Milliseconds 800
  if ([PingWin]::Find($titles[1]) -ne [IntPtr]::Zero) { throw 'middle toast still open after clicking the close button' }
  $a2 = Get-Rect $titles[0]
  $c2 = Get-Rect $titles[2]
  "after closing middle: A.T=$($a2.T) (was $($a1.T))  C.T=$($c2.T) (was $($c1.T))"
  if ([Math]::Abs($a2.T - $b1.T) -gt 3) { throw "top toast did not slide down into the gap: expected $($b1.T), got $($a2.T)" }
  if ([Math]::Abs($c2.T - $c1.T) -gt 2) { throw 'bottom toast moved unexpectedly' }
  'reflow after close: pass'

  # With two visible, a fourth project D takes the free bottom slot.
  Send-Entry $stdin $dEntry
  $deadline = (Get-Date).AddSeconds(6)
  while ((Get-Date) -lt $deadline) {
    if ($proc.HasExited) { throw "popup host exited early ($($proc.ExitCode)): $($proc.StandardError.ReadToEnd())" }
    if ([PingWin]::Find($dEntry.title) -ne [IntPtr]::Zero) { break }
    Start-Sleep -Milliseconds 150
  }
  if ([PingWin]::Find($dEntry.title) -eq [IntPtr]::Zero) { throw 'D did not take the free third slot' }
  Start-Sleep -Milliseconds 800
  $aD = Get-Rect $titles[0]; $cD = Get-Rect $titles[2]; $dD = Get-Rect $dEntry.title
  "with D visible: A.T=$($aD.T) C.T=$($cD.T) D.T=$($dD.T)"
  if ([Math]::Abs($aD.T - $a1.T) -gt 3 -or [Math]::Abs($cD.T - $b1.T) -gt 3 -or [Math]::Abs($dD.T - $c1.T) -gt 3) {
    throw 'the three visible slots did not settle as A(top), C(middle), D(bottom)'
  }
  'replacement fills the stack cleanly: pass'

  # E arrives when all three slots are full: it must wait off-screen.
  Send-Entry $stdin $eEntry
  Start-Sleep -Milliseconds 600
  if ([PingWin]::Find($eEntry.title) -ne [IntPtr]::Zero) { throw 'a fourth toast was shown; visible limit is 3' }
  'fourth reminder queued off-screen: pass'

  # Duplicate while D is visible and duplicate while E is queued must both be ignored.
  Send-Entry $stdin $duplicateD
  Start-Sleep -Milliseconds 100
  Send-Entry $stdin $duplicateE
  Start-Sleep -Milliseconds 500
  foreach ($ghost in @($duplicateD.title, $duplicateE.title)) {
    if ([PingWin]::Find($ghost) -ne [IntPtr]::Zero) { throw "duplicate project toast shown: $ghost" }
  }
  'same-project reminders against visible and queued toast suppressed: pass'

  # F joins the queue behind E. Entering E's conversation dismisses the queued
  # E before it can ever appear; F stays queued.
  Send-Entry $stdin $fEntry
  Start-Sleep -Milliseconds 400
  if ([PingWin]::Find($fEntry.title) -ne [IntPtr]::Zero) { throw 'F was shown while three toasts were already visible' }
  Send-Entry $stdin ([ordered]@{ action = 'dismiss'; sessionId = $eEntry.id })
  Start-Sleep -Milliseconds 500
  if ([PingWin]::Find($eEntry.title) -ne [IntPtr]::Zero) { throw 'a queued toast appeared instead of being dismissed' }
  'dismiss action removed a queued reminder: pass'

  # Dismiss D (bottom): queued F is promoted into the bottom slot (E was
  # dropped from the queue); the two existing toasts keep their slots.
  Invoke-Button $dEntry.title '关闭'
  $deadline = (Get-Date).AddSeconds(6)
  while ((Get-Date) -lt $deadline -and [PingWin]::Find($fEntry.title) -eq [IntPtr]::Zero) {
    Start-Sleep -Milliseconds 150
  }
  if ([PingWin]::Find($dEntry.title) -ne [IntPtr]::Zero) { throw 'D still open after clicking its close button' }
  if ([PingWin]::Find($eEntry.title) -ne [IntPtr]::Zero) { throw 'auto-dismissed queued E appeared later' }
  if ([PingWin]::Find($fEntry.title) -eq [IntPtr]::Zero) { throw 'queued F was not shown after D was dismissed' }
  Start-Sleep -Milliseconds 900
  $aF = Get-Rect $titles[0]; $cF = Get-Rect $titles[2]; $fF = Get-Rect $fEntry.title
  "after D closed and F promoted: A.T=$($aF.T) C.T=$($cF.T) F.T=$($fF.T)"
  if ([Math]::Abs($fF.T - $c1.T) -gt 3 -or [Math]::Abs($cF.T - $b1.T) -gt 3 -or [Math]::Abs($aF.T - $a1.T) -gt 3) {
    throw 'queued F did not fill the bottom slot cleanly'
  }
  'queued reminder promoted when a slot frees: pass'

  # 查看 must emit an open request on stdout, close this toast, and bring DSH forward.
  Invoke-Button $titles[2] '查看'
  $openLine = $proc.StandardOutput.ReadLine()
  if ([string]::IsNullOrWhiteSpace($openLine)) { throw '查看 did not write an open request to stdout' }
  $open = $openLine | ConvertFrom-Json
  if ($open.action -ne 'open' -or $open.sessionId -ne 'session-C') { throw "unexpected open request: $openLine" }
  "view click emitted: $openLine"
  Start-Sleep -Milliseconds 600
  if ([PingWin]::Find($titles[2]) -ne [IntPtr]::Zero) { throw '查看 did not close the toast' }
  if ([PingWin]::Find($titles[0]) -eq [IntPtr]::Zero -or [PingWin]::Find($fEntry.title) -eq [IntPtr]::Zero) { throw '查看 closed an unrelated toast' }
  $aV = Get-Rect $titles[0]; $fV = Get-Rect $fEntry.title
  "after 查看 closed C: A.T=$($aV.T) (was $($a1.T)) F.T=$($fV.T)"
  if ([Math]::Abs($aV.T - $b1.T) -gt 3) { throw 'toast above the viewed one did not slide down into the gap' }
  if ([Math]::Abs($fV.T - $c1.T) -gt 3) { throw 'bottom toast moved unexpectedly after 查看' }
  foreach ($ghost in @($duplicateD.title, $duplicateE.title)) {
    if ([PingWin]::Find($ghost) -ne [IntPtr]::Zero) { throw "duplicate queued reminder appeared after promotion: $ghost" }
  }
  'view button emits open request, closes its toast, and reflows the rest: pass'

  # Close A; its project is free again, so a fresh A3 reminder must appear.
  Invoke-Button $titles[0] '关闭'
  Start-Sleep -Milliseconds 700
  if ([PingWin]::Find($titles[0]) -ne [IntPtr]::Zero) { throw 'A did not close' }
  $a3 = [ordered]@{ title = '验证弹窗 A3'; id = 'session-A3'; project = 'proj-a' }
  Send-Entry $stdin $a3
  Start-Sleep -Milliseconds 800
  if ([PingWin]::Find($a3.title) -eq [IntPtr]::Zero) { throw 'dismissed project stayed suppressed after a new completion' }
  'same-project dedupe releases after its toast is dismissed: pass'

  # Entering A3's conversation dismisses its visible toast without clicking
  # 关闭; the remaining F slides down into the only slot.
  Send-Entry $stdin ([ordered]@{ action = 'dismiss'; sessionId = $a3.id })
  Start-Sleep -Milliseconds 900
  if ([PingWin]::Find($a3.title) -ne [IntPtr]::Zero) { throw 'visible toast was not auto-dismissed' }
  if ([PingWin]::Find($fEntry.title) -eq [IntPtr]::Zero) { throw 'auto-dismiss closed an unrelated toast' }
  $fAfter = Get-Rect $fEntry.title
  if ([Math]::Abs($fAfter.T - $c1.T) -gt 3) { throw 'remaining toast did not slide down after auto-dismiss' }
  'dismiss action closed the visible reminder and reflowed the rest: pass'

  # Close the last remaining toast through its Close button.
  Invoke-Button $fEntry.title '关闭'
  Start-Sleep -Milliseconds 900
  if ([PingWin]::Find($fEntry.title) -ne [IntPtr]::Zero) { throw 'remaining toast did not close' }
  'remaining toast closed: pass'

  # Closing stdin with no windows left must end the host process.
  $stdin.Close()
  if (-not $proc.WaitForExit(4000)) { throw 'popup host did not exit after stdin closed with no windows' }
  'popup host exited cleanly: pass'
}
finally {
  if ($proc -and -not $proc.HasExited) { try { $proc.Kill() } catch { } }
}
