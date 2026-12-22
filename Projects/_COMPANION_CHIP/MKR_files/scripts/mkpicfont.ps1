param([string]$Img, [int]$Scale = 2, [string]$FontStd, [string]$Out, [string]$Preview,
      [int]$BgRgb = 0x6888FF, [int]$InBg = 0x6888FF, [string[]]$Outline = @('000000', '212121', '434343'), [int]$OutlineWeight = 12, [int]$BgWeight = 1)
# $BgWeight: how much a background pixel shown in another colour counts (use about 20 when the
# background is close to an outline colour, so background cells keep the background colour)
# Picture font for the VIC text mode from a picture that already has 15 colours + background
# (made by mkpic16.ps1; transparent pixels or pixels of colour $InBg are background, shown as
# $BgRgb = CLUT index 0). Unlike mkpic.ps1 the colours are
# not changed: the CLUT holds exactly the picture colours.
#  - the picture is enlarged $Scale x pixel-exact and padded with background to whole 8x8 cells
#    (centred left-right, bottom aligned)
#  - every cell gets 2 colours (fg / cell background). Cells with more colours get the pair with
#    the lowest error, where a lost outline pixel ($Outline colours) counts $OutlineWeight times,
#    so the black / dark-grey outline is kept and the fills give way
#  - identical tiles (also inverted) share one character; codes 0x00-0x1F and 0x60-0x7F
# Output has the same format as mkpic.ps1 (font_pic.h).
Add-Type -AssemblyName System.Drawing
$src = [System.Drawing.Bitmap]::FromFile($Img)
$SW = $src.Width; $SH = $src.Height
$AW = $SW * $Scale; $AH = $SH * $Scale
[int]$CW = [math]::Ceiling($AW / 8); [int]$CH = [math]::Ceiling($AH / 8); $W = $CW * 8; $H = $CH * 8
[int]$ox = [math]::Floor(($W - $AW) / 2); [int]$oy = $H - $AH
$sp = New-Object 'int[]' ($SW * $SH)
for ($y = 0; $y -lt $SH; $y++) { for ($x = 0; $x -lt $SW; $x++) { $c = $src.GetPixel($x, $y)
    $v = ([int]$c.R -shl 16) -bor ([int]$c.G -shl 8) -bor [int]$c.B
    $sp[$y * $SW + $x] = if ($c.A -lt 128 -or $v -eq $InBg) { $BgRgb } else { $v } } }   # background of the input -> $BgRgb
$src.Dispose()

# ---- palette: background first, then the picture colours by frequency
$hist = @{}; foreach ($v in $sp) { if ($v -ne $BgRgb) { $hist[$v] = 1 + [int]$hist[$v] } }
if ($hist.Count -gt 15) { throw "picture has $($hist.Count) colours + background; reduce it to 15 first (mkpic16.ps1)" }
$pal = @($BgRgb) + @($hist.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { [int]$_.Key })
while ($pal.Count -lt 16) { $pal += 0 }
$pidx = @{}; for ($i = 0; $i -lt $pal.Count; $i++) { if (-not $pidx.ContainsKey($pal[$i])) { $pidx[$pal[$i]] = $i } }
$isOut = @{}; foreach ($o in $Outline) { $v = [Convert]::ToInt32($o, 16); if ($pidx.ContainsKey($v)) { $isOut[$pidx[$v]] = 1 } }

# ---- index map of the enlarged, padded picture
$idx = New-Object 'int[]' ($W * $H)
for ($y = 0; $y -lt $H; $y++) { for ($x = 0; $x -lt $W; $x++) {
    $ax = $x - $ox; $ay = $y - $oy                # PowerShell names ignore case: not $X / $Y
    $idx[$y * $W + $x] = if ($ax -lt 0 -or $ay -lt 0 -or $ax -ge $AW -or $ay -ge $AH) { 0 } else {
        $pidx[$sp[[math]::Floor($ay / $Scale) * $SW + [math]::Floor($ax / $Scale)]] } } }
function Get-Dist([int]$a, [int]$b) {
    $dr = (($a -shr 16) -band 255) - (($b -shr 16) -band 255); $dg = (($a -shr 8) -band 255) - (($b -shr 8) -band 255); $db = ($a -band 255) - ($b -band 255)
    return 2 * $dr * $dr + 4 * $dg * $dg + 3 * $db * $db }
$dm = New-Object 'double[,]' 16, 16
for ($i = 0; $i -lt 16; $i++) { for ($j = 0; $j -lt 16; $j++) { $dm[$i, $j] = Get-Dist $pal[$i] $pal[$j] } }

