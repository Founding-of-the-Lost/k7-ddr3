# M1 hardware run: DDR3 bring-up on the K7 Base C card. Run as Administrator.
# 1. Disable the MCPU PCIe device in Windows (so no driver touches it while it disappears).
# 2. JTAG-load the memtest bitstream into FPGA SRAM (no flash write).
# 3. ddrinit.exe over the board CH340 UART: LiteDRAM init + leveling, then gateware BIST over 1 GiB.
# 4. Reload v37 from flash (FPGA back to the normal image; PCIe needs a PC restart to come back).
# After the restart: pnputil /enable-device "<id>" (printed below) and re-enable test signing if needed.
param([string]$Bit = "$PSScriptRoot\image\memtest-80.bit", [int]$MiB = 1024, [string]$Port = "", [switch]$NoLoad, [switch]$NoReload, [string]$Exe = "ddrinit.exe", [string]$Mode = "")
$ErrorActionPreference = 'Stop'
$vivado = 'C:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat'
# The board's own UART is a CH340E on the USB-C labelled "UART" (P2). Never guess a port: COM12 (CP210x) is NOT this board.
if (-not $Port) {
    $ch = Get-PnpDevice -PresentOnly | Where-Object { $_.FriendlyName -match 'CH340|CH341|CH9102' -and $_.FriendlyName -match '\((COM\d+)\)' }
    if (@($ch).Count -ne 1) { Write-Host "No single CH340 serial port found. Plug the board's UART USB-C (P2) into the PC, or pass -Port COMn."; exit 6 }
    $Port = [regex]::Match($ch.FriendlyName, 'COM\d+').Value
}
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$out = "$PSScriptRoot\results\hw-$stamp"
New-Item -ItemType Directory -Force $out | Out-Null
Start-Transcript "$out\run.log" | Out-Null
"bitstream: $Bit  sha256 $((Get-FileHash $Bit).Hash)  port: $Port"

if (-not $NoLoad) {
    # any present instance, also one in an error state (e.g. Code 52 with test signing off): disable it before it vanishes
    $devs = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -like 'PCI\VEN_10EE&DEV_7021*' }
    foreach ($d in $devs) {
        "disabling $($d.InstanceId)"
        pnputil /disable-device "$($d.InstanceId)" | Out-Host
        $d.InstanceId | Out-File -Append "$out\disabled-devices.txt"
    }
    Push-Location $out
    & $vivado -mode batch -nojournal -log "$out\load.log" -source "$PSScriptRoot\load-memtest-sram.tcl" -tclargs $Bit | Select-String 'MEMTEST_SRAM_LOAD|ERROR' | Out-Host
    Pop-Location
    Start-Sleep -Seconds 2
}

$ErrorActionPreference = 'Continue'
$dargs = @($Port, $MiB); if ($Mode) { $dargs += $Mode }
& "$PSScriptRoot\host\$Exe" @dargs 2>&1 | ForEach-Object { "$_" } | Tee-Object "$out\ddrinit.txt" | Out-Host
"ddrinit exit code: $LASTEXITCODE"

if (-not $NoReload) {
    Push-Location $out
    & $vivado -mode batch -nojournal -log "$out\reload.log" -source "$PSScriptRoot\reload-from-flash.tcl" | Select-String 'DONE=|ERROR' | Out-Host
    Pop-Location
}
""
"Next: restart the PC, then (as admin) re-enable the card:"
Get-Content "$out\disabled-devices.txt" -ErrorAction SilentlyContinue | ForEach-Object { "  pnputil /enable-device `"$_`"" }
Stop-Transcript | Out-Null
