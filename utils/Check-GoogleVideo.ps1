# Read-only network diagnostic. Writes reports and an edited COPY next to this script.
$ErrorActionPreference = 'Continue'

function Test-PublicIPv4([string]$value) {
    [System.Net.IPAddress]$parsed = $null
    if (-not [System.Net.IPAddress]::TryParse($value, [ref]$parsed)) { return $false }
    if ($parsed.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { return $false }
    $b = $parsed.GetAddressBytes()
    if ($b[0] -eq 0 -or $b[0] -eq 10 -or $b[0] -eq 127 -or $b[0] -ge 224) { return $false }
    if ($b[0] -eq 169 -and $b[1] -eq 254) { return $false }
    if ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) { return $false }
    if ($b[0] -eq 192 -and $b[1] -eq 168) { return $false }
    return $true
}

function Test-Https([string]$name, [string]$address, [string]$tlsVersion) {
    $tlsOptions = if ($tlsVersion -eq '1.2') { @('--tlsv1.2', '--tls-max', '1.2') } else { @('--tlsv1.3', '--tls-max', '1.3') }
    $curlArgs = @('--disable', '--noproxy', '*', '-4', '--http1.1', '--head', '--silent', '--show-error', '--connect-timeout', '4', '--max-time', '7', '--resolve', ($name + ':443:' + $address), '--output', 'NUL', '--write-out', 'GVRESULT:%{http_code}|%{remote_ip}|%{time_total}') + $tlsOptions + @('https://' + $name + '/')
    $captured = @(& $script:curlExe @curlArgs 2>&1)
    $exitCode = $LASTEXITCODE
    $output = ($captured | ForEach-Object { $_.ToString() }) -join ' '
    $m = [regex]::Match($output, 'GVRESULT:(\d{3})\|([^|\s]+)\|([\d.,]+)')
    $success = ($exitCode -eq 0 -and $m.Success -and $m.Groups[2].Value -eq $address -and $m.Groups[1].Value -ne '000')
    $status = if ($m.Success) { $m.Groups[1].Value } else { '' }
    $seconds = if ($m.Success) { $m.Groups[3].Value } else { '' }
    $errorText = if ($success) { '' } else { ($output -replace '\s+', ' ').Trim() }
    if ($errorText.Length -gt 240) { $errorText = $errorText.Substring(0, 240) }
    return [pscustomobject]@{ Success = $success; Http = $status; Seconds = $seconds; ExitCode = $exitCode; Error = $errorText }
}

try {
    $script:curlExe = (Get-Command curl.exe -ErrorAction Stop).Source
    if (-not (Get-Command Resolve-DnsName -ErrorAction SilentlyContinue)) { throw 'Resolve-DnsName is not available.' }
} catch {
    Write-Host ('Required Windows command missing: ' + $_.Exception.Message)
    exit 1
}

Write-Host 'This checks HTTPS replies from this PC. It does not prove video playback or packet interception.'
Write-Host 'The original AdGuard rules are never changed; an optional updated COPY is written to a results folder.'
Write-Host ''

$server = (Read-Host 'AdGuard Home DNS IP (press Enter to use this Windows system DNS)').Trim()
if ($server) {
    [System.Net.IPAddress]$parsedServer = $null
    if (-not [System.Net.IPAddress]::TryParse($server, [ref]$parsedServer)) {
        Write-Host 'Invalid DNS server IP; exiting without changing files.'
        exit 1
    }
} else {
    Write-Host 'Using system DNS; it may not be AdGuard Home or the DNS used by Firefox.'
}

$targets = [ordered]@{
    'rr3---sn-4g5e6ns6.googlevideo.com' = '173.194.187.8'
    'rr2---sn-0opvouxa-n8vl.googlevideo.com' = '94.228.193.45'
    'rr3---sn-aj5goc-5x.googlevideo.com' = '74.125.111.131'
    'rr5---sn-aj5go5-5p.googlevideo.com' = '74.125.111.117'
}
$extra = (Read-Host 'Optional extra googlevideo.com hostnames, separated by spaces (Enter to skip)').Trim()
if ($extra) {
    foreach ($item in ($extra -split '[,;\s]+')) {
        $name = $item.Trim().TrimEnd('.').ToLowerInvariant()
        if (-not $name) { continue }
        if ($name -notmatch '^[a-z0-9][a-z0-9.-]*\.googlevideo\.com$') {
            Write-Host ('Skipped invalid hostname: ' + $name)
        } elseif (-not $targets.Contains($name)) {
            if ($targets.Count -ge 8) { Write-Host 'Maximum 8 hosts per run.'; break }
            $targets[$name] = ''
        }
    }
}

