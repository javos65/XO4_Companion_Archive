param([string]$Src, [string]$C64File, [string]$Out)
# font8x8_basic: bit 0 = left pixel -> VIC: bit 7 = left pixel. Codes 0x00-0x1F come from font_c64.
function Get-Rows([string]$file) {
    $rows = [System.Collections.Generic.List[object]]::new()
    $re = [regex]'(?m)^\s*\{\s*(0x[0-9A-Fa-f]{2}(?:\s*,\s*0x[0-9A-Fa-f]{2}){7})\s*\}'
    foreach ($m in $re.Matches([IO.File]::ReadAllText($file))) {
        [byte[]]$b = ($m.Groups[1].Value -split ',') | ForEach-Object { [Convert]::ToByte($_.Trim(), 16) }
        $rows.Add($b)
    }
    return ,$rows
}
function Reverse-Bits([byte]$b) { $r = 0; for ($i = 0; $i -lt 8; $i++) { if ($b -band (1 -shl $i)) { $r = $r -bor (0x80 -shr $i) } }; return $r }
$std = Get-Rows $Src
$c64 = Get-Rows $C64File
if ($std.Count -ne 128 -or $c64.Count -ne 128) { throw "rows: std $($std.Count), c64 $($c64.Count)" }
$sb = [Text.StringBuilder]::new()
[void]$sb.AppendLine('/* font_std.h - "Standard" 8x8 font (IBM PC style) for the VIC, bit 7 = left pixel.')
[void]$sb.AppendLine(' * Codes 0x20-0x7F: font8x8_basic by Daniel Hepper (github.com/dhepper/font8x8), Public Domain,')
[void]$sb.AppendLine(' * based on the public domain IBM VGA font; bit order reversed (source has bit 0 = left pixel).')
[void]$sb.AppendLine(' * Codes 0x00-0x1F: the extra symbols of font_c64.h (empty in the source font). */')
[void]$sb.AppendLine('#ifndef FONT_STD_H_')
[void]$sb.AppendLine('#define FONT_STD_H_')
[void]$sb.AppendLine('static const uint8_t font_std[128][8] = {')
for ($c = 0; $c -lt 128; $c++) {
    $r = if ($c -lt 0x20) { $c64[$c] } else { $std[$c] | ForEach-Object { Reverse-Bits $_ } }
    $hex = ($r | ForEach-Object { '0x{0:X2}' -f $_ }) -join ', '
    [void]$sb.AppendLine(('    {{ {0} }},  /* 0x{1:X2} */' -f $hex, $c))
}
[void]$sb.AppendLine('};')
[void]$sb.AppendLine('#endif')
[IO.File]::WriteAllText($Out, $sb.ToString())
# print 'A' as a picture for a check
foreach ($b in ($std[0x41] | ForEach-Object { Reverse-Bits $_ })) { $s = ''; for ($i = 7; $i -ge 0; $i--) { $s += if ($b -band (1 -shl $i)) { '#' } else { '.' } }; $s }
