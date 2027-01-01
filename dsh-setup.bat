@echo off
setlocal EnableExtensions DisableDelayedExpansion
title DeepSeek Harness
set "DSH_SETUP_FILE=%~f0"
set "DSH_SETUP_INSTALL_ONLY="
set "DSH_SETUP_NONINTERACTIVE="
set "DSH_SETUP_NO_OPEN="
set "DSH_SETUP_FAST="
set "DSH_SETUP_REINSTALL="
set "DSH_SETUP_CLEAN="
set "DSH_SETUP_SHORTCUT="
set "DSH_SETUP_HELP="
set "DSH_SETUP_LAN="
set "DSH_SETUP_PORT="
set "DSH_SETUP_LANG="
set "DSH_SETUP_VERSION="
set "DSH_SETUP_BAD_ARG="
set "DSH_SETUP_ARG_CODE="
set "_val="
set "_opt_var="
set "_opt_code="

:parse_arguments
rem Keep this batch section pure ASCII: cmd.exe decodes this UTF-8 file with the
rem legacy console codepage (e.g. GBK on zh-CN systems), so any non-ASCII text
rem here gets mojibake'd (or even mis-parsed into phantom commands) before it can
rem reach an environment variable. Localized messages are generated in the
rem PowerShell section instead, which reads this file as UTF-8 directly.
if "%~1"=="" goto check_empty_arg
if /I "%~1"=="--install-only"    set "DSH_SETUP_INSTALL_ONLY=1" & shift & goto parse_arguments
if /I "%~1"=="--no-pause"        set "DSH_SETUP_NONINTERACTIVE=1" & shift & goto parse_arguments
if /I "%~1"=="--no-open"         set "DSH_SETUP_NO_OPEN=1" & shift & goto parse_arguments
if /I "%~1"=="--lan"             set "DSH_SETUP_LAN=1" & shift & goto parse_arguments
if /I "%~1"=="--fast"            set "DSH_SETUP_FAST=1" & shift & goto parse_arguments
if /I "%~1"=="--skip-check"      set "DSH_SETUP_FAST=1" & shift & goto parse_arguments
if /I "%~1"=="--reinstall"       set "DSH_SETUP_REINSTALL=1" & shift & goto parse_arguments
if /I "%~1"=="--update"          set "DSH_SETUP_REINSTALL=1" & shift & goto parse_arguments
if /I "%~1"=="--clean"           set "DSH_SETUP_CLEAN=1" & shift & goto parse_arguments
if /I "%~1"=="--reset"           set "DSH_SETUP_CLEAN=1" & shift & goto parse_arguments
if /I "%~1"=="--create-shortcut" set "DSH_SETUP_SHORTCUT=1" & shift & goto parse_arguments
if /I "%~1"=="--shortcut"        set "DSH_SETUP_SHORTCUT=1" & shift & goto parse_arguments
if /I "%~1"=="--help"            set "DSH_SETUP_HELP=1" & shift & goto parse_arguments
if /I "%~1"=="-h"                set "DSH_SETUP_HELP=1" & shift & goto parse_arguments
if /I "%~1"=="--port"            set "_opt_var=DSH_SETUP_PORT" & set "_opt_code=port-missing-value" & goto parse_value
if /I "%~1"=="--lang"            set "_opt_var=DSH_SETUP_LANG" & set "_opt_code=lang-missing-value" & goto parse_value
if /I "%~1"=="--version"         set "_opt_var=DSH_SETUP_VERSION" & set "_opt_code=version-missing-value" & goto parse_value
if not defined DSH_SETUP_BAD_ARG set "DSH_SETUP_BAD_ARG=%~1"
shift
goto parse_arguments

:check_empty_arg
rem Distinguish end-of-args from an explicit empty quoted argument ("") so
rem commands like --port "" --no-pause --lang zh keep parsing trailing flags.
if [%1]==[] goto run_installer
shift
goto parse_arguments

:parse_value
if "%~2"=="" goto parse_value_missing
set "_val=%~2"
if "%_val:~0,2%"=="--" goto parse_value_missing
if /I "%_val%"=="-h" goto parse_value_missing
set "%_opt_var%=%~2"
shift
shift
goto parse_arguments

:parse_value_missing
if not defined DSH_SETUP_BAD_ARG set "DSH_SETUP_BAD_ARG=%~1"
if not defined DSH_SETUP_ARG_CODE set "DSH_SETUP_ARG_CODE=%_opt_code%"
shift
goto parse_arguments

:run_installer
set "_val="
set "_opt_var="
set "_opt_code="
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$raw=[IO.File]::ReadAllText($env:DSH_SETUP_FILE,[Text.Encoding]::UTF8);$marker='# POWERSHELL_START';$offset=$raw.LastIndexOf($marker,[StringComparison]::Ordinal);if($offset -lt 0){throw 'PowerShell payload is missing.'};&([ScriptBlock]::Create($raw.Substring($offset)))"
exit /b %ERRORLEVEL%

# POWERSHELL_START
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# 控制台代码页必须与 [Console]::OutputEncoding 一致，否则中文会乱码：
# 中文版 Windows 的控制台默认是 936(GBK)，若只把 OutputEncoding 设为 UTF-8，
# PowerShell 按 UTF-8 写出的字节会被控制台按 GBK 解读，中文全部变成乱码。
# 因此先把代码页切到 65001(UTF-8) 再设置编码；切换失败则按原代码页输出。
$consoleCodePage = 65001
$previousCodePage = $null
$Global:OriginalCodePage = $null
$Global:ConsoleCodePageChanged = $false
try {
    $previousCodePage = [Console]::OutputEncoding.CodePage
    $null = & chcp.com $consoleCodePage 2>&1
    if ($LASTEXITCODE -ne 0) {
        $consoleCodePage = $previousCodePage
    } elseif ($previousCodePage -ne $consoleCodePage) {
        # 从已有 cmd 窗口运行时，退出后要把该窗口的代码页还原。
        $Global:OriginalCodePage = $previousCodePage
        $Global:ConsoleCodePageChanged = $true
    }
} catch {
    try { $consoleCodePage = [Console]::OutputEncoding.CodePage } catch { $consoleCodePage = 936 }
}

function Restore-ConsoleCodePage {
    if (-not $Global:ConsoleCodePageChanged -or $null -eq $Global:OriginalCodePage) { return }
    # 先把 PowerShell 的输出编码切回原代码页，再执行 chcp；顺序反了会让 chcp 的
    # 输出按 UTF-8 解码，在部分终端上表现为一串空行。
    try {
        $legacy = [System.Text.Encoding]::GetEncoding($Global:OriginalCodePage)
        try { [Console]::OutputEncoding = $legacy } catch {}
        try { [Console]::InputEncoding = $legacy } catch {}
        $script:OutputEncoding = $legacy
    } catch {}
    try { $null = & chcp.com $Global:OriginalCodePage 2>&1 } catch {}
    $Global:ConsoleCodePageChanged = $false
}

$utf8 = New-Object System.Text.UTF8Encoding -ArgumentList $false
if ($consoleCodePage -eq 65001) {
    try { [Console]::InputEncoding = $utf8 } catch {}
    try { [Console]::OutputEncoding = $utf8 } catch {}
    $OutputEncoding = $utf8
} else {
    # 代码页未能切换到 UTF-8（受限环境）：按实际代码页输出，中文才不会乱码。
    $legacy = [System.Text.Encoding]::GetEncoding($consoleCodePage)
    try { [Console]::InputEncoding = $legacy } catch {}
    try { [Console]::OutputEncoding = $legacy } catch {}
    $OutputEncoding = $legacy
}

# ============================
# 国际化语言自适应与文本辅助
# ============================
$Global:IsEnglish = ($env:DSH_SETUP_LANG -eq 'en')
if (-not $Global:IsEnglish -and $env:DSH_SETUP_LANG -ne 'zh') {
    try {
        $sysLang = [System.Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName
        if ($sysLang -ne 'zh') {
            $Global:IsEnglish = $true
        }
    } catch {}
}

function T {
    param([string]$Zh, [string]$En)
    if ($Global:IsEnglish) { return $En }
    return $Zh
}

# 内部标识（Source/Name）用中文常量做键，便于在 Show-StatusCard 等处统一映射；
# 但它们会被拼进进度提示，英文模式下必须先转成显示名，否则会出现
# "Installing ... via 国内 npm 镜像" 这样的中英混排。
function Get-DisplayName {
    param([string]$Name)
    switch ($Name) {
        '国内 npm 镜像'   { return (T '国内 npm 镜像' 'npm Mirror (CN)') }
        'npm 官方仓库'    { return (T 'npm 官方仓库' 'Official Registry') }
        '本地极速模式'    { return (T '本地极速模式' 'Fast Local') }
        '本地离线模式'    { return (T '本地离线模式' 'Local Offline') }
        '版本锁定'        { return (T '版本锁定' 'Pinned Version') }
        'Node.js 国内镜像' { return (T 'Node.js 国内镜像' 'Node.js CN Mirror') }
        'Node.js 官方站'   { return (T 'Node.js 官方站' 'Node.js Official') }
        '安装器内置版本'   { return (T '安装器内置版本' 'Built-in Version') }
        default { return $Name }
    }
}

try {
    $Host.UI.RawUI.WindowTitle = T 'DeepSeek Harness 一键部署管理器' 'DeepSeek Harness Deployment Manager'
    if ($Host.UI.RawUI.WindowSize.Width -lt 85) {
        $Host.UI.RawUI.WindowSize = New-Object System.Management.Automation.Host.Size(88, [Math]::Max(28, $Host.UI.RawUI.WindowSize.Height))
    }
} catch {
    # 某些非交互终端或环境不支持修改窗口尺寸/标题，不影响运行。
}

$SetupPath = [IO.Path]::GetFullPath($env:DSH_SETUP_FILE)
$SetupRoot = Split-Path -Parent $SetupPath
$RuntimeRoot = Join-Path $SetupRoot 'dsh-runtime'
$NodeRoot = Join-Path $RuntimeRoot 'node'
$NodeExe = Join-Path $NodeRoot 'node.exe'
$NpmCmd = Join-Path $NodeRoot 'npm.cmd'
$DshCmd = Join-Path $NodeRoot 'dsh.cmd'
$DshManifest = Join-Path $NodeRoot 'node_modules\@deepseek-ai\dsh\package.json'
$NpmConfig = Join-Path $RuntimeRoot 'installer.npmrc'
$NpmCache = Join-Path $RuntimeRoot 'npm-cache'
$FallbackNodeVersion = 'v26.15.0'
$AllowedInstallScripts = '@deepseek-ai/dsh-subprocess-local,koffi,node-pty,@google/genai,protobufjs'
# 与当前 @deepseek-ai/dsh latest 的 engines.node 对齐：^24.22.3 || >=26.13.1。
# 上游提高门槛时需同步更新 Test-SupportedNodeVersion 与下面这段说明。
$MinimumNode24Version = [version]'24.22.3'
$MinimumNode26Version = [version]'26.13.1'
$MinimumNpmVersion = [version]'11.16.0'
# 已知版本的兜底哈希：当 npmmirror 与 nodejs.org 的 SHASUMS256.txt 都暂时不可达时，
# 仍能对安装器内置的 fallback 版本做完整性校验。新增 fallback 版本时同步补一行。
$KnownNodeArchiveHashes = @{
    'node-v26.15.0-win-x64.zip'   = '879421a4c4fc4c77a55c8e12ac1e1dadb3c4d4a52292d89d86a853468ba97f53'
    'node-v26.15.0-win-arm64.zip' = 'bc314197252db356d936f0e3d9c5e6f7fe3440769d1e34360994dae99cbdf32b'
}

# 单实例锁：两个安装器同时操作同一个 dsh-runtime 会互相移动/删除运行时。
$Global:SetupMutex = $null
$Global:SkipFinalWait = $false
$Global:SetupExitCode = 0
$Global:LastNpmOutput = ''
$Global:CachedCurlExecutable = $null
$Global:CurlExecutableProbed = $false

function Get-SetupMutexName {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($SetupRoot.ToLowerInvariant()))
    } finally {
        $sha.Dispose()
    }
    $suffix = ([BitConverter]::ToString($bytes)).Replace('-', '').Substring(0, 16)
    return "Local\DeepSeekHarnessSetup-$suffix"
}

function Enter-SetupMutex {
    try {
        $mutex = New-Object System.Threading.Mutex -ArgumentList $false, (Get-SetupMutexName)
    } catch {
        # 命名互斥体不可用时退回无锁行为，不能因此阻断安装。
        return $true
    }

    $acquired = $false
    try {
        $acquired = $mutex.WaitOne(0, $false)
    } catch [System.Threading.AbandonedMutexException] {
        # 上一个实例崩溃留下的互斥体：当前进程已取得所有权。
        $acquired = $true
    } catch {
        $acquired = $false
    }

    if ($acquired) {
        $Global:SetupMutex = $mutex
        return $true
    }
    try { $mutex.Dispose() } catch {}
    return $false
}



# ============================
# UI 美化与提示函数
# ============================
function Get-DisplayWidth {
    param([string]$Text)
    $w = 0
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if (($code -ge 0x2500 -and $code -le 0x25FF) -or ($code -ge 0x2700 -and $code -le 0x27BF) -or $code -eq 0x00B7 -or $code -eq 0x00D7) {
            $w += 1
        } elseif ($code -gt 127) {
            $w += 2
        } else {
            $w += 1
        }
    }
    return $w
}

function Format-ElapsedText {
    param([int]$Milliseconds)
    if ($Milliseconds -ge 1000) {
        return ("{0:N1}s" -f ($Milliseconds / 1000))
    }
    return ("{0}ms" -f $Milliseconds)
}

function Format-SessionDuration {
    param([long]$Milliseconds)
    $ts = [TimeSpan]::FromMilliseconds($Milliseconds)
    if ($ts.TotalHours -ge 1) {
        return ("{0}h{1:00}m" -f [int][Math]::Floor($ts.TotalHours), $ts.Minutes)
    }
    if ($ts.TotalMinutes -ge 1) {
        return ("{0}m{1:00}s" -f [int][Math]::Floor($ts.TotalMinutes), $ts.Seconds)
    }
    return ("{0}s" -f [int][Math]::Floor($ts.TotalSeconds))
}

function Write-BoxHeader {
    param(
        [string]$Title,
        [string]$BadgeText = "",
        [ConsoleColor]$BadgeBg = [ConsoleColor]::DarkCyan,
        [ConsoleColor]$BadgeFg = [ConsoleColor]::Black,
        [int]$TotalWidth = 66
    )
    Write-Host "  ┌─ " -ForegroundColor DarkCyan -NoNewline
    Write-Host $Title -ForegroundColor White -NoNewline
    if (-not [string]::IsNullOrWhiteSpace($BadgeText)) {
        Write-Host " " -NoNewline
        Write-Host " $BadgeText " -BackgroundColor $BadgeBg -ForegroundColor $BadgeFg -NoNewline
        Write-Host " " -ForegroundColor DarkCyan -NoNewline
        $len = 5 + (Get-DisplayWidth $Title) + 1 + (Get-DisplayWidth " $BadgeText ") + 1
    } else {
        Write-Host " " -ForegroundColor DarkCyan -NoNewline
        $len = 5 + (Get-DisplayWidth $Title) + 1
    }
    $rem = [Math]::Max(3, ($TotalWidth - $len))
    Write-Host ("─" * $rem) -ForegroundColor DarkCyan
}

function Write-BoxDivider {
    param(
        [string]$Title = "",
        [int]$TotalWidth = 66
    )
    if ([string]::IsNullOrWhiteSpace($Title)) {
        Write-Host "  ├" -ForegroundColor DarkCyan -NoNewline
        Write-Host ("─" * ($TotalWidth - 3)) -ForegroundColor DarkCyan
    } else {
        Write-Host "  ├─ " -ForegroundColor DarkCyan -NoNewline
        Write-Host $Title -ForegroundColor Gray -NoNewline
        Write-Host " " -ForegroundColor DarkCyan -NoNewline
        $len = 5 + (Get-DisplayWidth $Title) + 1
        $rem = [Math]::Max(3, ($TotalWidth - $len))
        Write-Host ("─" * $rem) -ForegroundColor DarkCyan
    }
}

function Write-BoxFooter {
    param([int]$TotalWidth = 66)
    Write-Host ("  └{0}" -f ("─" * ($TotalWidth - 3))) -ForegroundColor DarkCyan
}

$Global:InPipeline = $false
# 快捷面板里按 C 是一次按键即触发的高危动作，需要二次确认；命令行 --clean 不确认。
$Global:CleanFromMenu = $false

