# Zapret comparison and test lab

## Start

1. Extract the whole archive. Keep `lab` inside `zapret`; it uses the existing bin and lists folders.
2. Stop the existing zapret instance/service. For a direct ISP test, disable WARP and v2rayN TUN. Explicit proxies are bypassed by the curl probe; TUN routes are not.
3. Right-click `lab/Quick-Test.bat` -> Run as administrator. It tests five HTTPS strategies across eight endpoints, plus before/after baselines. Worst case is roughly eight minutes at the default timeout.
4. Review `lab/results/<timestamp>/results.csv` and logs. Compare each endpoint with its own baseline. Do not select a winner by counting HTTP 200 alone.

PowerShell commands, from this lab folder in an administrator terminal:

```powershell
# List all 31 profiles
.\Test-Lab.ps1 -Mode List
# Quick set with repeat measurements
.\Test-Lab.ps1 -Mode Benchmark -Repeats 3
# All HTTPS strategies, all 38 endpoints: potentially several hours
.\Test-Lab.ps1 -Mode Benchmark -Profiles all -Full -Repeats 3
# A targeted selection
.\Test-Lab.ps1 -Mode Benchmark -Profiles single-4pda-md5sig,plain-split -Full
# Separate IPv6 run; requires working IPv6
.\Test-Lab.ps1 -Mode Benchmark -Profiles plain-split -IPv6
# Hold ONE profile active for application testing; Enter stops it
.\Test-Lab.ps1 -Mode Run -Profiles general-alt9
.\Test-Lab.ps1 -Mode Run -Profiles quic-google-6
.\Test-Lab.ps1 -Mode Run -Profiles voice-active
```

If execution policy blocks the commands, use the same process-scoped `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Test-Lab.ps1 ...` invocation as the launcher. No persistent policy change is needed.

## What was found in your supplied archive

- Both folders have identical winws.exe, cygwin1.dll, WinDivert.dll and WinDivert64.sys bytes. This is a configuration comparison, not a newer engine upgrade.
- All 23 BAT files under `zapret/modified-zapret-presets` match the corresponding supplied files, including service.bat. The nested general presets resolve bin/lists relative to that nested folder, where those folders do not exist. They also reference list-google.txt, absent from your lists directory. Copying these BATs directly is insufficient.
- Reservation-2.3 and Main use `--dpi-desync-fake-quic` in the Discord TCP rule. It does not configure the TLS fake for that rule.
- Several earlier service-specific rules omit exclusions. Exclusions on later general rules do not make earlier rules honor them.
- General-user is repeated in the Pixiv rules after already being matched by earlier general rules. This makes that part of the later rule redundant.
- Minecraft port 25565 is in a TCP profile but not explicitly in the capture list; it is only captured when the broad game range is enabled.
- Your game setting can capture ports 1024-65535. Keep that broad scope out of initial HTTPS comparisons.
- A host filter for cloudflare.com/cloudflare.net does not cover arbitrary sites hosted behind Cloudflare. nginx.emiren.org needs its own host match (included in this lab).

`Reservation-2.3-lab-fixed.bat` is a separate experimental derivative in the zapret root. It corrects the Discord TLS payload option, adds ts fooling for that fake, adds exclusions to every rule, removes duplicated general-user from Pixiv, explicitly captures TCP 25565, quotes the bin directory, and omits the update check. It retains the rest of your mixed strategy and existing game setting. It is not an established best profile; test it manually after the isolated comparisons. Its existing service helper may change TCP settings, as in your original launchers. The lab runner itself does not call that helper or install a service.

## What was borrowed

The 26 HTTPS candidates comprise 21 distinct general TCP strategies from the supplied zapret-discord-youtube snapshot and five controlled additions. ALT2/ALT6 duplicate strategies collapse to one candidate. ALT5 has no equivalent general host-list TCP rule and is not extracted. Candidates include split/overlap, fake + split/disorder, hostfakesplit, timestamp/MD5/badseq fooling and automatic fake TLS modifications. The HTTPS lab removes HTTP-only fake options and keeps only port 443: these are isolated strategy comparisons, not full upstream presets.

