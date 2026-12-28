#Requires -Version 5.1
<#
.SYNOPSIS
    Behavioural regression tests for dsh-setup.bat helper functions.

.DESCRIPTION
    Loads the embedded PowerShell payload into the current process and exercises
    the pure helpers: text layout, version gates, proxy parsing, SHA-256
    computation, zip integrity, the built-in hash anchor, the single-instance
    mutex name, and port selection.

    Deliberately network-free and install-free: nothing is downloaded, no
    runtime is created, and no service is started. Temporary files live under
    $env:TEMP and are removed at the end.

    Read-only with respect to the repository. Exits 1 if any check fails.
#>
[CmdletBinding()]
param(
    [string]$InstallerPath
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($InstallerPath)) {
    $InstallerPath = Join-Path $root 'dsh-setup.bat'
}

if (-not (Test-Path -LiteralPath $InstallerPath -PathType Leaf)) {
    Write-Host "[FAIL] installer not found: $InstallerPath" -ForegroundColor Red
    exit 1
}

$pass = 0
$fail = 0
$skip = 0

function Check {
    param([string]$Name, $Actual, $Expected)
    $ok = if ($Actual -is [array] -or $Expected -is [array]) {
        (($Actual -join '|') -eq ($Expected -join '|'))
    } else {
        $Actual -eq $Expected
    }
    if ($ok) {
        $script:pass++
        Write-Host "[PASS] $Name" -ForegroundColor Green
    } else {
        $script:fail++
        Write-Host ("[FAIL] {0} => got [{1}], expected [{2}]" -f $Name, ($Actual -join '|'), ($Expected -join '|')) -ForegroundColor Red
    }
}

function Skip {
    param([string]$Name, [string]$Why)
    $script:skip++
    Write-Host "[SKIP] $Name ($Why)" -ForegroundColor DarkYellow
}

# ---- load the payload (definitions only) -------------------------------
$raw = [IO.File]::ReadAllText($InstallerPath, [Text.Encoding]::UTF8)
$marker = '# POWERSHELL_START'
$offset = $raw.LastIndexOf($marker, [StringComparison]::Ordinal)
if ($offset -lt 0) {
    Write-Host "[FAIL] payload marker not found" -ForegroundColor Red
    exit 1
}

$payload = $raw.Substring($offset)
$cut = $payload.LastIndexOf("try {`r`n    Main", [StringComparison]::Ordinal)
if ($cut -lt 0) {
    $cut = $payload.LastIndexOf("try {`n    Main", [StringComparison]::Ordinal)
}
if ($cut -lt 0) {
    Write-Host "[FAIL] cannot locate the Main invocation to trim the payload" -ForegroundColor Red
    exit 1
}

$savedLang = $env:DSH_SETUP_LANG
$env:DSH_SETUP_FILE = $InstallerPath
$env:DSH_SETUP_LANG = 'en'
try {
    . ([ScriptBlock]::Create($payload.Substring(0, $cut))) *> $null
} finally {
    $env:DSH_SETUP_LANG = $savedLang
}
$ErrorActionPreference = 'Continue'

# ---- text layout -------------------------------------------------------
Check 'DisplayWidth on ASCII' (Get-DisplayWidth 'abc') 3
Check 'DisplayWidth counts CJK as two columns' (Get-DisplayWidth ([string][char]0x4E2D + [string][char]0x6587)) 4
Check 'DisplayWidth counts box drawing as one' (Get-DisplayWidth ([string][char]0x2500)) 1
Check 'Format-ElapsedText below one second' (Format-ElapsedText 950) '950ms'
Check 'Format-ElapsedText one and a half seconds' (Format-ElapsedText 1500) '1.5s'
Check 'Format-SessionDuration hours' (Format-SessionDuration 3661000) '1h01m'

# ---- version gates -----------------------------------------------------
Check 'Test-MinimumVersion accepts newer' (Test-MinimumVersion 'v26.13.1' ([version]'24.9.0')) $true
Check 'Test-MinimumVersion rejects older' (Test-MinimumVersion 'v24.8.0' ([version]'24.9.0')) $false
Check 'Test-MinimumVersion rejects junk' (Test-MinimumVersion 'banana' ([version]'24.9.0')) $false
Check 'Test-MinimumVersion rejects empty' (Test-MinimumVersion '' ([version]'24.9.0')) $false

