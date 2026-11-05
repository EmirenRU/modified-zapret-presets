[CmdletBinding()]
param(
 [ValidateSet('List','Benchmark','Run')][string]$Mode='List',
 [string[]]$Profiles=@('plain-split','general','general-alt9','single-4pda-md5sig','general-fake-tls-auto-alt3'),
 [switch]$Full, [switch]$IPv6,
 [string[]]$Services=@(),
 [ValidateRange(1,10)][int]$Repeats=1,
 [ValidateRange(3,60)][int]$Timeout=8
)
$ErrorActionPreference='Stop'
Set-Location -LiteralPath $PSScriptRoot
$catalog=@(Get-Content -LiteralPath '.\profiles.json' -Raw | ConvertFrom-Json)
if ($Mode -eq 'List') { $catalog | Select-Object id,kind,source | Format-Table -AutoSize; exit }
$selected=@($catalog | Where-Object { $_.id -in $Profiles })
if ($Profiles -contains 'all') { $selected=@($catalog | Where-Object kind -eq 'HTTPS') }
elseif ($selected.Count -ne @($Profiles | Select-Object -Unique).Count) { throw 'Unknown profile. Use -Mode List.' }
if ($Mode -eq 'Run' -and $selected.Count -ne 1) { throw 'Run requires exactly one profile.' }
if ($Mode -eq 'Benchmark' -and @($selected | Where-Object kind -ne 'HTTPS').Count) { throw 'QUIC and VOICE require manual testing with -Mode Run.' }
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Open PowerShell as administrator.' }
if (Get-Process -Name winws,winws2 -ErrorAction SilentlyContinue) { throw 'Stop your existing zapret instance/service first. This tool will not stop it for you.' }
$exe=(Resolve-Path '..\bin\winws.exe').Path
$targets=@(Import-Csv '.\targets.csv')
if ($Services.Count -gt 0) {
 $targets=@($targets | Where-Object { $_.Service -in $Services })
 if ($targets.Count -eq 0) { throw 'No targets match -Services.' }
} elseif (-not $Full) { $targets=@($targets | Where-Object Quick -eq 'true') }
$stamp=Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$dir=New-Item -ItemType Directory -Path (Join-Path $PSScriptRoot "results\$stamp")
$csv=Join-Path $dir.FullName 'results.csv'
$family='-4'; if ($IPv6) {$family='-6'}
if ($Mode -eq 'Benchmark') { $null=Get-Command curl.exe -ErrorAction Stop }
$exclusions=' --hostlist-exclude="..\lists\list-exclude.txt" --hostlist-exclude="..\lists\list-exclude-user.txt" --ipset-exclude="..\lists\ipset-exclude.txt" --ipset-exclude="..\lists\ipset-exclude-user.txt"'
function Start-Profile($profile) {
 $argsText=switch ($profile.kind) {
  'HTTPS' {'--wf-tcp=443 --filter-tcp=443 --hostlist="hosts.txt"'}
  'QUIC' {'--wf-udp=443 --filter-udp=443 --hostlist="hosts.txt"'}
  'VOICE' {'--wf-udp=19294-19344,50000-50100 --filter-udp=19294-19344,50000-50100 --filter-l7=discord,stun'}
 }
 $argsText+=$exclusions+' '+$profile.args
 $argsText | Set-Content -LiteralPath (Join-Path $dir.FullName ($profile.id+'.args.txt'))
 $p=Start-Process -FilePath $exe -ArgumentList $argsText -WorkingDirectory $PSScriptRoot -PassThru -NoNewWindow -RedirectStandardOutput (Join-Path $dir.FullName ($profile.id+'.stdout.log')) -RedirectStandardError (Join-Path $dir.FullName ($profile.id+'.stderr.log'))
 Start-Sleep -Milliseconds 1200
 if ($p.HasExited) { throw "Profile $($profile.id) exited ($($p.ExitCode)). See its logs." }
 return $p
}
function Measure-Targets([string]$name,$process) {
 foreach ($target in $targets) {
  for ($trial=1;$trial -le $Repeats;$trial++) {
   if ($null -ne $process -and $process.HasExited) {throw "Profile $name stopped during testing. Results incomplete."}
   $errorFile=Join-Path $dir.FullName 'curl-last-error.txt'
   # Fresh direct connection; retain certificate verification; no redirect following.
   $curlArgs=@('--disable','--noproxy','*',$family,'--http1.1','--silent','--show-error','--connect-timeout','4','--max-time',"$Timeout",'--output','NUL','--write-out','%{http_code}|%{remote_ip}|%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_total}',[string]$target.Url)
   $savedPreference=$ErrorActionPreference
   try {
    $ErrorActionPreference="Continue"
    $metric= & curl.exe @curlArgs 2> $errorFile
    $exitCode=$LASTEXITCODE
   } finally { $ErrorActionPreference=$savedPreference }
   $parts=([string]($metric -join '')).Split('|')
   if ($parts.Count -ne 6) {$parts=@('000','','','','','')}
   $status='transport-error'
   if ($exitCode -eq 0 -and $parts[0] -ne '000') {
    $status='http-error-or-policy'
    if ([int]$parts[0] -lt 400) {$status='http-response'}
   }
   $row=[pscustomobject]@{Time=(Get-Date -Format o);Profile=$name;Family=$family;Service=$target.Service;Url=$target.Url;Trial=$trial;CurlExit=$exitCode;HttpCode=$parts[0];RemoteIP=$parts[1];DnsSeconds=$parts[2];ConnectSeconds=$parts[3];TlsSeconds=$parts[4];TotalSeconds=$parts[5];Result=$status;Error=((Get-Content -LiteralPath $errorFile -Raw -ErrorAction SilentlyContinue) -replace '[\r\n]+',' ')}
   $row | Export-Csv -LiteralPath $csv -NoTypeInformation -Append -Encoding UTF8
   Write-Host "$name | $($target.Service) | $($parts[0]) | curl=$exitCode"
  }
 }
}
$owned=$null
try {
 if ($Mode -eq 'Run') {
  $owned=Start-Profile $selected[0]
  Write-Host 'Profile running. Test in browser/app. Close that app connection before switching profiles.'
  $null=Read-Host 'Press Enter to stop this test profile'
 } else {
  Write-Host 'Disable WARP and v2rayN TUN for an ISP-path comparison. Curl bypasses explicit proxies, not TUN routing.'
  Measure-Targets 'baseline-before' $null
  foreach ($profile in $selected) {
   try { $owned=Start-Profile $profile; Measure-Targets $profile.id $owned }
   finally { if ($null -ne $owned -and -not $owned.HasExited) { Stop-Process -Id $owned.Id -Force }; $owned=$null }
   Start-Sleep -Milliseconds 400
  }
  Measure-Targets 'baseline-after' $null
  Write-Host "Results: $csv"
 }
} finally {
 if ($null -ne $owned -and -not $owned.HasExited) { Stop-Process -Id $owned.Id -Force }
}