# ---- cells
$cells = @(); $lostOut = 0; $multi = 0
for ($cy = 0; $cy -lt $CH; $cy++) { for ($cx = 0; $cx -lt $CW; $cx++) {
    $cnt = @{}
    for ($r = 0; $r -lt 8; $r++) { for ($c = 0; $c -lt 8; $c++) { $k = $idx[($cy * 8 + $r) * $W + $cx * 8 + $c]; $cnt[$k] = 1 + [int]$cnt[$k] } }
    $cols = @($cnt.Keys)
    if ($cols.Count -eq 1) { $cells += [pscustomobject]@{ Uni = $true; Fg = $cols[0]; Bg = $cols[0]; Rows = $null }; continue }
    if ($cols.Count -gt 2) { $multi++ }
    $bestE = [double]::MaxValue; $fa = 0; $fb = 0
    for ($a = 0; $a -lt $cols.Count; $a++) { for ($b = $a + 1; $b -lt $cols.Count; $b++) {
        $e = 0.0
        foreach ($k in $cols) { $wt = if ($k -eq 0) { $BgWeight } elseif ($isOut.ContainsKey($k)) { $OutlineWeight } else { 1 }
            $e += $cnt[$k] * $wt *[math]::Min($dm[$k, $cols[$a]], $dm[$k, $cols[$b]]) }
        if ($e -lt $bestE) { $bestE = $e; $fa = $cols[$a]; $fb = $cols[$b] } } }
    foreach ($k in $cols) { if ($isOut.ContainsKey($k) -and $k -ne $fa -and $k -ne $fb) { $lostOut += $cnt[$k] } }
    $rows = New-Object 'byte[]' 8
    for ($r = 0; $r -lt 8; $r++) { $v = 0
        for ($c = 0; $c -lt 8; $c++) { $k = $idx[($cy * 8 + $r) * $W + $cx * 8 + $c]
            if ($dm[$k, $fa] -le $dm[$k, $fb]) { $v = $v -bor (0x80 -shr $c) } }
        $rows[$r] = $v }
    if ($rows[0] -band 0x80) { for ($r = 0; $r -lt 8; $r++) { $rows[$r] = $rows[$r] -bxor 0xFF }; $t = $fa; $fa = $fb; $fb = $t }
    $uni = $true; foreach ($v in $rows) { if ($v -ne 0) { $uni = $false } }
    if ($uni) { $cells += [pscustomobject]@{ Uni = $true; Fg = $fb; Bg = $fb; Rows = $null } }
    else { $cells += [pscustomobject]@{ Uni = $false; Fg = $fa; Bg = $fb; Rows = $rows } } } }

# ---- unique tiles (an inverted tile is the same character with fg / bg swapped), merged to 64
function Get-Key([byte[]]$r) { ($r | ForEach-Object { '{0:X2}' -f $_ }) -join '' }
$tiles = [ordered]@{}
foreach ($c in $cells) { if (-not $c.Uni) { $k = Get-Key $c.Rows; if (-not $tiles.Contains($k)) { $tiles[$k] = $c.Rows } } }
$nUnique = $tiles.Count
function Get-Ham([byte[]]$a, [byte[]]$b, [bool]$inv) { $n = 0
    for ($r = 0; $r -lt 8; $r++) { $x = $a[$r] -bxor $b[$r]; if ($inv) { $x = $x -bxor 0xFF }
        for ($i = 0; $i -lt 8; $i++) { if ($x -band (1 -shl $i)) { $n++ } } }; return $n }
while ($tiles.Count -gt 64) {
    $keys = @($tiles.Keys); $bd = 999; $ka = $null; $kb = $null; $binv = $false
    for ($i = 0; $i -lt $keys.Count; $i++) { for ($j = $i + 1; $j -lt $keys.Count; $j++) {
        foreach ($inv in $false, $true) { $d = Get-Ham $tiles[$keys[$i]] $tiles[$keys[$j]] $inv
            if ($d -lt $bd) { $bd = $d; $ka = $keys[$i]; $kb = $keys[$j]; $binv = $inv } } } }
    foreach ($c in $cells) { if (-not $c.Uni -and (Get-Key $c.Rows) -eq $kb) {
        $c.Rows = $tiles[$ka]; if ($binv) { $t = $c.Fg; $c.Fg = $c.Bg; $c.Bg = $t } } }
    $tiles.Remove($kb) }

# ---- codes, font, screen map
$slots = @(0..0x1F) + @(0x60..0x7F)
$code = @{}; $n = 0; foreach ($k in $tiles.Keys) { $code[$k] = $slots[$n++] }
$font = [System.Collections.Generic.List[object]]::new()
$re = [regex]'(?m)^\s*\{\s*(0x[0-9A-Fa-f]{2}(?:\s*,\s*0x[0-9A-Fa-f]{2}){7})\s*\}'
foreach ($m in $re.Matches([IO.File]::ReadAllText($FontStd))) {
    [byte[]]$b = ($m.Groups[1].Value -split ',') | ForEach-Object { [Convert]::ToByte($_.Trim(), 16) }; $font.Add($b) }
foreach ($k in $tiles.Keys) { $font[$code[$k]] = $tiles[$k] }
$scr = @(); $col = @()
foreach ($c in $cells) {
    $scr += if ($c.Uni) { 0x20 } else { $code[(Get-Key $c.Rows)] }
    $col += ($c.Bg -shl 4) -bor $c.Fg }