function Write-TimedLine {
    param(
        [string]$Prefix,
        [string]$Title,
        [int]$ElapsedMs,
        [int]$TargetWidth = 66
    )
    $cleanPrefix = $Prefix.TrimStart()
    $isSub = ($Prefix -match '^\s*[├└]─')
    $renderedPrefix = if ($isSub) { "  │  │  $cleanPrefix" } else { "  │  $cleanPrefix" }
    $w = Get-DisplayWidth "$renderedPrefix$Title"
    $dots = "." * [Math]::Max(3, ($TargetWidth - $w))
    $timeText = Format-ElapsedText $ElapsedMs

    if ($isSub) {
        Write-Host "  │  │  " -ForegroundColor DarkCyan -NoNewline
        Write-Host $cleanPrefix -ForegroundColor DarkGray -NoNewline
        Write-Host $Title -ForegroundColor Gray -NoNewline
    } else {
        Write-Host "  │  " -ForegroundColor DarkCyan -NoNewline
        Write-Host $cleanPrefix -ForegroundColor Cyan -NoNewline
        Write-Host $Title -ForegroundColor White -NoNewline
    }
    Write-Host " $dots " -ForegroundColor DarkGray -NoNewline
    Write-Host "[✓ $timeText]" -ForegroundColor Green
}

function Write-Step {
    param([string]$Text)
    Write-Host ''
    Write-Host '  ● ' -ForegroundColor Cyan -NoNewline
    Write-Host $Text -ForegroundColor White
}

function Write-PipelineStep {
    param([string]$Text)
    # 流水线卡片内的步骤行：沿用 Write-Step 的视觉，但挂在卡片左边框内侧，
    # 不再跳出到边框外打断卡片轮廓。
    Write-Host '  │  ' -ForegroundColor DarkCyan -NoNewline
    Write-Host '● ' -ForegroundColor Cyan -NoNewline
    Write-Host $Text -ForegroundColor White
}

function Write-Ok {
    param([string]$Text)
    if ($Global:InPipeline) {
        Write-Host '  │  │  ├─ ' -ForegroundColor DarkCyan -NoNewline
        Write-Host '[✓] ' -ForegroundColor Green -NoNewline
        Write-Host $Text -ForegroundColor White
    } else {
        Write-Host '    ├─ ' -ForegroundColor DarkGray -NoNewline
        Write-Host '[✓] ' -ForegroundColor Green -NoNewline
        Write-Host $Text -ForegroundColor White
    }
}

function Write-Info {
    param([string]$Text)
    if ($Global:InPipeline) {
        Write-Host '  │  │  ├─ ' -ForegroundColor DarkCyan -NoNewline
        Write-Host '[i] ' -ForegroundColor Cyan -NoNewline
        Write-Host $Text -ForegroundColor Gray
    } else {
        Write-Host '    ├─ ' -ForegroundColor DarkGray -NoNewline
        Write-Host '[i] ' -ForegroundColor Cyan -NoNewline
        Write-Host $Text -ForegroundColor Gray
    }
}

function Write-Notice {
    param([string]$Text)
    if ($Global:InPipeline) {
        Write-Host '  │  │  ├─ ' -ForegroundColor DarkCyan -NoNewline
        Write-Host '[!] ' -ForegroundColor Yellow -NoNewline
        Write-Host $Text -ForegroundColor Yellow
    } else {
        Write-Host '    ├─ ' -ForegroundColor DarkGray -NoNewline
        Write-Host '[!] ' -ForegroundColor Yellow -NoNewline
        Write-Host $Text -ForegroundColor Yellow
    }
}

function Write-Fail {
    param([string]$Text)
    Write-Host '    └─ ' -ForegroundColor DarkGray -NoNewline
    Write-Host '[×] ' -ForegroundColor Red -NoNewline
    Write-Host $Text -ForegroundColor Red
}

function Get-VcRedistUrl {
    param([string]$Architecture = '')
    if ([string]::IsNullOrWhiteSpace($Architecture)) {
        try { $Architecture = Get-MachineArchitecture } catch { $Architecture = 'x64' }
    }
    if ($Architecture -eq 'arm64') {
        return 'https://aka.ms/vs/17/release/vc_redist.arm64.exe'
    }
    return 'https://aka.ms/vs/17/release/vc_redist.x64.exe'
}

function Test-VcRedistInstalled {
    param([string]$Architecture = '')
    if ([string]::IsNullOrWhiteSpace($Architecture)) {
        try { $Architecture = Get-MachineArchitecture } catch { $Architecture = 'x64' }
    }
    $dllPath = Join-Path $env:SystemRoot 'System32\vcruntime140.dll'
    if (Test-Path -LiteralPath $dllPath -PathType Leaf) { return $true }

    $regArch = if ($Architecture -eq 'arm64') { 'arm64' } else { 'x64' }
    $regKey = "HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\$regArch"
    try {
        if (Test-Path -LiteralPath $regKey) {
            $props = Get-ItemProperty -LiteralPath $regKey -ErrorAction Stop
            if ($null -ne $props -and $props.Installed -eq 1) { return $true }
        }
    } catch {}
    return $false
}

function Show-QuickActionMenu {
    if ($env:DSH_SETUP_NONINTERACTIVE -eq '1') { return $null }
    try {
        if ([Console]::IsInputRedirected) { return $null }
    } catch { return $null }

    if ($env:DSH_SETUP_FAST -eq '1' -or $env:DSH_SETUP_REINSTALL -eq '1' -or $env:DSH_SETUP_CLEAN -eq '1' -or $env:DSH_SETUP_SHORTCUT -eq '1' -or $env:DSH_SETUP_INSTALL_ONLY -eq '1' -or -not [string]::IsNullOrWhiteSpace($env:DSH_SETUP_VERSION) -or -not [string]::IsNullOrWhiteSpace($env:DSH_SETUP_PORT) -or $env:DSH_SETUP_LAN -eq '1') {
        return $null
    }

    Write-BoxHeader -Title (T '快捷操作面板' 'Quick Action Panel') -BadgeText 'QUICK ACTION' -BadgeBg DarkCyan -BadgeFg Black
    Write-Host '  │  ' -ForegroundColor DarkCyan -NoNewline
    Write-Host ' Enter ' -BackgroundColor Cyan -ForegroundColor Black -NoNewline
    Write-Host (T ' 正常启动     ' ' Start Normal     ') -ForegroundColor Gray -NoNewline
    Write-Host ' F ' -BackgroundColor DarkCyan -ForegroundColor Black -NoNewline
    Write-Host (T ' 极速秒启     ' ' Fast Launch     ') -ForegroundColor Gray -NoNewline
    Write-Host ' R ' -BackgroundColor DarkYellow -ForegroundColor Black -NoNewline
    Write-Host (T ' 强制重装' ' Reinstall') -ForegroundColor Gray
    Write-Host '  │  ' -ForegroundColor DarkCyan -NoNewline
    Write-Host ' C ' -BackgroundColor DarkMagenta -ForegroundColor White -NoNewline
    Write-Host (T ' 清理重置    ' ' Clean/Reset ') -ForegroundColor Gray -NoNewline
    Write-Host ' S ' -BackgroundColor DarkGreen -ForegroundColor White -NoNewline
    Write-Host (T ' 桌面快捷    ' ' Shortcut    ') -ForegroundColor Gray -NoNewline
    Write-Host ' H ' -BackgroundColor DarkGray -ForegroundColor White -NoNewline
    Write-Host (T ' 帮助手册    ' ' Help Manual ') -ForegroundColor Gray -NoNewline
    Write-Host ' Q ' -BackgroundColor DarkRed -ForegroundColor White -NoNewline
    Write-Host (T ' 安全退出' ' Exit') -ForegroundColor Gray
    Write-Host '  │' -ForegroundColor DarkCyan

    $sw = [Diagnostics.Stopwatch]::StartNew()
    $selectedKey = $null

    while ($sw.Elapsed.TotalSeconds -lt 3) {
        $remaining = [Math]::Max(0.0, 3.0 - $sw.Elapsed.TotalSeconds)
        $filled = [int][Math]::Round(16 * ($remaining / 3.0))
        $empty = 16 - $filled
        Write-Host "`r  │  " -NoNewline -ForegroundColor DarkCyan
        Write-Host (T '倒计时 ' 'Countdown ') -NoNewline -ForegroundColor Gray
        Write-Host '❯ ' -NoNewline -ForegroundColor Cyan
        Write-Host '[' -NoNewline -ForegroundColor DarkGray
        Write-Host ('■' * $filled) -NoNewline -ForegroundColor Cyan
        Write-Host ('·' * $empty) -NoNewline -ForegroundColor DarkGray
        Write-Host ("] {0:N1}s  " -f $remaining) -NoNewline -ForegroundColor White

        try {
            if ([Console]::KeyAvailable) {
                $keyInfo = [Console]::ReadKey($true)
                if ($keyInfo.Key -eq [ConsoleKey]::Escape) {
                    $selectedKey = 'q'
                    break
                }
                $selectedKey = [string]$keyInfo.KeyChar
                break
            }
        } catch { break }
        Start-Sleep -Milliseconds 60
    }

    $desc = switch -Regex ($selectedKey) {
        '(?i)f' { T '极速秒启模式 (Fast Launch)' 'Fast Launch Mode' }
        '(?i)r' { T '强制重装模式 (Force Reinstall)' 'Force Reinstall Mode' }
        '(?i)c' { T '清理便携环境 (Clean & Reset)' 'Clean & Reset Mode' }
        '(?i)s' { T '创建桌面快捷方式 (Create Shortcut)' 'Create Desktop Shortcut' }
        '(?i)h' { T '查看命令帮助文档 (Command Help)' 'Show Help Manual' }
        '(?i)q' { T '操作已取消，安全退出 (Exiting)' 'Operation Canceled, Exiting' }
        default { T '默认正常启动 (Normal Launch)' 'Default Normal Launch' }
    }
    Write-Host "`r  │  " -NoNewline -ForegroundColor DarkCyan
    Write-Host (T '模式选定 ' 'Selected ') -NoNewline -ForegroundColor Gray
    Write-Host '❯ ' -NoNewline -ForegroundColor Cyan
    $descPad = [Math]::Max(0, 44 - (Get-DisplayWidth $desc))
    Write-Host ("{0}{1}" -f $desc, (' ' * $descPad)) -ForegroundColor White
    Write-BoxFooter
    Write-Host ''

    return $selectedKey
}

function Start-WebHeartbeatPing {
    param(
        [int]$Port,
        [string]$HostAddress = '127.0.0.1'
    )
    $rs = $null
    $ps = $null
    try {
        $state = [hashtable]::Synchronized(@{ Stop = $false; ActiveRequest = $null })
        $rs = [RunspaceFactory]::CreateRunspace()
        $rs.Open()
        $ps = [PowerShell]::Create()
        $ps.Runspace = $rs
        $null = $ps.AddScript({
            param($p, $h, $isEn, $sharedState)
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $uriHost = if ($h.Contains(':') -and -not ($h.StartsWith('[') -and $h.EndsWith(']'))) { "[$h]" } else { $h }
            while ($sw.Elapsed.TotalSeconds -lt 15 -and -not $sharedState.Stop) {
                Start-Sleep -Milliseconds 600
                if ($sharedState.Stop) { break }
                try {
                    $req = [System.Net.HttpWebRequest]::Create(("http://{0}:{1}/" -f $uriHost, $p))
                    # 本机/局域网探活必须直连：机房常配系统代理，一旦代理把
                    # 192.168.x.x 也接管，心跳会一直超时、误报服务未就绪。
                    $req.Proxy = $null
                    $req.KeepAlive = $false
                    $req.AllowAutoRedirect = $false
                    $req.Timeout = 1000
                    $sharedState.ActiveRequest = $req
                    if ($sharedState.Stop) { break }
                    $resp = $null
                    try {
                        $resp = $req.GetResponse()
                    } catch [System.Net.WebException] {
                        # dsh web 未登录访问会返回 401；有 HTTP 响应就说明服务已就绪。
                        $resp = $_.Exception.Response
                    } finally {
                        $sharedState.ActiveRequest = $null
                    }
                    if ($null -ne $resp) {
                        try { $resp.Close() } catch {}
                        if ($sharedState.Stop) { break }
                        $msg = if ($isEn) {
                            ("Web heartbeat alive: HTTP responded in {0:N1}s." -f $sw.Elapsed.TotalSeconds)
                        } else {
                            ("Web 活跃心跳探测正常：HTTP 服务已于 {0:N1}s 成功握手响应。" -f $sw.Elapsed.TotalSeconds)
                        }
                        # 这段脚本跑在没有宿主的 runspace 里，Write-Host 的输出会被丢弃，
                        # 只能直接写 Console.Out 才能在 dsh 自己的启动日志之间留下探活结果。
                        try {
                            if (-not $sharedState.Stop) {
                                [Console]::Out.WriteLine('')
                                [Console]::Out.WriteLine(('  ● ' + $msg))
                                [Console]::Out.Flush()
                            }
                        } catch {}
                        break
                    }
                } catch {
                    $sharedState.ActiveRequest = $null
                }
            }
        }).AddArgument($Port).AddArgument($HostAddress).AddArgument($Global:IsEnglish).AddArgument($state)
        $handle = $ps.BeginInvoke()
        return [pscustomobject]@{
            PowerShell  = $ps
            Runspace    = $rs
            AsyncResult = $handle
            State       = $state
        }
    } catch {
        if ($null -ne $ps) { try { $ps.Dispose() } catch {} }
        if ($null -ne $rs) { try { $rs.Close() } catch {}; try { $rs.Dispose() } catch {} }
        return $null
    }
}

function Stop-WebHeartbeatPing {
    param($Heartbeat)
    if ($null -eq $Heartbeat) { return }
    try {
        $Heartbeat.State.Stop = $true
        $activeReq = $Heartbeat.State.ActiveRequest
        if ($null -ne $activeReq) {
            try { $activeReq.Abort() } catch {}
        }
    } catch {}
    if ($null -ne $Heartbeat.PowerShell) {
        try { $Heartbeat.PowerShell.Stop() } catch {}
        try { $Heartbeat.PowerShell.Dispose() } catch {}
    }
    if ($null -ne $Heartbeat.Runspace) {
        try { $Heartbeat.Runspace.Close() } catch {}
        try { $Heartbeat.Runspace.Dispose() } catch {}
    }
}

# 虚拟/隧道网卡识别：--lan 只能绑定手机可达的物理网卡，VPN 与虚拟化接口都要跳过。
$Global:VirtualNicPattern = '(?i)(vEthernet|VirtualBox|VMware|WSL|Tailscale|ZeroTier|Hyper-V|Docker|Loopback|Teredo|ISATAP|WireGuard|OpenVPN|TAP-Windows|Sangfor|EasyConnect|AnyConnect|Wintun|Clash|Mihomo|sing-box)'

function Test-VirtualNicName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    return ($Name -match $Global:VirtualNicPattern)
}

