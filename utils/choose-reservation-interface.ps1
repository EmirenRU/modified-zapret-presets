$ErrorActionPreference = 'Stop'
$path = Join-Path $PSScriptRoot 'vpn-adapters.txt'
$adapters = @(Get-NetAdapter | Where-Object Status -eq 'Up' | Sort-Object ifIndex)
Write-Host '0: All physical interfaces (automatic)'
for ($i=0; $i -lt $adapters.Count; $i++) {
    Write-Host ("{0}: {1} (ifIndex {2})" -f ($i+1), $adapters[$i].Name, $adapters[$i].ifIndex)
}
$index = 0
if (-not [int]::TryParse((Read-Host 'Choose an interface'), [ref]$index) -or $index -lt 0 -or $index -gt $adapters.Count) {throw 'Invalid selection'}
$name = if ($index) {$adapters[$index-1].Name} else {''}
[IO.File]::WriteAllText($path, $name, [Text.Encoding]::UTF8)
Write-Host 'Saved. Start Reservation-GFL2-Physical.bat as administrator.'
