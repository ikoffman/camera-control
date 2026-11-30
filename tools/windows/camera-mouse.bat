<# : batch part (PowerShell sees this as a comment)
@echo off
title Camera Mouse
powershell -NoProfile -ExecutionPolicy Bypass -Command "iex (Get-Content -LiteralPath '%~f0' -Raw)"
exit /b
#>
# Camera Mouse helper for Windows. Free, nothing to install.
# Lets the "phone as mouse" page (https://ikoffman.github.io/camera-control/pc/) move the real mouse.
# It listens only on this computer (localhost:8765) and only accepts the camera-control pages.
# Close this window to stop.
# Run:  double-click this file, or paste the command from the PC page into PowerShell.
# Test: set CAMERA_MOUSE_DRY=1 to print actions instead of moving the mouse.

$ErrorActionPreference = 'Stop'
$Port = 8765
$Dry = [bool]$env:CAMERA_MOUSE_DRY
$Allowed = @('https://ikoffman.github.io')

if (-not ('CamMouse.Native' -as [type])) {
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace CamMouse {
  public static class Native {
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X; public int Y; }
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, int dx, int dy, int data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  }
}
"@
}
[void][CamMouse.Native]::SetProcessDPIAware()
$W = [CamMouse.Native]::GetSystemMetrics(0)
$H = [CamMouse.Native]::GetSystemMetrics(1)

$VK = @{ left=0x25; up=0x26; right=0x27; down=0x28; space=0x20; enter=0x0D; esc=0x1B; tab=0x09; pageup=0x21; pagedown=0x22;
         playpause=0xB3; next=0xB0; prev=0xB1; volup=0xAF; voldown=0xAE; mute=0xAD; back=0xA6 }
# keys pressed together with a modifier: name = modifier, key
$Combo = @{ shifttab=@(0x10, 0x09); zoomin=@(0x11, 0xBB); zoomout=@(0x11, 0xBD) }

# Snap to buttons: when the cursor rests, find the clickable control under it (UI Automation)
# and centre the cursor on it. Small controls only, so big areas like a page or list don't pull.
$script:snapOn = $true
$script:lastMove = 0
$script:snapChecked = $true
$script:snapRaw = $null
$Clickable = @('Button','Hyperlink','MenuItem','TabItem','ListItem','CheckBox','RadioButton','ComboBox','TreeItem','SplitButton')
$Uia = $false
try { Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase; $Uia = $true } catch { Write-Host "Snap to buttons is off (UI Automation not available)." }
$script:scrollAcc = 0.0
$script:isDown = $false

function Btn([uint32]$flag) { [CamMouse.Native]::mouse_event($flag, 0, 0, 0, [UIntPtr]::Zero) }
function Wheel([int]$delta) { [CamMouse.Native]::mouse_event(0x0800, 0, 0, $delta, [UIntPtr]::Zero) }
function Key([byte]$vk, [bool]$up) { [CamMouse.Native]::keybd_event($vk, 0, $(if ($up) { 2 } else { 0 }), [UIntPtr]::Zero) }

function Press-Combo([string]$k) {
  $c = $Combo[$k]; Key ([byte]$c[0]) $false; Key ([byte]$c[1]) $false; Key ([byte]$c[1]) $true; Key ([byte]$c[0]) $true
}
function Moved { $script:lastMove = [Environment]::TickCount; $script:snapChecked = $false }

function Try-Snap {
  if (-not $Uia -or -not $script:snapOn -or $script:isDown -or $script:snapChecked) { return }
  if ([Environment]::TickCount - $script:lastMove -lt 180) { return }
  $script:snapChecked = $true
  try {
    $p = New-Object CamMouse.Native+POINT
    [void][CamMouse.Native]::GetCursorPos([ref]$p)
    $el = [System.Windows.Automation.AutomationElement]::FromPoint((New-Object System.Windows.Point($p.X, $p.Y)))
    $walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
    for ($i = 0; $el -and $i -lt 4; $i++) {
      $type = $el.Current.ControlType.ProgrammaticName -replace '^ControlType\.', ''
      $r = $el.Current.BoundingRectangle
      $AE = [System.Windows.Automation.AutomationElement]
      $acts = [bool]$el.GetCurrentPropertyValue($AE::IsInvokePatternAvailableProperty) -or
              [bool]$el.GetCurrentPropertyValue($AE::IsTogglePatternAvailableProperty) -or
              [bool]$el.GetCurrentPropertyValue($AE::IsSelectionItemPatternAvailableProperty) -or
              [bool]$el.GetCurrentPropertyValue($AE::IsExpandCollapsePatternAvailableProperty)
      if ($env:CAMERA_MOUSE_DEBUG) { Write-Host "snap: $type $r clickable=$acts" }
      if (($Clickable -contains $type -or $acts) -and $r.Width -gt 0 -and $r.Width -le 420 -and $r.Height -le 200) {
        $cx = [int]($r.X + $r.Width / 2); $cy = [int]($r.Y + $r.Height / 2)
        if ([math]::Abs($cx - $p.X) -le 140 -and [math]::Abs($cy - $p.Y) -le 90) {
          $script:snapRaw = @($p.X, $p.Y)
          [void][CamMouse.Native]::SetCursorPos($cx, $cy)
          Write-Host "snapped to $type"
        }
        return
      }
      $el = $walker.GetParent($el)
    }
  } catch { Write-Host ("snap problem: " + $_.Exception.Message) }
}