$profileDetected = $false
try {
    $processes = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='winws.exe'" -ErrorAction Stop)
    Write-Host ("winws.exe processes found: {0}" -f $processes.Count)
    foreach ($process in $processes) {
        if (-not $process.CommandLine) { continue }
        $profiles = @($process.CommandLine -split '(?i)\s+--new(?:\s+|$)')
        foreach ($strategySection in $profiles) {
            if ($strategySection -match '(?i)--hostlist-domains(?:=|\s+)googlevideo\.com(?=\s|$)' -and
                $strategySection -match '(?i)--filter-tcp(?:=|\s+)443(?=\s|$)' -and
                $strategySection -match '(?i)--dpi-desync(?:=|\s+)fake,multisplit(?=\s|$)' -and
                $strategySection -match '(?i)--dpi-desync-fooling(?:=|\s+)badseq(?=\s|$)' -and
                $strategySection -match '(?i)--dpi-desync-split-pos(?:=|\s+)midsld(?=\s|$)' -and
                $strategySection -match '(?i)--dpi-desync-fake-tls(?:=|\s+)0x00000000(?=\s|$)') {
                $profileDetected = $true
            }
        }
    }
} catch {
    Write-Host ('Could not inspect winws processes: ' + $_.Exception.Message)
}
if ($profileDetected) {
    Write-Host 'Expected universal Googlevideo profile found in a running winws command line.'
    Write-Host 'This shows configuration only; it does not prove packet interception.'
} else {
    Write-Host 'Expected universal profile not detected. Tests can run, but no updated rules copy will be generated.'
}

