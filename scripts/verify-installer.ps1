#Requires -Version 5.1
<#
.SYNOPSIS
    Verifies the invariants that keep dsh-setup.bat runnable when downloaded raw.

.DESCRIPTION
    Checks:
      1. dsh-setup.bat exists and has no UTF-8 BOM
      2. every newline is CRLF (no bare LF and no bare CR)
      3. git text attribute is unset (*.bat -text) when git is available
      4. the batch header before "# POWERSHELL_START" is pure ASCII
      5. the embedded PowerShell payload parses without errors
      6. the SHA-256 published in the Chinese usage doc matches the file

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

$fullInstallerPath = [IO.Path]::GetFullPath($InstallerPath)
$installerLeaf = Split-Path -Leaf $fullInstallerPath
$bytes = [IO.File]::ReadAllBytes($fullInstallerPath)

# 1. BOM
$hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
Write-Result (-not $hasBom) 'no UTF-8 BOM'

# 2. CRLF only (no bare LF, no bare CR)
$crlf = 0
$lf = 0
$bareCr = 0
for ($i = 0; $i -lt $bytes.Length; $i++) {
    if ($bytes[$i] -eq 0x0A) {
        $lf++
        if ($i -gt 0 -and $bytes[$i - 1] -eq 0x0D) { $crlf++ }
    } elseif ($bytes[$i] -eq 0x0D -and ($i -eq ($bytes.Length - 1) -or $bytes[$i + 1] -ne 0x0A)) {
        $bareCr++
    }
}
$bareLf = $lf - $crlf
Write-Result ($bareLf -eq 0 -and $bareCr -eq 0) "newlines are CRLF only (CRLF=$crlf, bare LF=$bareLf, bare CR=$bareCr)"

# 3. Git text attribute check (*.bat -text keeps raw GitHub downloads CRLF even with core.autocrlf=true)
$gitCmd = Get-Command git -ErrorAction SilentlyContinue
if ($null -eq $gitCmd) {
    Write-Host '[SKIP] git text attribute check (git not available)' -ForegroundColor DarkYellow
} else {
    $installerDir = Split-Path -Parent $fullInstallerPath
    $savedEap = $ErrorActionPreference
    $insideRepo = $false
    $attrText = ''
    try {
        $ErrorActionPreference = 'Continue'
        $revOut = (& $gitCmd.Source -C $installerDir rev-parse --is-inside-work-tree 2>&1 | Out-String).Trim()
        if ($LASTEXITCODE -eq 0 -and $revOut -eq 'true') {
            $insideRepo = $true
            $attrText = (& $gitCmd.Source -C $installerDir check-attr text -- $installerLeaf 2>&1 | Out-String).Trim()
            $attrExit = $LASTEXITCODE
        } else {
            $attrExit = 0
        }
    } finally {
        $ErrorActionPreference = $savedEap
    }

    if (-not $insideRepo) {
        Write-Host '[SKIP] git text attribute check (target is outside a git work tree)' -ForegroundColor DarkYellow
    } elseif ($attrExit -ne 0) {
        Write-Result $false "git check-attr failed for $installerLeaf ($attrText)"
    } else {
        Write-Result ($attrText -match ':\s*text:\s*unset\s*$') "git text attribute is unset ($attrText)"
    }
}

# 4. ASCII batch header
$text = [IO.File]::ReadAllText($fullInstallerPath, [Text.Encoding]::UTF8)
$marker = '# POWERSHELL_START'
$markerIndex = $text.LastIndexOf($marker, [StringComparison]::Ordinal)
if ($markerIndex -lt 0) {
    Write-Result $false "payload marker '$marker' not found"
    Write-Host ''
    Write-Host "FAILED: $failures check(s)" -ForegroundColor Red
    exit 1
}

$header = $text.Substring(0, $markerIndex)
$headerLineOffset = ([regex]::Matches($header, "`n")).Count
$nonAscii = @($header.ToCharArray() | Where-Object { [int]$_ -gt 127 })
Write-Result ($nonAscii.Count -eq 0) "batch header is ASCII only (non-ASCII chars=$($nonAscii.Count))"

# 5. Embedded PowerShell parses
$payload = $text.Substring($markerIndex)
$tokens = $null
$parseErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($payload, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -eq 0) {
    Write-Result $true 'embedded PowerShell payload parses'
} else {
    Write-Result $false "embedded PowerShell payload has $($parseErrors.Count) parse error(s)"
    $parseErrors | Select-Object -First 5 | ForEach-Object {
        $fileLine = $_.Extent.StartLineNumber + $headerLineOffset
        Write-Host ('       {0} line {1}: {2}' -f $installerLeaf, $fileLine, $_.Message) -ForegroundColor DarkYellow
    }
}

# 6. Documented hash matches (default doc filename built from code points to stay pure ASCII)
if ([string]::IsNullOrWhiteSpace($DocPath)) {
    $defaultDocName = ([string][char]0x4F7F + [string][char]0x7528 + [string][char]0x8BF4 + [string][char]0x660E + '.md')
    $DocPath = Join-Path $root $defaultDocName
}

if (-not (Test-Path -LiteralPath $DocPath -PathType Leaf)) {
    Write-Result $false "usage doc not found: $DocPath"
} else {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash($bytes)
    } finally {
        $sha.Dispose()
    }
    $actual = ([BitConverter]::ToString($digest)).Replace('-', '').ToLowerInvariant()

    $docText = Get-Content -LiteralPath $DocPath -Raw -Encoding UTF8
    $docLeaf = Split-Path -Leaf $DocPath
    $hasContext = ($docText -match [regex]::Escape($installerLeaf)) -and ($docText -match '(?i)SHA-256')
    $shaMatches = @([regex]::Matches($docText, '(?is)SHA-256.{0,160}?\b([0-9a-fA-F]{64})\b'))
    $distinctHashes = @($shaMatches | ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() } | Select-Object -Unique)

    if (-not $hasContext -or $distinctHashes.Count -eq 0) {
        Write-Result $false "no contextual SHA-256 hash for $installerLeaf found in $docLeaf"
    } elseif ($distinctHashes.Count -gt 1) {
        Write-Result $false "multiple distinct SHA-256 hashes found near SHA-256 context in $docLeaf ($($distinctHashes -join ', '))"
    } elseif ($distinctHashes[0] -ne $actual) {
        Write-Result $false "documented SHA-256 is stale in $docLeaf"
        Write-Host "       documented: $($distinctHashes[0])" -ForegroundColor DarkYellow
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