function Test-ValidLanIPv4 {
    param([string]$Address)
    if ([string]::IsNullOrWhiteSpace($Address)) { return $false }
    if ($Address -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { return $false }
    $ip = $null
    if (-not [System.Net.IPAddress]::TryParse($Address, [ref]$ip)) { return $false }
    if ($ip.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { return $false }
    $bytes = $ip.GetAddressBytes()
    # 排除 0.0.0.0、回环 (127/8)、APIPA (169.254/16)、Clash/TUN fake-ip (198.18/15)、
    # 组播及保留地址段 (224.0.0.0/4+，含 255.255.255.255)。
    if ($bytes[0] -eq 127 -or $bytes[0] -ge 224) { return $false }
    if ($bytes[0] -eq 0 -and $bytes[1] -eq 0 -and $bytes[2] -eq 0 -and $bytes[3] -eq 0) { return $false }
    if ($bytes[0] -eq 169 -and $bytes[1] -eq 254) { return $false }
    if ($bytes[0] -eq 198 -and ($bytes[1] -eq 18 -or $bytes[1] -eq 19)) { return $false }
    return $true
}

function Select-BestLanIPv4 {
    param([string[]]$Candidates)
    $valid = @($Candidates | Where-Object { Test-ValidLanIPv4 $_ } | Select-Object -Unique)
    if ($valid.Count -eq 0) { return $null }
    $private = $valid | Where-Object { $_ -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)' } | Select-Object -First 1
    if ($private) { return $private }
    $nonCgnat = $valid | Where-Object { $_ -notmatch '^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.' } | Select-Object -First 1
    if ($nonCgnat) { return $nonCgnat }
    return $valid[0]
}

function Test-NetIPAddressCandidate {
    param(
        $Entry,
        [int[]]$VirtualIndexes
    )
    return (
        (Test-ValidLanIPv4 ([string]$Entry.IPAddress)) -and
        $Entry.PrefixOrigin -ne 'WellKnown' -and
        $Entry.AddressState -eq 'Preferred' -and
        $Entry.InterfaceIndex -notin $VirtualIndexes -and
        -not (Test-VirtualNicName ([string]$Entry.InterfaceAlias))
    )
}

function Get-LocalLanIp {
    # 选择局域网地址时要避开虚拟网卡：Hyper-V/WSL/Docker/VPN 的地址通常无法被手机访问。
    # NetTCPIP 模块在精简系统上可能不存在，因此下面按“NetTCPIP → .NET 网卡 → DNS”逐级回退。

    # Get-NetIPAddress 不返回网卡描述，别名又常是“以太网 2”这种通用名；
    # 先用 Get-NetAdapter 按“名称 + 描述”找出虚拟/VPN 接口的索引，再按索引排除。
    $virtualIndexes = @()
    try {
        $virtualIndexes = @(Get-NetAdapter -ErrorAction Stop |
            Where-Object { Test-VirtualNicName ('{0} {1}' -f $_.Name, $_.InterfaceDescription) } |
            Select-Object -ExpandProperty ifIndex)
    } catch {}

    # 多网卡机器（Wi-Fi + 有线 + VPN 同时在线）上，枚举顺序不可靠。先跟随
    # 默认路由的实际有效跃点数（RouteMetric + InterfaceMetric）；Get-NetRoute 不可用时静默跳过。
    try {
        $defaultRoutes = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop |
            Sort-Object @{ Expression = { [int]$_.RouteMetric + [int]$_.InterfaceMetric } })
        foreach ($route in $defaultRoutes) {
            try {
                $routedCandidates = @(Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $route.InterfaceIndex -ErrorAction Stop |
                    Where-Object { Test-NetIPAddressCandidate -Entry $_ -VirtualIndexes $virtualIndexes } |
                    Select-Object -ExpandProperty IPAddress)
                $bestRouted = Select-BestLanIPv4 -Candidates $routedCandidates
                if ($bestRouted) { return $bestRouted }
            } catch {
                continue
            }
        }
    } catch {}

    try {
        $candidates = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop |
            Where-Object { Test-NetIPAddressCandidate -Entry $_ -VirtualIndexes $virtualIndexes } |
            Select-Object -ExpandProperty IPAddress)
        $best = Select-BestLanIPv4 -Candidates $candidates
        if ($best) { return $best }
    } catch {}

    # 第二级回退：直接枚举 .NET 网卡，跳过 Down/Tunnel/Loopback；这一级能识别
    # 网卡描述里的虚拟化关键字（NetTCPIP 不可用时的主力路径）。
    try {
        $nicCandidates = @()
        foreach ($nic in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            try {
                if ($nic.OperationalStatus -ne [System.Net.NetworkInformation.OperationalStatus]::Up) { continue }
                if ($nic.NetworkInterfaceType -eq [System.Net.NetworkInformation.NetworkInterfaceType]::Loopback -or
                    $nic.NetworkInterfaceType -eq [System.Net.NetworkInformation.NetworkInterfaceType]::Tunnel) { continue }
                if (Test-VirtualNicName ('{0} {1}' -f $nic.Name, $nic.Description)) { continue }

                foreach ($address in $nic.GetIPProperties().UnicastAddresses) {
                    if ($address.Address.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork -and
                        (Test-ValidLanIPv4 $address.Address.IPAddressToString)) {
                        $nicCandidates += $address.Address.IPAddressToString
                    }
                }
            } catch {
                continue
            }
        }
        $bestNic = Select-BestLanIPv4 -Candidates $nicCandidates
        if ($bestNic) { return $bestNic }
    } catch {}

    # 最后一级才用 DNS 主机名解析：此时已无法识别虚拟网卡，只排除 loopback/APIPA/fake-ip。
    try {
        $dnsCandidates = @([System.Net.Dns]::GetHostAddresses([System.Net.Dns]::GetHostName()) |
            Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork -and (Test-ValidLanIPv4 $_.IPAddressToString) } |
            Select-Object -ExpandProperty IPAddressToString)
        return (Select-BestLanIPv4 -Candidates $dnsCandidates)
    } catch {}
    return $null
}

function Get-HardwareSpecSummary {
    try {
        $cores = $env:NUMBER_OF_PROCESSORS
        $memGb = $null
        try {
            $ram = Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop | Measure-Object -Property Capacity -Sum
            if ($ram -and $ram.Sum -gt 0) {
                $memGb = [Math]::Round($ram.Sum / 1GB)
            }
        } catch {}
        if ($memGb) {
            return ("{0}C/{1}G" -f $cores, $memGb)
        } elseif ($cores) {
            return (T ("{0} 核" -f $cores) ("{0} Cores" -f $cores))
        }
    } catch {}
    return $null
}

function Show-StatusCard {
    param(
        [string]$Arch,
        [string]$NodeVer,
        [string]$DshVer,
        [string]$MirrorSource
    )
    $hwSpec = Get-HardwareSpecSummary
    $archText = if ($hwSpec) { ("Win {0} ({1})" -f $Arch, $hwSpec) } else { ("Windows {0}" -f $Arch) }
    # 两列看板：第一列按显示宽度补齐到固定列位。.NET PadRight 按字符数计算，
    # 遇到全角/宽字符时会错位，因此统一用 Get-DisplayWidth 计算填充。
    $archPad = [Math]::Max(2, 20 - (Get-DisplayWidth $archText))
    $verText = "v{0}" -f $DshVer
    $verPad = [Math]::Max(2, 20 - (Get-DisplayWidth $verText))

    Write-BoxHeader -Title (T '运行状态看板' 'Runtime Matrix') -BadgeText 'ACTIVE' -BadgeBg DarkCyan -BadgeFg Black
    Write-Host '  │  ' -ForegroundColor DarkCyan -NoNewline
    Write-Host (T '系统架构 ' 'Platform ') -ForegroundColor Gray -NoNewline
    Write-Host '❯ ' -ForegroundColor Cyan -NoNewline
    Write-Host ('{0}{1}' -f $archText, (' ' * $archPad)) -ForegroundColor White -NoNewline
    Write-Host (T '便携引擎 ' 'Runtime  ') -ForegroundColor Gray -NoNewline
    Write-Host '❯ ' -ForegroundColor Cyan -NoNewline
    Write-Host ("Node.js {0}" -f $NodeVer) -ForegroundColor White
    Write-Host '  │  ' -ForegroundColor DarkCyan -NoNewline
    Write-Host (T '核心版本 ' 'Version  ') -ForegroundColor Gray -NoNewline
    Write-Host '❯ ' -ForegroundColor Cyan -NoNewline
    Write-Host ('{0}{1}' -f $verText, (' ' * $verPad)) -ForegroundColor Cyan -NoNewline
    Write-Host (T '网络加速 ' 'Mirror   ') -ForegroundColor Gray -NoNewline
    Write-Host '❯ ' -ForegroundColor Cyan -NoNewline
    Write-Host ("{0}" -f (Get-DisplayName $MirrorSource)) -ForegroundColor Green
    Write-BoxFooter
    Write-Host ''
}

function Show-Banner {
    $verText = Get-InstalledDshVersion -Quiet
    $verBadge = if ($verText) { "v$verText" } else { "Installer" }

    Write-Host ''
    Write-Host "    ____                  ____            _    " -ForegroundColor Cyan
    Write-Host "   |  _ \  ___  ___ _ __ / ___|  ___  ___| | __" -ForegroundColor Cyan
    Write-Host "   | | | |/ _ \/ _ \ '_ \ \___ \ / _ \/ _ \ |/ /" -ForegroundColor DarkCyan
    Write-Host "   | |_| |  __/  __/ |_) |___) |  __/  __/   < " -ForegroundColor DarkCyan
    Write-Host "   |____/ \___|\___| .__/ |____/ \___|\___|_|\_\" -ForegroundColor Blue
    Write-Host "                   |_|   " -NoNewline -ForegroundColor Blue
    Write-Host "H A R N E S S        " -NoNewline -ForegroundColor White
    Write-Host $verBadge -ForegroundColor Cyan
    Write-Host ''
    Write-BoxHeader -Title (T '一键极速部署管理器' 'One-Click Deployment Manager') -BadgeText 'PORTABLE' -BadgeBg Cyan -BadgeFg Black
    Write-Host '  │  ' -ForegroundColor DarkCyan -NoNewline
    Write-Host '● ' -ForegroundColor Cyan -NoNewline
    Write-Host (T '便携隔离环境 (独立运行)    ' 'Portable Runtime (Isolated)   ') -ForegroundColor Gray -NoNewline
    Write-Host '● ' -ForegroundColor Cyan -NoNewline
    Write-Host (T '智能镜像加速 (并发竞速)' 'Mirror Racing (Fast)') -ForegroundColor Gray
    Write-Host '  │  ' -ForegroundColor DarkCyan -NoNewline
    Write-Host '● ' -ForegroundColor Cyan -NoNewline
    Write-Host (T '原生依赖自检 (Koffi/PTY)   ' 'Native Probes (Koffi & PTY)   ') -ForegroundColor Gray -NoNewline
    Write-Host '● ' -ForegroundColor Cyan -NoNewline
    Write-Host (T '本机访问就绪 (手机需 --lan)' 'Local Access (LAN opt-in)') -ForegroundColor Gray
    Write-BoxFooter
    Write-Host ''
}

function Show-Dashboard {
    param(
        [int]$Port,
        [string]$HostAddress = '127.0.0.1',
        [bool]$LanMode = $false,
        [bool]$NoOpen = $false
    )
    $url = "http://{0}:{1}" -f $HostAddress, $Port

    Write-Host ''
    Write-BoxHeader -Title (T '网页服务就绪' 'Service Ready') -BadgeText 'ONLINE' -BadgeBg Green -BadgeFg Black
    Write-Host '  │' -ForegroundColor DarkCyan
    Write-Host '  │  ' -ForegroundColor DarkCyan -NoNewline
    Write-Host '▌ ' -ForegroundColor Cyan -NoNewline
    if ($LanMode) {
        Write-Host (T '局域网访问 (LAN)' 'LAN Access') -ForegroundColor White
    } else {
        Write-Host (T '本机电脑访问 (Local PC)' 'Local PC Access') -ForegroundColor White
    }
    Write-Host '  │    ' -ForegroundColor DarkCyan -NoNewline
    Write-Host $url -ForegroundColor Cyan
    if ($LanMode) {
        Write-Host '  │    ' -ForegroundColor DarkCyan -NoNewline
        Write-Host (T '仅同一局域网可访问；本机也请使用此地址' 'Same LAN only; use this address on this PC too') -ForegroundColor DarkGray
    }
    Write-Host '  │' -ForegroundColor DarkCyan
    Write-BoxDivider -Title (T '快捷使用指引' 'Quick Guide')
    Write-Host '  │  • ' -ForegroundColor DarkCyan -NoNewline
    Write-Host (T '自动唤醒 ' 'Browser ') -ForegroundColor Gray -NoNewline
    Write-Host '❯ ' -ForegroundColor Cyan -NoNewline
    if ($NoOpen) {
        Write-Host (T '已按 --no-open 跳过自动打开，请手动访问上方地址' 'Skipped by --no-open; open the URL above manually') -ForegroundColor DarkGray
    } else {
        Write-Host (T '浏览器已尝试唤起，亦可点击上方链接访问' 'Default browser opened; or click above URL') -ForegroundColor DarkGray
    }
    Write-Host '  │  • ' -ForegroundColor DarkCyan -NoNewline
    Write-Host (T '令牌认证 ' 'Token   ') -ForegroundColor Gray -NoNewline
    Write-Host '❯ ' -ForegroundColor Cyan -NoNewline
    Write-Host (T '首次若需登录，复制下方日志中 ?token= 完整链接' 'If login required, copy full ?token= URL below') -ForegroundColor DarkGray
    if ($LanMode) {
        Write-Host '  │  • ' -ForegroundColor DarkCyan -NoNewline
        Write-Host (T '安全提示 ' 'Security ') -ForegroundColor Gray -NoNewline
        Write-Host '❯ ' -ForegroundColor Cyan -NoNewline
        Write-Host (T '会向同网段暴露具备 shell/文件能力的 Agent，仅在可信网络使用' 'Exposes a shell/file-capable agent to the LAN; trusted networks only') -ForegroundColor Yellow
    }
    Write-Host '  │  • ' -ForegroundColor DarkCyan -NoNewline
    Write-Host (T '服务保持 ' 'Control ') -ForegroundColor Gray -NoNewline
    Write-Host '❯ ' -ForegroundColor Cyan -NoNewline
    Write-Host (T '请保持此窗口常驻；按 Ctrl + C 可安全停止服务' 'Keep window running; press Ctrl + C to stop') -ForegroundColor DarkGray
    Write-BoxFooter
    Write-Host ''
}

function Show-Help {
    Write-Host ''
    Write-BoxHeader -Title (T '命令参数说明' 'Command Line Manual') -BadgeText 'MANUAL' -BadgeBg DarkCyan -BadgeFg Black
    Write-Host '  │  ' -ForegroundColor DarkCyan -NoNewline
    Write-Host (T '用法: ' 'Usage: ') -ForegroundColor Gray -NoNewline
    Write-Host (T 'dsh-setup.bat [选项]' 'dsh-setup.bat [options]') -ForegroundColor White
    Write-Host '  │' -ForegroundColor DarkCyan
    Write-BoxDivider -Title (T '可用选项列表' 'Available Options')
    Write-Host (T '  │    --install-only        仅安装与自检依赖，不启动服务' '  │    --install-only        Install and probe, do not start web') -ForegroundColor Gray
    Write-Host (T '  │    --fast, --skip-check  极速模式：跳过版本检查秒启本地' '  │    --fast, --skip-check  Fast mode: skip check, launch local') -ForegroundColor Gray
    Write-Host (T '  │    --reinstall, --update 强制重装：重拉核心包并自检依赖' '  │    --reinstall, --update Reinstall: refetch core & probe') -ForegroundColor Gray
    Write-Host (T '  │    --version <x.y.z>     锁定 dsh 版本（默认跟随 latest）' '  │    --version <x.y.z>     Pin dsh version (default: latest)') -ForegroundColor Gray
    Write-Host (T '  │    --clean, --reset      清理并重置便携目录 (dsh-runtime)' '  │    --clean, --reset      Clean portable runtime directory') -ForegroundColor Gray
    Write-Host (T '  │    --create-shortcut     创建桌面快捷方式 (--shortcut)' '  │    --create-shortcut     Create shortcut (--shortcut)') -ForegroundColor Gray
    Write-Host (T '  │    --port <端口号>       指定 Web 端口（默认 3080；仅默认端口被占用时顺延）' '  │    --port <number>       Set web port (default 3080; auto only when omitted)') -ForegroundColor Gray
    Write-Host (T '  │    --lang <zh|en>        切换界面语言（默认系统语言自适应）' '  │    --lang <zh|en>        Switch language (default: system)') -ForegroundColor Gray
    Write-Host (T '  │    --no-open             服务就绪后不自动唤起默认浏览器' '  │    --no-open             Do not open browser automatically') -ForegroundColor Gray
    Write-Host (T '  │    --lan                 绑定局域网 IPv4（同 Wi-Fi 访问，会暴露服务）' '  │    --lan                 Bind LAN IPv4 (same Wi-Fi; exposes service)') -ForegroundColor Gray
    Write-Host (T '  │    --no-pause            自动化脚本模式，运行完毕不等待回车' '  │    --no-pause            Script mode: exit without pause') -ForegroundColor Gray
    Write-Host (T '  │    --help, -h            显示此命令参数说明手册' '  │    --help, -h            Show this help options manual') -ForegroundColor Gray
    Write-BoxFooter
    Write-Host ''
}

function Show-TroubleshootingCard {
    Write-Host ''
    Write-BoxHeader -Title (T '排查建议' 'Troubleshooting') -BadgeText 'TIPS' -BadgeBg DarkYellow -BadgeFg Black
    $tips = @(
        @((T '网络超时' 'Network'),
          (T '检查网络与代理；可用 --fast 离线秒启' 'Check proxy/network; run --fast offline')),
        @((T '依赖自检' 'Modules'),
          (T '运行 --reinstall 重新拉取并校验依赖' 'Run --reinstall to rebuild modules')),
        @((T '环境异常' 'Runtime'),
          (T '运行 --clean 清理重置便携运行环境' 'Run --clean to reset portable runtime')),
        @((T '参数帮助' 'Manual '),
          (T '运行 --help 查看完整参数使用手册' 'Run --help to inspect full options'))
    )
    foreach ($tip in $tips) {
        Write-Host '  │  • ' -ForegroundColor DarkCyan -NoNewline
        Write-Host ('{0} ' -f $tip[0]) -ForegroundColor Gray -NoNewline
        Write-Host '❯ ' -ForegroundColor Cyan -NoNewline
        Write-Host $tip[1] -ForegroundColor DarkGray
    }
    Write-BoxFooter
}

function Wait-ForClose {
    param([string]$Text)
    if ($env:DSH_SETUP_NONINTERACTIVE -eq '1') {
        return
    }
    try {
        if ([Console]::IsInputRedirected) { return }
    } catch { return }
    Write-Host ''
    try {
        [void](Read-Host $Text)
    } catch {
        # 输入流不可用时直接结束。
    }
}

