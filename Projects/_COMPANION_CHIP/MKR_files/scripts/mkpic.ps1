param([string]$Img, [string]$FontStd, [string]$Out, [string]$Preview, [int]$BgRgb = 0x6888FF)
# Converts a picture into text-mode characters for the VIC:
#  - 16-entry palette: index 0 = background (transparent pixels), 1..15 from the picture colours
#  - every 8x8 cell gets 2 colours (fg / cell background), the best pair for that cell
#  - identical tiles (also inverted ones: fg and bg swapped) share one character
#  - characters go into codes 0x00-0x1F and 0x60-0x7F of the standard font (0x20-0x5F stay text)
Add-Type -AssemblyName System.Drawing
$bmp = [System.Drawing.Bitmap]::FromFile($Img)
[int]$CW = [math]::Floor($bmp.Width / 8); [int]$CH = [math]::Floor($bmp.Height / 8)
$W = $CW * 8; $H = $CH * 8
[int]$x0 = [math]::Floor(($bmp.Width - $W) / 2); [int]$y0 = [math]::Floor(($bmp.Height - $H) / 2)

# ---- pixels
$px = New-Object 'int[]' ($W * $H)                # -1 = transparent, else 0xRRGGBB
$hist = @{}
for ($y = 0; $y -lt $H; $y++) { for ($x = 0; $x -lt $W; $x++) {
    $c = $bmp.GetPixel($x + $x0, $y + $y0)
    if ($c.A -lt 128) { $px[$y * $W + $x] = -1; continue }
    $v = ([int]$c.R -shl 16) -bor ([int]$c.G -shl 8) -bor [int]$c.B
    $px[$y * $W + $x] = $v; $hist[$v] = 1 + [int]$hist[$v] } }
$bmp.Dispose()
function Get-Dist([int]$a, [int]$b) {
    $dr = (($a -shr 16) -band 255) - (($b -shr 16) -band 255)
    $dg = (($a -shr 8) -band 255) - (($b -shr 8) -band 255)
    $db = ($a -band 255) - ($b -band 255)
    return $dr * $dr + $dg * $dg + $db * $db }

# ---- palette: greedy by frequency, then k-means refinement
$pal = [System.Collections.Generic.List[int]]::new(); $pal.Add($BgRgb)
foreach ($e in ($hist.GetEnumerator() | Sort-Object Value -Descending)) {
    if ($pal.Count -ge 16) { break }
    $ok = $true; foreach ($p in $pal) { if ((Get-Dist $e.Key $p) -lt 48 * 48) { $ok = $false; break } }
    if ($ok) { $pal.Add([int]$e.Key) } }
for ($it = 0; $it -lt 3; $it++) {
    $sr = New-Object 'double[]' 16; $sg = New-Object 'double[]' 16; $sbl = New-Object 'double[]' 16; $sn = New-Object 'double[]' 16
    foreach ($e in $hist.GetEnumerator()) {
        $best = 1; $bd = [int]::MaxValue
        for ($i = 1; $i -lt $pal.Count; $i++) { $d = Get-Dist $e.Key $pal[$i]; if ($d -lt $bd) { $bd = $d; $best = $i } }
        $n = $e.Value; $k = [int]$e.Key
        $sr[$best] += $n * (($k -shr 16) -band 255); $sg[$best] += $n * (($k -shr 8) -band 255); $sbl[$best] += $n * ($k -band 255); $sn[$best] += $n }
    for ($i = 1; $i -lt $pal.Count; $i++) { if ($sn[$i] -gt 0) {
        $pal[$i] = ([int]($sr[$i] / $sn[$i]) -shl 16) -bor ([int]($sg[$i] / $sn[$i]) -shl 8) -bor [int]($sbl[$i] / $sn[$i]) } } }
while ($pal.Count -lt 16) { $pal.Add(0) }

# ---- index map
$idx = New-Object 'int[]' ($W * $H)
for ($i = 0; $i -lt $px.Length; $i++) {
    if ($px[$i] -lt 0) { $idx[$i] = 0; continue }
    $best = 1; $bd = [int]::MaxValue
    for ($j = 1; $j -lt 16; $j++) { $d = Get-Dist $px[$i] $pal[$j]; if ($d -lt $bd) { $bd = $d; $best = $j } }
    $idx[$i] = $best }

