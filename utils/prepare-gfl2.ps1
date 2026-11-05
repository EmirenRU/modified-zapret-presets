$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$bin = Join-Path $root 'bin'
$config = Join-Path $bin 'gfl2-full-alt2.args'
$temp = "$config.$([guid]::NewGuid()).tmp"
try {
    $options = foreach ($option in (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'gfl2-full-alt2.template'))) {
        $value = $option.Replace('%GameFilterTCP%', $env:GameFilterTCP).Replace('%GameFilterUDP%', $env:GameFilterUDP)
        if ($value -match '^(--[^=]+)=(.+\.(?:bin|txt))$') {
            $flag = $Matches[1]
            $file = (Get-Item -LiteralPath (Join-Path $bin $Matches[2])).FullName.Replace('\','/')
            $value = $flag + '="' + $file + '"'
        }
        $value
    }
    $encoding = New-Object System.Text.UTF8Encoding($false)
    $exe = Join-Path $bin 'winws.exe'
    [IO.File]::WriteAllLines($temp, [string[]](@('--dry-run') + $options), $encoding)
    & $exe "@$temp"
    if ($LASTEXITCODE -ne 0) { throw "winws rejected the profile (exit $LASTEXITCODE)." }
    [IO.File]::WriteAllLines($temp, [string[]]$options, $encoding)
    if ([IO.File]::Exists($config)) { [IO.File]::Replace($temp,$config,"$temp.bak"); [IO.File]::Delete("$temp.bak") }
    else { [IO.File]::Move($temp,$config) }
} catch {
    Write-Error $_ -ErrorAction Continue
    exit 1
} finally {
    if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
}