function New-DesktopShortcut {
    param(
        [string]$Arguments = ""
    )
    $wsh = $null
    $shortcut = $null
    try {
        $desktop = [Environment]::GetFolderPath('Desktop')
        $shortcutPath = Join-Path $desktop 'DeepSeek Harness.lnk'
        $wsh = New-Object -ComObject WScript.Shell
        $shortcut = $wsh.CreateShortcut($shortcutPath)
        $shortcut.TargetPath = $SetupPath
        # 必须无条件赋值：CreateShortcut 会载入已存在的 .lnk，
        # 只在“有参数”时赋值会让上一次的 --lan / --fast 残留在新快捷方式里。
        $shortcut.Arguments = $Arguments
        $shortcut.WorkingDirectory = $SetupRoot
        $shortcut.Description = (T 'DeepSeek Harness 一键启动' 'DeepSeek Harness One-Click Launcher')
        if (Test-Path -LiteralPath $NodeExe -PathType Leaf) {
            $shortcut.IconLocation = "$NodeExe,0"
        }
        $shortcut.Save()
        return $shortcutPath
    } catch {
        Write-Notice (T ("创建桌面快捷方式失败：{0}" -f $_.Exception.Message) ("Failed to create desktop shortcut: {0}" -f $_.Exception.Message))
        return $null
    } finally {
        if ($null -ne $shortcut) {
            try { [System.Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut) | Out-Null } catch {}
        }
        if ($null -ne $wsh) {
            try { [System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) | Out-Null } catch {}
        }
    }
}

# ============================
# 架构与网络查询逻辑
# ============================
function Get-MachineArchitecture {
    $value = $env:PROCESSOR_ARCHITEW6432
    if ([string]::IsNullOrWhiteSpace($value)) {
        $value = $env:PROCESSOR_ARCHITECTURE
    }

    # 极端精简的系统镜像可能两个变量都为空；此处显式报错，避免空引用。
    if ([string]::IsNullOrWhiteSpace($value)) {
        throw (T '无法读取系统架构（PROCESSOR_ARCHITECTURE 为空）。请确认系统完整性后重试。' 'Cannot read the system architecture (PROCESSOR_ARCHITECTURE is empty). Verify the system integrity and retry.')
    }

    switch ($value.ToUpperInvariant()) {
        'AMD64' { return 'x64' }
        'ARM64' { return 'arm64' }
        default { throw (T "暂不支持此 Windows 架构：$value。需要 64 位 x64 或 ARM64。" "Windows architecture $value is not supported. 64-bit x64 or ARM64 required.") }
    }
}

function Get-EnvProxyArgument {
    # .NET 的 WebRequest 只认系统 IE 代理设置，不会自动读取 HTTPS_PROXY /
    # HTTP_PROXY / ALL_PROXY，而 curl 会读环境变量。为了让"索引查询"和
    # "压缩包下载"两条链路对代理的处理保持一致，这里把环境变量里的
    # http(s) 代理转成可直接 splat 的参数；WebRequest 不支持 socks5，
    # 遇到其他协议时按原样处理（不传代理），行为与改动前一致。
    foreach ($name in @('HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY')) {
        $value = [Environment]::GetEnvironmentVariable($name)
        if ([string]::IsNullOrWhiteSpace($value)) { continue }
        $candidate = $value.Trim()
        if ($candidate -notmatch '^[a-zA-Z][a-zA-Z0-9+.\-]*://') {
            $candidate = "http://$candidate"
        }
        $uri = $null
        if ([Uri]::TryCreate($candidate, [UriKind]::Absolute, [ref]$uri) -and ($uri.Scheme -eq 'http' -or $uri.Scheme -eq 'https')) {
            return @{ Proxy = $uri }
        }
    }
    return @{}
}

function ConvertFrom-ProxyUri {
    param([Uri]$ProxyUri)
    if ([string]::IsNullOrEmpty($ProxyUri.UserInfo)) {
        return [pscustomobject]@{ Uri = $ProxyUri; User = ''; Password = ''; HasAuth = $false }
    }
    $sep = $ProxyUri.UserInfo.IndexOf(':')
    if ($sep -ge 0) {
        $user = [Uri]::UnescapeDataString($ProxyUri.UserInfo.Substring(0, $sep))
        $pass = [Uri]::UnescapeDataString($ProxyUri.UserInfo.Substring($sep + 1))
    } else {
        $user = [Uri]::UnescapeDataString($ProxyUri.UserInfo)
        $pass = ''
    }
    $builder = New-Object System.UriBuilder($ProxyUri)
    $builder.UserName = ''
    $builder.Password = ''
    return [pscustomobject]@{ Uri = $builder.Uri; User = $user; Password = $pass; HasAuth = $true }
}

function Add-NoProxyBypassRules {
    param([System.Net.WebProxy]$Proxy)
    $noProxyRaw = [Environment]::GetEnvironmentVariable('NO_PROXY')
    if ([string]::IsNullOrWhiteSpace($noProxyRaw)) { return }
    $bypassList = New-Object 'System.Collections.Generic.List[string]'
    foreach ($rawEntry in ($noProxyRaw -split ',')) {
        $entry = $rawEntry.Trim()
        if ([string]::IsNullOrWhiteSpace($entry)) { continue }
        if ($entry -eq '*') {
            $bypassList.Clear()
            $bypassList.Add('.*')
            break
        }
        if ($entry -ieq 'localhost') { $Proxy.BypassProxyOnLocal = $true }
        $schemePattern = 'https?'
        $portPattern = '(?::\d+)?'
        $hostPart = $entry
        $explicitPort = ''
        if ($hostPart -match '^\[([^\]]+)\](?::(\d+))?$') {
            $hostPart = '[' + $Matches[1] + ']'
            $explicitPort = $Matches[2]
        } elseif ($hostPart.Contains(':') -and ($hostPart.IndexOf(':') -ne $hostPart.LastIndexOf(':'))) {
            $hostPart = "[$hostPart]"
        } elseif ($hostPart -match '^([^:]+):(\d+)$') {
            $hostPart = $Matches[1]
            $explicitPort = $Matches[2]
        }
        if ($explicitPort) {
            if ($explicitPort -eq '443') {
                $schemePattern = 'https'
                $portPattern = '(?::443)?'
            } elseif ($explicitPort -eq '80') {
                $schemePattern = 'http'
                $portPattern = '(?::80)?'
            } else {
                $portPattern = ':' + $explicitPort
            }
        }
        $isSuffix = $false
        if ($hostPart.StartsWith('*.')) { $hostPart = $hostPart.Substring(2); $isSuffix = $true }
        elseif ($hostPart.StartsWith('.')) { $hostPart = $hostPart.Substring(1); $isSuffix = $true }
        if ([string]::IsNullOrWhiteSpace($hostPart)) { continue }
        $escaped = [regex]::Escape($hostPart)
        $prefix = if ($isSuffix -or (-not $hostPart.StartsWith('[') -and $hostPart -match '[a-zA-Z]')) { '(?:[^/:]+\.)?' } else { '' }
        $bypassList.Add("(?i)^${schemePattern}://$prefix$escaped$portPattern(?:/|$)")
    }
    if ($bypassList.Count -gt 0) {
        $Proxy.BypassList = $bypassList.ToArray()
    }
}

function New-EnvWebProxy {
    param([Uri]$ProxyUri)
    $parsed = ConvertFrom-ProxyUri -ProxyUri $ProxyUri
    $proxy = New-Object System.Net.WebProxy($parsed.Uri)
    if ($parsed.HasAuth) {
        $proxy.Credentials = New-Object System.Net.NetworkCredential($parsed.User, $parsed.Password)
    }
    Add-NoProxyBypassRules -Proxy $proxy
    return $proxy
}

function Get-WebProxyParameters {
    $proxyArgument = Get-EnvProxyArgument
    if (-not $proxyArgument.ContainsKey('Proxy')) { return @{} }
    $parsed = ConvertFrom-ProxyUri -ProxyUri $proxyArgument.Proxy
    $params = @{ Proxy = $parsed.Uri }
    if ($parsed.HasAuth -and -not [string]::IsNullOrEmpty($parsed.User)) {
        $secPass = New-Object System.Security.SecureString
        foreach ($ch in $parsed.Password.ToCharArray()) { $secPass.AppendChar($ch) }
        $secPass.MakeReadOnly()
        $params.ProxyCredential = New-Object System.Management.Automation.PSCredential($parsed.User, $secPass)
    }
    return $params
}

function Invoke-EnvHttpGet {
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [int]$TimeoutSec = 15,
        [hashtable]$Headers = @{},
        [string]$OutFile = '',
        [switch]$AsJson
    )
    $proxyArgument = Get-EnvProxyArgument
    if (-not $proxyArgument.ContainsKey('Proxy')) {
        if (-not [string]::IsNullOrWhiteSpace($OutFile)) {
            if ($Headers.Count -gt 0) {
                Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing -TimeoutSec $TimeoutSec -Headers $Headers
            } else {
                Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing -TimeoutSec $TimeoutSec
            }
            return $null
        }
        return (Invoke-RestMethod -Uri $Uri -TimeoutSec $TimeoutSec -Headers $Headers)
    }

    # 有代理时优先走 HttpClient + New-EnvWebProxy：PSCredential.GetNetworkCredential()
    # 会把 user@domain 拆成 domain\user，导致 Basic 407 认证失败；同时可复用 NO_PROXY
    # 绕过规则。仅在 System.Net.Http 初始化不可用时回退到 cmdlet。
    $client = $null
    $handler = $null
    $request = $null
    $response = $null
    $initSucceeded = $false
    try {
        Add-Type -AssemblyName System.Net.Http -ErrorAction Stop
        $handler = New-Object System.Net.Http.HttpClientHandler
        $handler.AutomaticDecompression = ([System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate)
        $handler.Proxy = New-EnvWebProxy -ProxyUri $proxyArgument.Proxy
        $handler.UseProxy = $true
        $client = New-Object System.Net.Http.HttpClient($handler)
        $handler = $null
        $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
        $request = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $Uri)
        foreach ($key in $Headers.Keys) {
            [void]$request.Headers.TryAddWithoutValidation([string]$key, [string]$Headers[$key])
        }
        $initSucceeded = $true
    } catch {
        if ($null -ne $request) { try { $request.Dispose() } catch {} }
        if ($null -ne $client) { try { $client.Dispose() } catch {} }
        if ($null -ne $handler) { try { $handler.Dispose() } catch {} }
    }

    if (-not $initSucceeded) {
        $proxyParams = Get-WebProxyParameters
        if (-not [string]::IsNullOrWhiteSpace($OutFile)) {
            if ($Headers.Count -gt 0) {
                Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing -TimeoutSec $TimeoutSec -Headers $Headers @proxyParams
            } else {
                Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing -TimeoutSec $TimeoutSec @proxyParams
            }
            return $null
        }
        return (Invoke-RestMethod -Uri $Uri -TimeoutSec $TimeoutSec -Headers $Headers @proxyParams)
    }

    try {
        $completion = if (-not [string]::IsNullOrWhiteSpace($OutFile)) {
            [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead
        } else {
            [System.Net.Http.HttpCompletionOption]::ResponseContentRead
        }
        $response = $client.SendAsync($request, $completion).GetAwaiter().GetResult()
        [void]$response.EnsureSuccessStatusCode()
        if (-not [string]::IsNullOrWhiteSpace($OutFile)) {
            $respStream = $null
            $fileStream = $null
            try {
                $respStream = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
                $fileStream = [IO.File]::Create($OutFile)
                $respStream.CopyTo($fileStream)
            } finally {
                if ($null -ne $fileStream) { try { $fileStream.Dispose() } catch {} }
                if ($null -ne $respStream) { try { $respStream.Dispose() } catch {} }
            }
            return $null
        }
        $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if ($AsJson) {
            return ($body | ConvertFrom-Json)
        }
        return $body
    } finally {
        if ($null -ne $response) { try { $response.Dispose() } catch {} }
        if ($null -ne $request) { try { $request.Dispose() } catch {} }
        if ($null -ne $client) { try { $client.Dispose() } catch {} }
    }
}

function ConvertTo-RegistryRelease {
    param(
        $Meta,
        [string]$Name,
        [string]$Registry
    )
    if ($null -eq $Meta) { return $null }
    $latest = Get-NormalizedDshVersion ([string]$Meta.'dist-tags'.latest)
    if ([string]::IsNullOrWhiteSpace($latest)) { return $null }
    return [pscustomobject]@{
        Name = $Name
        Registry = $Registry
        Latest = $latest
    }
}

function Invoke-ParallelRegistryQuery {
    param(
        [string]$OfficialRegistry = 'https://registry.npmjs.org',
        [string]$MirrorRegistry = 'https://registry.npmmirror.com',
        [int]$TimeoutSec = 8
    )

    $officialRes = $null
    $mirrorRes = $null
    $client = $null
    $handler = $null
    $httpClientFailed = $false
    $taskOff = $null
    $taskMir = $null
    $officialTimedOut = $false
    $mirrorTimedOut = $false
    $headers = @{
        'User-Agent' = 'deepseek-harness-windows-installer'
        'Accept'     = 'application/vnd.npm.install-v1+json'
    }

    try {
        Add-Type -AssemblyName System.Net.Http -ErrorAction Stop
        $handler = New-Object System.Net.Http.HttpClientHandler
        # 与 Invoke-EnvHttpGet、压缩包下载共用同一套代理解析：裸 host:port
        # 补成 http://，socks5 等 WebProxy 不支持的协议直接跳过；UserInfo 凭据
        # 显式转换为 NetworkCredential 以支持需认证的企业代理。
        $proxyArgument = Get-EnvProxyArgument
        if ($proxyArgument.ContainsKey('Proxy')) {
            try {
                $handler.Proxy = New-EnvWebProxy -ProxyUri $proxyArgument.Proxy
                $handler.UseProxy = $true
            } catch {}
        }
        $client = New-Object System.Net.Http.HttpClient($handler)
        $handler = $null
        $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
        $client.DefaultRequestHeaders.Add('User-Agent', $headers['User-Agent'])
        $client.DefaultRequestHeaders.Add('Accept', $headers['Accept'])

        try { $taskOff = $client.GetStringAsync("$OfficialRegistry/@deepseek-ai%2Fdsh") } catch {}
        try { $taskMir = $client.GetStringAsync("$MirrorRegistry/@deepseek-ai%2Fdsh") } catch {}

        # 智能竞速等待：只有镜像成功返回时才启动 1.2 秒缓冲，避免镜像瞬时报错
        # 就过早截断健康的官方源查询。
        $stopwatch = [Diagnostics.Stopwatch]::StartNew()
        $maxWaitMs = $TimeoutSec * 1000
        $mirrorDoneTime = -1

        if ($null -ne $taskOff -or $null -ne $taskMir) {
            while ($stopwatch.ElapsedMilliseconds -lt $maxWaitMs) {
                $offSettled = ($null -eq $taskOff -or $taskOff.IsCompleted)
                $mirSettled = ($null -eq $taskMir -or $taskMir.IsCompleted)
                if ($offSettled -and $mirSettled) { break }
                if ($null -ne $taskMir -and $taskMir.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion -and $mirrorDoneTime -lt 0) {
                    $mirrorDoneTime = $stopwatch.ElapsedMilliseconds
                }
                if ($mirrorDoneTime -ge 0 -and ($stopwatch.ElapsedMilliseconds - $mirrorDoneTime) -gt 1200) {
                    break
                }
                Start-Sleep -Milliseconds 40
            }
        }

        if ($null -ne $taskOff -and $taskOff.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion) {
            try {
                $officialRes = ConvertTo-RegistryRelease -Meta ($taskOff.Result | ConvertFrom-Json) -Name 'npm 官方仓库' -Registry $OfficialRegistry
            } catch {}
        } elseif ($null -ne $taskOff -and -not $taskOff.IsCompleted) {
            $officialTimedOut = $true
        }

        if ($null -ne $taskMir -and $taskMir.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion) {
            try {
                $mirrorRes = ConvertTo-RegistryRelease -Meta ($taskMir.Result | ConvertFrom-Json) -Name '国内 npm 镜像' -Registry $MirrorRegistry
            } catch {}
        } elseif ($null -ne $taskMir -and -not $taskMir.IsCompleted) {
            $mirrorTimedOut = $true
        }
    } catch {
        # HttpClient 路径整体不可用；交给下面统一回退。
        $httpClientFailed = $true
    } finally {
        if ($null -ne $client) {
            try { $client.Dispose() } catch {}
        }
        if ($null -ne $handler) {
            try { $handler.Dispose() } catch {}
        }
    }

    # 回退处理 HttpClient 不可用、双源均未成功或瞬时失败的场景；
    # 若另一源已成功而本源仅在竞速宽限期后仍未完成，则跳过冗余的 5 秒串行重试。
    $skipOfficialFallback = (-not $httpClientFailed -and $null -ne $mirrorRes -and $officialTimedOut)
    $skipMirrorFallback = (-not $httpClientFailed -and $null -ne $officialRes -and $mirrorTimedOut)
    if ($null -eq $officialRes -or $null -eq $mirrorRes) {
        $targets = @()
        if ($null -eq $officialRes -and -not $skipOfficialFallback) { $targets += , @($OfficialRegistry, 'npm 官方仓库') }
        if ($null -eq $mirrorRes -and -not $skipMirrorFallback) { $targets += , @($MirrorRegistry, '国内 npm 镜像') }
        foreach ($target in $targets) {
            try {
                $meta = Invoke-EnvHttpGet -Uri "$($target[0])/@deepseek-ai%2Fdsh" -TimeoutSec 5 -Headers $headers -AsJson
                $obj = ConvertTo-RegistryRelease -Meta $meta -Name $target[1] -Registry $target[0]
                if ($null -ne $obj) {
                    if ($target[0] -eq $OfficialRegistry) { $officialRes = $obj } else { $mirrorRes = $obj }
                }
            } catch {}
        }
    }

    return [pscustomobject]@{
        Official = $officialRes
        Mirror = $mirrorRes
    }
}

