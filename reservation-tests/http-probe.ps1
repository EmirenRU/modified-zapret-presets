# Conservative HTTP reachability probes. PowerShell 5.1 compatible.
function Get-ProbeClassification {
 param([int]$ExitCode,[int]$HttpCode,[string]$Challenge)
 $transport='FAILED'; $application='NO_HTTP'; $category='ERROR'
 if ($HttpCode -ge 200) {
  if ($Challenge -eq 'challenge') {$application='CHALLENGE'}
  elseif ($HttpCode -eq 429) {$application='RATE_LIMIT'}
  elseif ($HttpCode -eq 401) {$application='AUTH_REQUIRED'}
  elseif ($HttpCode -eq 403) {$application='FORBIDDEN'}
  elseif ($HttpCode -eq 404) {$application='NOT_FOUND'}
  elseif ($HttpCode -eq 405) {$application='METHOD_NOT_ALLOWED'}
  elseif ($HttpCode -ge 500) {$application='SERVER_ERROR'}
  elseif ($HttpCode -ge 400) {$application='CLIENT_ERROR'}
  elseif ($HttpCode -ge 300) {$application='REDIRECT'}
  else {$application='SUCCESS'}
 }
 if ($ExitCode -eq 0 -and $HttpCode -ge 200) {
  $transport='HTTP_RECEIVED'
  $category='NEUTRAL'
  if ($application -eq 'SUCCESS') {$category='OK'}
 } elseif ($ExitCode -eq 6) {$transport='DNS_ERROR'}
 elseif ($ExitCode -eq 5) {$transport='PROXY_DNS_ERROR'}
 elseif ($ExitCode -eq 7) {$transport='CONNECT_ERROR'}
 elseif ($ExitCode -eq 28) {$transport='TIMEOUT'}
 elseif ($ExitCode -eq 35) {$transport='TLS_HANDSHAKE_ERROR'}
 elseif ($ExitCode -in @(51,58,60,77,83,90,91)) {$transport='TLS_CERT_ERROR'}
 elseif ($ExitCode -in @(1,4,48)) {$transport='UNSUPPORTED';$category='UNSUP'}
 elseif ($ExitCode -eq 63) {$transport='SIZE_LIMIT';$category='NEUTRAL'}
 elseif ($ExitCode -ne 0 -and $HttpCode -ge 200) {$transport='PARTIAL_HTTP'}
 elseif ($ExitCode -eq 0) {$transport='NO_FINAL_HTTP'}
 [pscustomobject]@{Transport=$transport;Application=$application;Category=$category}
}
function Get-ProbeCooldown {
 param([string]$RetryAfter,[datetimeoffset]$Now=[datetimeoffset]::UtcNow)
 $seconds=120.0; $numeric=0.0; $date=[datetimeoffset]::MinValue
 if ([double]::TryParse($RetryAfter,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$numeric)) {
  $seconds=[Math]::Max($seconds,$numeric)
 } elseif ([datetimeoffset]::TryParse($RetryAfter,[ref]$date)) {
  $seconds=[Math]::Max($seconds,($date-$Now).TotalSeconds)
 }
 # Very long Retry-After effectively skips the host for this run, without blocking the script.
 return [Math]::Min(31536000,[Math]::Max(120,$seconds))
}
function Invoke-ConservativeTargets {
 param($Targets,[string]$Config,[int]$TimeoutSeconds=8)
 $results=@()
 foreach ($target in $Targets) {
  if (-not $target.Url) {
   # Ping-only targets are diagnostic; they do not influence HTTP results.
   $pingResult='Timeout';$ping=$null
   try {
    $ping=New-Object System.Net.NetworkInformation.Ping
    $reply=$ping.Send([string]$target.PingTarget,1000)
    if ($reply.Status -eq 'Success') {$pingResult=([string]$reply.RoundtripTime)+' ms'}
   } catch {$pingResult='Unavailable'} finally {if ($ping) {$ping.Dispose()}}
   Write-Host "  $($target.Name) Ping: $pingResult (diagnostic only)" -ForegroundColor Cyan
   $results += [pscustomobject]@{Name=$target.Name;HttpTokens=@();PingResult=$pingResult;IsUrl=$false}
   continue
  }
  $hostName=([uri]$target.Url).DnsSafeHost
  $tests=@(@{Label='AUTO';Args=@()})
  if ($env:TEST_TLS_MATRIX -eq '1') {
   $tests=@(@{Label='TLS1.3';Args=@('--tlsv1.3','--tls-max','1.3')},@{Label='TLS1.2';Args=@('--tlsv1.2','--tls-max','1.2')})
  }
  $tokens=@()
  foreach ($test in $tests) {
   $now=[datetimeoffset]::UtcNow
   $row=[ordered]@{Time=$now.ToString('o');Config=$Config;Target=$target.Name;Url=$target.Url;Probe=$test.Label;Method='HEAD';HttpCode=0;CurlExit=-1;Transport='NOT_TESTED';Application='COOLDOWN';Category='NEUTRAL';RemoteIP='';DnsSeconds='';ConnectSeconds='';TlsSeconds='';TotalSeconds='';RetryAfter='';Challenge='';Error=''}
   if ($script:ProbeCooldown.ContainsKey($hostName) -and $script:ProbeCooldown[$hostName] -gt $now) {
    $row.Error='Deferred until '+$script:ProbeCooldown[$hostName].ToString('o')
   } else {
    # Sequential requests with a global gap: no runspace bursts, no automatic retries.
    Start-Sleep -Milliseconds 1500
    $headers=[IO.Path]::GetTempFileName();$errors=[IO.Path]::GetTempFileName()
    try {
     $methodArgs=@('--head')
     if ($env:TEST_METHOD -eq 'GET') {$methodArgs=@('--range','0-65535','--max-filesize','65536');$row.Method='GET'}
     $curlArgs=@('--disable','--noproxy','*','--http1.1','--silent','--show-error','--connect-timeout','4','--max-time',"$TimeoutSeconds",'--output','NUL','--dump-header',$headers,'--write-out','%{http_code}|%{remote_ip}|%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_total}')+$methodArgs+$test.Args+@([string]$target.Url)
     $savedPreference=$ErrorActionPreference
     try {
      $ErrorActionPreference='Continue'
      $PSNativeCommandUseErrorActionPreference=$false
      $output= & curl.exe @curlArgs 2> $errors
      $exitCode=$LASTEXITCODE
     } finally {$ErrorActionPreference=$savedPreference}
     $parts=([string]($output -join '')).Trim().Split('|')
     if ($parts.Count -eq 6 -and $parts[0] -match '^\d{3}$') {
      $row.HttpCode=[int]$parts[0];$row.RemoteIP=$parts[1];$row.DnsSeconds=$parts[2];$row.ConnectSeconds=$parts[3];$row.TlsSeconds=$parts[4];$row.TotalSeconds=$parts[5]
     }
     $row.CurlExit=$exitCode
     $row.Error=[IO.File]::ReadAllText($errors).Trim()
     # Store only diagnostic headers; no cookies or authentication headers in results.
     foreach ($line in (Get-Content -LiteralPath $headers)) {
      if ($line -match '^HTTP/') {$row.Challenge='';$row.RetryAfter=''}
      elseif ($line -match '^cf-mitigated:\s*(.+)$') {$row.Challenge=$matches[1].Trim()}
      elseif ($line -match '^Retry-After:\s*(.+)$') {$row.RetryAfter=$matches[1].Trim()}
     }
     $c=Get-ProbeClassification -ExitCode $row.CurlExit -HttpCode $row.HttpCode -Challenge $row.Challenge
     $row.Transport=$c.Transport;$row.Application=$c.Application;$row.Category=$c.Category
     if ($row.HttpCode -in @(403,429,503) -or $row.Challenge -eq 'challenge' -or $row.RetryAfter) {
      $seconds=Get-ProbeCooldown -RetryAfter $row.RetryAfter
      $script:ProbeCooldown[$hostName]=[datetimeoffset]::UtcNow.AddSeconds($seconds)
     }
    } catch {
     $row.Transport='PROBE_ERROR';$row.Application='UNKNOWN';$row.Category='ERROR';$row.Error=$_.Exception.Message+' '+$_.ScriptStackTrace
    } finally {Remove-Item -LiteralPath $headers,$errors -Force -ErrorAction SilentlyContinue}
   }
   [pscustomobject]$row | Export-Csv -LiteralPath $script:ProbeCsv -Append -NoTypeInformation -Encoding UTF8
   $tok="$($test.Label):$($row.Category)/$($row.Transport)/$($row.Application)/$($row.HttpCode)"
   $tokens+=$tok
   $color='Yellow';if ($row.Category -eq 'OK') {$color='Green'} elseif ($row.Category -eq 'ERROR') {$color='Red'}
   Write-Host "  $($target.Name) $tok" -ForegroundColor $color
  }
  $results += [pscustomobject]@{Name=$target.Name;HttpTokens=$tokens;PingResult='n/a';IsUrl=$true}
 }
 return $results
}
