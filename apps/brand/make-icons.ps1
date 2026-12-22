<#
.SYNOPSIS
  Makes the launcher-icon artwork for the Prime apps and the small in-app logos from the two brand files
  in this folder (primebook.png = the PrimeBook mark with a transparent background; robokorda.jpg).

.DESCRIPTION
  Per app (assets/icon/ inside the app): icon.png (full square, for iOS and old Androids) and
  foreground.png (transparent, kept inside the adaptive-icon safe zone). The adaptive background colour
  is set in each pubspec.yaml (flutter_launcher_icons). Also writes prime_core/assets/brand/*.
  Then run in each app:  dart run flutter_launcher_icons

  .\apps\brand\make-icons.ps1
#>
Add-Type -AssemblyName System.Drawing
$ErrorActionPreference = 'Stop'
$apps = $PSScriptRoot | Split-Path
$mark = [Drawing.Image]::FromFile((Join-Path $PSScriptRoot 'primebook.png'))
$robo = [Drawing.Image]::FromFile((Join-Path $PSScriptRoot 'robokorda.jpg'))

function New-Canvas($size) {
  $bmp = New-Object Drawing.Bitmap $size, $size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
  return @($bmp, $g)
}

# A white disc with the mark inside it, centred. $disc and $logo are fractions of the canvas.
function Draw-Badge($g, $size, $disc, $logo) {
  $d = $size * $disc; $o = ($size - $d) / 2
  $g.FillEllipse([Drawing.Brushes]::White, $o, $o, $d, $d)
  $l = $size * $logo; $lo = ($size - $l) / 2
  $g.DrawImage($mark, [Drawing.RectangleF]::new($lo, $lo, $l, $l))
}

$colours = @{ prime_admin = '#6254D9'; prime_parent = '#F2994A'; prime_find = '#12A594' }
foreach ($app in $colours.Keys) {
  $dir = Join-Path $apps "$app\assets\icon"
  New-Item -ItemType Directory -Force $dir | Out-Null
  $c = [Drawing.ColorTranslator]::FromHtml($colours[$app])

  $bmp, $g = New-Canvas 1024
  $g.Clear($c)
  Draw-Badge $g 1024 0.78 0.66
  $bmp.Save((Join-Path $dir 'icon.png'), [Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()

  $bmp, $g = New-Canvas 1024        # transparent; the launcher masks it to a circle/squircle
  Draw-Badge $g 1024 0.60 0.50
  $bmp.Save((Join-Path $dir 'foreground.png'), [Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
}

# Small in-app logos, shared through prime_core.
$brand = Join-Path $apps 'prime_core\assets\brand'
New-Item -ItemType Directory -Force $brand | Out-Null
$bmp, $g = New-Canvas 256
$g.DrawImage($mark, [Drawing.RectangleF]::new(0, 0, 256, 256))
$bmp.Save((Join-Path $brand 'primebook.png'), [Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()

$w = 480; $h = [int]($robo.Height * $w / $robo.Width)
$bmp = New-Object Drawing.Bitmap $w, $h
$g = [Drawing.Graphics]::FromImage($bmp); $g.InterpolationMode = 'HighQualityBicubic'; $g.DrawImage($robo, 0, 0, $w, $h)
$jpeg = [Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object MimeType -eq 'image/jpeg'
$p = New-Object Drawing.Imaging.EncoderParameters 1
$p.Param[0] = New-Object Drawing.Imaging.EncoderParameter ([Drawing.Imaging.Encoder]::Quality), 88L
$bmp.Save((Join-Path $brand 'robokorda.jpg'), $jpeg, $p); $g.Dispose(); $bmp.Dispose()
$mark.Dispose(); $robo.Dispose()
Get-ChildItem $apps -Recurse -Include icon.png, foreground.png, primebook.png, robokorda.jpg -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -match 'assets' } | Select-Object @{n='File';e={$_.FullName.Substring($apps.Length)}}, Length