function Do-Action($m) {
  if ($Dry) { Write-Host ("dry: " + ($m | ConvertTo-Json -Compress)); return }
  switch ([string]$m.t) {
    'abs' {
      $x = [math]::Min([math]::Max([double]$m.x, 0), 1) * ($W - 1)
      $y = [math]::Min([math]::Max([double]$m.y, 0), 1) * ($H - 1)
      # after a snap, small hand drift doesn't pull the cursor off the button
      if ($script:snapRaw -and [math]::Abs($x - $script:snapRaw[0]) -lt 30 -and [math]::Abs($y - $script:snapRaw[1]) -lt 30) { return }
      $script:snapRaw = $null
      [void][CamMouse.Native]::SetCursorPos([int]$x, [int]$y)
      Moved
    }
    'rel' {
      $p = New-Object CamMouse.Native+POINT
      [void][CamMouse.Native]::GetCursorPos([ref]$p)
      [void][CamMouse.Native]::SetCursorPos($p.X + [int]([double]$m.dx * $W), $p.Y + [int]([double]$m.dy * $H))
      $script:snapRaw = $null
      Moved
    }
    'down'  { Btn 0x02; $script:isDown = $true }
    'up'    { Btn 0x04; $script:isDown = $false }
    'click' { if ($m.b -eq 'right') { Btn 0x08; Btn 0x10 } else { Btn 0x02; Btn 0x04 } }
    'dbl'   { Btn 0x02; Btn 0x04; Start-Sleep -Milliseconds 40; Btn 0x02; Btn 0x04 }
    'scroll' {
      $script:scrollAcc += [double]$m.n * 120
      $whole = [int][math]::Truncate($script:scrollAcc)
      if ($whole -ne 0) { Wheel $whole; $script:scrollAcc -= $whole }
    }
    'zoom' { Press-Combo $(if ([double]$m.n -gt 0) { 'zoomin' } else { 'zoomout' }) }
    'key'  {
      $k = [string]$m.k
      if ($VK.ContainsKey($k)) { Key ([byte]$VK[$k]) $false; Key ([byte]$VK[$k]) $true }
      elseif ($Combo.ContainsKey($k)) { Press-Combo $k }
    }
    'snap' { $script:snapOn = [bool]$m.on }
  }
}

function Origin-Ok([string]$o) {
  if (-not $o) { return $false }
  if ($Allowed -contains $o) { return $true }
  return ($o -match '^https?://(localhost|127\.0\.0\.1)(:\d+)?$')
}

function Wait-Task($task) {
  # Wait in short steps so Ctrl+C and closing the window still work.
  while (-not $task.Wait(250)) { }
  return $task.Result
}

function Serve-Socket($ctx) {
  $wsc = Wait-Task ($ctx.AcceptWebSocketAsync([NullString]::Value))
  $ws = $wsc.WebSocket
  Write-Host "Phone page connected. The phone now moves this computer's mouse."
  $buf = New-Object byte[] 8192
  $ms = New-Object System.IO.MemoryStream
  try {
    while ($ws.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
      $seg = New-Object System.ArraySegment[byte] -ArgumentList (,$buf)
      $task = $ws.ReceiveAsync($seg, [Threading.CancellationToken]::None)
      while (-not $task.Wait(40)) { Try-Snap }
      $r = $task.Result
      if ($r.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { break }
      $ms.Write($buf, 0, $r.Count)
      if (-not $r.EndOfMessage) { continue }
      $txt = [Text.Encoding]::UTF8.GetString($ms.ToArray()); $ms.SetLength(0)
      if ($txt.Length -gt 2000) { continue }
      try { Do-Action ($txt | ConvertFrom-Json) } catch { Write-Host ("bad message: " + $_.Exception.Message) }
    }
  } catch {
  } finally {
    if ($script:isDown -and -not $Dry) { Btn 0x04; $script:isDown = $false }
    try { $ws.Dispose() } catch { }
    Write-Host "Phone page disconnected. Waiting..."
  }
}

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
try { $listener.Start() } catch {
  Write-Host "Could not start on port $Port. Is Camera Mouse already running in another window?" -ForegroundColor Red
  Write-Host $_.Exception.Message
  Read-Host "Press Enter to close"
  return
}

Write-Host ""
Write-Host "  Camera Mouse is ON  (screen $W x $H)" -ForegroundColor Green
Write-Host "  Open the phone-as-mouse page in Chrome. It connects by itself."
Write-Host "  To stop: close this window." -ForegroundColor Yellow
Write-Host ""

try {
  while ($listener.IsListening) {
    $ctx = Wait-Task ($listener.GetContextAsync())
    try {
    $origin = $ctx.Request.Headers['Origin']
    if ($ctx.Request.IsWebSocketRequest -and $ctx.Request.Url.AbsolutePath -eq '/ws' -and (Origin-Ok $origin)) {
      Serve-Socket $ctx
    } else {
      if ($ctx.Request.IsWebSocketRequest) { Write-Host "Refused a connection from: $origin" }
      $body = [Text.Encoding]::UTF8.GetBytes("Camera Mouse is running.")
      $ctx.Response.StatusCode = $(if ($ctx.Request.IsWebSocketRequest) { 403 } else { 200 })
      $ctx.Response.ContentType = 'text/plain'
      $ctx.Response.OutputStream.Write($body, 0, $body.Length)
      $ctx.Response.Close()
    }
    } catch {
      Write-Host ("Problem: " + $_.Exception.ToString())
      try { $ctx.Response.Abort() } catch { }
    }
  }
} finally {
  $listener.Stop()
}
