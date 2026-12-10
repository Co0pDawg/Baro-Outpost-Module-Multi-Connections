# Draws the Workshop preview image (512x512 PNG) with System.Drawing shapes and text only (no game art).
# Run from anywhere: pwsh -NoProfile -File tools/make_preview.ps1
# Output: docs/workshop/previews/outpost-multi-connect.png
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$outDir = Join-Path $PSScriptRoot '..\docs\workshop\previews'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$outFile = Join-Path (Resolve-Path $outDir) 'outpost-multi-connect.png'

function New-Color([string]$hex) { [System.Drawing.ColorTranslator]::FromHtml($hex) }
function New-Brush([string]$hex) { New-Object System.Drawing.SolidBrush (New-Color $hex) }
function New-Pen([string]$hex, [float]$width) { New-Object System.Drawing.Pen (New-Color $hex), $width }

$bmp = New-Object System.Drawing.Bitmap 512, 512
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = 'AntiAlias'
$g.TextRenderingHint = 'AntiAliasGridFit'

# Background: dark blue-green, slightly lighter toward the bottom.
$rect = New-Object System.Drawing.Rectangle 0, 0, 512, 512
$bg = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, (New-Color '#0b2a33'), (New-Color '#123f45'), 90
$g.FillRectangle($bg, $rect)

# Title (two lines) and subtitle, centered.
$center = New-Object System.Drawing.StringFormat
$center.Alignment = 'Center'
$titleFont = New-Object System.Drawing.Font 'Segoe UI', 42, ([System.Drawing.FontStyle]::Bold), 'Pixel'
$subFont = New-Object System.Drawing.Font 'Segoe UI', 22, ([System.Drawing.FontStyle]::Regular), 'Pixel'
$labelFont = New-Object System.Drawing.Font 'Segoe UI', 17, ([System.Drawing.FontStyle]::Bold), 'Pixel'
$g.DrawString('Outpost Module', $titleFont, (New-Brush '#f2f7f5'), (New-Object System.Drawing.RectangleF 0, 18, 512, 56), $center)
$g.DrawString('Multi-Connections', $titleFont, (New-Brush '#f2f7f5'), (New-Object System.Drawing.RectangleF 0, 68, 512, 56), $center)
$g.DrawString('Side hallways between facing modules', $subFont, (New-Brush '#8fd3c4'), (New-Object System.Drawing.RectangleF 0, 128, 512, 32), $center)

# Diagram: four modules in a 2x2 layout. Parent links (grey) form a tree: A-B, A-C, C-D.
# The mod adds the side hallway B-D (blue, hatched, as the mod draws it on the in-game builder map), which the
# game alone never builds.
$moduleFill = New-Brush '#2f5866'
$moduleEdge = New-Pen '#9cc4cf' 3
$parentFill = New-Brush '#5d6b70'
$sideFill = New-Brush '#50a0ff'   # the mod's in-game side-link colour, RGB 80,160,255
$sideEdge = New-Pen '#c4e0ff' 2
$sideHatch = New-Pen '#c4e0ff' 2
$doorFill = New-Brush '#f0b44a'
$nameBrush = New-Brush '#e3eef0'

# Modules: x, y, w, h, name.
$modules = @(
    @(56, 186, 160, 120, 'Admin'),
    @(296, 186, 160, 120, 'Crew'),
    @(56, 362, 160, 110, 'Farming'),
    @(296, 362, 160, 110, 'Medical')
)

# Hallways first, so the module outlines draw over their ends.
# Parent links: Admin-Crew (left-right), Admin-Farming (up-down), Farming-Medical (left-right).
$g.FillRectangle($parentFill, 214, 228, 84, 36)
$g.FillRectangle($parentFill, 118, 304, 36, 60)
$g.FillRectangle($parentFill, 214, 399, 84, 36)
# The mod's side hallway: Crew-Medical (up-down).
$g.FillRectangle($sideFill, 358, 304, 36, 60)
# Diagonal hatching, clipped to the strip, like the builder map's side hallway strip.
$g.SetClip((New-Object System.Drawing.Rectangle 358, 304, 36, 60))
for ($k = -60; $k -lt 36; $k += 10) { $g.DrawLine($sideHatch, (358 + $k), 364, (358 + $k + 60), 304) }
$g.ResetClip()
$g.DrawRectangle($sideEdge, 358, 304, 36, 60)

foreach ($m in $modules) {
    $g.FillRectangle($moduleFill, $m[0], $m[1], $m[2], $m[3])
    $g.DrawRectangle($moduleEdge, $m[0], $m[1], $m[2], $m[3])
    $nameRect = New-Object System.Drawing.RectangleF $m[0], ($m[1] + $m[3] / 2 - 12), $m[2], 26
    $g.DrawString($m[4], $labelFont, $nameBrush, $nameRect, $center)
}

# Doorways: small amber marks where a hallway meets a module.
foreach ($d in @(@(212, 238), @(292, 238), @(212, 409), @(292, 409))) {
    $g.FillRectangle($doorFill, $d[0], $d[1], 8, 16)
}
foreach ($d in @(@(128, 302), @(128, 358))) {
    $g.FillRectangle($doorFill, $d[0], $d[1], 16, 8)
}
# The side hallway's doorways in blue.
$g.FillRectangle($sideFill, 368, 302, 16, 8)
$g.FillRectangle($sideFill, 368, 358, 16, 8)

# Label for the new link.
$tagFont = New-Object System.Drawing.Font 'Segoe UI', 16, ([System.Drawing.FontStyle]::Bold), 'Pixel'
$g.DrawString('NEW', $tagFont, (New-Brush '#50a0ff'), 402, 322)

# Legend along the bottom.
$legendFont = New-Object System.Drawing.Font 'Segoe UI', 15, ([System.Drawing.FontStyle]::Regular), 'Pixel'
$g.FillRectangle($parentFill, 92, 486, 22, 12)
$g.DrawString('parent link', $legendFont, $nameBrush, 120, 482)
$g.FillRectangle($sideFill, 268, 486, 22, 12)
$g.DrawString('added by the mod', $legendFont, $nameBrush, 296, 482)

$bmp.Save($outFile, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose()
$bmp.Dispose()
Write-Output $outFile