function Get-NormalizedDshVersion {
    param([string]$Version)
    if ([string]::IsNullOrWhiteSpace($Version)) { return $null }
    $clean = ($Version.Trim() -replace '^[vV]', '')
    if ($clean -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$') { return $null }
    return $clean
}

function Resolve-DshVersionSource {
    param([string]$Version)

    # 版本锁定只认精确版本号：镜像优先（国内更快），其次官方仓库；
    # 镜像命中时保留官方作为安装失败后的回退源。
    $sources = @(
        [pscustomobject]@{
            Name = '国内 npm 镜像'
            Registry = 'https://registry.npmmirror.com'
            FallbackRegistry = 'https://registry.npmjs.org'
        },
        [pscustomobject]@{
            Name = 'npm 官方仓库'
            Registry = 'https://registry.npmjs.org'
            FallbackRegistry = $null
        }
    )

    foreach ($source in $sources) {
        try {
            $headers = @{
                'User-Agent' = 'deepseek-harness-windows-installer'
                'Accept'     = 'application/vnd.npm.install-v1+json'
            }
            $meta = Invoke-EnvHttpGet -Uri ("{0}/@deepseek-ai%2Fdsh/{1}" -f $source.Registry, $Version) -TimeoutSec 8 -Headers $headers -AsJson
            if ([string]$meta.version -eq $Version) {
                return [pscustomobject]@{
                    Name = $source.Name
                    Registry = $source.Registry
                    FallbackRegistry = $source.FallbackRegistry
                }
            }
        } catch {}
    }
    return $null
}

function Get-LatestDshRelease {
    param([string]$InstalledVersion)

    # 0. 指定了 --version 时只认该版本：本地已满足且未要求重装时直接跳过网络。
    if (-not [string]::IsNullOrWhiteSpace($env:DSH_SETUP_VERSION)) {
        $pinned = Get-NormalizedDshVersion $env:DSH_SETUP_VERSION
        if ([string]::IsNullOrWhiteSpace($pinned)) {
            throw (T ("版本参数格式无效：{0}" -f $env:DSH_SETUP_VERSION) ("Invalid version option: {0}" -f $env:DSH_SETUP_VERSION))
        }
        $hasPinnedLocal = (-not [string]::IsNullOrWhiteSpace($InstalledVersion) -and $InstalledVersion -eq $pinned -and (Test-Path -LiteralPath $DshCmd -PathType Leaf))
        if ($hasPinnedLocal -and $env:DSH_SETUP_REINSTALL -ne '1') {
            Write-Info (T ("已锁定版本 {0}，本地已安装该版本，跳过在线检查。" -f $pinned) ("Version pinned to {0}; local install already matches, skipping online check." -f $pinned))
            return [pscustomobject]@{
                Latest = $pinned
                Registry = $null
                Source = '版本锁定'
                FallbackRegistry = $null
                Skipped = $true
            }
        }

        $source = Resolve-DshVersionSource -Version $pinned
        if ($null -ne $source) {
            Write-Ok (T ("已锁定版本 {0}（来源：{1}）" -f $pinned, (Get-DisplayName $source.Name)) ("Version pinned to {0} (source: {1})" -f $pinned, (Get-DisplayName $source.Name)))
            return [pscustomobject]@{
                Latest = $pinned
                Registry = $source.Registry
                Source = $source.Name
                FallbackRegistry = $source.FallbackRegistry
                Skipped = $false
            }
        }
        throw (T ("无法在 npm 官方仓库或国内镜像找到版本 {0}，或当前网络无法访问仓库。请核对版本号后重试。" -f $pinned) ("Cannot find version {0} in npm official registry or CN mirror, or the network is unreachable. Check the version and retry." -f $pinned))
    }

    # 1. 如果用户指定了 --fast 或 --skip-check（且未要求强制重装），且本地已有正常运行版本，直接跳过网络检查
    if ($env:DSH_SETUP_FAST -eq '1' -and $env:DSH_SETUP_REINSTALL -ne '1') {
        if (-not [string]::IsNullOrWhiteSpace($InstalledVersion) -and (Test-Path -LiteralPath $DshCmd -PathType Leaf)) {
            Write-Info (T '已启用极速模式 (--fast)，跳过在线版本检查，直接加载本地版本。' 'Fast mode (--fast) enabled: skipping online version check, loading the local version.')
            return [pscustomobject]@{
                Latest = $InstalledVersion
                Registry = $null
                Source = '本地极速模式'
                FallbackRegistry = $null
                Skipped = $true
            }
        }
    }

    Write-Info (T '正在并发查询 npm 官方仓库与国内镜像最新发布信息...' 'Querying npm official registry and CN mirror concurrently...')
    $query = Invoke-ParallelRegistryQuery
    $official = $query.Official
    $mirror = $query.Mirror

    if ($null -ne $official) {
        $installRegistry = $official.Registry
        $installSource = $official.Name
        if ($null -ne $mirror -and $mirror.Latest -eq $official.Latest) {
            $installRegistry = $mirror.Registry
            $installSource = $mirror.Name
            Write-Ok (T ("官方最新版本为 {0}（国内镜像已同步，优先选用国内镜像加速）" -f $official.Latest) ("Official latest is {0} (CN mirror synced, using mirror acceleration)" -f $official.Latest))
        } elseif ($null -ne $mirror) {
            Write-Notice (T ("国内镜像当前为 {0}，官方最新版本为 {1}；将从官方仓库安装。" -f $mirror.Latest, $official.Latest) ("CN mirror is {0}, official latest is {1}; installing from official registry." -f $mirror.Latest, $official.Latest))
        } else {
            Write-Ok (T ("已获取官方最新版本：{0}" -f $official.Latest) ("Fetched official latest version: {0}" -f $official.Latest))
        }

        return [pscustomobject]@{
            Latest = $official.Latest
            Registry = $installRegistry
            Source = $installSource
            FallbackRegistry = $official.Registry
            Skipped = $false
        }
    }

    if ($null -ne $mirror) {
        Write-Notice (T 'npm 官方仓库当前连接较慢或不可用，先以国内镜像 latest 为准。' 'npm official registry slow/unreachable, using CN mirror latest.')
        return [pscustomobject]@{
            Latest = $mirror.Latest
            Registry = $mirror.Registry
            Source = $mirror.Name
            FallbackRegistry = $null
            Skipped = $false
        }
    }

    # 两者均连接失败（断网或受限机房）：若已有本地版本，优雅降级为离线启动
    if (-not [string]::IsNullOrWhiteSpace($InstalledVersion) -and (Test-Path -LiteralPath $DshCmd -PathType Leaf)) {
        Write-Notice (T ("当前网络无法连接仓库，自动启用离线模式，继续使用已安装的本地版本 {0}。" -f $InstalledVersion) ("Cannot reach registries, enabling offline mode with local version {0}." -f $InstalledVersion))
        return [pscustomobject]@{
            Latest = $InstalledVersion
            Registry = $null
            Source = '本地离线模式'
            FallbackRegistry = $null
            Skipped = $true
        }
    }

    return $null
}

function Get-InstalledDshVersion {
    param([switch]$Quiet)
    if (-not (Test-Path -LiteralPath $DshManifest -PathType Leaf)) {
        return $null
    }

    try {
        $manifest = Get-Content -LiteralPath $DshManifest -Raw -Encoding UTF8 | ConvertFrom-Json
        return [string]$manifest.version
    } catch {
        if (-not $Quiet) {
            Write-Notice (T '现有 dsh 包信息无法读取，将执行修复安装。' 'Existing dsh package manifest unreadable, repairing.')
        }
        return $null
    }
}

function Get-LatestNodeRelease {
    param([string]$Architecture)

    $requiredFile = "win-$Architecture-zip"
    $sources = @(
        [pscustomobject]@{
            Name = 'Node.js 国内镜像'
            Index = 'https://npmmirror.com/mirrors/node/index.json'
        },
        [pscustomobject]@{
            Name = 'Node.js 官方站'
            Index = 'https://nodejs.org/dist/index.json'
        }
    )

    foreach ($source in $sources) {
        try {
            $releases = Invoke-EnvHttpGet -Uri $source.Index -TimeoutSec 15 -Headers @{ 'User-Agent' = 'deepseek-harness-windows-installer' } -AsJson
            $release = $null
            foreach ($candidate in $releases) {
                if ($candidate.lts -and ($candidate.files -contains $requiredFile) -and (Test-SupportedNodeVersion ([string]$candidate.version))) {
                    $release = $candidate
                    break
                }
            }
            if ($null -ne $release) {
                return [pscustomobject]@{
                    Version = [string]$release.version
                    Name = $source.Name
                }
            }
        } catch {
            Write-Notice (T ("无法读取{0}版本列表：{1}" -f (Get-DisplayName $source.Name), $_.Exception.Message) ("Failed to read {0} versions: {1}" -f (Get-DisplayName $source.Name), $_.Exception.Message))
        }
    }

    Write-Notice (T ("暂时无法查询 Node.js 最新 LTS，改用安装器内置的已验证版本 {0}。" -f $FallbackNodeVersion) ("Cannot query latest Node.js LTS, fallback to built-in verified version {0}." -f $FallbackNodeVersion))
    return [pscustomobject]@{
        Version = $FallbackNodeVersion
        Name = '安装器内置版本'
    }
}

function Test-MinimumVersion {
    param(
        [string]$Actual,
        [version]$Minimum
    )
    if ([string]::IsNullOrWhiteSpace($Actual)) { return $false }
    $clean = ($Actual.Trim() -replace '^[vV]', '')
    $parsed = $null
    if (-not [version]::TryParse($clean, [ref]$parsed)) { return $false }
    return ($parsed -ge $Minimum)
}

# 上游 @deepseek-ai/dsh 的 engines.node 是区间而不是下限：
# 0.3.0-rc.3 起为 "^24.22.3 || >=26.13.1"，即 24.22.3–24.x 或 26.13.1 以上，
# 25.x 不在范围内。只比大小会把 24.9–24.22 的旧运行时误判为可用。
function Test-SupportedNodeVersion {
    param([string]$Actual)
    if ([string]::IsNullOrWhiteSpace($Actual)) { return $false }
    $clean = ($Actual.Trim() -replace '^[vV]', '')
    $parsed = $null
    if (-not [version]::TryParse($clean, [ref]$parsed)) { return $false }
    if ($parsed.Major -eq 24) { return ($parsed -ge $MinimumNode24Version) }
    if ($parsed.Major -ge 26) { return ($parsed -ge $MinimumNode26Version) }
    return $false
}

function Get-NodeArchiveHash {
    param(
        [string]$Version,
        [string]$ArchiveName
    )

    $known = $KnownNodeArchiveHashes[$ArchiveName]
    if ($known) {
        # 内置哈希是安装器自带的信任锚，直接用它对下载文件做校验，不再额外等待网络。
        return [pscustomobject]@{ Hash = $known.ToLowerInvariant(); Verified = $true }
    }

    $sources = @(
        "https://npmmirror.com/mirrors/node/$Version/SHASUMS256.txt",
        "https://nodejs.org/dist/$Version/SHASUMS256.txt"
    )
    $found = @()
    foreach ($source in $sources) {
        try {
            $text = [string](Invoke-EnvHttpGet -Uri $source -TimeoutSec 15 -Headers @{ 'User-Agent' = 'deepseek-harness-windows-installer' })
            $pattern = '^([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($ArchiveName) + '\s*$'
            foreach ($line in ($text -split '\r?\n')) {
                if ($line -match $pattern) {
                    $found += $Matches[1].ToLowerInvariant()
                    break
                }
            }
        } catch {
            Write-Notice (T ("无法读取校验文件 {0}：{1}" -f $source, $_.Exception.Message) ("Cannot read checksum file {0}: {1}" -f $source, $_.Exception.Message))
        }
    }

    $unique = @($found | Select-Object -Unique)
    if ($unique.Count -gt 1) {
        throw (T ("不同来源的 SHA-256 不一致，已停止安装：{0}" -f ($unique -join ', ')) ("SHA-256 differs across sources, aborting: {0}" -f ($unique -join ', ')))
    }
    if ($unique.Count -eq 1) {
        return [pscustomobject]@{ Hash = $unique[0]; Verified = $true }
    }
    Write-Notice (T ("暂时无法获取 {0} 的官方 SHA-256，本次仅校验 ZIP 结构。" -f $ArchiveName) ("Cannot fetch official SHA-256 for {0}; only ZIP structure will be checked." -f $ArchiveName))
    return [pscustomobject]@{ Hash = $null; Verified = $false }
}

function Get-CurlExecutable {
    if ($Global:CurlExecutableProbed) {
        return $Global:CachedCurlExecutable
    }
    $Global:CurlExecutableProbed = $true
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($null -eq $curl) {
        $Global:CachedCurlExecutable = $null
        return $null
    }

    # 部分 Windows 10 自带 curl 7.55.1，缺少 --ssl-revoke-best-effort。
    # 探测一次避免传错参数直接退出码 2。
    $supportsRevokeBestEffort = $false
    # 探测失败也必须还原 $ErrorActionPreference，否则整个进程会退化成非终止错误，
    # 后续 Remove-Item / Move-Item 失败时不再抛错。
    $savedErrorAction = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $help = (& $curl.Source --help all 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) {
            $help = (& $curl.Source --help 2>&1 | Out-String)
        }
        $supportsRevokeBestEffort = $help -match 'ssl-revoke-best-effort'
    } catch {
        $supportsRevokeBestEffort = $false
    } finally {
        $ErrorActionPreference = $savedErrorAction
    }

    $Global:CachedCurlExecutable = [pscustomobject]@{
        Path = $curl.Source
        SupportsRevokeBestEffort = $supportsRevokeBestEffort
    }
    return $Global:CachedCurlExecutable
}

function Invoke-SingleDownload {
    param(
        [string]$Uri,
        [string]$Destination
    )

    $curl = Get-CurlExecutable
    if ($null -ne $curl) {
        $isOutputRedirected = $false
        try { $isOutputRedirected = [Console]::IsOutputRedirected } catch {}
        $isInteractive = ($env:DSH_SETUP_NONINTERACTIVE -ne '1' -and -not $isOutputRedirected)
        # --speed-limit/--speed-time 用来给"连上了但几乎不动"的链路兜底：
        # 只设 --connect-timeout 的话，服务器接受连接后不再吐数据会永久挂住，
        # 机房里的半死网络很容易复现。低于 1 KB/s 持续 2 分钟才放弃，
        # 不会误杀正常但慢速的下载。
        $curlArguments = @('--location', '--fail', '--retry', '3', '--retry-delay', '2',
            '--connect-timeout', '20', '--speed-limit', '1024', '--speed-time', '120')
        if ($isInteractive) {
            $curlArguments += '--progress-bar'
        } else {
            $curlArguments += @('--silent', '--show-error')
        }
        if ($curl.SupportsRevokeBestEffort) {
            $curlArguments += '--ssl-revoke-best-effort'
        }
        $curlArguments += @('--output', $Destination, $Uri)

        $savedErrorAction = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            & $curl.Path @curlArguments
            $curlExitCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $savedErrorAction
        }

        if ($curlExitCode -eq 0) {
            return
        }
        Write-Notice (T ("curl 下载失败（退出码 {0}），改用系统下载组件重试。" -f $curlExitCode) ("curl download failed (exit code {0}), retrying with system web client." -f $curlExitCode))
    }

    Invoke-EnvHttpGet -Uri $Uri -OutFile $Destination -TimeoutSec 120
}