# ---- Node version range (engines.node: ^24.22.3 || >=26.13.1) ----------
Check 'Supported Node accepts 24.22.3' (Test-SupportedNodeVersion 'v24.22.3') $true
Check 'Supported Node accepts 24.24.0' (Test-SupportedNodeVersion 'v24.24.0') $true
Check 'Supported Node accepts 26.13.1' (Test-SupportedNodeVersion 'v26.13.1') $true
Check 'Supported Node accepts 26.15.0' (Test-SupportedNodeVersion 'v26.15.0') $true
Check 'Supported Node rejects 24.21.0' (Test-SupportedNodeVersion 'v24.21.0') $false
Check 'Supported Node rejects 24.9.0' (Test-SupportedNodeVersion 'v24.9.0') $false
Check 'Supported Node rejects 25.x' (Test-SupportedNodeVersion 'v25.9.0') $false
Check 'Supported Node rejects 26.13.0' (Test-SupportedNodeVersion 'v26.13.0') $false
Check 'Supported Node rejects junk' (Test-SupportedNodeVersion 'banana') $false
Check 'Supported Node rejects empty' (Test-SupportedNodeVersion '') $false

# ---- --version normalization -------------------------------------------
Check 'NormalizedDshVersion accepts stable version' (Get-NormalizedDshVersion '0.4.0') '0.4.0'
Check 'NormalizedDshVersion strips leading v' (Get-NormalizedDshVersion 'v0.4.0-rc.1') '0.4.0-rc.1'
Check 'NormalizedDshVersion accepts dotted prerelease' (Get-NormalizedDshVersion '0.4.0-rc.1') '0.4.0-rc.1'
Check 'NormalizedDshVersion accepts hyphenated prerelease' (Get-NormalizedDshVersion '1.0.0-beta-1') '1.0.0-beta-1'
Check 'NormalizedDshVersion rejects partial version' (Get-NormalizedDshVersion '1.2') $null
Check 'NormalizedDshVersion rejects range' (Get-NormalizedDshVersion '>=0.4.0') $null
Check 'NormalizedDshVersion rejects metacharacters' (Get-NormalizedDshVersion '0.4.0;whoami') $null
Check 'NormalizedDshVersion rejects empty' (Get-NormalizedDshVersion '') $null

# ---- architecture ------------------------------------------------------
$arch = Get-MachineArchitecture
Check 'Get-MachineArchitecture returns x64 or arm64' ($arch -eq 'x64' -or $arch -eq 'arm64') $true

# ---- localized display names -------------------------------------------
# The internal source keys are Chinese; build them from code points so this
# file stays pure ASCII (Windows PowerShell 5.1 reads BOM-less files as ANSI).
$cnMirrorKey = [string][char]0x56FD + [string][char]0x5185 + ' npm ' + [string][char]0x955C + [string][char]0x50CF
Check 'Get-DisplayName localises the CN mirror key' (Get-DisplayName $cnMirrorKey) 'npm Mirror (CN)'
Check 'Get-DisplayName passes unknown values through' (Get-DisplayName 'custom-source') 'custom-source'

# ---- virtual NIC classification ----------------------------------------
Check 'Test-VirtualNicName flags WireGuard' (Test-VirtualNicName 'WireGuard Tunnel') $true
Check 'Test-VirtualNicName flags OpenVPN TAP adapter' (Test-VirtualNicName 'TAP-Windows Adapter V9') $true
Check 'Test-VirtualNicName flags Sangfor VPN' (Test-VirtualNicName 'Sangfor SSL VPN CS Support System VNIC') $true
Check 'Test-VirtualNicName flags Hyper-V switch' (Test-VirtualNicName 'vEthernet (Default Switch)') $true
Check 'Test-VirtualNicName keeps Wi-Fi' (Test-VirtualNicName 'Wi-Fi') $false
Check 'Test-VirtualNicName keeps Ethernet' (Test-VirtualNicName 'Ethernet') $false
Check 'Test-VirtualNicName handles empty' (Test-VirtualNicName '') $false

