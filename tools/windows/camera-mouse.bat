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

$VK = @{ left=0x25; up=0x26; right=0x27; down=0x28; space=0x20; enter=0x0D; esc=0x1B; tab=0x09; pageup=0x21; pagedown=0x22 }
$script:scrollAcc = 0.0
$script:isDown = $false

function Btn([uint32]$flag) { [CamMouse.Native]::mouse_event($flag, 0, 0, 0, [UIntPtr]::Zero) }
function Wheel([int]$delta) { [CamMouse.Native]::mouse_event(0x0800, 0, 0, $delta, [UIntPtr]::Zero) }
function Key([byte]$vk, [bool]$up) { [CamMouse.Native]::keybd_event($vk, 0, $(if ($up) { 2 } else { 0 }), [UIntPtr]::Zero) }

function Do-Action($m) {
  if ($Dry) { Write-Host ("dry: " + ($m | ConvertTo-Json -Compress)); return }
  switch ([string]$m.t) {
    'abs' {
      $x = [math]::Min([math]::Max([double]$m.x, 0), 1) * ($W - 1)
      $y = [math]::Min([math]::Max([double]$m.y, 0), 1) * ($H - 1)
      [void][CamMouse.Native]::SetCursorPos([int]$x, [int]$y)
    }
    'rel' {
      $p = New-Object CamMouse.Native+POINT
      [void][CamMouse.Native]::GetCursorPos([ref]$p)
      [void][CamMouse.Native]::SetCursorPos($p.X + [int]([double]$m.dx * $W), $p.Y + [int]([double]$m.dy * $H))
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
    'zoom' { Key 0x11 $false; Wheel $(if ([double]$m.n -gt 0) { 120 } else { -120 }); Key 0x11 $true }
    'key'  { $k = [string]$m.k; if ($VK.ContainsKey($k)) { Key ([byte]$VK[$k]) $false; Key ([byte]$VK[$k]) $true } }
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
      $r = Wait-Task ($ws.ReceiveAsync($seg, [Threading.CancellationToken]::None))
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