$outDir = Join-Path $PSScriptRoot ('results-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$rows = @()
$chosen = @()
foreach ($name in $targets.Keys) {
    Write-Host ("`n--- {0} ---" -f $name)
    $dnsIps = @()
    try {
        $query = @{ Name = $name; Type = 'A'; DnsOnly = $true; NoHostsFile = $true; ErrorAction = 'Stop' }
        if ($server) { $query.Server = $server }
        $dnsIps = @(Resolve-DnsName @query | Where-Object { $_.Type -eq 'A' -and (Test-PublicIPv4 $_.IPAddress) } | Select-Object -ExpandProperty IPAddress -Unique)
    } catch {
        Write-Host ('DNS query did not return usable A records: ' + $_.Exception.Message)
    }
    if ($dnsIps.Count -gt 0) { Write-Host ('DNS IPv4: ' + ($dnsIps -join ', ')) } else { Write-Host 'DNS IPv4: no usable answer' }
    if ($dnsIps.Count -gt 2) { Write-Host 'Testing the first two DNS IPv4 answers plus the previous log address.' }
    $addresses = @($dnsIps | Select-Object -First 2)
    $old = [string]$targets[$name]
    if ($old -and (Test-PublicIPv4 $old) -and ($addresses -notcontains $old)) { $addresses += $old }
    $winner = $null
    foreach ($address in $addresses) {
        $address = [string]$address
        Write-Host ('Testing ' + $address + ' TLS 1.2...')
        $t12 = Test-Https $name $address '1.2'
        Write-Host ('Testing ' + $address + ' TLS 1.3...')
        $t13 = Test-Https $name $address '1.3'
        $both = ($t12.Success -and $t13.Success)
        Write-Host ("  TLS1.2={0} HTTP={1}; TLS1.3={2} HTTP={3}" -f $t12.Success, $t12.Http, $t13.Success, $t13.Http)
        $row = [pscustomobject]@{
            Hostname = $name; IP = $address; DNS_Server = $(if ($server) { $server } else { 'system' });
            Current_DNS_Answer = ($dnsIps -contains $address); Expected_Profile_Detected = $profileDetected;
            TLS12_HTTPS_Response = $t12.Success; TLS12_HTTP = $t12.Http; TLS12_Seconds = $t12.Seconds; TLS12_Error = $t12.Error;
            TLS13_HTTPS_Response = $t13.Success; TLS13_HTTP = $t13.Http; TLS13_Seconds = $t13.Seconds; TLS13_Error = $t13.Error
        }
        $rows += $row
        if (-not $winner -and $both) { $winner = $row }
    }
    if ($winner) { $chosen += $winner } else { Write-Host 'No tested IP passed both TLS checks; no rule will be proposed for this host.' }
}

$rows | Export-Csv -LiteralPath (Join-Path $outDir 'results.csv') -NoTypeInformation -Encoding UTF8
if ($profileDetected -and $chosen.Count -gt 0) {
    $source = Join-Path $PSScriptRoot 'adguard-user-rules-source.yaml'
    if (Test-Path -LiteralPath $source -PathType Leaf) {
        $content = [System.IO.File]::ReadAllText($source)
        $header = [regex]::Match($content, '(?m)^user_rules:[ \t]*(?:\r?\n|$)')
        if ($header.Success) {
            $newline = if ($content.Contains("`r`n")) { "`r`n" } else { "`n" }
            $accepted = @()
            foreach ($entry in $chosen) {
                $pattern = '(?m)^(?<pre>[ \t]*-[ \t]+)(?<ip>\d{1,3}(?:\.\d{1,3}){3})(?<gap>[ \t]+)(?<domain>' + [regex]::Escape($entry.Hostname) + ')(?<tail>[ \t]*)(?<cr>\r?)$'
                $existingRules = [regex]::Matches($content, $pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
                if ($existingRules.Count -gt 1) {
                    Write-Host ('Skipped duplicate existing rule: ' + $entry.Hostname)
                    continue
                }
                if ($existingRules.Count -eq 1) {
                    $match = $existingRules[0]
                    $replacement = $match.Groups['pre'].Value + $entry.IP + $match.Groups['gap'].Value + $match.Groups['domain'].Value + $match.Groups['tail'].Value + $match.Groups['cr'].Value
                    $content = $content.Substring(0, $match.Index) + $replacement + $content.Substring($match.Index + $match.Length)
                } elseif ($content.IndexOf($entry.Hostname, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    Write-Host ('Skipped existing rule with unsupported format: ' + $entry.Hostname)
                    continue
                } else {
                    $header = [regex]::Match($content, '(?m)^user_rules:[ \t]*(?:\r?\n|$)')
                    if (-not $header.Value.EndsWith("`n")) { $content += $newline; $header = [regex]::Match($content, '(?m)^user_rules:[ \t]*(?:\r?\n|$)') }
                    $at = $header.Index + $header.Length
                    $content = $content.Insert($at, ('  - ' + $entry.IP + ' ' + $entry.Hostname + $newline))
                }
                $accepted += $entry
            }
            if ($accepted.Count -gt 0) {
                $lines = @($accepted | ForEach-Object { $_.IP + ' ' + $_.Hostname })
                [System.IO.File]::WriteAllText((Join-Path $outDir 'adguard-passed-rules.txt'), (($lines -join $newline) + $newline), [System.Text.Encoding]::ASCII)
                [System.IO.File]::WriteAllText((Join-Path $outDir 'adguard-user-rules-updated.yaml'), $content, [System.Text.UTF8Encoding]::new($false))
                Write-Host ("`nGenerated rules for {0} host(s). They are candidates, not proof of video playback." -f $accepted.Count)
            }
        } else {
            Write-Host 'Source file has no user_rules header; no updated copy was created.'
        }
    } else {
        Write-Host 'Source rules file missing; no updated copy was created.'
    }
} else {
    Write-Host 'No updated rules copy generated: profile not detected or no IP passed both checks.'
}
Write-Host ('Results folder: ' + $outDir)
Write-Host 'TLS 1.3 may fail if this Windows curl/TLS backend does not support it.'
Write-Host 'HTTP 403 or 404 can be an HTTPS reply; they do not establish that video segments load.'