# ---- proxy parsing -----------------------------------------------------
# Clear with Remove-Item rather than [Environment]::SetEnvironmentVariable($name, $null):
# on hardened/sandboxed hosts the managed call can silently leave the value in place.
# Some hosts also inject both "HTTPS_PROXY" and "https_proxy" into the same block, so a
# single removal only drops one of the two case variants - loop until the read is empty.
function Reset-ProxyEnvironment {
    $names = 'HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY'
    for ($attempt = 0; $attempt -lt 4; $attempt++) {
        $remaining = $false
        foreach ($name in $names) {
            if (-not [string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($name))) {
                $remaining = $true
            }
        }
        if (-not $remaining) { return }
        foreach ($name in $names) {
            foreach ($variant in @($name, $name.ToLowerInvariant())) {
                Remove-Item -Path "Env:$variant" -ErrorAction SilentlyContinue
            }
        }
    }
}

$savedProxy = @{}
foreach ($name in 'HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY') {
    $savedProxy[$name] = [Environment]::GetEnvironmentVariable($name)
}
try {
    Reset-ProxyEnvironment
    Check 'Get-EnvProxyArgument returns nothing without proxy' ((Get-EnvProxyArgument).Count) 0

    $env:HTTPS_PROXY = '127.0.0.1:7890'
    Check 'Get-EnvProxyArgument normalises a bare host:port' ((Get-EnvProxyArgument).Proxy.AbsoluteUri) 'http://127.0.0.1:7890/'
    Reset-ProxyEnvironment

    $env:HTTPS_PROXY = 'socks5://127.0.0.1:1080'
    Check 'Get-EnvProxyArgument ignores socks5' ((Get-EnvProxyArgument).Count) 0
    Reset-ProxyEnvironment

    $env:ALL_PROXY = 'http://10.0.0.1:8080'
    Check 'Get-EnvProxyArgument honours ALL_PROXY' ((Get-EnvProxyArgument).Proxy.AbsoluteUri) 'http://10.0.0.1:8080/'
} finally {
    Reset-ProxyEnvironment
    foreach ($name in 'HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY') {
        if (-not [string]::IsNullOrEmpty($savedProxy[$name])) {
            Set-Item -Path "Env:$name" -Value $savedProxy[$name]
        }
    }
}