Three QUIC profiles vary repeats 2/6/11 with one fixed payload. Two voice profiles compare your payload choice with ACTIVE_DISCORD_UDP from the supplied counterpart. These are manual-only candidates. The three single-4pda profiles use one supplied TLS blob, no extra concatenated fake and no padencap. They do not disable ML-KEM in the browser's real handshake.

## Coverage and results

Targets: Discord, YouTube, Google, Cloudflare, X, Pixiv, GitHub, Steam, Microsoft, Minecraft, Telegram, Twitch and two controls. Edit targets.csv to add URLs and hosts.txt to add their hostnames; both are required. Existing user host lists were combined into the lab hosts file. Existing exclusions are honored and can intentionally bypass a target.

Probe: fresh curl HTTPS GET, explicit direct mode, certificate verification enabled, HTTP/1.1, IPv4 by default, no redirect following, bounded timeouts. CSV records DNS/connect/TLS/total durations, remote IP, HTTP status, curl exit code and error. HTTPS-only candidates deliberately do not touch QUIC, HTTP port 80, Discord voice, or arbitrary game traffic.

- `http-response` means curl completed and returned HTTP below 400; a redirect is not proof the destination works.
- `http-error-or-policy` means a completed HTTP 4xx/5xx response. A 403/404/429 at a CDN/API root can be expected or can indicate an application restriction. Inspect the service manually.
- `transport-error` includes DNS, TLS, connection and transfer failures; consult CurlExit and Error. Partial HTTP headers do not make a failed transfer pass.
- A TCP connection timing out before TLS may be an IP/routing issue; changing TLS payloads may not help.
- A positive result does not prove Microsoft Store login, WebSocket connectivity, streaming throughput or voice.

Manual validation after selecting HTTPS candidates:

| Service | Required application check |
|---|---|
| YouTube | Play several videos; seek; observe buffering and Stats for nerds transport; test QUIC separately |
| Discord | Login, images, gateway reconnect, voice join/send/receive for several minutes |
| Cloudflare | Test both cloudflare.com and the actual failing host |
| Microsoft | Store sign-in and a small download; browser success is insufficient |
| Games | Login, matchmaking, joining and several minutes in-session |
| Pixiv/X | Feed and original-size images |
| Minecraft | Launcher authentication and server connection |

For QUIC testing, verify h3 in browser developer tools; HTTP/2 fallback can mask a failed QUIC test. Voice-only candidates leave HTTPS untouched, so they require working control/signalling connectivity. Close/reopen apps between candidates to avoid persistent connections. After a stable candidate is found, repeat with WARP/v2rayN in the intended arrangement and record that separately.

## Validation and provenance

Original uploaded files remain unchanged. Added files only: this lab and Reservation-2.3-lab-fixed.bat. Core binaries are reused, not downloaded or updated. Comparison is against the supplied archive snapshot, not a claim about the latest upstream release.

Static checks verify profile uniqueness, payload/list paths, binary option names, corrected derivative coverage and preservation of every original file. Windows PowerShell execution and WinDivert packet interception could not be tested in this Linux environment; no ISP success or winning strategy is claimed. The runner refuses an existing winws/winws2 process and stops only its own process. If forcibly terminated, check for its remaining winws process before the next run.

Technical reference: https://github.com/bol-van/zapret/blob/master/docs/readme.en.md

## GFL2 HAOPLAY addition

Seven labelled endpoints added (38 total). Run GFL2-Test.bat for this group only; see GFL2-HAOPLAY.md for evidence and post-login troubleshooting. Original quick-test coverage remains eight endpoints.

## Client-log update

Two confirmed domains added: 40 endpoints total, nine GFL2 entries. See GFL2-LOG-FINDINGS.md. Product API succeeded in the supplied log; unrelated TLS failure and client exception need separate diagnosis.