# ---- cells: best colour pair, bitmap (bit 7 = left), canonical form (row 0 bit 7 clear)
$cells = @()
for ($cy = 0; $cy -lt $CH; $cy++) { for ($cx = 0; $cx -lt $CW; $cx++) {
    $present = @{}
    for ($r = 0; $r -lt 8; $r++) { for ($c = 0; $c -lt 8; $c++) { $present[$idx[($cy * 8 + $r) * $W + $cx * 8 + $c]] = 1 } }
    $cols = @($present.Keys)
    if ($cols.Count -eq 1) { $cells += [pscustomobject]@{ Uni = $true; Fg = $cols[0]; Bg = $cols[0]; Rows = $null }; continue }
    $bestE = [double]::MaxValue; $fa = 0; $fb = 0
    for ($a = 0; $a -lt $cols.Count; $a++) { for ($b = $a + 1; $b -lt $cols.Count; $b++) {
        $e = 0
        for ($r = 0; $r -lt 8; $r++) { for ($c = 0; $c -lt 8; $c++) {
            $p = $pal[$idx[($cy * 8 + $r) * $W + $cx * 8 + $c]]
            $e += [math]::Min((Get-Dist $p $pal[$cols[$a]]), (Get-Dist $p $pal[$cols[$b]])) } }
        if ($e -lt $bestE) { $bestE = $e; $fa = $cols[$a]; $fb = $cols[$b] } } }
    $rows = New-Object 'byte[]' 8
    for ($r = 0; $r -lt 8; $r++) { $v = 0
        for ($c = 0; $c -lt 8; $c++) { $p = $pal[$idx[($cy * 8 + $r) * $W + $cx * 8 + $c]]
            if ((Get-Dist $p $pal[$fa]) -le (Get-Dist $p $pal[$fb])) { $v = $v -bor (0x80 -shr $c) } }
        $rows[$r] = $v }
    if ($rows[0] -band 0x80) { for ($r = 0; $r -lt 8; $r++) { $rows[$r] = $rows[$r] -bxor 0xFF }; $t = $fa; $fa = $fb; $fb = $t }
    $uni = $true; foreach ($v in $rows) { if ($v -ne 0) { $uni = $false } }
    if ($uni) { $cells += [pscustomobject]@{ Uni = $true; Fg = $fb; Bg = $fb; Rows = $null } }
    else { $cells += [pscustomobject]@{ Uni = $false; Fg = $fa; Bg = $fb; Rows = $rows } } } }

# ---- unique tiles, merged until they fit in 64 slots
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
    if ($c.Uni) { $scr += 0x20; $col += ($c.Bg -shl 4) -bor $c.Fg }
    else { $scr += $code[(Get-Key $c.Rows)]; $col += ($c.Bg -shl 4) -bor $c.Fg } }
$white = 0; $bd = [int]::MaxValue
for ($i = 1; $i -lt 16; $i++) { $d = Get-Dist 0xFFFFFF $pal[$i]; if ($d -lt $bd) { $bd = $d; $white = $i } }

# ---- header
$sb = [Text.StringBuilder]::new()
[void]$sb.AppendLine('/* font_pic.h - generated by mkpic.ps1 from a picture supplied by the user (internal test use only).')
[void]$sb.AppendLine(" * Picture $CW x $CH cells; $nUnique different tiles, $($tiles.Count) characters after merging.")
[void]$sb.AppendLine(' * font_pic = font_std with the picture tiles in codes 0x00-0x1F and 0x60-0x7F (0x20-0x5F: text).')
[void]$sb.AppendLine(' * pic_clut: index 0 = background, 1-15 = picture colours. Needs cell background mode (CR3 bit 3). */')
[void]$sb.AppendLine('#ifndef FONT_PIC_H_')
[void]$sb.AppendLine('#define FONT_PIC_H_')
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
[void]$sb.AppendLine('};')
[void]$sb.AppendLine('#endif')
[IO.File]::WriteAllText($Out, $sb.ToString())

# ---- preview of what the VIC will show (4 x 4 screen pixels per font pixel)
$pv = New-Object System.Drawing.Bitmap ($W * 4), ($H * 4)
for ($cy = 0; $cy -lt $CH; $cy++) { for ($cx = 0; $cx -lt $CW; $cx++) {
    $i = $cy * $CW + $cx; $rows = $font[$scr[$i]]; $fg = $pal[$col[$i] -band 15]; $bg = $pal[$col[$i] -shr 4]
    for ($r = 0; $r -lt 8; $r++) { for ($c = 0; $c -lt 8; $c++) {
        $v = if ($rows[$r] -band (0x80 -shr $c)) { $fg } else { $bg }
        $cc = [System.Drawing.Color]::FromArgb(255, ($v -shr 16) -band 255, ($v -shr 8) -band 255, $v -band 255)
        for ($dy = 0; $dy -lt 4; $dy++) { for ($dx = 0; $dx -lt 4; $dx++) { $pv.SetPixel(($cx * 8 + $c) * 4 + $dx, ($cy * 8 + $r) * 4 + $dy, $cc) } } } } } }
$pv.Save($Preview, [System.Drawing.Imaging.ImageFormat]::Png); $pv.Dispose()
"cells $CW x $CH, unique tiles $nUnique, characters $($tiles.Count), text colour index $white"
"palette: " + (($pal | ForEach-Object { '{0:X6}' -f $_ }) -join ' ')