# ---- SHA-256 without Get-FileHash -------------------------------------
$temp = Join-Path $env:TEMP ('dsh-func-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $temp -Force | Out-Null
try {
    $emptyFile = Join-Path $temp 'empty.bin'
    [IO.File]::WriteAllBytes($emptyFile, (New-Object byte[] 0))
    Check 'Get-Sha256Hex of an empty file' (Get-Sha256Hex -Path $emptyFile) 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'

    $abcFile = Join-Path $temp 'abc.txt'
    [IO.File]::WriteAllBytes($abcFile, [Text.Encoding]::ASCII.GetBytes('abc'))
    Check 'Get-Sha256Hex of "abc"' (Get-Sha256Hex -Path $abcFile) 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'

    # ---- zip integrity -------------------------------------------------
    $payloadFile = Join-Path $temp 'payload.txt'
    'hello' | Set-Content -LiteralPath $payloadFile
    $goodZip = Join-Path $temp 'good.zip'
    Compress-Archive -Path $payloadFile -DestinationPath $goodZip -Force
    Check 'Test-ZipArchive accepts a real archive' (Test-ZipArchive -Path $goodZip) $true

    $zipBytes = [IO.File]::ReadAllBytes($goodZip)
    $truncated = Join-Path $temp 'truncated.zip'
    [IO.File]::WriteAllBytes($truncated, $zipBytes[0..([int]($zipBytes.Length / 2))])
    Check 'Test-ZipArchive rejects a truncated archive' (Test-ZipArchive -Path $truncated) $false

    $fakeMagic = Join-Path $temp 'fakemagic.zip'
    'PK not really a zip' | Set-Content -LiteralPath $fakeMagic
    Check 'Test-ZipArchive rejects a fake PK header' (Test-ZipArchive -Path $fakeMagic) $false

    # A file that carries a well-formed EOCD record in the middle but does not
    # end with it: the signature alone must not be treated as success.
    $midEocd = New-Object byte[] 400
    $midEocd[0] = 0x50; $midEocd[1] = 0x4B; $midEocd[2] = 0x03; $midEocd[3] = 0x04
    $midEocd[100] = 0x50; $midEocd[101] = 0x4B; $midEocd[102] = 0x05; $midEocd[103] = 0x06
    $midEocd[120] = 0x00; $midEocd[121] = 0x00
    $midEocdPath = Join-Path $temp 'mideocd.zip'
    [IO.File]::WriteAllBytes($midEocdPath, $midEocd)
    Check 'Test-ZipArchive rejects an EOCD that is not at end of file' (Test-ZipArchive -Path $midEocdPath) $false

    Check 'Test-ZipArchive rejects a missing file' (Test-ZipArchive -Path (Join-Path $temp 'missing.zip')) $false
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

# ---- built-in trust anchor --------------------------------------------
$anchor = Get-NodeArchiveHash -Version 'v26.15.0' -ArchiveName 'node-v26.15.0-win-x64.zip'
Check 'Built-in Node hash is treated as verified' $anchor.Verified $true
Check 'Built-in Node hash matches the published value' $anchor.Hash '879421a4c4fc4c77a55c8e12ac1e1dadb3c4d4a52292d89d86a853468ba97f53'

# ---- single-instance mutex naming -------------------------------------
$mutexName = Get-SetupMutexName
Check 'Mutex name is stable across calls' $mutexName (Get-SetupMutexName)
Check 'Mutex name is Local scoped and hashed' ($mutexName -match '^Local\\DeepSeekHarnessSetup-[0-9A-F]{16}$') $true

# ---- LAN detection -----------------------------------------------------
$lan = Get-LocalLanIp
if ([string]::IsNullOrWhiteSpace($lan)) {
    Skip 'Get-LocalLanIp returns a private IPv4' 'no LAN interface on this host'
} else {
    Check 'Get-LocalLanIp returns a private IPv4' ($lan -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)') $true
}

# ---- port selection ----------------------------------------------------
$savedPort = $env:DSH_SETUP_PORT
$listener = $null
try {
    $env:DSH_SETUP_PORT = ''
    try {
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Parse('127.0.0.1'), 3080)
        $listener.Start()
        $busyPort = 3080
    } catch {
        # 3080 is already taken by something else: that still makes it busy.
        if ($null -ne $listener) { try { $listener.Stop() } catch {}; $listener = $null }
        $busyPort = 3080
    }

    $auto = Get-WebPort -HostAddress '127.0.0.1'
    Check 'Auto selection skips the busy default port' ($auto -ge 3081 -and $auto -le 3099) $true

    $env:DSH_SETUP_PORT = $busyPort
    $busyMessage = ''
    try { $null = Get-WebPort -HostAddress '127.0.0.1' } catch { $busyMessage = $_.Exception.Message }
    # Keep this file pure ASCII: build the Chinese alternative from code points.
    $busyPattern = 'already in use|' + [string][char]0x5DF2 + [string][char]0x88AB + [string][char]0x5360 + [string][char]0x7528
    Check 'Explicit busy port is rejected instead of shifted' ($busyMessage -match $busyPattern) $true

    $probe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Parse('127.0.0.1'), 0)
    $probe.Start()
    $freePort = ([Net.IPEndPoint]$probe.LocalEndpoint).Port
    $probe.Stop()
    $env:DSH_SETUP_PORT = [string]$freePort
    Check 'Explicit free port is honoured' (Get-WebPort -HostAddress '127.0.0.1') $freePort
} finally {
    if ($null -ne $listener) { try { $listener.Stop() } catch {} }
    $env:DSH_SETUP_PORT = $savedPort
}

# ---- summary -----------------------------------------------------------
Write-Host ''
Write-Host ("Passed: {0}  Failed: {1}  Skipped: {2}" -f $pass, $fail, $skip)
if ($fail -gt 0) {
    Write-Host 'FUNCTION TESTS FAILED' -ForegroundColor Red
    exit 1
}
Write-Host 'All function tests passed.' -ForegroundColor Green
exit 0
