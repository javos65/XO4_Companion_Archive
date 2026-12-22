# run_sim.ps1 - assemble and simulate the cpu6510 + uart6526 tests (Questa from Radiant 2026.1.1)
#   MODE 0: instruction test, RTL trace compared with the reference model sim6502.py
#   MODE 1: firmware fw6510.mem over the UART (output in uart_out.txt)
# Run from this folder:  .\run_sim.ps1
$qs  = 'C:\lscc\radiant\2026.1.1\questasim\win64'
$tl  = '..\tools'
python -I "$tl\asm6502.py" cputest.asm -o cputest.mem -l cputest.lst
python -I "$tl\asm6502.py" ..\fw\fw6510.asm -o ..\fw\fw6510.mem -l ..\fw\fw6510.lst
python -I "$tl\sim6502.py" cputest.mem ref_trace.txt
if (-not (Test-Path work)) { & "$qs\vlib.exe" work | Out-Null }
& "$qs\vlog.exe" -work work ..\rtl\cpu6502_core.v ..\rtl\cpu6510.v ..\..\uart6526\rtl\uart6526.v tb_cpu6510.v
& "$qs\vsim.exe" -c '-GMODE=0' '-GINIT_FILE=cputest.mem' work.tb_cpu6510 -do 'run -all; quit -f'
python -I "$tl\cmp_trace.py" ref_trace.txt rtl_trace.txt cputest.lst
& "$qs\vsim.exe" -c '-GMODE=1' '-GINIT_FILE=../fw/fw6510.mem' work.tb_cpu6510 -do 'run -all; quit -f'
Get-Content uart_out.txt
