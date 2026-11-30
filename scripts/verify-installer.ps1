#Requires -Version 5.1
<#
.SYNOPSIS
    Verifies the invariants that keep dsh-setup.bat runnable when downloaded raw.

.DESCRIPTION
    Checks:
      1. dsh-setup.bat exists and has no UTF-8 BOM
      2. every newline is CRLF (cmd.exe breaks on bare LF inside blocks)
      3. the batch header before "# POWERSHELL_START" is pure ASCII
      4. the embedded PowerShell payload parses without errors
      5. the SHA-256 published in the Chinese usage doc matches the file

    Read-only. Exits 1 if any check fails.
#>
[CmdletBinding()]
param(
    [string]$InstallerPath,
    [string]$DocPath
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($InstallerPath)) {
    $InstallerPath = Join-Path $root 'dsh-setup.bat'
}

$failures = 0

function Write-Result {
    param([bool]$Ok, [string]$Message)
    if ($Ok) {
        Write-Host "[PASS] $Message" -ForegroundColor Green
    } else {
        Write-Host "[FAIL] $Message" -ForegroundColor Red
        $script:failures++
    }
}

if (-not (Test-Path -LiteralPath $InstallerPath -PathType Leaf)) {
    Write-Host "[FAIL] installer not found: $InstallerPath" -ForegroundColor Red
    exit 1
}

$bytes = [IO.File]::ReadAllBytes($InstallerPath)

# 1. BOM
$hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
Write-Result (-not $hasBom) 'no UTF-8 BOM'

# 2. CRLF only
$crlf = 0
$lf = 0
for ($i = 0; $i -lt $bytes.Length; $i++) {
    if ($bytes[$i] -eq 0x0A) {
        $lf++
        if ($i -gt 0 -and $bytes[$i - 1] -eq 0x0D) { $crlf++ }
    }
}
$bareLf = $lf - $crlf
Write-Result ($bareLf -eq 0) "newlines are CRLF only (CRLF=$crlf, bare LF=$bareLf)"

# 3. ASCII batch header
$text = [IO.File]::ReadAllText($InstallerPath, [Text.Encoding]::UTF8)
$marker = '# POWERSHELL_START'
$markerIndex = $text.LastIndexOf($marker, [StringComparison]::Ordinal)
if ($markerIndex -lt 0) {
    Write-Result $false "payload marker '$marker' not found"
    Write-Host ''
    Write-Host "FAILED: $failures check(s)" -ForegroundColor Red
    exit 1
}

$header = $text.Substring(0, $markerIndex)
$nonAscii = @($header.ToCharArray() | Where-Object { [int]$_ -gt 127 })
Write-Result ($nonAscii.Count -eq 0) "batch header is ASCII only (non-ASCII chars=$($nonAscii.Count))"

# 4. Embedded PowerShell parses
$payload = $text.Substring($markerIndex)
$tokens = $null
$parseErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($payload, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -eq 0) {
    Write-Result $true 'embedded PowerShell payload parses'
} else {
    Write-Result $false "embedded PowerShell payload has $($parseErrors.Count) parse error(s)"
    $parseErrors | Select-Object -First 5 | ForEach-Object {
        Write-Host ('       line {0}: {1}' -f $_.Extent.StartLineNumber, $_.Message) -ForegroundColor DarkYellow
    }
}

# 5. Documented hash matches
if ([string]::IsNullOrWhiteSpace($DocPath)) {
    $candidates = @(Get-ChildItem -LiteralPath $root -Filter '*.md' -File | Where-Object { $_.Name -ne 'README.md' })
    foreach ($candidate in $candidates) {
        $probe = Get-Content -LiteralPath $candidate.FullName -Raw -Encoding UTF8
        if ($probe -match '[0-9a-fA-F]{64}') {
            $DocPath = $candidate.FullName
            break
        }
    }
}

if ([string]::IsNullOrWhiteSpace($DocPath) -or -not (Test-Path -LiteralPath $DocPath -PathType Leaf)) {
    Write-Result $false 'usage doc with a published SHA-256 was not found'
} else {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash($bytes)
    } finally {
        $sha.Dispose()
    }
    $actual = ([BitConverter]::ToString($digest)).Replace('-', '').ToLowerInvariant()

    $docText = Get-Content -LiteralPath $DocPath -Raw -Encoding UTF8
    $match = [regex]::Match($docText, '[0-9a-fA-F]{64}')
    if (-not $match.Success) {
        Write-Result $false "no SHA-256 hash found in $(Split-Path -Leaf $DocPath)"
    } elseif ($match.Value.ToLowerInvariant() -ne $actual) {
        Write-Result $false "documented SHA-256 is stale in $(Split-Path -Leaf $DocPath)"
        Write-Host "       documented: $($match.Value.ToLowerInvariant())" -ForegroundColor DarkYellow
        Write-Host "       actual:     $actual" -ForegroundColor DarkYellow
    } else {
        Write-Result $true "documented SHA-256 matches ($actual)"
    }
}

Write-Host ''
if ($failures -gt 0) {
    Write-Host "FAILED: $failures check(s)" -ForegroundColor Red
    exit 1
}
Write-Host 'All installer checks passed.' -ForegroundColor Green
exit 0