function Test-ZipArchive {
    param([string]$Path)

    # 代理错误页、截断文件等也可能"存在且非空"。只校验 PK 魔数不够：被截断的
    # zip 头部仍然以 PK\x03\x04 开头，却要到解压阶段才失败，那时
    # 已经不会再尝试下一个下载源。因此同时要求尾部存在中央目录结束记录
    # (PK\x05\x06)，才能判定为完整可解压的压缩包。
    try {
        $stream = [IO.File]::OpenRead($Path)
        try {
            if ($stream.Length -lt 22) {
                return $false
            }

            $header = New-Object byte[] 4
            $read = $stream.Read($header, 0, 4)
            if ($read -ne 4 -or $header[0] -ne 0x50 -or $header[1] -ne 0x4B -or $header[2] -ne 0x03 -or $header[3] -ne 0x04) {
                return $false
            }

            # EOCD 记录固定 22 字节，其后最多 64KB 注释，向后扫这段窗口即可。
            $windowSize = [int][Math]::Min(66560, $stream.Length)
            $stream.Position = $stream.Length - $windowSize
            $tail = New-Object byte[] $windowSize
            $filled = 0
            while ($filled -lt $windowSize) {
                $chunk = $stream.Read($tail, $filled, $windowSize - $filled)
                if ($chunk -le 0) { break }
                $filled += $chunk
            }
            for ($i = $filled - 22; $i -ge 0; $i--) {
                if ($tail[$i] -eq 0x50 -and $tail[$i + 1] -eq 0x4B -and $tail[$i + 2] -eq 0x05 -and $tail[$i + 3] -eq 0x06) {
                    # 结束记录必须紧贴文件末尾：22 字节固定头 + 可选注释长度。
                    # 只认签名不看位置的话，一个"中间恰好出现 PK\x05\x06"的
                    # 残缺文件也会被判为完整压缩包。
                    $commentLength = [int]$tail[$i + 20] + ([int]$tail[$i + 21] * 256)
                    if (($i + 22 + $commentLength) -eq $filled) {
                        return $true
                    }
                }
            }
            return $false
        } finally {
            $stream.Dispose()
        }
    } catch {
        return $false
    }
}

function Get-Sha256Hex {
    param([string]$Path)

    # 直接用 .NET 计算 SHA-256，不依赖 Get-FileHash cmdlet 或模块自动加载，
    # 避免跨 PowerShell 版本的 PSModulePath 干扰或精简环境缺少该模块时
    # 误报为下载失败，且速度更快。
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = $null
    try {
        $stream = [IO.File]::OpenRead($Path)
        $digest = $sha.ComputeHash($stream)
    } finally {
        if ($null -ne $stream) { try { $stream.Dispose() } catch {} }
        try { $sha.Dispose() } catch {}
    }
    return ([BitConverter]::ToString($digest)).Replace('-', '').ToLowerInvariant()
}

function Invoke-FileDownload {
    param(
        [string[]]$Uris,
        [string]$Destination,
        [string]$ExpectedSha256 = ''
    )

    # 下载失败与校验失败必须分开统计：两者的排障方向完全不同（网络 vs 镜像/
    # 代理篡改），混成一句"下载地址失败"会把用户带偏。
    $lastError = $null
    $downloadFailures = 0
    $checksumFailures = 0
    $sequence = @($Uris | Select-Object -Unique)
    $total = $sequence.Count
    $index = 0

    foreach ($uri in $sequence) {
        $index++
        if (Test-Path -LiteralPath $Destination) {
            Remove-Item -LiteralPath $Destination -Force
        }

        Write-Info (T ("正在下载：{0}" -f $uri) ("Downloading: {0}" -f $uri))
        try {
            Invoke-SingleDownload -Uri $uri -Destination $Destination
        } catch {
            $downloadFailures++
            $lastError = $_.Exception.Message
            Write-Notice (T ("下载失败（{0}/{1}），尝试下一个地址：{2}" -f $index, $total, $_.Exception.Message) ("Download failed ({0}/{1}), trying next URL: {2}" -f $index, $total, $_.Exception.Message))
            continue
        }

        # 文件已落盘，下面只做完整性校验；任何失败都归类为"校验失败"。
        try {
            $file = Get-Item -LiteralPath $Destination -ErrorAction Stop
            if ($file.Length -le 0) {
                throw (T '下载结果为空文件' 'Downloaded file is empty.')
            }
            if (-not (Test-ZipArchive -Path $Destination)) {
                throw (T '下载结果不是有效的 Node.js 压缩包（可能被代理或镜像改写）' 'Downloaded file is not a valid Node.js zip archive (possibly rewritten by a proxy or mirror).')
            }
            if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
                $actualHash = Get-Sha256Hex -Path $Destination
                $wantedHash = $ExpectedSha256.ToLowerInvariant()
                if ($actualHash -ne $wantedHash) {
                    throw (T ("SHA-256 不匹配：期望 {0}，实际 {1}" -f $wantedHash, $actualHash) ("SHA-256 mismatch: expected {0}, got {1}" -f $wantedHash, $actualHash))
                }
                Write-Ok (T 'Node.js 压缩包 SHA-256 校验通过' 'Node.js archive SHA-256 verified')
            } else {
                Write-Notice (T '未取得官方 SHA-256，本次仅校验压缩包结构' 'No official SHA-256 available; only the archive structure was checked')
            }
            return
        } catch {
            $checksumFailures++
            $lastError = $_.Exception.Message
            Write-Notice (T ("完整性校验未通过（{0}/{1}），已放弃该下载源：{2}" -f $index, $total, $_.Exception.Message) ("Integrity check failed ({0}/{1}), discarding this source: {2}" -f $index, $total, $_.Exception.Message))
            if (Test-Path -LiteralPath $Destination) {
                try { Remove-Item -LiteralPath $Destination -Force } catch {}
            }
        }
    }

    $detail = if ([string]::IsNullOrWhiteSpace($lastError)) { '' } else { T ("最近错误：{0}" -f $lastError) ("Last error: {0}" -f $lastError) }
    if ($checksumFailures -gt 0) {
        throw (T ("所有下载源均未通过完整性校验（下载失败 {0} 次，校验失败 {1} 次）。文件已下载但内容不可信，请检查代理或镜像后重试。{2}" -f $downloadFailures, $checksumFailures, $detail) ("Every download source failed the integrity check ({0} download failure(s), {1} checksum failure(s)). The file arrived but its content is untrusted; check the proxy or mirror and retry. {2}" -f $downloadFailures, $checksumFailures, $detail))
    }
    throw (T ("所有 Node.js 下载地址均不可用，请检查网络连接后重试。{0}" -f $detail) ("All Node.js download URLs failed. Please check network and retry. {0}" -f $detail))
}

function Invoke-NativeCapture {
    param(
        [string]$Executable,
        [string[]]$Arguments = @()
    )
    $savedErrorAction = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $lines = @(& $Executable @Arguments 2>&1 | ForEach-Object { [string]$_ })
        $output = ([string]::Join([Environment]::NewLine, $lines)).Trim()
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $savedErrorAction
    }
    return [pscustomobject]@{
        ExitCode = [int]$code
        Output   = $output
    }
}

