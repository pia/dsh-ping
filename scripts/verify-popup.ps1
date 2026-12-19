# Verification for the dsh-ping popup host (Windows PowerShell 5.1).
# Starts popup.ps1 muted, sends three reminders, checks the stack geometry,
# proves WM_CLOSE is ignored, closes the middle toast through UI Automation
# and checks that the toast above it slides down into the gap. Then clicks
# 查看 on the top toast and checks that an open request arrives on stdout
# (with 查看 left of 关闭) and that this toast closes itself while the bottom
# one stays put. Finally closes the last toast and checks that the host exits
# after stdin ends.
$ErrorActionPreference = 'Stop'
$rootDir = Split-Path $PSScriptRoot -Parent
$popupScript = Join-Path $rootDir 'popup.ps1'
$chime = Join-Path $rootDir 'assets\chime.wav'
# A is sent first -> ends on top
$entries = @(
  [ordered]@{ title = '验证弹窗 A'; id = 'session-A' },
  [ordered]@{ title = '验证弹窗 B'; id = 'session-B' },
  [ordered]@{ title = '验证弹窗 C'; id = 'session-C' }
)
$titles = @($entries | ForEach-Object { $_.title })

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
  public struct RECT { public int L, T, R, B; }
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
  $r = New-Object 'PingWin+RECT'
  [void][PingWin]::GetWindowRect($h, [ref]$r)
  return $r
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
  $btn = Find-Button $Title $ButtonName
  $btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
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
  foreach ($entry in $entries) {
    $line = (ConvertTo-Json -InputObject $entry -Compress) + "`n"
    $bytes = [Text.Encoding]::UTF8.GetBytes($line)
    $stdin.Write($bytes, 0, $bytes.Length)
    $stdin.Flush()
    Start-Sleep -Milliseconds 150
  }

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

  # 查看 must emit an open request on stdout and then close that toast.
  Invoke-Button $titles[0] '查看'
  $openLine = $proc.StandardOutput.ReadLine()
  if ([string]::IsNullOrWhiteSpace($openLine)) { throw '查看 did not write an open request to stdout' }
  $open = $openLine | ConvertFrom-Json
  if ($open.action -ne 'open' -or $open.sessionId -ne 'session-A') { throw "unexpected open request: $openLine" }
  "view click emitted: $openLine"
  Start-Sleep -Milliseconds 600
  if ([PingWin]::Find($titles[0]) -ne [IntPtr]::Zero) { throw '查看 did not close the toast' }
  if ([PingWin]::Find($titles[2]) -eq [IntPtr]::Zero) { throw '查看 closed an unrelated toast' }
  $c3 = Get-Rect $titles[2]
  if ([Math]::Abs($c3.T - $c1.T) -gt 2) { throw 'the remaining toast moved unexpectedly after 查看' }
  'view button emits open request and closes its toast: pass'

  # Close the last remaining toast through its Close button.
  Invoke-Button $titles[2] '关闭'
  Start-Sleep -Milliseconds 900
  if ([PingWin]::Find($titles[2]) -ne [IntPtr]::Zero) { throw 'remaining toast did not close' }
  'remaining toast closed: pass'

  # Closing stdin with no windows left must end the host process.
  $stdin.Close()
  if (-not $proc.WaitForExit(4000)) { throw 'popup host did not exit after stdin closed with no windows' }
  'popup host exited cleanly: pass'
}
finally {
  if ($proc -and -not $proc.HasExited) { try { $proc.Kill() } catch { } }
}