$white = 1; $bd = [int]::MaxValue
for ($i = 1; $i -lt 16; $i++) { $d = Get-Dist 0xFFFFFF $pal[$i]; if ($d -lt $bd) { $bd = $d; $white = $i } }

# ---- header (same format as mkpic.ps1)
$sb = [Text.StringBuilder]::new()
[void]$sb.AppendLine('/* font_pic.h - generated by mkpicfont.ps1 from a picture supplied by the user (internal test use only).')
[void]$sb.AppendLine(" * Picture ${Scale}x pixel-exact, $CW x $CH cells; $nUnique different tiles, $($tiles.Count) characters after merging.")
[void]$sb.AppendLine(' * 15 picture colours + background, exact; 2 colours per cell, black / dark-grey outline first.')
[void]$sb.AppendLine(' * font_pic = font_std with the picture tiles in codes 0x00-0x1F and 0x60-0x7F (0x20-0x5F: text).')
[void]$sb.AppendLine(' * pic_clut: index 0 = background, 1-15 = picture colours. Needs cell background mode (CR3 bit 3). */')
[void]$sb.AppendLine('#ifndef FONT_PIC_H_'); [void]$sb.AppendLine('#define FONT_PIC_H_')
[void]$sb.AppendLine("const uint8_t PIC_W = $CW, PIC_H = $CH, PIC_BG = 0, PIC_TEXT = $white;")
[void]$sb.AppendLine('static const uint32_t pic_clut[16] = {')
[void]$sb.AppendLine('    ' + (($pal | ForEach-Object { '0x{0:X6}' -f $_ }) -join ', ') + ' };')
[void]$sb.AppendLine("static const uint8_t pic_scr[$($CW * $CH)] = {")
for ($y = 0; $y -lt $CH; $y++) { [void]$sb.AppendLine('    ' + (($scr[($y * $CW)..($y * $CW + $CW - 1)] | ForEach-Object { '0x{0:X2}' -f $_ }) -join ', ') + ',') }
[void]$sb.AppendLine('};')
[void]$sb.AppendLine("static const uint8_t pic_col[$($CW * $CH)] = {")
for ($y = 0; $y -lt $CH; $y++) { [void]$sb.AppendLine('    ' + (($col[($y * $CW)..($y * $CW + $CW - 1)] | ForEach-Object { '0x{0:X2}' -f $_ }) -join ', ') + ',') }
[void]$sb.AppendLine('};')
[void]$sb.AppendLine('static const uint8_t font_pic[128][8] = {')
for ($c = 0; $c -lt 128; $c++) { [void]$sb.AppendLine(('    {{ {0} }},  /* 0x{1:X2} */' -f (($font[$c] | ForEach-Object { '0x{0:X2}' -f $_ }) -join ', '), $c)) }
[void]$sb.AppendLine('};'); [void]$sb.AppendLine('#endif')
[IO.File]::WriteAllText($Out, $sb.ToString())

# ---- preview: what the VIC shows (left) next to the exact picture (right), 4 x 4 per pixel
$pv = New-Object System.Drawing.Bitmap(($W * 8 + 16), ($H * 4))
$gg = [System.Drawing.Graphics]::FromImage($pv); $gg.Clear([System.Drawing.Color]::FromArgb(40, 40, 40)); $gg.Dispose()
function Set-Block($bx, $by, $v) { $cc = [System.Drawing.Color]::FromArgb(255, ($v -shr 16) -band 255, ($v -shr 8) -band 255, $v -band 255)
    for ($dy = 0; $dy -lt 4; $dy++) { for ($dx = 0; $dx -lt 4; $dx++) { $pv.SetPixel($bx + $dx, $by + $dy, $cc) } } }
for ($cy = 0; $cy -lt $CH; $cy++) { for ($cx = 0; $cx -lt $CW; $cx++) {
    $i = $cy * $CW + $cx; $rows = $font[$scr[$i]]; $fg = $pal[$col[$i] -band 15]; $bg = $pal[$col[$i] -shr 4]
    for ($r = 0; $r -lt 8; $r++) { for ($c = 0; $c -lt 8; $c++) {
        $v = if ($rows[$r] -band (0x80 -shr $c)) { $fg } else { $bg }
        Set-Block (($cx * 8 + $c) * 4) (($cy * 8 + $r) * 4) $v
        Set-Block ($W * 4 + 16 + ($cx * 8 + $c) * 4) (($cy * 8 + $r) * 4) $pal[$idx[($cy * 8 + $r) * $W + $cx * 8 + $c]] } } } }
$pv.Save($Preview, [System.Drawing.Imaging.ImageFormat]::Png); $pv.Dispose()
"scale $Scale : cells $CW x $CH, cells with more than 2 colours $multi, unique tiles $nUnique, characters $($tiles.Count), outline pixels lost $lostOut"
