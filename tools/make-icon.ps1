# Generates a 256x256 uncompressed (A8R8G8B8) DDS icon: dark background with a small bar chart.
param([Parameter(Mandatory = $true)][string]$Path)
$ErrorActionPreference = 'Stop'

$w = 256; $h = 256
$header = New-Object byte[] 128
function Set-U32([byte[]]$buf, [int]$offset, [uint32]$value) {
    [BitConverter]::GetBytes($value).CopyTo($buf, $offset)
}
[Text.Encoding]::ASCII.GetBytes('DDS ').CopyTo($header, 0)
Set-U32 $header 4 124                 # header size
Set-U32 $header 8 0x100F              # CAPS | HEIGHT | WIDTH | PITCH | PIXELFORMAT
Set-U32 $header 12 $h
Set-U32 $header 16 $w
Set-U32 $header 20 ($w * 4)           # pitch
Set-U32 $header 76 32                 # pixel format size
Set-U32 $header 80 0x41               # RGB | ALPHAPIXELS
Set-U32 $header 88 32                 # bits per pixel
Set-U32 $header 92 0x00FF0000         # R mask
Set-U32 $header 96 0x0000FF00         # G mask
Set-U32 $header 100 0x000000FF        # B mask
Set-U32 $header 104 4278190080        # A mask 0xFF000000 (hex literal would be a negative Int32 in PowerShell)
Set-U32 $header 108 0x1000            # CAPS_TEXTURE

# bars: x-start, x-end, height (0..1), color B,G,R
$bars = @(
    @(40, 76, 0.30, 90, 200, 90),
    @(92, 128, 0.45, 90, 200, 90),
    @(144, 180, 0.85, 60, 70, 230),
    @(196, 232, 0.35, 90, 200, 90)
)
$pixels = New-Object byte[] ($w * $h * 4)
for ($y = 0; $y -lt $h; $y++) {
    $fromBottom = ($h - 1 - $y) / ($h - 1)
    for ($x = 0; $x -lt $w; $x++) {
        $b = 46; $g = 38; $r = 32
        if ($fromBottom -gt 0.12 -and $fromBottom -lt 0.14 -and $x -gt 28 -and $x -lt 244) { $b = 200; $g = 200; $r = 200 }
        foreach ($bar in $bars) {
            if ($x -ge $bar[0] -and $x -lt $bar[1] -and $fromBottom -ge 0.14 -and $fromBottom -lt (0.14 + $bar[2] * 0.72)) {
                $b = $bar[3]; $g = $bar[4]; $r = $bar[5]
            }
        }
        $i = ($y * $w + $x) * 4
        $pixels[$i] = $b; $pixels[$i + 1] = $g; $pixels[$i + 2] = $r; $pixels[$i + 3] = 255
    }
}
$all = New-Object byte[] (128 + $pixels.Length)
$header.CopyTo($all, 0)
$pixels.CopyTo($all, 128)
[IO.File]::WriteAllBytes($Path, $all)
"Icon written: $Path"