function Expand-ZipArchiveSafely {
    param(
        [string]$ArchivePath,
        [string]$DestinationPath
    )
    Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    $destFull = [IO.Path]::GetFullPath($DestinationPath)
    $destPrefix = if ($destFull.EndsWith([IO.Path]::DirectorySeparatorChar) -or $destFull.EndsWith([IO.Path]::AltDirectorySeparatorChar)) {
        $destFull
    } else {
        $destFull + [IO.Path]::DirectorySeparatorChar
    }
    $zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
    try {
        # 逐条校验规范化后的目标路径，作为防御纵深拦截 Zip-Slip（兼容未打补丁的旧版 .NET Framework）。
        foreach ($entry in $zip.Entries) {
            if ([IO.Path]::IsPathRooted($entry.FullName)) {
                throw (T ("ZIP 压缩包包含绝对路径，已拒绝解压：{0}" -f $entry.FullName) ("ZIP archive contains a rooted entry path: {0}" -f $entry.FullName))
            }
            $entryTarget = [IO.Path]::GetFullPath([IO.Path]::Combine($destFull, $entry.FullName))
            $isDirEntry = ([string]::IsNullOrEmpty($entry.Name) -and ($entry.FullName.EndsWith('/') -or $entry.FullName.EndsWith('\')))
            $withinRoot = $entryTarget.StartsWith($destPrefix, [StringComparison]::OrdinalIgnoreCase) -or ($isDirEntry -and $entryTarget.Equals($destFull, [StringComparison]::OrdinalIgnoreCase))
            if (-not $withinRoot) {
                throw (T ("ZIP 压缩包包含越界路径，已拒绝解压：{0}" -f $entry.FullName) ("ZIP archive contains an entry escaping the target directory: {0}" -f $entry.FullName))
            }
        }
        foreach ($entry in $zip.Entries) {
            $entryTarget = [IO.Path]::GetFullPath([IO.Path]::Combine($destFull, $entry.FullName))
            if ([string]::IsNullOrEmpty($entry.Name) -and ($entry.FullName.EndsWith('/') -or $entry.FullName.EndsWith('\'))) {
                [void][IO.Directory]::CreateDirectory($entryTarget)
                continue
            }
            $parentDir = [IO.Path]::GetDirectoryName($entryTarget)
            if (-not [string]::IsNullOrEmpty($parentDir)) {
                [void][IO.Directory]::CreateDirectory($parentDir)
            }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $entryTarget, $true)
        }
    } finally {
        $zip.Dispose()
    }
}

function Install-PortableNode {
    param([string]$Architecture)

    $release = Get-LatestNodeRelease -Architecture $Architecture
    $version = $release.Version
    $archiveName = "node-$version-win-$Architecture.zip"
    # 临时文件保持 .zip 扩展名，.node-tmp- 前缀用于运行前自动清扫上次中断的残留。
    $archivePath = Join-Path $RuntimeRoot (".node-tmp-{0}" -f $archiveName)
    $stagingRoot = Join-Path $RuntimeRoot (".node-install-{0}" -f $PID)
    $backupRoot = Join-Path $RuntimeRoot (".node-backup-{0}" -f $PID)
    $expandedNode = Join-Path $stagingRoot "node-$version-win-$Architecture"
    $downloadUris = @(
        "https://npmmirror.com/mirrors/node/$version/$archiveName",
        "https://nodejs.org/dist/$version/$archiveName"
    )

    Write-PipelineStep (T ("[1/3] 下载并准备便携 Node.js {0}（{1}）" -f $version, $Architecture) ("[1/3] Download & prepare portable Node.js {0} ({1})" -f $version, $Architecture))
    New-Item -ItemType Directory -Path $RuntimeRoot -Force | Out-Null

    $archiveHash = Get-NodeArchiveHash -Version $version -ArchiveName $archiveName
    try {
        Invoke-FileDownload -Uris $downloadUris -Destination $archivePath -ExpectedSha256 $archiveHash.Hash
        Write-Info (T '正在解压 Node.js 压缩包...' 'Extracting Node.js zip archive...')
        if (Test-Path -LiteralPath $stagingRoot) {
            Remove-Item -LiteralPath $stagingRoot -Recurse -Force
        }
        New-Item -ItemType Directory -Path $stagingRoot -Force | Out-Null
        # 使用 .NET ZipFile 替代 Expand-Archive，并逐条校验解压目标路径防止路径穿越：
        # 不依赖 Archive 模块自动加载，且解压更快。
        Expand-ZipArchiveSafely -ArchivePath $archivePath -DestinationPath $stagingRoot

        $stagedNode = Join-Path $expandedNode 'node.exe'
        $stagedNpm = Join-Path $expandedNode 'npm.cmd'
        if (-not (Test-Path -LiteralPath $stagedNode -PathType Leaf) -or -not (Test-Path -LiteralPath $stagedNpm -PathType Leaf)) {
            throw (T 'Node.js 压缩包解压后缺少 node.exe 或 npm.cmd' 'Node.js archive extraction missing node.exe or npm.cmd.')
        }

        $nodeProbe = Invoke-NativeCapture -Executable $stagedNode -Arguments @('--version')
        if ($nodeProbe.ExitCode -ne 0 -or $nodeProbe.Output -ne $version) {
            throw (T ("Node.js 自检失败，期望 {0}，实际输出 {1}" -f $version, $nodeProbe.Output) ("Node.js probe failed, expected {0}, got {1}" -f $version, $nodeProbe.Output))
        }

        $npmProbe = Invoke-NativeCapture -Executable $stagedNpm -Arguments @('--version')
        if ($npmProbe.ExitCode -ne 0 -or -not (Test-MinimumVersion $npmProbe.Output $MinimumNpmVersion)) {
            throw (T ("暂存便携 npm 版本不符合白名单要求（需要 >= {0}，实际 {1}）。" -f $MinimumNpmVersion, $npmProbe.Output) ("Staged portable npm does not satisfy allow-scripts requirement (need >= {0}, got {1})." -f $MinimumNpmVersion, $npmProbe.Output))
        }

        if (Test-Path -LiteralPath $backupRoot) {
            Remove-Item -LiteralPath $backupRoot -Recurse -Force
        }
        if (Test-Path -LiteralPath $NodeRoot) {
            Move-Item -LiteralPath $NodeRoot -Destination $backupRoot
        }

        try {
            Move-Item -LiteralPath $expandedNode -Destination $NodeRoot
        } catch {
            if (-not (Test-Path -LiteralPath $NodeRoot) -and (Test-Path -LiteralPath $backupRoot)) {
                try {
                    Move-Item -LiteralPath $backupRoot -Destination $NodeRoot -ErrorAction Stop
                } catch {
                    Write-Notice (T ("回滚旧版 Node.js 运行时失败（备份仍保留在 {0}）：{1}" -f $backupRoot, $_.Exception.Message) ("Failed to roll back previous Node.js runtime (backup remains at {0}): {1}" -f $backupRoot, $_.Exception.Message))
                }
            }
            throw
        }

        if (Test-Path -LiteralPath $backupRoot) {
            try {
                Remove-Item -LiteralPath $backupRoot -Recurse -Force -ErrorAction Stop
            } catch {
                Write-Notice (T ("旧运行时备份暂未清理（稍后会自动回收）：{0}" -f $_.Exception.Message) ("Could not remove old runtime backup yet (will be cleaned later): {0}" -f $_.Exception.Message))
            }
        }
        Write-Ok (T ("便携 Node.js {0} 安装完成（来源: {1}）" -f $version, (Get-DisplayName $release.Name)) ("Portable Node.js {0} installed (source: {1})" -f $version, (Get-DisplayName $release.Name)))
    } finally {
        if (Test-Path -LiteralPath $archivePath) {
            try { Remove-Item -LiteralPath $archivePath -Force -ErrorAction SilentlyContinue } catch {}
        }
        if (Test-Path -LiteralPath $stagingRoot) {
            try { Remove-Item -LiteralPath $stagingRoot -Recurse -Force -ErrorAction SilentlyContinue } catch {}
        }
    }
}

function Remove-StaleRuntimeArtifacts {
    # 安装中途被强制关闭（窗口被杀、断电等）会留下 .node-install-* / .node-backup-* /
    # *.download 残留，平时只有 --clean 全量重置才能清掉。这里在每次运行开始时自动
    # 清扫 1 小时前的旧残留；只放行当前进程自己的暂存目录，1 小时阈值是为了
    # 不误删并行实例正在使用的文件。
    if (-not (Test-Path -LiteralPath $RuntimeRoot -PathType Container)) {
        return
    }
    $deadline = (Get-Date).AddHours(-1)
    $currentArtifacts = @(
        (".node-install-{0}" -f $PID),
        (".node-backup-{0}" -f $PID)
    )
    $stale = Get-ChildItem -LiteralPath $RuntimeRoot -Force -ErrorAction SilentlyContinue | Where-Object {
        ($_.Name -like '.node-install-*' -or $_.Name -like '.node-backup-*' -or $_.Name -like '.node-tmp-*' -or $_.Name -like '*.download') -and
        ($currentArtifacts -notcontains $_.Name) -and
        ($_.LastWriteTime -lt $deadline)
    }
    foreach ($item in $stale) {
        try {
            Remove-Item -LiteralPath $item.FullName -Recurse -Force
            Write-Info (T ("已自动清理上次运行残留：{0}" -f $item.Name) ("Auto-cleaned leftover from a previous run: {0}" -f $item.Name))
        } catch {
            # 残留文件仍被占用时跳过，不影响本次安装。
        }
    }
}

function Ensure-PortableNode {
    Remove-StaleRuntimeArtifacts
    $swNode = [Diagnostics.Stopwatch]::StartNew()
    $architecture = Get-MachineArchitecture
    if ((Test-Path -LiteralPath $NodeExe -PathType Leaf) -and (Test-Path -LiteralPath $NpmCmd -PathType Leaf)) {
        try {
            $nodeProbe = Invoke-NativeCapture -Executable $NodeExe -Arguments @('--version')
            $npmProbe = Invoke-NativeCapture -Executable $NpmCmd -Arguments @('--version')
            $version = $nodeProbe.Output
            $npmVer = $npmProbe.Output
            if ($nodeProbe.ExitCode -eq 0 -and $npmProbe.ExitCode -eq 0 -and ($version -match '^v\d+\.\d+\.\d+$') -and (Test-SupportedNodeVersion $version) -and (Test-MinimumVersion $npmVer $MinimumNpmVersion)) {
                $swNode.Stop()
                Write-TimedLine -Prefix "  ● [1/3] " -Title (T ("便携 Node.js 运行时就绪 ({0} {1})" -f $version, $architecture) ("Portable Node.js runtime ready ({0} {1})" -f $version, $architecture)) -ElapsedMs $swNode.ElapsedMilliseconds
                return [pscustomobject]@{ Version = $version; NpmVersion = $npmVer; Architecture = $architecture }
            }
            Write-Notice (T ("现有便携运行时低于 dsh 要求（Node ^24.22.3 或 >=26.13.1，npm >= {0}），正在自动重建。" -f $MinimumNpmVersion) ("Existing portable runtime is below dsh requirements (Node ^24.22.3 or >=26.13.1, npm >= {0}); rebuilding automatically." -f $MinimumNpmVersion))
        } catch {
            Write-Notice (T '现有便携 Node.js 无法运行，正在自动重新准备。' 'Existing portable Node.js failed to run, re-preparing automatically.')
        }
    }

    Install-PortableNode -Architecture $architecture
    $swNode.Stop()
    $nodeProbe = Invoke-NativeCapture -Executable $NodeExe -Arguments @('--version')
    $npmProbe = Invoke-NativeCapture -Executable $NpmCmd -Arguments @('--version')
    $version = $nodeProbe.Output
    $npmVer = $npmProbe.Output
    if ($nodeProbe.ExitCode -ne 0 -or -not (Test-SupportedNodeVersion $version)) {
        throw (T ("便携 Node.js 版本不符合 dsh 要求（需要 ^24.22.3 或 >=26.13.1，实际 {0}）。" -f $version) ("Portable Node.js version does not satisfy dsh requirements (need ^24.22.3 or >=26.13.1, got {0})." -f $version))
    }
    if ($npmProbe.ExitCode -ne 0 -or -not (Test-MinimumVersion $npmVer $MinimumNpmVersion)) {
        throw (T ("便携 npm 版本仍低于依赖白名单要求（需要 >= {0}，实际 {1}）。" -f $MinimumNpmVersion, $npmVer) ("Portable npm is still below the allow-scripts requirement (need >= {0}, got {1})." -f $MinimumNpmVersion, $npmVer))
    }
    Write-TimedLine -Prefix "  ● [1/3] " -Title (T ("便携 Node.js 安装部署完成 ({0} {1})" -f $version, $architecture) ("Portable Node.js installed ({0} {1})" -f $version, $architecture)) -ElapsedMs $swNode.ElapsedMilliseconds
    return [pscustomobject]@{ Version = $version; NpmVersion = $npmVer; Architecture = $architecture }
}

function Invoke-NpmWithOutput {
    param([string[]]$Arguments)

    # 保留一份完整输出：失败时用来判断是哪一类错误（白名单拦截 / 网络 / 其他），
    # 只把退出码抛给用户的话，遇到"上游新增带安装脚本的依赖"完全无法定位。
    $collected = New-Object System.Text.StringBuilder
    $Global:LastNpmOutput = ''
    $savedErrorAction = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $NpmCmd @Arguments 2>&1 | ForEach-Object {
            [void]$collected.AppendLine([string]$_)
            if ($Global:InPipeline) {
                # npm 的行内输出统一挂到流水线左边框内，保持卡片视觉连续；
                # 警告与错误按级别着色，避免淹没在 DarkGray 的细节里。
                $lineColor = 'DarkGray'
                if ("$_" -match 'npm (err|error)') {
                    $lineColor = 'Red'
                } elseif ("$_" -match 'npm warn') {
                    $lineColor = 'Yellow'
                }
                Write-Host ("  │  │  {0}" -f $_) -ForegroundColor $lineColor
            } else {
                Write-Host $_
            }
        }
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $savedErrorAction
        $Global:LastNpmOutput = $collected.ToString()
    }
    return [int]$code
}

function New-DshNpmArguments {
    param(
        [string]$Command,
        [string]$Target,
        [string]$Registry = ''
    )

    $arguments = @(
        '--userconfig', $NpmConfig,
        '--cache', $NpmCache,
        $Command, '--global', $Target,
        '--prefix', $NodeRoot,
        "--allow-scripts=$AllowedInstallScripts",
        '--strict-allow-scripts=true',
        '--no-fund',
        '--no-audit'
    )
    if (-not [string]::IsNullOrWhiteSpace($Registry)) {
        $arguments += "--registry=$Registry"
    }
    return $arguments
}

function Invoke-DshInstall {
    param(
        [string]$Version,
        [string]$Registry
    )

    # 极速模式等离线路径拿不到 Registry 时兜底到官方源，避免把空的 --registry= 传给 npm。
    if ([string]::IsNullOrWhiteSpace($Registry)) {
        $Registry = 'https://registry.npmjs.org'
    }

    $arguments = New-DshNpmArguments -Command 'install' -Target "@deepseek-ai/dsh@$Version" -Registry $Registry
    $arguments += '--prefer-online'
    return (Invoke-NpmWithOutput -Arguments $arguments)
}

function Invoke-DshRebuild {
    param([string]$Registry = '')

    $arguments = New-DshNpmArguments -Command 'rebuild' -Target '@deepseek-ai/dsh' -Registry $Registry
    return (Invoke-NpmWithOutput -Arguments $arguments)
}

function Test-NpmAllowListBlocked {
    param([string]$Output)
    if ([string]::IsNullOrWhiteSpace($Output)) { return $false }
    return ($Output -match '(?im)^\s*npm\s+(?:err!|error)(?=\s|$).*(STRICTALLOWSCRIPTS|allowScripts|allow-scripts)')
}

function Invoke-NodeProbe {
    param(
        [string]$JavaScript,
        [string]$Argument
    )

    return (Invoke-NativeCapture -Executable $NodeExe -Arguments @('-e', $JavaScript, $Argument))
}

function Find-DshDependencyDirectory {
    param([string]$Name)

    $dshPackageRoot = Split-Path -Parent $DshManifest
    $candidates = @(
        (Join-Path (Join-Path $dshPackageRoot 'node_modules') $Name),
        (Join-Path (Join-Path $NodeRoot 'node_modules') $Name)
    )

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath (Join-Path $candidate 'package.json') -PathType Leaf) {
            return $candidate
        }
    }

    throw (T "没有找到 dsh 运行依赖：$Name" "Cannot find dsh runtime dependency: $Name")
}

function Test-DshRuntimeDependencies {
    try {
        $koffiRoot = Find-DshDependencyDirectory -Name 'koffi'
        $koffiProbe = Invoke-NodeProbe -JavaScript "require(process.argv[1]); process.stdout.write('ok')" -Argument $koffiRoot
        if ($koffiProbe.ExitCode -ne 0) {
            return [pscustomobject]@{ Ok = $false; Message = (T ("Koffi 加载失败：{0}" -f $koffiProbe.Output) ("Koffi failed to load: {0}" -f $koffiProbe.Output)) }
        }

        $ptyRoot = Find-DshDependencyDirectory -Name 'node-pty'
        $ptyScript = "const p=require(process.argv[1]);const c=p.spawn(process.env.ComSpec||'cmd.exe',['/d','/c','echo DSH_PTY_PROBE'],{name:'xterm',cols:80,rows:24,cwd:process.cwd(),env:process.env});let out='';const t=setTimeout(()=>{try{c.kill()}catch{}process.exit(21)},5000);c.onData(d=>out+=d);c.onExit(e=>{clearTimeout(t);process.exit(e.exitCode===0&&out.includes('DSH_PTY_PROBE')?0:22)});"
        $ptyProbe = Invoke-NodeProbe -JavaScript $ptyScript -Argument $ptyRoot
        if ($ptyProbe.ExitCode -ne 0) {
            return [pscustomobject]@{ Ok = $false; Message = (T ("伪终端自检失败，退出码 {0}：{1}" -f $ptyProbe.ExitCode, $ptyProbe.Output) ("PTY probe failed with exit code {0}: {1}" -f $ptyProbe.ExitCode, $ptyProbe.Output)) }
        }

        return [pscustomobject]@{ Ok = $true; Message = (T 'Koffi 原生模块与 Windows 伪终端均运行正常' 'Koffi native module and Windows PTY both work') }
    } catch {
        return [pscustomobject]@{ Ok = $false; Message = $_.Exception.Message }
    }
}

function Ensure-LatestDsh {
    $swDsh = [Diagnostics.Stopwatch]::StartNew()

    New-Item -ItemType Directory -Path $RuntimeRoot -Force | Out-Null
    $npmConfigText = [string]::Join([Environment]::NewLine, @('fund=false', 'audit=false', 'update-notifier=false', ''))
    [IO.File]::WriteAllText($NpmConfig, $npmConfigText, $utf8)

    $installed = Get-InstalledDshVersion

    $swNet = [Diagnostics.Stopwatch]::StartNew()
    $release = Get-LatestDshRelease -InstalledVersion $installed
    $swNet.Stop()

    if ($null -eq $release) {
        throw (T '无法连接 npm 官方仓库或国内镜像，且本机暂无可用安装版本。请检查网络或代理设置。' 'Cannot connect to npm official or mirror registry, and no local installation found. Please check network/proxy.')
    }

    if (-not $release.Skipped) {
        Write-TimedLine -Prefix "    ├─ " -Title (T "npm 官方与国内镜像并发竞速" "npm official & mirror parallel race") -ElapsedMs $swNet.ElapsedMilliseconds
    }

    $expectedVersion = $release.Latest
    $forceReinstall = ($env:DSH_SETUP_REINSTALL -eq '1')
    if ($release.Skipped -and -not $forceReinstall) {
        # 跳过在线更新或进入离线模式
    } elseif ($installed -eq $release.Latest -and (Test-Path -LiteralPath $DshCmd -PathType Leaf) -and -not $forceReinstall) {
        # 已是最新版
    } else {
        if ($forceReinstall -and ($installed -eq $release.Latest)) {
            Write-Info (T ("强制重装模式：正在重新部署当前最新版本 {0}..." -f $release.Latest) ("Force reinstall: redeploying latest version {0}..." -f $release.Latest))
        } elseif ($null -eq $installed) {
            Write-Info (T ("正在通过{0}安装 {1}，首次安装需拉取并配置依赖，请稍候..." -f (Get-DisplayName $release.Source), $release.Latest) ("Installing {1} via {0}, please wait..." -f (Get-DisplayName $release.Source), $release.Latest))
        } else {
            Write-Info (T ("正在通过{0}把版本从 {1} 更新至 {2}..." -f (Get-DisplayName $release.Source), $installed, $release.Latest) ("Updating version from {1} to {2} via {0}..." -f (Get-DisplayName $release.Source), $installed, $release.Latest))
        }

        $swInstall = [Diagnostics.Stopwatch]::StartNew()
        $exitCode = Invoke-DshInstall -Version $release.Latest -Registry $release.Registry
        # 白名单拦截是依赖树本身的问题，换仓库重试只会再失败一次，直接跳过。
        $allowListBlocked = Test-NpmAllowListBlocked -Output $Global:LastNpmOutput
        if ($exitCode -ne 0 -and -not $allowListBlocked -and $release.FallbackRegistry -and $release.FallbackRegistry -ne $release.Registry) {
            Write-Notice (T '国内镜像安装遇到异常，正在改用 npm 官方仓库自动重试...' 'Mirror install encountered an issue, retrying with official npm registry...')
            $exitCode = Invoke-DshInstall -Version $release.Latest -Registry $release.FallbackRegistry
            $allowListBlocked = Test-NpmAllowListBlocked -Output $Global:LastNpmOutput
        }
        $swInstall.Stop()
        if ($exitCode -ne 0) {
            if ($allowListBlocked) {
                # 把 npm 报出的包名原样带出来，用户/维护者才知道该核查谁。
                $blockedNames = @([regex]::Matches($Global:LastNpmOutput, '(?im)^\s*npm\s+(?:err!|error)\s+(\S+@\S+)\s+\(') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
                $nameHint = if ($blockedNames.Count -gt 0) { $blockedNames -join ', ' } else { 'unknown' }
                throw (T ("npm 安装被安装脚本白名单拦截：上游依赖新增了生命周期脚本，安装器按安全策略拒绝执行。涉及包：{0}。请核查这些包的来源与脚本内容，确认安全后把它们加入 dsh-setup.bat 的 `$AllowedInstallScripts 后重试。" -f $nameHint) ("npm install was blocked by the install-script allowlist: the upstream dependency tree added a lifecycle script and the installer refuses to run it. Packages: {0}. Verify their origin and script contents, then add them to `$AllowedInstallScripts in dsh-setup.bat and retry." -f $nameHint))
            }
            throw (T ("npm 安装 dsh 失败，退出码：{0}" -f $exitCode) ("npm install dsh failed with exit code: {0}" -f $exitCode))
        }
        Write-TimedLine -Prefix "    ├─ " -Title (T ("拉取并安装核心组件 (v{0})" -f $release.Latest) ("Fetch and install core package (v{0})" -f $release.Latest)) -ElapsedMs $swInstall.ElapsedMilliseconds
    }

    $verifiedVersion = Get-InstalledDshVersion
    if ($verifiedVersion -ne $expectedVersion) {
        throw (T ("安装后版本校验失败，期望 {0}，实际 {1}" -f $expectedVersion, $verifiedVersion) ("Post-install version mismatch, expected {0}, got {1}" -f $expectedVersion, $verifiedVersion))
    }
    if (-not (Test-Path -LiteralPath $DshCmd -PathType Leaf)) {
        throw (T ("未找到启动文件：{0}" -f $DshCmd) ("Executable not found: {0}" -f $DshCmd))
    }

    $cliProbe = Invoke-NativeCapture -Executable $DshCmd -Arguments @('--version')
    $cliOutput = $cliProbe.Output
    if ($cliProbe.ExitCode -ne 0) {
        throw (T ("dsh --version 运行失败：{0}" -f $cliOutput) ("dsh --version execution failed: {0}" -f $cliOutput))
    }
    $cliLines = @($cliOutput -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($cliLines.Count -eq 0) {
        throw (T 'dsh --version 没有返回版本号' 'dsh --version returned no version string.')
    }
    # 不要盲取最后一行：只要 dsh 在版本号前后打印任何提示（弃用警告、更新提醒），
    # 末尾就不再是版本号。按语义找第一个形如 x.y.z 的行。
    $versionLine = $cliLines | Where-Object { $_ -match '^[vV]?\d+\.\d+\.\d+([-+].*)?$' } | Select-Object -First 1
    if ([string]::IsNullOrWhiteSpace($versionLine)) {
        throw (T ("dsh --version 的输出里找不到版本号：{0}" -f $cliOutput) ("No version number found in dsh --version output: {0}" -f $cliOutput))
    }
    $cliVersion = ($versionLine.Trim() -replace '^[vV]', '')
    if ($cliVersion -ne $verifiedVersion) {
        throw (T ("dsh 命令版本校验失败，包版本 {0}，命令输出 {1}" -f $verifiedVersion, $cliVersion) ("dsh version check failed: package {0}, CLI output {1}" -f $verifiedVersion, $cliVersion))
    }

    # 深度自检原生依赖
    $swProbe = [Diagnostics.Stopwatch]::StartNew()
    $runtimeProbe = Test-DshRuntimeDependencies
    if (-not $runtimeProbe.Ok) {
        Write-Notice (T ("运行依赖自检未通过，正在尝试自动修复：{0}" -f $runtimeProbe.Message) ("Runtime probe failed, attempting automatic repair: {0}" -f $runtimeProbe.Message))
        $rebuildExit = Invoke-DshRebuild -Registry $release.Registry
        if ($rebuildExit -ne 0 -and -not [string]::IsNullOrWhiteSpace($release.FallbackRegistry) -and $release.FallbackRegistry -ne $release.Registry) {
            Write-Notice (T '依赖修复在首选仓库失败，正在改用备用仓库重试...' 'Dependency repair failed on the preferred registry; retrying with fallback...')
            $rebuildExit = Invoke-DshRebuild -Registry $release.FallbackRegistry
        }
        if ($rebuildExit -ne 0) {
            throw (T ("dsh 依赖修复失败，npm 退出码：{0}" -f $rebuildExit) ("dsh dependency repair failed, npm exit code: {0}" -f $rebuildExit))
        }
        $runtimeProbe = Test-DshRuntimeDependencies
        if (-not $runtimeProbe.Ok) {
            $vcUrl = Get-VcRedistUrl
            throw (T ("dsh 依赖修复后仍未通过自检：{0}。如缺少 VC++ 运行库，请安装：{1}" -f $runtimeProbe.Message, $vcUrl) ("dsh probe failed after rebuild: {0}. If VC++ runtime is missing, install: {1}" -f $runtimeProbe.Message, $vcUrl))
        }
    }
    $swProbe.Stop()
    Write-TimedLine -Prefix "    └─ " -Title (T "Koffi 原生模块与 Windows 伪终端自检" "Koffi native module & Windows PTY probe") -ElapsedMs $swProbe.ElapsedMilliseconds

    $swDsh.Stop()
    Write-TimedLine -Prefix "  ● [2/3] " -Title (T ("DeepSeek Harness 核心组件就绪 (v{0})" -f $verifiedVersion) ("DeepSeek Harness core package ready (v{0})" -f $verifiedVersion)) -ElapsedMs $swDsh.ElapsedMilliseconds

    return [pscustomobject]@{
        Version = $verifiedVersion
        Source  = $release.Source
    }
}

function Test-LocalPortAvailable {
    param(
        [int]$Port,
        [string]$Address = '127.0.0.1'
    )

    $listener = $null
    try {
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Parse($Address), $Port)
        $listener.Start()
        return $true
    } catch {
        return $false
    } finally {
        if ($null -ne $listener) {
            try { $listener.Stop() } catch {}
        }
    }
}

function Get-WebHost {
    if ($env:DSH_SETUP_LAN -eq '1') {
        $lanIp = Get-LocalLanIp
        if ([string]::IsNullOrWhiteSpace($lanIp)) {
            throw (T '已指定 --lan，但未检测到可用的局域网 IPv4 地址。请确认已连接 Wi-Fi 或网线后重试。' '--lan was requested, but no usable LAN IPv4 address was detected. Connect Wi-Fi/Ethernet and retry.')
        }
        return [pscustomobject]@{ Host = $lanIp; IsLan = $true }
    }
    return [pscustomobject]@{ Host = '127.0.0.1'; IsLan = $false }
}

function Get-WebPort {
    param([string]$HostAddress = '127.0.0.1')

    if (-not [string]::IsNullOrWhiteSpace($env:DSH_SETUP_PORT)) {
        $requested = 0
        if (-not [int]::TryParse($env:DSH_SETUP_PORT, [ref]$requested) -or $requested -lt 1 -or $requested -gt 65535) {
            throw (T "指定的端口数值无效：$($env:DSH_SETUP_PORT)" "Invalid port option: $($env:DSH_SETUP_PORT)")
        }
        if (-not (Test-LocalPortAvailable -Port $requested -Address $HostAddress)) {
            throw (T "指定端口 $requested 已被占用；指定端口不会自动顺延，请更换端口，或省略 --port 让安装器在 3080-3099 中自动选择。" "Specified port $requested is already in use. Explicit ports are not auto-shifted; choose another port or omit --port to auto-select from 3080-3099.")
        }
        return $requested
    }

    foreach ($candidate in 3080..3099) {
        if (Test-LocalPortAvailable -Port $candidate -Address $HostAddress) {
            if ($candidate -ne 3080) {
                Write-Notice (T ("默认端口 3080 已被占用，自动选择空闲端口 {0}。" -f $candidate) ("Default port 3080 is in use, switched to free port {0}." -f $candidate))
            }
            return $candidate
        }
    }

    throw (T '端口 3080 到 3099 均被占用，请关闭占用程序后重试。' 'Ports 3080 to 3099 are all in use. Please close conflicting programs and retry.')
}

function Main {
    $Global:SessionStopwatch = [Diagnostics.Stopwatch]::StartNew()
    if (-not [string]::IsNullOrWhiteSpace($env:DSH_SETUP_BAD_ARG)) {
        switch ($env:DSH_SETUP_ARG_CODE) {
            'port-missing-value' {
                throw (T ("参数 {0} 后面需要跟一个端口号，例如 --port 3080。" -f $env:DSH_SETUP_BAD_ARG) ("Option {0} requires a port number, e.g. --port 3080." -f $env:DSH_SETUP_BAD_ARG))
            }
            'lang-missing-value' {
                throw (T ("参数 {0} 后面需要跟语言选项 zh 或 en，例如 --lang en。" -f $env:DSH_SETUP_BAD_ARG) ("Option {0} requires a language option (zh or en), e.g. --lang en." -f $env:DSH_SETUP_BAD_ARG))
            }
            'version-missing-value' {
                throw (T ("参数 {0} 后面需要跟一个版本号，例如 --version 0.4.0-rc.1。" -f $env:DSH_SETUP_BAD_ARG) ("Option {0} requires a version number, e.g. --version 0.4.0-rc.1." -f $env:DSH_SETUP_BAD_ARG))
            }
            default {
                throw (T ("不支持的参数：{0}。请使用 --help 查看支持的完整参数列表。" -f $env:DSH_SETUP_BAD_ARG) ("Unsupported parameter: {0}. Use --help for full options." -f $env:DSH_SETUP_BAD_ARG))
            }
        }
    }
    if ($env:DSH_SETUP_HELP -eq '1') {
        Show-Help
        Wait-ForClose (T '按回车键关闭窗口...' 'Press Enter to exit...')
        $Global:SkipFinalWait = $true
        return
    }
    if (-not [string]::IsNullOrWhiteSpace($env:DSH_SETUP_PORT)) {
        $validatedPort = 0
        if (-not [int]::TryParse($env:DSH_SETUP_PORT, [ref]$validatedPort) -or $validatedPort -lt 1 -or $validatedPort -gt 65535) {
            throw (T "端口参数数值无效：$($env:DSH_SETUP_PORT)（有效范围 1-65535）" "Invalid port parameter: $($env:DSH_SETUP_PORT) (Valid range: 1-65535)")
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($env:DSH_SETUP_LANG) -and $env:DSH_SETUP_LANG -ne 'zh' -and $env:DSH_SETUP_LANG -ne 'en') {
        throw (T "语言参数仅支持 zh 或 en：$($env:DSH_SETUP_LANG)" "Language parameter only supports zh or en: $($env:DSH_SETUP_LANG)")
    }
    if (-not [string]::IsNullOrWhiteSpace($env:DSH_SETUP_VERSION)) {
        $normalizedDshVersion = Get-NormalizedDshVersion $env:DSH_SETUP_VERSION
        if ([string]::IsNullOrWhiteSpace($normalizedDshVersion)) {
            throw (T ("版本参数格式无效：{0}（示例：0.4.0-rc.1）" -f $env:DSH_SETUP_VERSION) ("Invalid version option: {0} (example: 0.4.0-rc.1)" -f $env:DSH_SETUP_VERSION))
        }
        $env:DSH_SETUP_VERSION = $normalizedDshVersion
    }

    if (-not (Enter-SetupMutex)) {
        Write-Host ''
        Write-Fail (T '另一个安装器实例正在运行，本次操作已取消。' 'Another installer instance is already running; this run was canceled.')
        Write-Info (T '请等待另一个窗口完成，或关闭它后重试。' 'Wait for the other window to finish, or close it and retry.')
        $Global:SetupExitCode = 1
        return
    }

    Set-Location -LiteralPath $SetupRoot
    Show-Banner

    # 交互模式下的 3 秒快速操作面板
    $quickAction = Show-QuickActionMenu
    if ($null -ne $quickAction) {
        switch ($quickAction.ToLower()) {
            'f' { $env:DSH_SETUP_FAST = '1' }
            'r' { $env:DSH_SETUP_REINSTALL = '1' }
            'c' { $env:DSH_SETUP_CLEAN = '1'; $Global:CleanFromMenu = $true }
            's' { $env:DSH_SETUP_SHORTCUT = '1' }
            'h' { Show-Help; Wait-ForClose (T '按回车键关闭窗口...' 'Press Enter to exit...'); $Global:SkipFinalWait = $true; return }
            'q' { $Global:SkipFinalWait = $true; return }
        }
    }

    # 清理重置便携运行时指令
    if ($env:DSH_SETUP_CLEAN -eq '1') {
        Write-Step (T '清理便携运行时环境' 'Clean Portable Runtime Environment')
        # 快捷面板按 C 只需一次按键，误触就会丢掉整套运行时；这里补一次确认。
        if ($Global:CleanFromMenu) {
            $answer = ''
            try {
                $answer = [string](Read-Host (T '清理会删除便携运行时（Node.js 与 dsh），下次运行需重新下载。确认清理？(Y/N)' 'This removes the portable runtime (Node.js and dsh); the next run re-downloads it. Continue? (Y/N)'))
            } catch {
                $answer = ''
            }
            if ($answer.Trim() -notmatch '^y') {
                Write-Notice (T '已取消清理，未删除任何文件。' 'Cleanup canceled; nothing was deleted.')
                Wait-ForClose (T '按回车键关闭窗口...' 'Press Enter to exit...')
                $Global:SkipFinalWait = $true
                return
            }
        }
        if (Test-Path -LiteralPath $RuntimeRoot) {
            Write-Info (T ("正在清理目录：{0}..." -f $RuntimeRoot) ("Cleaning directory: {0}..." -f $RuntimeRoot))
            try {
                Remove-Item -LiteralPath $RuntimeRoot -Recurse -Force
                Write-Ok (T '便携运行时已彻底清理完成。下次运行将重新进行全新部署。' 'Portable runtime cleaned. Fresh deployment on next run.')
            } catch {
                Write-Fail (T ("清理失败（请先确保关闭正在运行的 DeepSeek Harness 窗口与服务）：{0}" -f $_.Exception.Message) ("Cleanup failed: {0}" -f $_.Exception.Message))
                # 清理没做成必须反映到退出码，否则自动化脚本会把失败当成功。
                $Global:SetupExitCode = 1
            }
        } else {
            Write-Ok (T '便携运行时目录不存在，无需清理。' 'Portable runtime does not exist, nothing to clean.')
        }
        Wait-ForClose (T '按回车键关闭窗口...' 'Press Enter to exit...')
        $Global:SkipFinalWait = $true
        return
    }

    # 快捷方式创建指令
    if ($env:DSH_SETUP_SHORTCUT -eq '1') {
        Write-Step (T '创建桌面快捷方式' 'Create Desktop Shortcut')
        $shortcutArgs = @()
        if ($env:DSH_SETUP_FAST -eq '1') { $shortcutArgs += '--fast' }
        if ($env:DSH_SETUP_LAN -eq '1') { $shortcutArgs += '--lan' }
        $lnk = New-DesktopShortcut -Arguments ($shortcutArgs -join ' ')
        if ($null -ne $lnk) {
            $modeDesc = if ($shortcutArgs.Count -gt 0) { (T ("（包含 {0} 启动参数）" -f ($shortcutArgs -join ' ')) (" (with {0} args)" -f ($shortcutArgs -join ' '))) } else { '' }
            Write-Ok (T ("已在桌面创建快捷方式{0}：{1}" -f $modeDesc, $lnk) ("Shortcut created{0}: {1}" -f $modeDesc, $lnk))
        } else {
            # 失败原因已由 New-DesktopShortcut 打印，这里只需让退出码可见。
            $Global:SetupExitCode = 1
        }
        Wait-ForClose (T '按回车键关闭窗口...' 'Press Enter to exit...')
        $Global:SkipFinalWait = $true
        return
    }

    # Visual C++ 运行库健康体检
    $vcArch = try { Get-MachineArchitecture } catch { 'x64' }
    if (-not (Test-VcRedistInstalled -Architecture $vcArch)) {
        $vcUrl = Get-VcRedistUrl -Architecture $vcArch
        Write-Notice (T ("未检测到 Visual C++ 2015-2022 运行库，如遇启动异常请安装：{0}" -f $vcUrl) ("Visual C++ runtime not detected. If native probes fail, install: {0}" -f $vcUrl))
    }

    Write-BoxHeader -Title (T '部署流水线' 'Deployment Pipeline') -BadgeText 'PIPELINE' -BadgeBg DarkCyan -BadgeFg Black
    Write-Host '  │' -ForegroundColor DarkCyan
    $Global:InPipeline = $true

    $nodeMeta = Ensure-PortableNode
    $env:PATH = "$NodeRoot;$env:PATH"

    Write-Host '  │  │' -ForegroundColor DarkCyan
    $dshMeta = Ensure-LatestDsh
    $dshVersion = $dshMeta.Version

    if ($env:DSH_SETUP_INSTALL_ONLY -eq '1') {
        Write-Host '  │  │' -ForegroundColor DarkCyan
        Write-TimedLine -Prefix "  ● [3/3] " -Title (T '安装校验模式完成（不启动网页服务）' 'Installation verified (service not started)') -ElapsedMs ([int]$Global:SessionStopwatch.ElapsedMilliseconds)
        Write-Host '  │' -ForegroundColor DarkCyan
        Write-BoxFooter
        Write-Host ''
        $Global:InPipeline = $false
        Show-StatusCard -Arch $nodeMeta.Architecture -NodeVer $nodeMeta.Version -DshVer $dshVersion -MirrorSource $dshMeta.Source
        Write-Info (T ('后续随时可手动运行："{0}" web 启动服务。' -f $DshCmd) ('Run "{0}" web to start server anytime.' -f $DshCmd))
        return
    }

    Write-Host '  │  │' -ForegroundColor DarkCyan
    $swPort = [Diagnostics.Stopwatch]::StartNew()
    $webHost = Get-WebHost
    if ($webHost.IsLan) {
        Write-Notice (T ("--lan 已启用：{0} 会向同一局域网暴露具备 shell/文件能力的 Agent；仅在可信网络使用，并确认防火墙仅放行专用网络。" -f $webHost.Host) ("--lan enabled: {0} exposes a shell/file-capable agent to the LAN; use trusted networks only and keep the firewall scoped to Private networks." -f $webHost.Host))
    }
    $port = Get-WebPort -HostAddress $webHost.Host
    $swPort.Stop()
    Write-TimedLine -Prefix "  ● [3/3] " -Title (T ("Web 服务端口就绪 (Port {0})" -f $port) ("Web port ready (Port {0})" -f $port)) -ElapsedMs $swPort.ElapsedMilliseconds
    Write-Host '  │' -ForegroundColor DarkCyan
    Write-BoxFooter
    Write-Host ''
    $Global:InPipeline = $false

    Show-StatusCard -Arch $nodeMeta.Architecture -NodeVer $nodeMeta.Version -DshVer $dshVersion -MirrorSource $dshMeta.Source
    Show-Dashboard -Port $port -HostAddress $webHost.Host -LanMode $webHost.IsLan -NoOpen ($env:DSH_SETUP_NO_OPEN -eq '1')

    # 启动后台异步 Web 活跃心跳探测
    $heartbeat = Start-WebHeartbeatPing -Port $port -HostAddress $webHost.Host

    $webArguments = @('web', '--port', "$port")
    if ($webHost.IsLan) {
        $webArguments += @('--host', $webHost.Host)
    }
    if ($env:DSH_SETUP_NO_OPEN -eq '1') {
        $webArguments += '--no-open'
    }
    try {
        & $DshCmd @webArguments
        $webExitCode = $LASTEXITCODE
    } finally {
        Stop-WebHeartbeatPing -Heartbeat $heartbeat
    }
    # 正常退出码包括：0、130 (SIGINT/Ctrl+C)、-1073741510 (0xC000013A STATUS_CONTROL_C_EXIT) 等
    $isGracefulExit = ($webExitCode -eq 0 -or $webExitCode -eq 130 -or $webExitCode -eq -1073741510 -or $webExitCode -eq 3221225786)
    if (-not $isGracefulExit) {
        throw (T ("DeepSeek Harness 服务异常停止，退出码：{0}" -f $webExitCode) ("DeepSeek Harness service stopped unexpectedly with exit code: {0}" -f $webExitCode))
    }

    Write-Notice (T ("DeepSeek Harness 服务已安全停止（端口 {0} · 本次会话 {1}）" -f $port, (Format-SessionDuration $Global:SessionStopwatch.ElapsedMilliseconds)) ("DeepSeek Harness service stopped safely (port {0}, session {1})" -f $port, (Format-SessionDuration $Global:SessionStopwatch.ElapsedMilliseconds)))
}

try {
    Main
    if (-not $Global:SkipFinalWait) {
        Wait-ForClose (T '按回车键关闭窗口...' 'Press Enter to exit...')
    }
} catch {
    if ($Global:InPipeline) {
        Write-Host '  │' -ForegroundColor DarkCyan
        Write-BoxFooter
        $Global:InPipeline = $false
    }
    Write-Host ''
    Write-Fail (T ("运行遇到错误：{0}" -f $_.Exception.Message) ("Execution error: {0}" -f $_.Exception.Message))
    Show-TroubleshootingCard
    Wait-ForClose (T '请查看上方错误信息，然后按回车键关闭窗口...' 'Please check error message above, then press Enter to exit...')
    $Global:SetupExitCode = 1
} finally {
    Restore-ConsoleCodePage
    if ($null -ne $Global:SetupMutex) {
        try { $null = $Global:SetupMutex.ReleaseMutex() } catch {}
        try { $Global:SetupMutex.Dispose() } catch {}
        $Global:SetupMutex = $null
    }
}
exit $Global:SetupExitCode
