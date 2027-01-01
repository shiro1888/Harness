#Requires -Version 5.1
<#
.SYNOPSIS
    Behavioural regression tests and CLI smoke tests for dsh-setup.bat.

.DESCRIPTION
    Loads the embedded PowerShell payload into the current process and exercises
    pure helpers plus mocked offline flows (version pinning, registry fallback,
    download/hash failure accounting, LAN VPN skipping, stale cleanup, and port
    selection), then runs lightweight cmd.exe CLI smoke checks.

    Deliberately network-free and install-free: nothing is downloaded, no
    runtime is created, and no service is started. Temporary files live under
    $env:TEMP and are removed at the end.

    Read-only with respect to the repository. Exits 1 if any check fails.
#>
[CmdletBinding()]
param(
    [string]$InstallerPath
)

$savedErrorAction = $ErrorActionPreference
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($InstallerPath)) {
    $InstallerPath = Join-Path $root 'dsh-setup.bat'
}

if (-not (Test-Path -LiteralPath $InstallerPath -PathType Leaf)) {
    Write-Host "[FAIL] installer not found: $InstallerPath" -ForegroundColor Red
    $ErrorActionPreference = $savedErrorAction
    exit 1
}

$pass = 0
$fail = 0
$skip = 0

function Format-TestValue {
    param($Value)
    if ($null -eq $Value) { return '<null>' }
    if ($Value -is [string] -and $Value -eq '') { return '<empty>' }
    if ($Value -is [bool]) { return ('$' + $Value.ToString().ToLowerInvariant()) }
    if ($Value -is [array]) {
        return ('[' + (($Value | ForEach-Object { Format-TestValue $_ }) -join ', ') + ']')
    }
    return [string]$Value
}

function Test-StrictEqual {
    param($Actual, $Expected)
    if ($null -eq $Actual -and $null -eq $Expected) { return $true }
    if ($null -eq $Actual -or $null -eq $Expected) { return $false }

    if ($Actual -is [array] -or $Expected -is [array]) {
        if (-not ($Actual -is [array]) -or -not ($Expected -is [array])) { return $false }
        if ($Actual.Count -ne $Expected.Count) { return $false }
        for ($i = 0; $i -lt $Actual.Count; $i++) {
            if (-not (Test-StrictEqual $Actual[$i] $Expected[$i])) { return $false }
        }
        return $true
    }

    if ($Actual -is [string] -or $Expected -is [string]) {
        return (($Actual -is [string]) -and ($Expected -is [string]) -and ($Actual -ceq $Expected))
    }
    if ($Actual -is [bool] -or $Expected -is [bool]) {
        return (($Actual -is [bool]) -and ($Expected -is [bool]) -and ($Actual -eq $Expected))
    }

    return (($Actual.GetType() -eq $Expected.GetType()) -and ($Actual -eq $Expected))
}

function Check {
    param([string]$Name, $Actual, $Expected)
    if (Test-StrictEqual $Actual $Expected) {
        $script:pass++
        Write-Host "[PASS] $Name" -ForegroundColor Green
    } else {
        $script:fail++
        Write-Host ("[FAIL] {0} => got {1}, expected {2}" -f $Name, (Format-TestValue $Actual), (Format-TestValue $Expected)) -ForegroundColor Red
    }
}

function Skip {
    param([string]$Name, [string]$Why)
    $script:skip++
    Write-Host "[SKIP] $Name ($Why)" -ForegroundColor DarkYellow
}

function Test-Throws {
    param([scriptblock]$Action)
    try {
        $null = & $Action
        return $false
    } catch {
        return $true
    }
}

function Get-ThrownMessage {
    param([scriptblock]$Action)
    try {
        $null = & $Action
        return $null
    } catch {
        return [string]$_.Exception.Message
    }
}

