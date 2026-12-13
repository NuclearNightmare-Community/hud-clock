<#
.SYNOPSIS
  Draws Icons/clock.png, sun.png and moon.png: white on transparent, 64x64, tinted at runtime by Nucleus.
  Own work for this repo (MIT, dedicated CC0 for the three images). Used while the Kenney (CC0) art isn't in the repo;
  replace the three files under the same names and nothing else changes. Not shipped (art/ is outside the package).
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$out = Join-Path (Split-Path $PSScriptRoot) 'Icons'
New-Item -ItemType Directory -Force $out | Out-Null
$S = 64
function New-Canvas {
    $bmp = [Drawing.Bitmap]::new($S, $S, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.Clear([Drawing.Color]::Transparent)
    return $bmp, $g
}
$white = [Drawing.Brushes]::White
function Save($bmp, $name) { $bmp.Save((Join-Path $out $name), [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose() }

# sun: disc and eight rays
$bmp, $g = New-Canvas
$g.FillEllipse($white, 19, 19, 26, 26)
$pen = [Drawing.Pen]::new([Drawing.Color]::White, 5); $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
foreach ($i in 0..7) {
    $a = $i * [Math]::PI / 4
    $g.DrawLine($pen, [single](32 + 22 * [Math]::Cos($a)), [single](32 + 22 * [Math]::Sin($a)), [single](32 + 29 * [Math]::Cos($a)), [single](32 + 29 * [Math]::Sin($a)))
}
$g.Dispose(); Save $bmp 'sun.png'

# moon: a crescent (a disc with an offset disc cut out)
$bmp, $g = New-Canvas
$path = [Drawing.Drawing2D.GraphicsPath]::new(); $path.AddEllipse(8, 6, 48, 52)
$cut = [Drawing.Drawing2D.GraphicsPath]::new(); $cut.AddEllipse(22, 0, 46, 50)
$region = [Drawing.Region]::new($path); $region.Exclude($cut)
$g.FillRegion($white, $region)
$g.Dispose(); Save $bmp 'moon.png'

# clock: a ring and two hands
$bmp, $g = New-Canvas
$pen = [Drawing.Pen]::new([Drawing.Color]::White, 6); $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
$g.DrawEllipse($pen, 6, 6, 52, 52)
$pen.Width = 5
$g.DrawLine($pen, 32, 32, 32, 16)
$g.DrawLine($pen, 32, 32, 44, 38)
$g.Dispose(); Save $bmp 'clock.png'
Write-Host "drew 3 icons into $out"