# Clear with Remove-Item rather than [Environment]::SetEnvironmentVariable($name, $null):
# on hardened/sandboxed hosts the managed call can silently leave the value in place.
# Some hosts also inject both "HTTPS_PROXY" and "https_proxy" into the same block, so a
# single removal only drops one of the two case variants - loop until the read is empty.
function Reset-ProxyEnvironment {
    $names = @('HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY')
    for ($attempt = 0; $attempt -lt 4; $attempt++) {
        $remaining = $false
        foreach ($name in $names) {
            if (-not [string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($name))) {
                $remaining = $true
            }
        }
        foreach ($entry in [Environment]::GetEnvironmentVariables('Process').GetEnumerator()) {
            $upper = ([string]$entry.Key).ToUpperInvariant()
            if ($names -contains $upper -and -not [string]::IsNullOrWhiteSpace([string]$entry.Value)) {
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

function Save-ProxyEnvironment {
    $names = @('HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY')
    $saved = @()
    foreach ($entry in [Environment]::GetEnvironmentVariables('Process').GetEnumerator()) {
        $key = [string]$entry.Key
        if ($names -contains $key.ToUpperInvariant()) {
            $saved += [pscustomobject]@{ Name = $key; Value = [string]$entry.Value }
        }
    }
    return ,$saved
}

function Restore-ProxyEnvironment {
    param([object[]]$Saved)
    Reset-ProxyEnvironment
    foreach ($entry in $Saved) {
        if ($null -ne $entry -and -not [string]::IsNullOrEmpty($entry.Value)) {
            Set-Item -Path "Env:$($entry.Name)" -Value $entry.Value
        }
    }
}

function Set-EnvOrClear {
    param([string]$Name, $Value)
    if ($null -eq $Value) {
        Remove-Item -Path "Env:$Name" -ErrorAction SilentlyContinue
    } else {
        Set-Item -Path "Env:$Name" -Value ([string]$Value)
    }
}

function Invoke-WithMocks {
    param(
        [hashtable]$Mocks,
        [scriptblock]$Script
    )
    $backups = @{}
    foreach ($name in $Mocks.Keys) {
        $existing = Get-Item -LiteralPath "Function:\$name" -ErrorAction SilentlyContinue
        if ($null -ne $existing) {
            $backups[$name] = $existing.ScriptBlock
        } else {
            $backups[$name] = $null
        }
        Set-Item -Path "Function:\$name" -Value $Mocks[$name]
    }
    try {
        & $Script
    } finally {
        foreach ($name in $Mocks.Keys) {
            if ($null -ne $backups[$name]) {
                Set-Item -Path "Function:\$name" -Value $backups[$name]
            } else {
                Remove-Item -LiteralPath "Function:\$name" -ErrorAction SilentlyContinue
            }
        }
    }
}

function Invoke-BatchCli {
    param(
        [string]$BatchPath,
        [string]$RawArguments,
        [hashtable]$EnvOverrides = @{},
        [string[]]$ClearEnv = @(),
        [switch]$EnableDelayedExpansion
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $cmdFlags = if ($EnableDelayedExpansion) { '/d /V:ON /c' } else { '/d /c' }
    $psi.Arguments = $cmdFlags + ' ""' + $BatchPath + '" ' + $RawArguments + '"'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $psi.WorkingDirectory = Split-Path -Parent $BatchPath

    foreach ($k in $ClearEnv) {
        if ($psi.EnvironmentVariables.ContainsKey($k)) {
            $psi.EnvironmentVariables.Remove($k)
        }
    }
    # dsh-setup.bat clears all DSH_SETUP_* env vars at startup; pass --no-pause for non-interactive runs.
    foreach ($k in $EnvOverrides.Keys) {
        $psi.EnvironmentVariables[$k] = [string]$EnvOverrides[$k]
    }

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    try {
        [void]$proc.Start()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        $stdout = $proc.StandardOutput.ReadToEnd()
        if (-not $proc.WaitForExit(15000)) {
            try { $proc.Kill() } catch {}
            return [pscustomobject]@{ ExitCode = -999; Output = "TIMEOUT`n$stdout" }
        }
        $stderr = $stderrTask.GetAwaiter().GetResult()
        return [pscustomobject]@{ ExitCode = [int]$proc.ExitCode; Output = ($stdout + $stderr) }
    } finally {
        $proc.Dispose()
    }
}

# ---- save caller environment before loading payload --------------------
$trackedEnvNames = @(
    'DSH_SETUP_FILE', 'DSH_SETUP_LANG', 'DSH_SETUP_PORT', 'DSH_SETUP_VERSION',
    'DSH_SETUP_REINSTALL', 'DSH_SETUP_FAST', 'DSH_SETUP_LAN', 'DSH_SETUP_NO_OPEN',
    'DSH_SETUP_NONINTERACTIVE', 'DSH_SETUP_INSTALL_ONLY', 'DSH_SETUP_CLEAN',
    'DSH_SETUP_SHORTCUT', 'DSH_SETUP_HELP', 'DSH_SETUP_BAD_ARG', 'DSH_SETUP_ARG_CODE',
    'PROCESSOR_ARCHITECTURE', 'PROCESSOR_ARCHITEW6432'
)
$savedEnv = @{}
foreach ($name in $trackedEnvNames) {
    $savedEnv[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
$savedProxy = Save-ProxyEnvironment

$temp = $null
try {
    # ---- load the payload (definitions only) ---------------------------
    $raw = [IO.File]::ReadAllText($InstallerPath, [Text.Encoding]::UTF8)
    $marker = '# POWERSHELL_START'
    $offset = $raw.LastIndexOf($marker, [StringComparison]::Ordinal)
    if ($offset -lt 0) {
        Write-Host '[FAIL] payload marker not found' -ForegroundColor Red
        $fail++
        throw 'Aborting: payload marker missing.'
    }

    $payload = $raw.Substring($offset)
    $cut = $payload.LastIndexOf("try {`r`n    Main", [StringComparison]::Ordinal)
    if ($cut -lt 0) {
        $cut = $payload.LastIndexOf("try {`n    Main", [StringComparison]::Ordinal)
    }
    if ($cut -lt 0) {
        Write-Host '[FAIL] cannot locate the Main invocation to trim the payload' -ForegroundColor Red
        $fail++
        throw 'Aborting: Main invocation not found.'
    }

    $env:DSH_SETUP_FILE = $InstallerPath
    $env:DSH_SETUP_LANG = 'en'
    . ([ScriptBlock]::Create($payload.Substring(0, $cut))) *> $null
    $ErrorActionPreference = 'Stop'

    # ---- text layout & duration ----------------------------------------
    Check 'DisplayWidth on ASCII' (Get-DisplayWidth 'abc') 3
    Check 'DisplayWidth counts CJK as two columns' (Get-DisplayWidth ([string][char]0x4E2D + [string][char]0x6587)) 4
    Check 'DisplayWidth counts box drawing as one' (Get-DisplayWidth ([string][char]0x2500)) 1
    Check 'DisplayWidth counts bullet symbol as one' (Get-DisplayWidth ([string][char]0x25CF)) 1
    Check 'DisplayWidth counts check symbol as one' (Get-DisplayWidth ([string][char]0x2713)) 1
    Check 'DisplayWidth counts chevron symbol as one' (Get-DisplayWidth ([string][char]0x276F)) 1
    Check 'DisplayWidth counts middle dot as one' (Get-DisplayWidth ([string][char]0x00B7)) 1
    Check 'DisplayWidth counts filled square as one' (Get-DisplayWidth ([string][char]0x25A0)) 1
    Check 'Format-ElapsedText below one second' (Format-ElapsedText 950) '950ms'
    Check 'Format-ElapsedText one and a half seconds' (Format-ElapsedText 1500) '1.5s'
    Check 'Format-SessionDuration hours' (Format-SessionDuration 3661000) '1h01m'
    Check 'Format-SessionDuration floors 105m to 1h45m' (Format-SessionDuration (105 * 60 * 1000)) '1h45m'
    Check 'Format-SessionDuration floors 59.6s to 59s' (Format-SessionDuration 59600) '59s'

    # ---- version gates -------------------------------------------------
    Check 'Test-MinimumVersion accepts newer' (Test-MinimumVersion 'v26.13.1' ([version]'24.9.0')) $true
    Check 'Test-MinimumVersion accepts exact equality' (Test-MinimumVersion '24.9.0' ([version]'24.9.0')) $true
    Check 'Test-MinimumVersion rejects older' (Test-MinimumVersion 'v24.8.0' ([version]'24.9.0')) $false
    Check 'Test-MinimumVersion rejects junk' (Test-MinimumVersion 'banana' ([version]'24.9.0')) $false
    Check 'Test-MinimumVersion rejects empty' (Test-MinimumVersion '' ([version]'24.9.0')) $false

    # ---- Node version range (engines.node: ^24.22.3 || >=26.13.1) ------
    Check 'Supported Node accepts 24.22.3' (Test-SupportedNodeVersion 'v24.22.3') $true
    Check 'Supported Node accepts 24.24.0' (Test-SupportedNodeVersion 'v24.24.0') $true
    Check 'Supported Node accepts 26.13.1' (Test-SupportedNodeVersion 'v26.13.1') $true
    Check 'Supported Node accepts 26.15.0' (Test-SupportedNodeVersion 'v26.15.0') $true
    Check 'Supported Node accepts 27.0.0' (Test-SupportedNodeVersion 'v27.0.0') $true
    Check 'Supported Node accepts uppercase V' (Test-SupportedNodeVersion 'V26.13.1') $true
    Check 'Supported Node rejects 22.x' (Test-SupportedNodeVersion 'v22.14.0') $false
    Check 'Supported Node rejects 24.22.2' (Test-SupportedNodeVersion 'v24.22.2') $false
    Check 'Supported Node rejects 24.21.0' (Test-SupportedNodeVersion 'v24.21.0') $false
    Check 'Supported Node rejects 24.9.0' (Test-SupportedNodeVersion 'v24.9.0') $false
    Check 'Supported Node rejects 25.x' (Test-SupportedNodeVersion 'v25.9.0') $false
    Check 'Supported Node rejects 26.13.0' (Test-SupportedNodeVersion 'v26.13.0') $false
    Check 'Supported Node rejects prerelease' (Test-SupportedNodeVersion 'v26.13.1-nightly.1') $false
    Check 'Supported Node rejects junk' (Test-SupportedNodeVersion 'banana') $false
    Check 'Supported Node rejects empty' (Test-SupportedNodeVersion '') $false

    # ---- --version normalization ---------------------------------------
    Check 'NormalizedDshVersion accepts stable version' (Get-NormalizedDshVersion '0.4.0') '0.4.0'
    Check 'NormalizedDshVersion strips leading v' (Get-NormalizedDshVersion 'v0.4.0-rc.1') '0.4.0-rc.1'
    Check 'NormalizedDshVersion strips uppercase V' (Get-NormalizedDshVersion 'V0.4.0') '0.4.0'
    Check 'NormalizedDshVersion trims whitespace' (Get-NormalizedDshVersion '  0.4.0  ') '0.4.0'
    Check 'NormalizedDshVersion accepts dotted prerelease' (Get-NormalizedDshVersion '0.4.0-rc.1') '0.4.0-rc.1'
    Check 'NormalizedDshVersion accepts hyphenated prerelease' (Get-NormalizedDshVersion '1.0.0-beta-1') '1.0.0-beta-1'
    Check 'NormalizedDshVersion rejects build metadata' (Get-NormalizedDshVersion '0.4.0+build.1') $null
    Check 'NormalizedDshVersion rejects double dot' (Get-NormalizedDshVersion '0.4.0-rc..1') $null
    Check 'NormalizedDshVersion rejects trailing hyphen' (Get-NormalizedDshVersion '0.4.0-') $null
    Check 'NormalizedDshVersion rejects partial version' (Get-NormalizedDshVersion '1.2') $null
    Check 'NormalizedDshVersion rejects range' (Get-NormalizedDshVersion '>=0.4.0') $null
    Check 'NormalizedDshVersion rejects metacharacters' (Get-NormalizedDshVersion '0.4.0;whoami') $null
    Check 'NormalizedDshVersion rejects empty' (Get-NormalizedDshVersion '') $null

    # ---- architecture --------------------------------------------------
    $arch = Get-MachineArchitecture
    Check 'Get-MachineArchitecture returns x64 or arm64' ($arch -eq 'x64' -or $arch -eq 'arm64') $true

    $env:PROCESSOR_ARCHITEW6432 = 'AMD64'
    $env:PROCESSOR_ARCHITECTURE = 'x86'
    Check 'Get-MachineArchitecture prefers PROCESSOR_ARCHITEW6432' (Get-MachineArchitecture) 'x64'

    Set-EnvOrClear 'PROCESSOR_ARCHITEW6432' $null
    $env:PROCESSOR_ARCHITECTURE = 'x86'
    Check 'Get-MachineArchitecture rejects x86' (Test-Throws { Get-MachineArchitecture }) $true

    Set-EnvOrClear 'PROCESSOR_ARCHITECTURE' $null
    Check 'Get-MachineArchitecture rejects empty architecture' (Test-Throws { Get-MachineArchitecture }) $true

    Set-EnvOrClear 'PROCESSOR_ARCHITECTURE' $savedEnv['PROCESSOR_ARCHITECTURE']
    Set-EnvOrClear 'PROCESSOR_ARCHITEW6432' $savedEnv['PROCESSOR_ARCHITEW6432']

    # ---- localized display names ---------------------------------------
    # Internal source keys are Chinese; construct via code points to stay pure ASCII.
    $cnMirrorKey = [string][char]0x56FD + [string][char]0x5185 + ' npm ' + [string][char]0x955C + [string][char]0x50CF
    Check 'Get-DisplayName localises the CN mirror key' (Get-DisplayName $cnMirrorKey) 'npm Mirror (CN)'
    Check 'Get-DisplayName passes unknown values through' (Get-DisplayName 'custom-source') 'custom-source'

    # ---- virtual NIC classification ------------------------------------
    Check 'Test-VirtualNicName flags WireGuard' (Test-VirtualNicName 'WireGuard Tunnel') $true
    Check 'Test-VirtualNicName flags lowercase wireguard' (Test-VirtualNicName 'wireguard tunnel') $true
    Check 'Test-VirtualNicName flags OpenVPN TAP adapter' (Test-VirtualNicName 'TAP-Windows Adapter V9') $true
    Check 'Test-VirtualNicName flags OpenVPN' (Test-VirtualNicName 'OpenVPN Data Channel Offload') $true
    Check 'Test-VirtualNicName flags Sangfor VPN' (Test-VirtualNicName 'Sangfor SSL VPN CS Support System VNIC') $true
    Check 'Test-VirtualNicName flags Hyper-V switch' (Test-VirtualNicName 'vEthernet (Default Switch)') $true
    Check 'Test-VirtualNicName flags Tailscale' (Test-VirtualNicName 'Tailscale') $true
    Check 'Test-VirtualNicName flags ZeroTier' (Test-VirtualNicName 'ZeroTier One') $true
    Check 'Test-VirtualNicName flags WSL' (Test-VirtualNicName 'vEthernet (WSL)') $true
    Check 'Test-VirtualNicName flags VMware' (Test-VirtualNicName 'VMware Network Adapter VMnet8') $true
    Check 'Test-VirtualNicName flags VirtualBox' (Test-VirtualNicName 'VirtualBox Host-Only Ethernet Adapter') $true
    Check 'Test-VirtualNicName flags Docker' (Test-VirtualNicName 'DockerNAT') $true
    Check 'Test-VirtualNicName flags Wintun' (Test-VirtualNicName 'Wintun Userspace Tunnel') $true
    Check 'Test-VirtualNicName flags Clash' (Test-VirtualNicName 'Clash Meta Tunnel') $true
    Check 'Test-VirtualNicName flags Mihomo' (Test-VirtualNicName 'Mihomo') $true
    Check 'Test-VirtualNicName flags sing-box' (Test-VirtualNicName 'sing-box Tunnel') $true
    Check 'Test-VirtualNicName keeps Wi-Fi' (Test-VirtualNicName 'Wi-Fi') $false
    Check 'Test-VirtualNicName keeps Ethernet' (Test-VirtualNicName 'Ethernet') $false
    Check 'Test-VirtualNicName handles empty' (Test-VirtualNicName '') $false

    # ---- proxy parsing -------------------------------------------------
    try {
        Reset-ProxyEnvironment
        Check 'Get-EnvProxyArgument returns nothing without proxy' ((Get-EnvProxyArgument).Count) 0

        $env:HTTPS_PROXY = '127.0.0.1:7890'
        Check 'Get-EnvProxyArgument normalises a bare host:port' ((Get-EnvProxyArgument).Proxy.AbsoluteUri) 'http://127.0.0.1:7890/'
        Reset-ProxyEnvironment

        $env:HTTP_PROXY = 'http://127.0.0.1:8081'
        Check 'Get-EnvProxyArgument honours HTTP_PROXY' ((Get-EnvProxyArgument).Proxy.AbsoluteUri) 'http://127.0.0.1:8081/'
        Reset-ProxyEnvironment

        $env:HTTPS_PROXY = 'https://proxy.example:8443'
        $env:HTTP_PROXY = 'http://127.0.0.1:8081'
        $env:ALL_PROXY = 'http://10.0.0.1:8080'
        Check 'Get-EnvProxyArgument prefers HTTPS_PROXY over HTTP_PROXY' ((Get-EnvProxyArgument).Proxy.AbsoluteUri) 'https://proxy.example:8443/'
        Reset-ProxyEnvironment

        $env:HTTP_PROXY = 'http://127.0.0.1:8081'
        $env:ALL_PROXY = 'http://10.0.0.1:8080'
        Check 'Get-EnvProxyArgument prefers HTTP_PROXY over ALL_PROXY' ((Get-EnvProxyArgument).Proxy.AbsoluteUri) 'http://127.0.0.1:8081/'
        Reset-ProxyEnvironment

        $env:HTTPS_PROXY = 'socks5://127.0.0.1:1080'
        Check 'Get-EnvProxyArgument ignores socks5' ((Get-EnvProxyArgument).Count) 0
        Reset-ProxyEnvironment

        $env:HTTPS_PROXY = 'socks5h://127.0.0.1:1080'
        Check 'Get-EnvProxyArgument ignores socks5h' ((Get-EnvProxyArgument).Count) 0
        Reset-ProxyEnvironment

        $env:HTTPS_PROXY = 'http://[bad'
        Check 'Get-EnvProxyArgument ignores malformed URI' ((Get-EnvProxyArgument).Count) 0
        Reset-ProxyEnvironment

        $env:ALL_PROXY = 'http://10.0.0.1:8080'
        Check 'Get-EnvProxyArgument honours ALL_PROXY' ((Get-EnvProxyArgument).Proxy.AbsoluteUri) 'http://10.0.0.1:8080/'
        Reset-ProxyEnvironment

        # Authenticated & edge-case proxy URI helpers
        $pBasic = ConvertFrom-ProxyUri -ProxyUri ([Uri]'http://user:pass@proxy.example:8080')
        Check 'ConvertFrom-ProxyUri parses basic credentials' @($pBasic.HasAuth, $pBasic.User, $pBasic.Password, $pBasic.Uri.AbsoluteUri) @($true, 'user', 'pass', 'http://proxy.example:8080/')

        $pEnc = ConvertFrom-ProxyUri -ProxyUri ([Uri]'http://user%40ex:p%40ss@proxy.example:8080')
        Check 'ConvertFrom-ProxyUri unescapes percent-encoded UserInfo' @($pEnc.HasAuth, $pEnc.User, $pEnc.Password) @($true, 'user@ex', 'p@ss')

        $pColon = ConvertFrom-ProxyUri -ProxyUri ([Uri]'http://user:p:a:s:s@proxy.example:8080')
        Check 'ConvertFrom-ProxyUri splits UserInfo on first colon' @($pColon.User, $pColon.Password) @('user', 'p:a:s:s')

        $pEmptyUser = ConvertFrom-ProxyUri -ProxyUri ([Uri]'http://:pass@proxy.example:8080')
        Check 'ConvertFrom-ProxyUri handles empty username' @($pEmptyUser.HasAuth, $pEmptyUser.User, $pEmptyUser.Password) @($true, '', 'pass')

        $wpEnc = New-EnvWebProxy -ProxyUri ([Uri]'http://user%40ex:p%40ss@proxy.example:8080')
        Check 'New-EnvWebProxy sets unescaped NetworkCredential' @($wpEnc.Address.AbsoluteUri, $wpEnc.Credentials.UserName, $wpEnc.Credentials.Password) @('http://proxy.example:8080/', 'user@ex', 'p@ss')

        $wpEmptyUser = New-EnvWebProxy -ProxyUri ([Uri]'http://:pass@proxy.example:8080')
        Check 'New-EnvWebProxy handles empty username' @($wpEmptyUser.Address.AbsoluteUri, $wpEmptyUser.Credentials.Password) @('http://proxy.example:8080/', 'pass')

        $env:HTTPS_PROXY = 'http://user%40ex:p%40ss@proxy.example:8080'
        $gpAuth = Get-WebProxyParameters
        Check 'Get-WebProxyParameters builds PSCredential for user:pass' @($gpAuth.Proxy.AbsoluteUri, $gpAuth.ProxyCredential.UserName, $gpAuth.ProxyCredential.GetNetworkCredential().Password) @('http://proxy.example:8080/', 'user@ex', 'p@ss')
        Reset-ProxyEnvironment

        $env:HTTPS_PROXY = 'http://user:p:a:s:s@proxy.example:8080'
        $gpColon = Get-WebProxyParameters
        Check 'Get-WebProxyParameters preserves colons in password' ($gpColon.ProxyCredential.GetNetworkCredential().Password) 'p:a:s:s'
        Reset-ProxyEnvironment

        $env:HTTPS_PROXY = 'http://:pass@proxy.example:8080'
        $script:gpEmptyResult = $null
        $gpEmptyThrew = Test-Throws { $script:gpEmptyResult = Get-WebProxyParameters }
        $gpEmptyUser = $script:gpEmptyResult
        Check 'Get-WebProxyParameters does not throw on empty username' $gpEmptyThrew $false
        Check 'Get-WebProxyParameters keeps proxy URI on empty username' ($null -ne $gpEmptyUser -and $gpEmptyUser.Proxy.AbsoluteUri -ceq 'http://proxy.example:8080/') $true
        # NO_PROXY bypass rules via Add-NoProxyBypassRules / New-EnvWebProxy
        $savedNoProxy = @()
        foreach ($entry in [Environment]::GetEnvironmentVariables('Process').GetEnumerator()) {
            if (([string]$entry.Key).ToUpperInvariant() -eq 'NO_PROXY') {
                $savedNoProxy += [pscustomobject]@{ Name = [string]$entry.Key; Value = [string]$entry.Value }
            }
        }
        try {
            foreach ($variant in @('NO_PROXY', 'no_proxy')) {
                Remove-Item -Path "Env:$variant" -ErrorAction SilentlyContinue
            }
            $env:NO_PROXY = 'localhost,127.0.0.1,.example.com'
            $npProxy = New-EnvWebProxy -ProxyUri ([Uri]'http://proxy.invalid:8080')
            Check 'New-EnvWebProxy NO_PROXY bypasses localhost' ($npProxy.IsBypassed([Uri]'http://localhost/x')) $true
            Check 'New-EnvWebProxy NO_PROXY bypasses 127.0.0.1' ($npProxy.IsBypassed([Uri]'http://127.0.0.1:3080/x')) $true
            Check 'New-EnvWebProxy NO_PROXY bypasses .example.com' ($npProxy.IsBypassed([Uri]'https://api.example.com/x')) $true
            Check 'New-EnvWebProxy NO_PROXY does not bypass other.org' ($npProxy.IsBypassed([Uri]'https://other.org/x')) $false
        } finally {
            foreach ($variant in @('NO_PROXY', 'no_proxy')) {
                Remove-Item -Path "Env:$variant" -ErrorAction SilentlyContinue
            }
            foreach ($entry in $savedNoProxy) {
                if ($null -ne $entry -and -not [string]::IsNullOrEmpty($entry.Value)) {
                    Set-Item -Path "Env:$($entry.Name)" -Value $entry.Value
                }
            }
        }
    } finally {
        Restore-ProxyEnvironment $savedProxy
    }

    # ---- refactored helpers (VC++, registry release, capture, heartbeat) --
    Check 'Get-VcRedistUrl returns x64 URL' (Get-VcRedistUrl -Architecture 'x64') 'https://aka.ms/vs/17/release/vc_redist.x64.exe'
    Check 'Get-VcRedistUrl returns arm64 URL' (Get-VcRedistUrl -Architecture 'arm64') 'https://aka.ms/vs/17/release/vc_redist.arm64.exe'

    $validRel = ConvertTo-RegistryRelease -Meta ([pscustomobject]@{ 'dist-tags' = [pscustomobject]@{ latest = 'v0.4.0-rc.1' } }) -Name 'official' -Registry 'https://registry.npmjs.org'
    Check 'ConvertTo-RegistryRelease accepts valid dist-tag' @($validRel.Name, $validRel.Registry, $validRel.Latest) @('official', 'https://registry.npmjs.org', '0.4.0-rc.1')
    Check 'ConvertTo-RegistryRelease rejects flag injection' (ConvertTo-RegistryRelease -Meta ([pscustomobject]@{ 'dist-tags' = [pscustomobject]@{ latest = '1.0.0 --script-shell=cmd' } }) -Name 'official' -Registry 'https://registry.npmjs.org') $null
    Check 'ConvertTo-RegistryRelease rejects command injection' (ConvertTo-RegistryRelease -Meta ([pscustomobject]@{ 'dist-tags' = [pscustomobject]@{ latest = '1.0.0; calc' } }) -Name 'official' -Registry 'https://registry.npmjs.org') $null

    $ncOk = Invoke-NativeCapture -Executable 'cmd.exe' -Arguments @('/d', '/c', 'echo out& echo err 1>&2& exit /b 0')
    Check 'Invoke-NativeCapture returns exit 0 with stderr' $ncOk.ExitCode 0
    Check 'Invoke-NativeCapture captures stdout and stderr (exit 0)' ($ncOk.Output -match 'out' -and $ncOk.Output -match 'err') $true

    $ncFail = Invoke-NativeCapture -Executable 'cmd.exe' -Arguments @('/d', '/c', 'echo boom& echo bad 1>&2& exit /b 7')
    Check 'Invoke-NativeCapture returns nonzero exit code' $ncFail.ExitCode 7
    Check 'Invoke-NativeCapture captures stdout and stderr (exit 7)' ($ncFail.Output -match 'boom' -and $ncFail.Output -match 'bad') $true

    Check 'Stop-WebHeartbeatPing is a safe no-op for null' (Test-Throws { Stop-WebHeartbeatPing -Heartbeat $null }) $false

    # ---- temp-dir tests (SHA-256, zip, download, stale cleanup, rebuild) --
    $temp = Join-Path $env:TEMP ('dsh-func-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $temp -Force | Out-Null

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
    $goodZipHash = Get-Sha256Hex -Path $goodZip

    $zipBytes = [IO.File]::ReadAllBytes($goodZip)
    $truncated = Join-Path $temp 'truncated.zip'
    [IO.File]::WriteAllBytes($truncated, $zipBytes[0..([int]($zipBytes.Length / 2))])
    Check 'Test-ZipArchive rejects a truncated archive' (Test-ZipArchive -Path $truncated) $false

    $fakeMagic = Join-Path $temp 'fakemagic.zip'
    'PK not really a zip' | Set-Content -LiteralPath $fakeMagic
    Check 'Test-ZipArchive rejects a fake PK header' (Test-ZipArchive -Path $fakeMagic) $false

    $midEocd = New-Object byte[] 400
    $midEocd[0] = 0x50; $midEocd[1] = 0x4B; $midEocd[2] = 0x03; $midEocd[3] = 0x04
    $midEocd[100] = 0x50; $midEocd[101] = 0x4B; $midEocd[102] = 0x05; $midEocd[103] = 0x06
    $midEocd[120] = 0x00; $midEocd[121] = 0x00
    $midEocdPath = Join-Path $temp 'mideocd.zip'
    [IO.File]::WriteAllBytes($midEocdPath, $midEocd)
    Check 'Test-ZipArchive rejects an EOCD that is not at end of file' (Test-ZipArchive -Path $midEocdPath) $false

    Check 'Test-ZipArchive rejects a missing file' (Test-ZipArchive -Path (Join-Path $temp 'missing.zip')) $false

    # ---- safe zip extraction (Zip Slip defense-in-depth) ---------------
    $safeExtractDir = Join-Path $temp 'safe-extract'
    Expand-ZipArchiveSafely -ArchivePath $goodZip -DestinationPath $safeExtractDir
    Check 'Expand-ZipArchiveSafely extracts valid archive' (Test-Path -LiteralPath (Join-Path $safeExtractDir 'payload.txt') -PathType Leaf) $true

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $slipParent = Join-Path $temp 'zip-slip'
    $slipDest = Join-Path $slipParent 'dest'
    New-Item -ItemType Directory -Path $slipDest -Force | Out-Null

    foreach ($slipCase in @(
        @{ Name = 'parent traversal'; Zip = (Join-Path $slipParent 'slip-parent.zip'); Entry = '../escaped.txt'; Escaped = (Join-Path $slipParent 'escaped.txt') },
        @{ Name = 'sibling prefix';   Zip = (Join-Path $slipParent 'slip-sibling.zip'); Entry = '../dest-evil/pwn.txt'; Escaped = (Join-Path $slipParent 'dest-evil\pwn.txt') }
    )) {
        $fs = $null
        $za = $null
        try {
            $fs = [IO.File]::Open($slipCase.Zip, [IO.FileMode]::Create)
            $za = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
            $entry = $za.CreateEntry($slipCase.Entry)
            $writer = New-Object IO.StreamWriter($entry.Open())
            try { $writer.Write('bad') } finally { $writer.Dispose() }
        } finally {
            if ($null -ne $za) { $za.Dispose() }
            if ($null -ne $fs) { $fs.Dispose() }
        }
        $slipThrew = Test-Throws { Expand-ZipArchiveSafely -ArchivePath $slipCase.Zip -DestinationPath $slipDest }
        Check ("Expand-ZipArchiveSafely rejects {0} entry" -f $slipCase.Name) $slipThrew $true
        Check ("Expand-ZipArchiveSafely blocks {0} write" -f $slipCase.Name) (Test-Path -LiteralPath $slipCase.Escaped) $false
    }

    # ---- built-in trust anchors & mocked Get-NodeArchiveHash -----------
    Check 'FallbackNodeVersion x64 exists in KnownNodeArchiveHashes' ($KnownNodeArchiveHashes.ContainsKey("node-$FallbackNodeVersion-win-x64.zip")) $true
    Check 'FallbackNodeVersion arm64 exists in KnownNodeArchiveHashes' ($KnownNodeArchiveHashes.ContainsKey("node-$FallbackNodeVersion-win-arm64.zip")) $true

    $anchorX64 = Get-NodeArchiveHash -Version 'v26.15.0' -ArchiveName 'node-v26.15.0-win-x64.zip'
    Check 'Built-in x64 Node hash is treated as verified' $anchorX64.Verified $true
    Check 'Built-in x64 Node hash matches published value' $anchorX64.Hash '879421a4c4fc4c77a55c8e12ac1e1dadb3c4d4a52292d89d86a853468ba97f53'

    $anchorArm64 = Get-NodeArchiveHash -Version 'v26.15.0' -ArchiveName 'node-v26.15.0-win-arm64.zip'
    Check 'Built-in arm64 Node hash is treated as verified' $anchorArm64.Verified $true
    Check 'Built-in arm64 Node hash matches published value' $anchorArm64.Hash 'bc314197252db356d936f0e3d9c5e6f7fe3440769d1e34360994dae99cbdf32b'

    $script:MockState = @{ Call = 0 }
    Invoke-WithMocks @{
        'Invoke-RestMethod' = {
            [CmdletBinding()]
            param([string]$Uri, [int]$TimeoutSec, [hashtable]$Headers, [uri]$Proxy)
            $script:MockState.Call++
            if ($Uri -match 'npmmirror') {
                return (('a' * 64) + '  node-v99.0.0-win-x64.zip')
            }
            return (('b' * 64) + '  node-v99.0.0-win-x64.zip')
        }
    } {
        $msg = Get-ThrownMessage { Get-NodeArchiveHash -Version 'v99.0.0' -ArchiveName 'node-v99.0.0-win-x64.zip' }
        Check 'Get-NodeArchiveHash throws on cross-source mismatch' ($null -ne $msg) $true
    }

    Invoke-WithMocks @{
        'Invoke-RestMethod' = {
            [CmdletBinding()]
            param([string]$Uri, [int]$TimeoutSec, [hashtable]$Headers, [uri]$Proxy)
            throw 'network down'
        }
    } {
        $unverified = Get-NodeArchiveHash -Version 'v99.0.0' -ArchiveName 'node-v99.0.0-win-x64.zip'
        Check 'Get-NodeArchiveHash degrades to unverified when unreachable' $unverified.Verified $false
        Check 'Get-NodeArchiveHash returns null hash when unreachable' $unverified.Hash $null
    }

    # ---- mocked Invoke-FileDownload ------------------------------------
    $dlDest = Join-Path $temp 'dl-target.zip'
    $script:MockState = @{ GoodZip = $goodZip; WrongZip = $goodZip; Calls = @() }
    Invoke-WithMocks @{
        'Invoke-SingleDownload' = {
            [CmdletBinding()]
            param([string]$Uri, [string]$Destination)
            $script:MockState.Calls += $Uri
            if ($Uri -like '*source1*') { throw 'timeout' }
            Copy-Item -LiteralPath $script:MockState.GoodZip -Destination $Destination -Force
        }
    } {
        Invoke-FileDownload -Uris @('https://source1.test/a.zip', 'https://source2.test/a.zip') -Destination $dlDest -ExpectedSha256 $goodZipHash
        Check 'Invoke-FileDownload falls back after download error' $script:MockState.Calls.Count 2
        Check 'Invoke-FileDownload keeps verified archive' (Test-Path -LiteralPath $dlDest -PathType Leaf) $true
    }

    $badHash = ('0' * 64)
    $script:MockState = @{ GoodZip = $goodZip; Calls = @() }
    Invoke-WithMocks @{
        'Invoke-SingleDownload' = {
            [CmdletBinding()]
            param([string]$Uri, [string]$Destination)
            $script:MockState.Calls += $Uri
            if ($Uri -like '*source1*') {
                Copy-Item -LiteralPath $script:MockState.GoodZip -Destination $Destination -Force
                return
            }
            throw 'reset'
        }
    } {
        $msg = Get-ThrownMessage {
            Invoke-FileDownload -Uris @('https://source1.test/b.zip', 'https://source2.test/b.zip') -Destination $dlDest -ExpectedSha256 $badHash
        }
        Check 'Invoke-FileDownload reports checksum failure distinctly' ($msg -match 'integrity|checksum') $true
        Check 'Invoke-FileDownload reports both failure counts' ($msg -match '1 download' -and $msg -match '1 checksum') $true
        Check 'Invoke-FileDownload deletes bad file after checksum failure' (Test-Path -LiteralPath $dlDest) $false
    }

    $script:MockState = @{}
    Invoke-WithMocks @{
        'Invoke-SingleDownload' = {
            [CmdletBinding()]
            param([string]$Uri, [string]$Destination)
            throw 'unreachable'
        }
    } {
        $msg = Get-ThrownMessage {
            Invoke-FileDownload -Uris @('https://source1.test/c.zip') -Destination $dlDest -ExpectedSha256 $goodZipHash
        }
        Check 'Invoke-FileDownload reports network error when all downloads fail' ($msg -match 'download URLs failed|network') $true
    }

    $script:MockState = @{}
    Invoke-WithMocks @{
        'Invoke-SingleDownload' = {
            [CmdletBinding()]
            param([string]$Uri, [string]$Destination)
            [IO.File]::WriteAllBytes($Destination, (New-Object byte[] 0))
        }
    } {
        $msg = Get-ThrownMessage {
            Invoke-FileDownload -Uris @('https://source1.test/empty.zip') -Destination $dlDest -ExpectedSha256 $goodZipHash
        }
        Check 'Invoke-FileDownload rejects empty file as integrity failure' ($msg -match 'integrity|checksum') $true
        Check 'Invoke-FileDownload deletes empty file' (Test-Path -LiteralPath $dlDest) $false
    }

    # ---- mocked Resolve-DshVersionSource & Get-LatestDshRelease --------
    Invoke-WithMocks @{
        'Invoke-RestMethod' = {
            [CmdletBinding()]
            param([string]$Uri, [int]$TimeoutSec, [hashtable]$Headers, [uri]$Proxy)
            if ($Uri -match 'npmmirror') { return [pscustomobject]@{ version = '0.4.0-rc.1' } }
            throw 'should not hit official when mirror matches'
        }
    } {
        $src = Resolve-DshVersionSource -Version '0.4.0-rc.1'
        Check 'Resolve-DshVersionSource prefers CN mirror when matched' $src.Registry 'https://registry.npmmirror.com'
        Check 'Resolve-DshVersionSource keeps official as fallback' $src.FallbackRegistry 'https://registry.npmjs.org'
    }

    Invoke-WithMocks @{
        'Invoke-RestMethod' = {
            [CmdletBinding()]
            param([string]$Uri, [int]$TimeoutSec, [hashtable]$Headers, [uri]$Proxy)
            if ($Uri -match 'npmmirror') { throw '404' }
            return [pscustomobject]@{ version = '0.4.0-rc.1' }
        }
    } {
        $src = Resolve-DshVersionSource -Version '0.4.0-rc.1'
        Check 'Resolve-DshVersionSource falls back to official registry' $src.Registry 'https://registry.npmjs.org'
        Check 'Resolve-DshVersionSource clears fallback on official' $src.FallbackRegistry $null
    }

    Invoke-WithMocks @{
        'Invoke-RestMethod' = {
            [CmdletBinding()]
            param([string]$Uri, [int]$TimeoutSec, [hashtable]$Headers, [uri]$Proxy)
            return [pscustomobject]@{ version = '0.3.9' }
        }
    } {
        Check 'Resolve-DshVersionSource returns null on mismatch' (Resolve-DshVersionSource -Version '0.4.0-rc.1') $null
    }

    $origDshCmd = $DshCmd
    $origRuntimeRoot = $RuntimeRoot
    $origNpmConfig = $NpmConfig
    try {
        $fakeDshCmd = Join-Path $temp 'dsh.cmd'
        "@echo off`r`necho 0.4.0`r`n" | Set-Content -LiteralPath $fakeDshCmd -Encoding ASCII
        $DshCmd = $fakeDshCmd

        $env:DSH_SETUP_VERSION = '0.4.0'
        Set-EnvOrClear 'DSH_SETUP_REINSTALL' $null
        $script:MockState = @{ Hits = 0 }
        Invoke-WithMocks @{
            'Invoke-RestMethod' = {
                [CmdletBinding()]
                param([string]$Uri, [int]$TimeoutSec, [hashtable]$Headers, [uri]$Proxy)
                $script:MockState.Hits++
                throw 'unexpected network call'
            }
        } {
            $rel = Get-LatestDshRelease -InstalledVersion '0.4.0'
            Check 'Pinned release skips network when local matches' $rel.Skipped $true
            Check 'Pinned release returns pinned version' $rel.Latest '0.4.0'
            Check 'Pinned release makes zero HTTP calls' $script:MockState.Hits 0
        }

        $env:DSH_SETUP_VERSION = 'bad-ver'
        Check 'Pinned release throws on invalid version' (Test-Throws { Get-LatestDshRelease -InstalledVersion '0.4.0' }) $true

        $env:DSH_SETUP_VERSION = '0.4.0'
        $env:DSH_SETUP_REINSTALL = '1'
        $script:MockState = @{ Hits = 0 }
        Invoke-WithMocks @{
            'Invoke-RestMethod' = {
                [CmdletBinding()]
                param([string]$Uri, [int]$TimeoutSec, [hashtable]$Headers, [uri]$Proxy)
                $script:MockState.Hits++
                return [pscustomobject]@{ version = '0.4.0' }
            }
        } {
            $rel = Get-LatestDshRelease -InstalledVersion '0.4.0'
            Check 'Pinned release queries network when --reinstall is set' $rel.Skipped $false
            Check 'Pinned release records HTTP call on --reinstall' ($script:MockState.Hits -ge 1) $true
        }

        # ---- mocked Invoke-DshRebuild -Registry ------------------------
        $script:MockState = @{ Args = @() }
        Invoke-WithMocks @{
            'Invoke-NpmWithOutput' = {
                [CmdletBinding()]
                param([string[]]$Arguments)
                $script:MockState.Args = $Arguments
                return 0
            }
        } {
            $null = Invoke-DshRebuild -Registry 'https://registry.example.test'
            Check 'Invoke-DshRebuild passes explicit --registry' ($script:MockState.Args -contains '--registry=https://registry.example.test') $true
            $null = Invoke-DshRebuild -Registry ''
            $hasRegArg = @($script:MockState.Args | Where-Object { $_ -like '--registry=*' }).Count -gt 0
            Check 'Invoke-DshRebuild omits --registry when empty' $hasRegArg $false
        }

        # ---- Test-NpmAllowListBlocked direct checks --------------------
        Check 'Test-NpmAllowListBlocked matches npm ERR! STRICTALLOWSCRIPTS' (Test-NpmAllowListBlocked 'npm ERR! code STRICTALLOWSCRIPTS') $true
        Check 'Test-NpmAllowListBlocked matches npm error STRICTALLOWSCRIPTS' (Test-NpmAllowListBlocked 'npm error code STRICTALLOWSCRIPTS') $true
        Check 'Test-NpmAllowListBlocked ignores npm warn allow-scripts' (Test-NpmAllowListBlocked 'npm warn allow-scripts deprecated notice') $false

        # ---- mocked Ensure-LatestDsh fallback & allowlist --------------
        $fakeRuntime = Join-Path $temp 'fake-runtime'
        $RuntimeRoot = $fakeRuntime
        $NpmConfig = Join-Path $fakeRuntime 'installer.npmrc'
        Set-EnvOrClear 'DSH_SETUP_VERSION' $null
        Set-EnvOrClear 'DSH_SETUP_REINSTALL' $null
        Set-EnvOrClear 'DSH_SETUP_FAST' $null

        # Case A: mirror install fails with network error -> retries official
        $script:MockState = @{ InstallCalls = @(); InstalledCalls = 0 }
        Invoke-WithMocks @{
            'Get-InstalledDshVersion' = {
                [CmdletBinding()]
                param([switch]$Quiet)
                $script:MockState.InstalledCalls++
                if ($script:MockState.InstalledCalls -le 1) { return $null }
                return '0.4.0'
            }
            'Get-LatestDshRelease' = {
                [CmdletBinding()]
                param([string]$InstalledVersion)
                return [pscustomobject]@{
                    Latest = '0.4.0'
                    Registry = 'https://registry.npmmirror.com'
                    Source = 'npm Mirror (CN)'
                    FallbackRegistry = 'https://registry.npmjs.org'
                    Skipped = $false
                }
            }
            'Invoke-DshInstall' = {
                [CmdletBinding()]
                param([string]$Version, [string]$Registry)
                $script:MockState.InstallCalls += $Registry
                if ($script:MockState.InstallCalls.Count -eq 1) {
                    $Global:LastNpmOutput = 'npm error ECONNRESET'
                    return 1
                }
                $Global:LastNpmOutput = ''
                return 0
            }
            'Test-DshRuntimeDependencies' = {
                [CmdletBinding()]
                param()
                return [pscustomobject]@{ Ok = $true; Message = 'ok' }
            }
        } {
            $res = Ensure-LatestDsh
            Check 'Ensure-LatestDsh retries official registry after mirror error' $script:MockState.InstallCalls @('https://registry.npmmirror.com', 'https://registry.npmjs.org')
            Check 'Ensure-LatestDsh returns verified version' $res.Version '0.4.0'
        }

        # Case B: allow-scripts error skips pointless retry and names blocked package
        $script:MockState = @{ InstallCalls = @() }
        Invoke-WithMocks @{
            'Get-InstalledDshVersion' = {
                [CmdletBinding()]
                param([switch]$Quiet)
                return $null
            }
            'Get-LatestDshRelease' = {
                [CmdletBinding()]
                param([string]$InstalledVersion)
                return [pscustomobject]@{
                    Latest = '0.4.0'
                    Registry = 'https://registry.npmmirror.com'
                    Source = 'npm Mirror (CN)'
                    FallbackRegistry = 'https://registry.npmjs.org'
                    Skipped = $false
                }
            }
            'Invoke-DshInstall' = {
                [CmdletBinding()]
                param([string]$Version, [string]$Registry)
                $script:MockState.InstallCalls += $Registry
                $Global:LastNpmOutput = "npm error code STRICTALLOWSCRIPTS`nnpm error evil-pkg@1.0.0 (postinstall)"
                return 1
            }
        } {
            $msg = Get-ThrownMessage { Ensure-LatestDsh }
            Check 'Ensure-LatestDsh skips retry on allowlist block' $script:MockState.InstallCalls.Count 1
            Check 'Ensure-LatestDsh names blocked package' ($msg -match 'evil-pkg@1\.0\.0') $true
        }

        # Case B2: npm ERR! formatting (legacy npm) must also skip retry and name package
        $script:MockState = @{ InstallCalls = @() }
        Invoke-WithMocks @{
            'Get-InstalledDshVersion' = {
                [CmdletBinding()]
                param([switch]$Quiet)
                return $null
            }
            'Get-LatestDshRelease' = {
                [CmdletBinding()]
                param([string]$InstalledVersion)
                return [pscustomobject]@{
                    Latest = '0.4.0'
                    Registry = 'https://registry.npmmirror.com'
                    Source = 'npm Mirror (CN)'
                    FallbackRegistry = 'https://registry.npmjs.org'
                    Skipped = $false
                }
            }
            'Invoke-DshInstall' = {
                [CmdletBinding()]
                param([string]$Version, [string]$Registry)
                $script:MockState.InstallCalls += $Registry
                $Global:LastNpmOutput = "npm ERR! code STRICTALLOWSCRIPTS`nnpm ERR! evil-pkg@1.0.0 (postinstall)"
                return 1
            }
        } {
            $msg = Get-ThrownMessage { Ensure-LatestDsh }
            Check 'Ensure-LatestDsh skips retry on npm ERR! allowlist block' $script:MockState.InstallCalls.Count 1
            Check 'Ensure-LatestDsh extracts package from npm ERR! output' ($msg -match 'evil-pkg@1\.0\.0') $true
        }

        # Case C: benign warning mentioning allow-scripts must NOT suppress fallback
        $script:MockState = @{ InstallCalls = @(); InstalledCalls = 0 }
        Invoke-WithMocks @{
            'Get-InstalledDshVersion' = {
                [CmdletBinding()]
                param([switch]$Quiet)
                $script:MockState.InstalledCalls++
                if ($script:MockState.InstalledCalls -le 1) { return $null }
                return '0.4.0'
            }
            'Get-LatestDshRelease' = {
                [CmdletBinding()]
                param([string]$InstalledVersion)
                return [pscustomobject]@{
                    Latest = '0.4.0'
                    Registry = 'https://registry.npmmirror.com'
                    Source = 'npm Mirror (CN)'
                    FallbackRegistry = 'https://registry.npmjs.org'
                    Skipped = $false
                }
            }
            'Invoke-DshInstall' = {
                [CmdletBinding()]
                param([string]$Version, [string]$Registry)
                $script:MockState.InstallCalls += $Registry
                if ($script:MockState.InstallCalls.Count -eq 1) {
                    $Global:LastNpmOutput = "npm warn allow-scripts deprecated notice`nnpm error ETIMEDOUT"
                    return 1
                }
                $Global:LastNpmOutput = ''
                return 0
            }
            'Test-DshRuntimeDependencies' = {
                [CmdletBinding()]
                param()
                return [pscustomobject]@{ Ok = $true; Message = 'ok' }
            }
        } {
            $null = Ensure-LatestDsh
            Check 'Ensure-LatestDsh still retries on benign allow-scripts warning' $script:MockState.InstallCalls @('https://registry.npmmirror.com', 'https://registry.npmjs.org')
        }

        # Case D: rebuild fallback retries FallbackRegistry when preferred rebuild fails
        $script:MockState = @{ RebuildCalls = @(); ProbeCalls = 0 }
        Invoke-WithMocks @{
            'Get-InstalledDshVersion' = {
                [CmdletBinding()]
                param([switch]$Quiet)
                return '0.4.0'
            }
            'Get-LatestDshRelease' = {
                [CmdletBinding()]
                param([string]$InstalledVersion)
                return [pscustomobject]@{
                    Latest = '0.4.0'
                    Registry = 'https://registry.npmmirror.com'
                    Source = 'npm Mirror (CN)'
                    FallbackRegistry = 'https://registry.npmjs.org'
                    Skipped = $false
                }
            }
            'Test-DshRuntimeDependencies' = {
                [CmdletBinding()]
                param()
                $script:MockState.ProbeCalls++
                if ($script:MockState.ProbeCalls -eq 1) {
                    return [pscustomobject]@{ Ok = $false; Message = 'koffi broken' }
                }
                return [pscustomobject]@{ Ok = $true; Message = 'ok' }
            }
            'Invoke-DshRebuild' = {
                [CmdletBinding()]
                param([string]$Registry)
                $script:MockState.RebuildCalls += $Registry
                if ($script:MockState.RebuildCalls.Count -eq 1) { return 1 }
                return 0
            }
        } {
            $null = Ensure-LatestDsh
            Check 'Ensure-LatestDsh retries rebuild with FallbackRegistry' $script:MockState.RebuildCalls @('https://registry.npmmirror.com', 'https://registry.npmjs.org')
        }

        # ---- Remove-StaleRuntimeArtifacts (1h cutoff, keeps current PID) --
        $staleRoot = Join-Path $temp 'stale-runtime'
        New-Item -ItemType Directory -Path $staleRoot -Force | Out-Null
        $RuntimeRoot = $staleRoot

        $oldDir = Join-Path $staleRoot '.node-install-999999'
        $oldTmp = Join-Path $staleRoot '.node-tmp-old.zip'
        $recentDir = Join-Path $staleRoot '.node-install-888888'
        $ownDir = Join-Path $staleRoot (".node-install-{0}" -f $PID)
        $keepFile = Join-Path $staleRoot 'keep.txt'
        New-Item -ItemType Directory -Path $oldDir, $recentDir, $ownDir -Force | Out-Null
        'x' | Set-Content -LiteralPath $oldTmp
        'k' | Set-Content -LiteralPath $keepFile

        $twoHoursAgo = (Get-Date).AddHours(-2)
        $tenMinsAgo = (Get-Date).AddMinutes(-10)
        (Get-Item -LiteralPath $oldDir).LastWriteTime = $twoHoursAgo
        (Get-Item -LiteralPath $oldTmp).LastWriteTime = $twoHoursAgo
        (Get-Item -LiteralPath $ownDir).LastWriteTime = $twoHoursAgo
        (Get-Item -LiteralPath $keepFile).LastWriteTime = $twoHoursAgo
        (Get-Item -LiteralPath $recentDir).LastWriteTime = $tenMinsAgo

        Remove-StaleRuntimeArtifacts
        Check 'Remove-StaleRuntimeArtifacts removes old install dir' (Test-Path -LiteralPath $oldDir) $false
        Check 'Remove-StaleRuntimeArtifacts removes old tmp zip' (Test-Path -LiteralPath $oldTmp) $false
        Check 'Remove-StaleRuntimeArtifacts keeps recent artifact' (Test-Path -LiteralPath $recentDir) $true
        Check 'Remove-StaleRuntimeArtifacts keeps current PID artifact' (Test-Path -LiteralPath $ownDir) $true
        Check 'Remove-StaleRuntimeArtifacts keeps unrelated file' (Test-Path -LiteralPath $keepFile) $true
    } finally {
        $DshCmd = $origDshCmd
        $RuntimeRoot = $origRuntimeRoot
        $NpmConfig = $origNpmConfig
        Set-EnvOrClear 'DSH_SETUP_VERSION' $null
        Set-EnvOrClear 'DSH_SETUP_REINSTALL' $null
        Set-EnvOrClear 'DSH_SETUP_FAST' $null
    }

    # ---- single-instance mutex naming ----------------------------------
    $mutexName = Get-SetupMutexName
    Check 'Mutex name is stable across calls' $mutexName (Get-SetupMutexName)
    Check 'Mutex name is Local scoped and hashed' ($mutexName -match '^Local\\DeepSeekHarnessSetup-[0-9A-F]{16}$') $true

    # ---- LAN detection (validation + live + mocked VPN/metric/fake-ip) -
    Check 'Test-ValidLanIPv4 rejects 0.0.0.0' (Test-ValidLanIPv4 '0.0.0.0') $false
    Check 'Test-ValidLanIPv4 rejects multicast 224.0.0.1' (Test-ValidLanIPv4 '224.0.0.1') $false
    Check 'Test-ValidLanIPv4 rejects broadcast 255.255.255.255' (Test-ValidLanIPv4 '255.255.255.255') $false
    Check 'Test-ValidLanIPv4 rejects non-IP string' (Test-ValidLanIPv4 'not-an-ip') $false
    Check 'Test-ValidLanIPv4 accepts private IPv4' (Test-ValidLanIPv4 '192.168.50.10') $true

    $lan = Get-LocalLanIp
    if ([string]::IsNullOrWhiteSpace($lan)) {
        Skip 'Get-LocalLanIp returns a private IPv4' 'no LAN interface on this host'
    } else {
        Check 'Get-LocalLanIp returns a private IPv4' ($lan -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)') $true
    }

    Invoke-WithMocks @{
        'Get-NetAdapter' = {
            [CmdletBinding()]
            param()
            return @(
                [pscustomobject]@{ Name = 'Ethernet 2'; InterfaceDescription = 'Wintun Userspace Tunnel'; ifIndex = 20 },
                [pscustomobject]@{ Name = 'Ethernet 3'; InterfaceDescription = 'Clash Meta Tunnel'; ifIndex = 21 },
                [pscustomobject]@{ Name = 'Ethernet 4'; InterfaceDescription = 'OpenVPN Data Channel Offload'; ifIndex = 22 },
                [pscustomobject]@{ Name = 'Ethernet';   InterfaceDescription = 'Realtek PCIe GbE Family Controller'; ifIndex = 10 }
            )
        }
        'Get-NetRoute' = {
            [CmdletBinding()]
            param([string]$DestinationPrefix)
            return @(
                [pscustomobject]@{ DestinationPrefix = '0.0.0.0/0'; RouteMetric = 0; InterfaceMetric = 5; InterfaceIndex = 20 }
            )
        }
        'Get-NetIPAddress' = {
            [CmdletBinding()]
            param([string]$AddressFamily, [int]$InterfaceIndex)
            $all = @(
                [pscustomobject]@{ IPAddress = '10.99.0.2';    PrefixOrigin = 'Manual'; AddressState = 'Preferred'; InterfaceIndex = 20; InterfaceAlias = 'Ethernet 2' },
                [pscustomobject]@{ IPAddress = '10.99.0.3';    PrefixOrigin = 'Manual'; AddressState = 'Preferred'; InterfaceIndex = 21; InterfaceAlias = 'Ethernet 3' },
                [pscustomobject]@{ IPAddress = '10.99.0.4';    PrefixOrigin = 'Manual'; AddressState = 'Preferred'; InterfaceIndex = 22; InterfaceAlias = 'Ethernet 4' },
                [pscustomobject]@{ IPAddress = '192.168.1.50'; PrefixOrigin = 'Dhcp';   AddressState = 'Preferred'; InterfaceIndex = 10; InterfaceAlias = 'Ethernet' }
            )
            if ($PSBoundParameters.ContainsKey('InterfaceIndex')) {
                return @($all | Where-Object { $_.InterfaceIndex -eq $InterfaceIndex })
            }
            return $all
        }
    } {
        Check 'Get-LocalLanIp skips generic-alias VPN descriptions' (Get-LocalLanIp) '192.168.1.50'
    }

    Invoke-WithMocks @{
        'Get-NetAdapter' = {
            [CmdletBinding()]
            param()
            return @(
                [pscustomobject]@{ Name = 'Wi-Fi';    InterfaceDescription = 'Intel Wi-Fi 6'; ifIndex = 11 },
                [pscustomobject]@{ Name = 'Ethernet'; InterfaceDescription = 'Realtek GbE';   ifIndex = 12 }
            )
        }
        'Get-NetRoute' = {
            [CmdletBinding()]
            param([string]$DestinationPrefix)
            return @(
                [pscustomobject]@{ DestinationPrefix = '0.0.0.0/0'; RouteMetric = 0; InterfaceMetric = 50; InterfaceIndex = 11 },
                [pscustomobject]@{ DestinationPrefix = '0.0.0.0/0'; RouteMetric = 1; InterfaceMetric = 10; InterfaceIndex = 12 }
            )
        }
        'Get-NetIPAddress' = {
            [CmdletBinding()]
            param([string]$AddressFamily, [int]$InterfaceIndex)
            $all = @(
                [pscustomobject]@{ IPAddress = '192.168.2.10'; PrefixOrigin = 'Dhcp'; AddressState = 'Preferred'; InterfaceIndex = 11; InterfaceAlias = 'Wi-Fi' },
                [pscustomobject]@{ IPAddress = '192.168.1.20'; PrefixOrigin = 'Dhcp'; AddressState = 'Preferred'; InterfaceIndex = 12; InterfaceAlias = 'Ethernet' }
            )
            if ($PSBoundParameters.ContainsKey('InterfaceIndex')) {
                return @($all | Where-Object { $_.InterfaceIndex -eq $InterfaceIndex })
            }
            return $all
        }
    } {
        Check 'Get-LocalLanIp sorts routes by RouteMetric + InterfaceMetric' (Get-LocalLanIp) '192.168.1.20'
    }

    Invoke-WithMocks @{
        'Get-NetAdapter' = {
            [CmdletBinding()]
            param()
            return @(
                [pscustomobject]@{ Name = 'Ethernet 5'; InterfaceDescription = 'Generic Tunnel'; ifIndex = 30 },
                [pscustomobject]@{ Name = 'Ethernet';   InterfaceDescription = 'Realtek GbE';    ifIndex = 10 }
            )
        }
        'Get-NetRoute' = {
            [CmdletBinding()]
            param([string]$DestinationPrefix)
            return @(
                [pscustomobject]@{ DestinationPrefix = '0.0.0.0/0'; RouteMetric = 0; InterfaceMetric = 1; InterfaceIndex = 30 }
            )
        }
        'Get-NetIPAddress' = {
            [CmdletBinding()]
            param([string]$AddressFamily, [int]$InterfaceIndex)
            $all = @(
                [pscustomobject]@{ IPAddress = '198.18.0.15';  PrefixOrigin = 'Manual'; AddressState = 'Preferred'; InterfaceIndex = 30; InterfaceAlias = 'Ethernet 5' },
                [pscustomobject]@{ IPAddress = '192.168.1.30'; PrefixOrigin = 'Dhcp';   AddressState = 'Preferred'; InterfaceIndex = 10; InterfaceAlias = 'Ethernet' }
            )
            if ($PSBoundParameters.ContainsKey('InterfaceIndex')) {
                return @($all | Where-Object { $_.InterfaceIndex -eq $InterfaceIndex })
            }
            return $all
        }
    } {
        Check 'Get-LocalLanIp excludes 198.18.0.0/15 fake-ip' (Get-LocalLanIp) '192.168.1.30'
    }

    Invoke-WithMocks @{
        'Get-NetAdapter' = {
            [CmdletBinding()]
            param()
            return @(
                [pscustomobject]@{ Name = 'Ethernet 6'; InterfaceDescription = 'IPv6 Only Adapter'; ifIndex = 41 },
                [pscustomobject]@{ Name = 'Ethernet';   InterfaceDescription = 'Intel Ethernet';    ifIndex = 42 },
                [pscustomobject]@{ Name = 'Ethernet 7'; InterfaceDescription = 'Secondary Adapter'; ifIndex = 43 }
            )
        }
        'Get-NetRoute' = {
            [CmdletBinding()]
            param([string]$DestinationPrefix)
            return @(
                [pscustomobject]@{ DestinationPrefix = '0.0.0.0/0'; RouteMetric = 0; InterfaceMetric = 5;  InterfaceIndex = 41 },
                [pscustomobject]@{ DestinationPrefix = '0.0.0.0/0'; RouteMetric = 0; InterfaceMetric = 20; InterfaceIndex = 42 }
            )
        }
        'Get-NetIPAddress' = {
            [CmdletBinding()]
            param([string]$AddressFamily, [int]$InterfaceIndex)
            if ($PSBoundParameters.ContainsKey('InterfaceIndex')) {
                if ($InterfaceIndex -eq 41) {
                    throw 'No MSFT_NetIPAddress objects found'
                }
                if ($InterfaceIndex -eq 42) {
                    return @([pscustomobject]@{ IPAddress = '192.168.50.10'; PrefixOrigin = 'Dhcp'; AddressState = 'Preferred'; InterfaceIndex = 42; InterfaceAlias = 'Ethernet' })
                }
                return @()
            }
            return @(
                [pscustomobject]@{ IPAddress = '10.0.0.2';      PrefixOrigin = 'Dhcp'; AddressState = 'Preferred'; InterfaceIndex = 43; InterfaceAlias = 'Ethernet 7' },
                [pscustomobject]@{ IPAddress = '192.168.50.10'; PrefixOrigin = 'Dhcp'; AddressState = 'Preferred'; InterfaceIndex = 42; InterfaceAlias = 'Ethernet' }
            )
        }
    } {
        Check 'Get-LocalLanIp continues past throwing route to next route' (Get-LocalLanIp) '192.168.50.10'
    }

    # ---- port selection ------------------------------------------------
    $listener = $null
    try {
        foreach ($badPort in @('0', '65536', '-1', 'abc')) {
            $env:DSH_SETUP_PORT = $badPort
            Check "Get-WebPort rejects invalid port $badPort" (Test-Throws { Get-WebPort -HostAddress '127.0.0.1' }) $true
        }

        $env:DSH_SETUP_PORT = ''
        try {
            $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Parse('127.0.0.1'), 3080)
            $listener.Start()
            $busyPort = 3080
        } catch {
            if ($null -ne $listener) { try { $listener.Stop() } catch {}; $listener = $null }
            $busyPort = 3080
        }

        $auto = Get-WebPort -HostAddress '127.0.0.1'
        Check 'Auto selection skips the busy default port' ($auto -ge 3081 -and $auto -le 3099) $true

        $env:DSH_SETUP_PORT = [string]$busyPort
        $busyMessage = Get-ThrownMessage { Get-WebPort -HostAddress '127.0.0.1' }
        $busyPattern = 'already in use|' + [string][char]0x5DF2 + [string][char]0x88AB + [string][char]0x5360 + [string][char]0x7528
        Check 'Explicit busy port is rejected instead of shifted' ($null -ne $busyMessage -and $busyMessage -match $busyPattern) $true

        $probe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Parse('127.0.0.1'), 0)
        $probe.Start()
        $freePort = ([Net.IPEndPoint]$probe.LocalEndpoint).Port
        $probe.Stop()
        $env:DSH_SETUP_PORT = [string]$freePort
        Check 'Explicit free port is honoured' (Get-WebPort -HostAddress '127.0.0.1') $freePort
    } finally {
        if ($null -ne $listener) { try { $listener.Stop() } catch {} }
        Set-EnvOrClear 'DSH_SETUP_PORT' $savedEnv['DSH_SETUP_PORT']
    }

    # ---- loopback checks (parallel registry race & proxy 407 auth) -----
    try {
        Reset-ProxyEnvironment

        # Fast 200 on mirror vs slow 2.5s on official must not burn an extra 5s sequential retry.
        $portProbe1 = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Parse('127.0.0.1'), 0)
        $portProbe2 = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Parse('127.0.0.1'), 0)
        $portProbe1.Start(); $mirPort = ([Net.IPEndPoint]$portProbe1.LocalEndpoint).Port; $portProbe1.Stop()
        $portProbe2.Start(); $offPort = ([Net.IPEndPoint]$portProbe2.LocalEndpoint).Port; $portProbe2.Stop()

        $mirListener = New-Object System.Net.HttpListener
        $offListener = New-Object System.Net.HttpListener
        $stopEvent = New-Object System.Threading.ManualResetEvent($false)
        $offState = [hashtable]::Synchronized(@{ Hits = 0 })
        $mirPs = $null
        $offPs = $null
        $mirAsync = $null
        $offAsync = $null
        try {
            $mirListener.Prefixes.Add("http://127.0.0.1:$mirPort/")
            $offListener.Prefixes.Add("http://127.0.0.1:$offPort/")
            $mirListener.Start()
            $offListener.Start()

            $mirPs = [PowerShell]::Create()
            [void]$mirPs.AddScript({
                param($Listener, $StopEvent)
                $body = [Text.Encoding]::UTF8.GetBytes('{"dist-tags":{"latest":"0.4.1"}}')
                while (-not $StopEvent.WaitOne(0)) {
                    try {
                        $ctx = $Listener.GetContext()
                    } catch {
                        break
                    }
                    try {
                        $ctx.Response.StatusCode = 200
                        $ctx.Response.ContentType = 'application/json'
                        $ctx.Response.ContentLength64 = $body.Length
                        $ctx.Response.OutputStream.Write($body, 0, $body.Length)
                        $ctx.Response.Close()
                    } catch {}
                }
            }).AddArgument($mirListener).AddArgument($stopEvent)
            $mirAsync = $mirPs.BeginInvoke()

            $offPs = [PowerShell]::Create()
            [void]$offPs.AddScript({
                param($Listener, $StopEvent, $State)
                $body = [Text.Encoding]::UTF8.GetBytes('{"dist-tags":{"latest":"0.4.2"}}')
                while (-not $StopEvent.WaitOne(0)) {
                    try {
                        $ctx = $Listener.GetContext()
                    } catch {
                        break
                    }
                    $State.Hits++
                    if ($StopEvent.WaitOne(2500)) {
                        try { $ctx.Response.Abort() } catch {}
                        break
                    }
                    try {
                        $ctx.Response.StatusCode = 200
                        $ctx.Response.ContentType = 'application/json'
                        $ctx.Response.ContentLength64 = $body.Length
                        $ctx.Response.OutputStream.Write($body, 0, $body.Length)
                        $ctx.Response.Close()
                    } catch {}
                }
            }).AddArgument($offListener).AddArgument($stopEvent).AddArgument($offState)
            $offAsync = $offPs.BeginInvoke()

            $parSw = [Diagnostics.Stopwatch]::StartNew()
            $parRes = Invoke-ParallelRegistryQuery -OfficialRegistry "http://127.0.0.1:$offPort" -MirrorRegistry "http://127.0.0.1:$mirPort" -TimeoutSec 8
            $parSw.Stop()
            Check 'Invoke-ParallelRegistryQuery returns mirror result on slow official' ($null -ne $parRes.Mirror -and $parRes.Mirror.Latest -ceq '0.4.1') $true
            Check 'Invoke-ParallelRegistryQuery skips sequential retry after mirror wins' ($parSw.ElapsedMilliseconds -lt 3500 -and $offState.Hits -le 1) $true
        } finally {
            try { [void]$stopEvent.Set() } catch {}
            try { $mirListener.Stop() } catch {}
            try { $offListener.Stop() } catch {}
            if ($null -ne $mirPs -and $null -ne $mirAsync) {
                try { [void]$mirPs.EndInvoke($mirAsync) } catch {}
            }
            if ($null -ne $offPs -and $null -ne $offAsync) {
                try { [void]$offPs.EndInvoke($offAsync) } catch {}
            }
            if ($null -ne $mirPs) { try { $mirPs.Dispose() } catch {} }
            if ($null -ne $offPs) { try { $offPs.Dispose() } catch {} }
            try { $mirListener.Close() } catch {}
            try { $offListener.Close() } catch {}
            try { $stopEvent.Dispose() } catch {}
        }

        # Loopback HTTP 407 proxy check: Invoke-EnvHttpGet must preserve user%40ex:p%40ss:1.
        $proxyProbe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Parse('127.0.0.1'), 0)
        $proxyProbe.Start(); $proxyPort = ([Net.IPEndPoint]$proxyProbe.LocalEndpoint).Port; $proxyProbe.Stop()

        $proxyListener = New-Object System.Net.HttpListener
        $proxyState = [hashtable]::Synchronized(@{ Requests = 0; DecodedAuth = '' })
        $proxyPs = $null
        $proxyAsync = $null
        $proxyOutFile = Join-Path $temp 'proxy-407-out.json'
        try {
            $proxyListener.Prefixes.Add("http://127.0.0.1:$proxyPort/")
            $proxyListener.Start()

            $proxyPs = [PowerShell]::Create()
            [void]$proxyPs.AddScript({
                param($Listener, $State)
                $okBody = [Text.Encoding]::UTF8.GetBytes('{"ok":true}')
                for ($i = 0; $i -lt 8; $i++) {
                    try {
                        $ctx = $Listener.GetContext()
                    } catch {
                        break
                    }
                    $State.Requests++
                    $authHeader = $ctx.Request.Headers['Proxy-Authorization']
                    if ([string]::IsNullOrWhiteSpace($authHeader)) {
                        try {
                            $ctx.Response.StatusCode = 407
                            $ctx.Response.AddHeader('Proxy-Authenticate', 'Basic realm="test"')
                            $ctx.Response.ContentLength64 = 0
                            $ctx.Response.Close()
                        } catch {}
                        continue
                    }
                    if ($authHeader -match '^Basic\s+(.+)$') {
                        try {
                            $State.DecodedAuth = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Matches[1]))
                        } catch {}
                    }
                    try {
                        $ctx.Response.StatusCode = 200
                        $ctx.Response.ContentType = 'application/json'
                        $ctx.Response.ContentLength64 = $okBody.Length
                        $ctx.Response.OutputStream.Write($okBody, 0, $okBody.Length)
                        $ctx.Response.Close()
                    } catch {}
                }
            }).AddArgument($proxyListener).AddArgument($proxyState)
            $proxyAsync = $proxyPs.BeginInvoke()

            $env:HTTP_PROXY = "http://user%40ex:p%40ss:1@127.0.0.1:$proxyPort"
            $proxyReqError = $null
            $proxyJson = $null
            try {
                $proxyJson = Invoke-EnvHttpGet -Uri 'http://target.invalid/test' -TimeoutSec 5 -AsJson
            } catch {
                $proxyReqError = $_.Exception.Message
            }
            Check 'Loopback 407 proxy auth succeeds for user@ex (JSON)' ($null -eq $proxyReqError -and $null -ne $proxyJson -and $proxyJson.ok -eq $true) $true
            Check 'Loopback 407 proxy auth preserves user@ex:p@ss:1 (JSON)' $proxyState.DecodedAuth 'user@ex:p@ss:1'

            $proxyState.DecodedAuth = ''
            $proxyFileError = $null
            try {
                $null = Invoke-EnvHttpGet -Uri 'http://target.invalid/file' -TimeoutSec 5 -OutFile $proxyOutFile
            } catch {
                $proxyFileError = $_.Exception.Message
            }
            $proxyFileText = if (Test-Path -LiteralPath $proxyOutFile -PathType Leaf) { [IO.File]::ReadAllText($proxyOutFile, [Text.Encoding]::UTF8) } else { '' }
            Check 'Loopback 407 proxy auth succeeds for user@ex (OutFile)' ($null -eq $proxyFileError -and $proxyFileText -ceq '{"ok":true}') $true
            Check 'Loopback 407 proxy auth preserves user@ex:p@ss:1 (OutFile)' $proxyState.DecodedAuth 'user@ex:p@ss:1'
        } finally {
            try { $proxyListener.Stop() } catch {}
            if ($null -ne $proxyPs -and $null -ne $proxyAsync) {
                try { [void]$proxyPs.EndInvoke($proxyAsync) } catch {}
            }
            if ($null -ne $proxyPs) { try { $proxyPs.Dispose() } catch {} }
            try { $proxyListener.Close() } catch {}
        }
    } finally {
        Restore-ProxyEnvironment $savedProxy
    }

    # ---- cmd.exe CLI smoke tests ---------------------------------------
    $bangDir = Join-Path $temp 'a!b'
    New-Item -ItemType Directory -Path $bangDir -Force | Out-Null
    $bangInstaller = Join-Path $bangDir 'dsh-setup.bat'
    Copy-Item -LiteralPath $InstallerPath -Destination $bangInstaller -Force
    $rBangHelp = Invoke-BatchCli -BatchPath $bangInstaller -RawArguments '--help --no-pause --lang en' -EnableDelayedExpansion
    Check 'CLI /V:ON with ! in folder path exits 0' $rBangHelp.ExitCode 0

    $rPortHelp = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '--port --help --no-pause --lang en'
    Check 'CLI --port --help exits 1 instead of showing help' $rPortHelp.ExitCode 1

    $rBogusHelp = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '--bogus --help --no-pause --lang en'
    Check 'CLI --bogus --help exits 1 instead of showing help' $rBogusHelp.ExitCode 1
    $rHelp = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '--help --no-pause' -EnvOverrides @{ DSH_SETUP_LANG = 'en' }
    Check 'CLI --help --no-pause exits 0' $rHelp.ExitCode 0

    $rShortHelp = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '-h --no-pause' -EnvOverrides @{ DSH_SETUP_LANG = 'en' }
    Check 'CLI -h --no-pause exits 0' $rShortHelp.ExitCode 0

    $rBad = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '--bogus-option --no-pause' -EnvOverrides @{ DSH_SETUP_LANG = 'en' }
    Check 'CLI unknown arg exits 1' $rBad.ExitCode 1

    $rPortMissing = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '--port --no-pause' -EnvOverrides @{ DSH_SETUP_LANG = 'en' }
    Check 'CLI missing --port value exits 1' $rPortMissing.ExitCode 1

    $rLangMissing = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '--lang --no-pause' -EnvOverrides @{ DSH_SETUP_LANG = 'en' }
    Check 'CLI missing --lang value exits 1' $rLangMissing.ExitCode 1

    $rVerMissing = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '--version --no-pause' -EnvOverrides @{ DSH_SETUP_LANG = 'en' }
    Check 'CLI missing --version value exits 1' $rVerMissing.ExitCode 1

    $rEmptyPortZh = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '--port "" --no-pause --lang zh' -ClearEnv @('DSH_SETUP_LANG')
    Check 'CLI --port "" --no-pause --lang zh exits 1' $rEmptyPortZh.ExitCode 1
    Check 'CLI --port "" keeps trailing --lang zh' ($rEmptyPortZh.Output -match '[\u4E00-\u9FFF]') $true

    $rNegPort = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '--port -1 --no-pause' -EnvOverrides @{ DSH_SETUP_LANG = 'en' }
    Check 'CLI --port -1 --no-pause exits 1' $rNegPort.ExitCode 1
    Check 'CLI --port -1 reports invalid port range' ($rNegPort.Output -match '1-65535') $true

    $rBadLang = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '--lang fr --no-pause' -ClearEnv @('DSH_SETUP_LANG')
    Check 'CLI invalid --lang exits 1' $rBadLang.ExitCode 1
    if (-not [Globalization.CultureInfo]::CurrentUICulture.Name.StartsWith('zh', [StringComparison]::OrdinalIgnoreCase)) {
        Check 'CLI invalid --lang uses English on non-Chinese UI culture' ($rBadLang.Output -notmatch '[\u4E00-\u9FFF]' -and $rBadLang.Output -match 'zh or en') $true
    } else {
        Skip 'CLI invalid --lang uses English on non-Chinese UI culture' 'host UI culture is Chinese'
    }

    $rBadVer = Invoke-BatchCli -BatchPath $InstallerPath -RawArguments '--version bad --no-pause' -EnvOverrides @{ DSH_SETUP_LANG = 'en' }
    Check 'CLI invalid --version exits 1' $rBadVer.ExitCode 1
} catch {
    $fail++
    Write-Host ("[FAIL] unexpected test harness error: {0}" -f $_.Exception.Message) -ForegroundColor Red
} finally {
    if ($null -ne $temp -and (Test-Path -LiteralPath $temp)) {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
    Restore-ProxyEnvironment $savedProxy
    foreach ($name in $trackedEnvNames) {
        Set-EnvOrClear $name $savedEnv[$name]
    }
    if (Get-Command Restore-ConsoleCodePage -ErrorAction SilentlyContinue) {
        try { Restore-ConsoleCodePage } catch {}
    }
    $ErrorActionPreference = $savedErrorAction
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
