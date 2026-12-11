#requires -Version 5.1
<#
.SYNOPSIS
    VS Code C/C++ 环境一键配置工具（Windows / PowerShell 终端版）。

.DESCRIPTION
    可复用的一键配置程序。依次完成：
      1. 检查 VS Code（未安装时可用 winget 安装）
      2. 检查 C/C++ 扩展 ms-vscode.cpptools（可自动安装）
      3. 检查 C++ 编译器（g++ / clang++ / MSVC；未安装时可自动安装 MinGW-w64）
      4. 生成 .vscode/tasks.json、launch.json、c_cpp_properties.json、settings.json
      5. 将 F12 绑定为“编译当前 C/C++ 文件生成 exe”
      6. 用临时程序做一次真实的“编译 + 运行”验证

    所有会被覆盖的文件都会先备份为 .bak-时间戳，随时可以还原。

.PARAMETER Workspace
    要配置的工作区文件夹，默认是脚本所在文件夹。

.PARAMETER Yes
    全部自动确认（会实际安装软件、写配置），适合批量部署。请确认你知道自己在做什么。

.PARAMETER CheckOnly
    只检查环境并输出报告，不安装、不写入任何文件。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\setup-vscode-cpp.ps1

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\setup-vscode-cpp.ps1 -Workspace D:\code\demo

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\setup-vscode-cpp.ps1 -CheckOnly

.NOTES
    Windows PowerShell 5.1 及以上版本；无需管理员权限运行脚本本身。
    winget 安装软件时可能会弹出 UAC 提权窗口。
#>

[CmdletBinding()]
param(
    [string]$Workspace = $PSScriptRoot,
    [switch]$Yes,
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'

$script:AutoYes = [bool]$Yes
$script:CheckOnly = [bool]$CheckOnly
$script:Utf8NoBom = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false
$script:Timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$script:Changes = New-Object System.Collections.Generic.List[string]
$script:Problems = New-Object System.Collections.Generic.List[string]

# ---------------------------------------------------------------------------
# 控制台输出
# ---------------------------------------------------------------------------

function Write-Title {
    param([string]$Text)
    Write-Host ''
    Write-Host ('=' * 68) -ForegroundColor DarkCyan
    Write-Host ('  ' + $Text) -ForegroundColor Cyan
    Write-Host ('=' * 68) -ForegroundColor DarkCyan
}

function Write-Step {
    param([string]$Text)
    Write-Host ''
    Write-Host ('[>] ' + $Text) -ForegroundColor Cyan
}

function Write-Ok {
    param([string]$Text)
    Write-Host ('  [OK] ' + $Text) -ForegroundColor Green
}

function Write-Warn {
    param([string]$Text)
    Write-Host ('  [!]  ' + $Text) -ForegroundColor Yellow
}

function Write-Err {
    param([string]$Text)
    Write-Host ('  [X]  ' + $Text) -ForegroundColor Red
}

function Write-Note {
    param([string]$Text)
    Write-Host ('       ' + $Text) -ForegroundColor DarkGray
}

function Confirm-Action {
    param(
        [string]$Message,
        [bool]$DefaultYes = $true
    )
    if ($script:CheckOnly) { return $false }
    if ($script:AutoYes) { return $true }
    $hint = if ($DefaultYes) { '[Y/n]' } else { '[y/N]' }
    try {
        $answer = Read-Host ('  ' + $Message + ' ' + $hint)
    } catch {
        return $false
    }
    if ([string]::IsNullOrWhiteSpace($answer)) { return $DefaultYes }
    return ($answer -match '^(y|yes|是|好|确定|确认)$')
}

# ---------------------------------------------------------------------------
# 文件与 PATH 操作
# ---------------------------------------------------------------------------

function Write-TextFile {
    param(
        [string]$Path,
        [string]$Content,
        [switch]$Backup
    )
    if ($script:CheckOnly) {
        Write-Note ('[仅检查] 跳过写入: ' + $Path)
        return
    }
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    if ($Backup -and (Test-Path -LiteralPath $Path)) {
        $backupPath = $Path + '.bak-' + $script:Timestamp
        Copy-Item -LiteralPath $Path -Destination $backupPath -Force
        Write-Note ('已备份原文件: ' + $backupPath)
    }
    [System.IO.File]::WriteAllText($Path, $Content, $script:Utf8NoBom)
    $script:Changes.Add($Path)
}

function Refresh-Path {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if ($machinePath) { $parts += $machinePath }
    if ($userPath) { $parts += $userPath }
    if ($parts.Count -gt 0) {
        $env:Path = ($parts -join ';')
    }
}

function Test-DirInPath {
    param([string]$Dir)
    if ([string]::IsNullOrWhiteSpace($Dir)) { return $false }
    $target = $Dir.Trim().TrimEnd('\')
    $entries = @()
    $entries += ($env:Path -split ';')
    $entries += ([Environment]::GetEnvironmentVariable('Path', 'User') -split ';')
    $entries += ([Environment]::GetEnvironmentVariable('Path', 'Machine') -split ';')
    foreach ($entry in $entries) {
        if ([string]::IsNullOrWhiteSpace($entry)) { continue }
        if ($entry.Trim().TrimEnd('\') -ieq $target) { return $true }
    }
    return $false
}

function Add-ToUserPath {
    param(
        [string]$Dir,
        [string]$Label
    )
    if ([string]::IsNullOrWhiteSpace($Dir)) { return }
    if (Test-DirInPath -Dir $Dir) {
        Write-Note ($Label + ' 已在 PATH 中: ' + $Dir)
        return
    }
    if ($script:CheckOnly) {
        Write-Note ($Label + ' 不在 PATH 中: ' + $Dir)
        return
    }
    if (-not (Confirm-Action ('将 ' + $Dir + ' 加入当前用户的 PATH？'))) { return }

    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ([string]::IsNullOrWhiteSpace($userPath)) {
        $newUserPath = $Dir
    } else {
        $newUserPath = $userPath.TrimEnd(';') + ';' + $Dir
    }
    [Environment]::SetEnvironmentVariable('Path', $newUserPath, 'User')

    $alreadyInProcess = $false
    foreach ($entry in ($env:Path -split ';')) {
        if ($entry.Trim().TrimEnd('\') -ieq $Dir.TrimEnd('\')) { $alreadyInProcess = $true; break }
    }
    if (-not $alreadyInProcess) {
        $env:Path = $env:Path.TrimEnd(';') + ';' + $Dir
    }

    Write-Ok ($Label + ' 已加入用户 PATH（新开的终端生效）。')
    $script:Changes.Add('用户 PATH 添加: ' + $Dir)
}

# ---------------------------------------------------------------------------
# VS Code 检测与安装
# ---------------------------------------------------------------------------

function Get-WingetCommand {
    return Get-Command winget -ErrorAction SilentlyContinue | Select-Object -First 1
}

function Get-VSCodeInfo {
    $info = [pscustomobject]@{
        Found   = $false
        Variant = 'stable'
        Exe     = $null
        Cli     = $null
        Version = $null
        BinDir  = $null
        InPath  = $false
    }

    $candidates = @(
        [pscustomobject]@{ Variant = 'stable';   Exe = "$env:LOCALAPPDATA\Programs\Microsoft VS Code\Code.exe" },
        [pscustomobject]@{ Variant = 'stable';   Exe = "$env:ProgramFiles\Microsoft VS Code\Code.exe" },
        [pscustomobject]@{ Variant = 'stable';   Exe = "${env:ProgramFiles(x86)}\Microsoft VS Code\Code.exe" },
        [pscustomobject]@{ Variant = 'insiders'; Exe = "$env:LOCALAPPDATA\Programs\Microsoft VS Code Insiders\Code - Insiders.exe" },
        [pscustomobject]@{ Variant = 'insiders'; Exe = "$env:ProgramFiles\Microsoft VS Code Insiders\Code - Insiders.exe" }
    )
    foreach ($candidate in $candidates) {
        if ($candidate.Exe -and (Test-Path -LiteralPath $candidate.Exe)) {
            $info.Found = $true
            $info.Variant = $candidate.Variant
            $info.Exe = $candidate.Exe
            break
        }
    }

    $cliCandidates = @(
        [pscustomobject]@{ Variant = 'stable';   Command = 'code' },
        [pscustomobject]@{ Variant = 'insiders'; Command = 'code-insiders' }
    )
    foreach ($cliCandidate in $cliCandidates) {
        $command = Get-Command $cliCandidate.Command -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $command) { continue }
        $candidateCli = $command.Source
        $candidateVersion = $null
        try {
            $line = & $candidateCli --version | Select-Object -First 1
            if ($line) { $candidateVersion = ([string]$line).Trim() }
        } catch {
        }
        $isVsCodeCli = ($candidateCli -match 'Microsoft VS Code|Code - Insiders') -or ($candidateVersion -match '^\d+\.\d+')
        if ($isVsCodeCli) {
            $info.Cli = $candidateCli
            $info.InPath = $true
            if (-not $info.Version -and $candidateVersion) { $info.Version = $candidateVersion }
            if (-not $info.Found) {
                $info.Found = $true
                $info.Variant = $cliCandidate.Variant
            }
            break
        }
    }

    if (-not $info.Exe -and $info.Cli) {
        $installDir = Split-Path -Parent (Split-Path -Parent $info.Cli)
        $exeName = if ($info.Variant -eq 'insiders') { 'Code - Insiders.exe' } else { 'Code.exe' }
        $derivedExe = Join-Path $installDir $exeName
        if (Test-Path -LiteralPath $derivedExe) { $info.Exe = $derivedExe }
    }

    if ($info.Exe) {
        $info.BinDir = Join-Path (Split-Path -Parent $info.Exe) 'bin'
        if (-not $info.Cli) {
            $cliName = if ($info.Variant -eq 'insiders') { 'code-insiders.cmd' } else { 'code.cmd' }
            $derivedCli = Join-Path $info.BinDir $cliName
            if (Test-Path -LiteralPath $derivedCli) { $info.Cli = $derivedCli }
        }
    }

    if (-not $info.Version -and $info.Exe) {
        try {
            $fileVersion = (Get-Item -LiteralPath $info.Exe).VersionInfo.ProductVersion
            if ($fileVersion) { $info.Version = ([string]$fileVersion).Trim() }
        } catch {
        }
    }

    return $info
}

function Install-VSCodePackage {
    $winget = Get-WingetCommand
    if (-not $winget) {
        Write-Warn '未找到 winget，无法自动安装 VS Code。'
        Write-Note '请手动下载安装：https://code.visualstudio.com/Download'
        return
    }
    if (-not (Confirm-Action '使用 winget 安装 VS Code？')) { return }

    Write-Note '正在安装 VS Code，如弹出 UAC 请选择“是”...'
    & $winget.Path install --exact --id Microsoft.VisualStudioCode --source winget --accept-package-agreements --accept-source-agreements | Out-Host
    if ($LASTEXITCODE -eq 0) {
        Write-Ok 'VS Code 安装命令执行成功。'
    } else {
        Write-Warn ('winget 退出码 ' + $LASTEXITCODE + '，安装可能未完成。')
    }
    Refresh-Path
}

function Test-CppToolsInstalled {
    param([string]$Cli)
    if (-not $Cli) { return $false }
    try {
        $extensions = & $Cli --list-extensions | ForEach-Object { $_.Trim().ToLowerInvariant() }
        return ($extensions -contains 'ms-vscode.cpptools')
    } catch {
        return $false
    }
}

function Install-CppToolsPackage {
    param($CodeInfo)
    if (-not $CodeInfo -or -not $CodeInfo.Cli) {
        Write-Warn '找不到 VS Code 命令行工具，跳过 C/C++ 扩展安装。'
        return
    }
    if (Test-CppToolsInstalled -Cli $CodeInfo.Cli) {
        Write-Ok 'C/C++ 扩展已安装 (ms-vscode.cpptools)。'
        return
    }

    Write-Warn '未安装 C/C++ 扩展 (ms-vscode.cpptools)。'
    if (-not (Confirm-Action '安装 C/C++ 扩展？(提供 IntelliSense 和调试支持)')) { return }

    Write-Note '正在安装扩展...'
    & $CodeInfo.Cli --install-extension ms-vscode.cpptools --force | Out-Host
    if ($LASTEXITCODE -eq 0) {
        Write-Ok 'C/C++ 扩展安装完成。'
    } else {
        Write-Warn ('扩展安装可能失败，退出码: ' + $LASTEXITCODE)
        $script:Problems.Add('C/C++ 扩展安装失败')
    }
}

# ---------------------------------------------------------------------------
# 编译器检测与安装
# ---------------------------------------------------------------------------

function Get-CompilerInfo {
    $result = [pscustomobject]@{
        Kind       = $null   # gcc / clang / msvc
        Path       = $null
        Version    = $null
        Machine    = $null
        GdbPath    = $null
        LldbMiPath = $null
        VcvarsPath = $null
        ClPath     = $null
    }

    $gppCommand = Get-Command g++ -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($gppCommand) {
        $result.Kind = 'gcc'
        $result.Path = $gppCommand.Source
    }
    if (-not $result.Kind) {
        $clangCommand = Get-Command clang++ -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($clangCommand) {
            $result.Kind = 'clang'
            $result.Path = $clangCommand.Source
        }
    }

    $knownDirs = @(
        'C:\msys64\mingw64\bin',
        'C:\msys64\ucrt64\bin',
        'C:\msys64\clang64\bin',
        'C:\msys64\mingw32\bin',
        'C:\MinGW\bin',
        'C:\mingw64\bin',
        'C:\mingw32\bin',
        'C:\w64devkit\bin',
        'C:\TDM-GCC-64\bin',
        'C:\Dev-Cpp\MinGW64\bin',
        "$env:ProgramFiles\Dev-Cpp\MinGW64\bin",
        "${env:ProgramFiles(x86)}\Dev-Cpp\MinGW64\bin",
        "$env:ProgramFiles\RedPanda\Dev-Cpp\MinGW64\bin",
        "$env:ProgramFiles\CodeBlocks\MinGW\bin",
        "$env:LOCALAPPDATA\Programs\mingw64\bin",
        "$env:LOCALAPPDATA\Programs\mingw64\mingw64\bin",
        "$env:USERPROFILE\scoop\apps\mingw\current\bin",
        "$env:USERPROFILE\scoop\apps\gcc\current\bin",
        "$env:USERPROFILE\scoop\apps\llvm\current\bin",
        "$env:ProgramFiles\LLVM\bin"
    )

    if (-not $result.Kind) {
        foreach ($dir in $knownDirs) {
            $candidate = Join-Path $dir 'g++.exe'
            if (Test-Path -LiteralPath $candidate) {
                $result.Kind = 'gcc'
                $result.Path = $candidate
                break
            }
        }
    }
    if (-not $result.Kind) {
        foreach ($dir in $knownDirs) {
            $candidate = Join-Path $dir 'clang++.exe'
            if (Test-Path -LiteralPath $candidate) {
                $result.Kind = 'clang'
                $result.Path = $candidate
                break
            }
        }
    }

    if (-not $result.Kind) {
        $deepRoots = @(
            "$env:ProgramFiles\WinLibs",
            "${env:ProgramFiles(x86)}\WinLibs",
            "$env:LOCALAPPDATA\Programs\WinLibs",
            'C:\WinLibs',
            'C:\Qt\Tools',
            "$env:ProgramFiles\mingw-w64",
            "${env:ProgramFiles(x86)}\mingw-w64"
        )
        foreach ($root in $deepRoots) {
            if ([string]::IsNullOrWhiteSpace($root)) { continue }
            if (-not (Test-Path -LiteralPath $root)) { continue }
            $hit = Get-ChildItem -LiteralPath $root -Recurse -Filter 'g++.exe' -File -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($hit) {
                $result.Kind = 'gcc'
                $result.Path = $hit.FullName
                break
            }
        }
    }

    if (-not $result.Kind) {
        $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
        if (Test-Path -LiteralPath $vswhere) {
            try {
                $vsPath = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath) | Select-Object -First 1
                if ($vsPath) {
                    $vsPath = ([string]$vsPath).Trim()
                    $vcvars = Join-Path $vsPath 'VC\Auxiliary\Build\vcvars64.bat'
                    $msvcRoot = Join-Path $vsPath 'VC\Tools\MSVC'
                    $clPath = $null
                    if (Test-Path -LiteralPath $msvcRoot) {
                        $versionDir = Get-ChildItem -LiteralPath $msvcRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
                        if ($versionDir) {
                            $candidateCl = Join-Path $versionDir.FullName 'bin\Hostx64\x64\cl.exe'
                            if (Test-Path -LiteralPath $candidateCl) { $clPath = $candidateCl }
                        }
                    }
                    if ($clPath -and (Test-Path -LiteralPath $vcvars)) {
                        $result.Kind = 'msvc'
                        $result.Path = $clPath
                        $result.ClPath = $clPath
                        $result.VcvarsPath = $vcvars
                        $result.Version = (Get-Item -LiteralPath $clPath).VersionInfo.FileVersion
                    }
                }
            } catch {
            }
        }
    }

    if ($result.Kind -eq 'gcc' -or $result.Kind -eq 'clang') {
        try {
            $versionLine = & $result.Path --version | Select-Object -First 1
            if ($versionLine) { $result.Version = ([string]$versionLine).Trim() }
        } catch {
        }
        try {
            $machineLine = & $result.Path -dumpmachine | Select-Object -First 1
            if ($machineLine) { $result.Machine = ([string]$machineLine).Trim() }
        } catch {
        }

        $compilerDir = Split-Path -Parent $result.Path

        $gdbCandidate = Join-Path $compilerDir 'gdb.exe'
        if (Test-Path -LiteralPath $gdbCandidate) { $result.GdbPath = $gdbCandidate }

        if (-not $result.GdbPath) {
            $gdbCommand = Get-Command gdb -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($gdbCommand) { $result.GdbPath = $gdbCommand.Source }
        }

        if (-not $result.GdbPath) {
            $gdbDirs = @(
                'C:\msys64\mingw64\bin',
                'C:\msys64\ucrt64\bin',
                'C:\msys64\mingw32\bin',
                'C:\mingw64\bin',
                'C:\MinGW\bin',
                'C:\Dev-Cpp\MinGW64\bin',
                "$env:ProgramFiles\Dev-Cpp\MinGW64\bin",
                "${env:ProgramFiles(x86)}\Dev-Cpp\MinGW64\bin"
            )
            foreach ($dir in $gdbDirs) {
                $candidate = Join-Path $dir 'gdb.exe'
                if (Test-Path -LiteralPath $candidate) {
                    $result.GdbPath = $candidate
                    break
                }
            }
        }

        if (-not $result.GdbPath) {
            $lldbDirs = @(
                $compilerDir,
                "$env:ProgramFiles\LLVM\bin",
                "$env:USERPROFILE\scoop\apps\llvm\current\bin"
            )
            foreach ($dir in $lldbDirs) {
                $candidate = Join-Path $dir 'lldb-mi.exe'
                if (Test-Path -LiteralPath $candidate) {
                    $result.LldbMiPath = $candidate
                    break
                }
            }
        }
    }

    return $result
}

function Install-MinGWPackage {
    $winget = Get-WingetCommand
    if (-not $winget) {
        Write-Warn '未找到 winget，无法自动安装编译器。'
        Write-Note '请手动安装以下任意一个：'
        Write-Note '  MinGW-w64: winget install -e --id BrechtSanders.WinLibs.POSIX.UCRT'
        Write-Note '  MSYS2:     winget install -e --id MSYS2.MSYS2'
        Write-Note '             然后在 MSYS2 终端执行 pacman -S --needed mingw-w64-ucrt-x86_64-gcc'
        Write-Note '  或者安装 Dev-C++ / Code::Blocks 自带的 MinGW'
        return
    }
    if (-not (Confirm-Action '使用 winget 安装 MinGW-w64 (g++)？(约几百 MB)')) { return }

    Write-Note '正在安装 MinGW-w64，如弹出 UAC 请选择“是”...'
    & $winget.Path install --exact --id BrechtSanders.WinLibs.POSIX.UCRT --source winget --accept-package-agreements --accept-source-agreements | Out-Host
    if ($LASTEXITCODE -eq 0) {
        Write-Ok 'MinGW-w64 安装命令执行成功。'
    } else {
        Write-Warn ('winget 退出码 ' + $LASTEXITCODE + '，安装可能未完成。')
        Write-Note '可手动执行: winget install -e --id BrechtSanders.WinLibs.POSIX.UCRT'
    }
    Refresh-Path
}

# ---------------------------------------------------------------------------
# 生成 VS Code 工作区配置
# ---------------------------------------------------------------------------

function Write-WorkspaceConfigs {
    param(
        $Compiler,
        [string]$WorkspacePath
    )

    $vscodeDir = Join-Path $WorkspacePath '.vscode'

    if ($script:CheckOnly) {
        Write-Note ('将生成: ' + (Join-Path $vscodeDir 'tasks.json'))
        Write-Note ('将生成: ' + (Join-Path $vscodeDir 'c_cpp_properties.json'))
        if ($Compiler.Kind -eq 'msvc' -or $Compiler.GdbPath -or $Compiler.LldbMiPath) {
            Write-Note ('将生成: ' + (Join-Path $vscodeDir 'launch.json'))
        } else {
            Write-Note '未找到调试器，完整运行时不会生成 launch.json。'
        }
        Write-Note ('将生成: ' + (Join-Path $vscodeDir 'settings.json') + '（仅当不存在）')
        return
    }

    if (-not (Test-Path -LiteralPath $vscodeDir)) {
        New-Item -ItemType Directory -Path $vscodeDir -Force | Out-Null
        $script:Changes.Add($vscodeDir)
    }

    # ---------------- tasks.json ----------------
    $taskLabel = 'build-cpp'
    $taskType = 'process'
    $taskCommand = $Compiler.Path
    $taskArgs = @()
    $problemMatcher = '$gcc'

    if ($Compiler.Kind -eq 'msvc') {
        $wrapperPath = Join-Path $vscodeDir 'build-msvc.cmd'
        $wrapperContent = @"
@echo off
call "$($Compiler.VcvarsPath)" >nul 2>&1
if errorlevel 1 exit /b 1
if "%~1"=="" ( echo [build-msvc] missing source file & exit /b 2 )
cl /nologo /EHsc /std:c++17 /Zi "%~1" /Fe:"%~dpn1.exe" /Fo:"%~dpn1.obj"
"@
        $wrapperContent = $wrapperContent -replace "`r?`n", "`r`n"
        Write-TextFile -Path $wrapperPath -Content $wrapperContent -Backup
        $taskType = 'shell'
        $taskCommand = $wrapperPath
        $taskArgs = @('${file}')
        $problemMatcher = '$msCompile'
    } else {
        $taskArgs = @(
            '-fdiagnostics-color=always',
            '-g',
            '${file}',
            '-o',
            '${fileDirname}\${fileBasenameNoExtension}.exe'
        )
    }

    $task = [ordered]@{
        label          = $taskLabel
        detail         = 'Compile the current C/C++ file into an exe (F12)'
        type           = $taskType
        command        = $taskCommand
        args           = $taskArgs
        options        = [ordered]@{ cwd = '${fileDirname}' }
        problemMatcher = @($problemMatcher)
        group          = [ordered]@{ kind = 'build'; isDefault = $true }
        presentation   = [ordered]@{ reveal = 'always'; panel = 'shared'; clear = $true }
    }
    $tasksJson = [ordered]@{
        version = '2.0.0'
        tasks   = @($task)
    } | ConvertTo-Json -Depth 10
    Write-TextFile -Path (Join-Path $vscodeDir 'tasks.json') -Content ($tasksJson + "`r`n") -Backup
    Write-Ok 'tasks.json（默认编译任务）已生成。'

    # ---------------- c_cpp_properties.json ----------------
    $intelliSenseMode = 'windows-gcc-x64'
    switch ($Compiler.Kind) {
        'gcc' {
            if ($Compiler.Machine -match 'i686|i386') {
                $intelliSenseMode = 'windows-gcc-x86'
            } else {
                $intelliSenseMode = 'windows-gcc-x64'
            }
        }
        'clang' {
            if ($Compiler.Machine -match 'i686|i386') {
                $intelliSenseMode = 'windows-clang-x86'
            } else {
                $intelliSenseMode = 'windows-clang-x64'
            }
        }
        'msvc' {
            $intelliSenseMode = 'windows-msvc-x64'
        }
    }

    $cppConfig = [ordered]@{
        name             = 'Win32'
        includePath      = @('${workspaceFolder}/**')
        defines          = @('_DEBUG', 'UNICODE', '_UNICODE')
        compilerPath     = $Compiler.Path
        cStandard        = 'c17'
        cppStandard      = 'c++17'
        intelliSenseMode = $intelliSenseMode
    }
    $cppJson = [ordered]@{
        configurations = @($cppConfig)
        version        = 4
    } | ConvertTo-Json -Depth 10
    Write-TextFile -Path (Join-Path $vscodeDir 'c_cpp_properties.json') -Content ($cppJson + "`r`n") -Backup
    Write-Ok 'c_cpp_properties.json（IntelliSense）已生成。'

    # ---------------- launch.json ----------------
    $launchConfig = $null
    if ($Compiler.Kind -eq 'msvc') {
        $launchConfig = [ordered]@{
            name          = 'C++ 调试 (MSVC)'
            type          = 'cppvsdbg'
            request       = 'launch'
            program       = '${fileDirname}\${fileBasenameNoExtension}.exe'
            args          = @()
            stopAtEntry   = $false
            cwd           = '${fileDirname}'
            environment   = @()
            console       = 'integratedTerminal'
            preLaunchTask = $taskLabel
        }
    } elseif ($Compiler.GdbPath) {
        $launchConfig = [ordered]@{
            name            = 'C++ 调试 (gdb)'
            type            = 'cppdbg'
            request         = 'launch'
            program         = '${fileDirname}\${fileBasenameNoExtension}.exe'
            args            = @()
            stopAtEntry     = $false
            cwd             = '${fileDirname}'
            environment     = @()
            externalConsole = $false
            MIMode          = 'gdb'
            miDebuggerPath  = $Compiler.GdbPath
            setupCommands   = @(
                [ordered]@{
                    description    = 'Enable pretty-printing for gdb'
                    text           = '-enable-pretty-printing'
                    ignoreFailures = $true
                }
            )
            preLaunchTask   = $taskLabel
        }
    } elseif ($Compiler.LldbMiPath) {
        $launchConfig = [ordered]@{
            name            = 'C++ 调试 (lldb)'
            type            = 'cppdbg'
            request         = 'launch'
            program         = '${fileDirname}\${fileBasenameNoExtension}.exe'
            args            = @()
            stopAtEntry     = $false
            cwd             = '${fileDirname}'
            environment     = @()
            externalConsole = $false
            MIMode          = 'lldb'
            miDebuggerPath  = $Compiler.LldbMiPath
            preLaunchTask   = $taskLabel
        }
    }

    if ($launchConfig) {
        $launchJson = [ordered]@{
            version        = '0.2.0'
            configurations = @($launchConfig)
        } | ConvertTo-Json -Depth 10
        Write-TextFile -Path (Join-Path $vscodeDir 'launch.json') -Content ($launchJson + "`r`n") -Backup
        Write-Ok 'launch.json（F5 编译并调试）已生成。'
    } else {
        Write-Warn '未找到 gdb / lldb-mi，跳过 launch.json。'
        Write-Note 'F12 编译不受影响；安装带 gdb 的 MinGW（MSYS2 / WinLibs）后重新运行本脚本即可生成调试配置。'
    }

    # ---------------- settings.json（不覆盖已有文件） ----------------
    $settingsPath = Join-Path $vscodeDir 'settings.json'
    if (-not (Test-Path -LiteralPath $settingsPath)) {
        $settings = [ordered]@{
            'files.autoSave'      = 'afterDelay'
            'files.autoSaveDelay' = 500
        }
        $settingsJson = $settings | ConvertTo-Json -Depth 5
        Write-TextFile -Path $settingsPath -Content ($settingsJson + "`r`n")
        Write-Ok 'settings.json 已生成（开启自动保存，F12 编译的是最新代码）。'
    } else {
        Write-Note '已存在 settings.json，未改动。建议开启自动保存（files.autoSave），否则 F12 编译的是上次保存的内容。'
    }
}

# ---------------------------------------------------------------------------
# F12 快捷键
# ---------------------------------------------------------------------------

function Add-F12BuildKeybinding {
    param($CodeInfo)

    $variantFolder = 'Code'
    if ($CodeInfo -and $CodeInfo.Variant -eq 'insiders') { $variantFolder = 'Code - Insiders' }
    $keybindingsPath = Join-Path $env:APPDATA ($variantFolder + '\User\keybindings.json')

    $entryText = @'
    {
        "key": "f12",
        "command": "workbench.action.tasks.build",
        "when": "editorTextFocus && resourceExtname =~ /\\.(cpp|cc|cxx)$/"
    }
'@

    if ($script:CheckOnly) {
        Write-Note ('快捷键文件: ' + $keybindingsPath)
        if (Test-Path -LiteralPath $keybindingsPath) {
            $raw = [System.IO.File]::ReadAllText($keybindingsPath)
            if ($raw -match 'workbench\.action\.tasks\.build') {
                Write-Ok '已存在 F12 -> 编译 的快捷键。'
            } else {
                Write-Warn '尚未写入 F12 -> 编译 的快捷键。'
            }
        } else {
            Write-Note '快捷键文件尚不存在，完整运行时会创建。'
        }
        return
    }

    if (Test-Path -LiteralPath $keybindingsPath) {
        $raw = [System.IO.File]::ReadAllText($keybindingsPath)
        $hasF12 = $raw -match '"key"\s*:\s*"f12"'
        $hasBuildCommand = $raw -match 'workbench\.action\.tasks\.build'

        if ($hasF12 -and $hasBuildCommand) {
            Write-Ok 'F12 -> 编译 的快捷键已存在，无需修改。'
            return
        }
        if ($hasF12) {
            Write-Warn '检测到 F12 已被其他快捷键占用，为避免破坏现有设置，已跳过。'
            Write-Note ('请手动编辑: ' + $keybindingsPath)
            $script:Problems.Add('F12 已存在其他绑定，未自动修改')
            return
        }

        $backupPath = $keybindingsPath + '.bak-' + $script:Timestamp
        Copy-Item -LiteralPath $keybindingsPath -Destination $backupPath -Force
        Write-Note ('已备份原快捷键文件: ' + $backupPath)

        $closeIndex = $raw.LastIndexOf(']')
        if ($closeIndex -lt 0) {
            Write-Warn 'keybindings.json 格式无法识别，已跳过。'
            $script:Problems.Add('keybindings.json 无法解析')
            return
        }

        $head = $raw.Substring(0, $closeIndex).TrimEnd()
        $tail = $raw.Substring($closeIndex)
        $separator = ''
        if (-not ($head.EndsWith('[') -or $head.EndsWith(','))) { $separator = ',' }
        $normalizedEntry = $entryText.TrimEnd() -replace "`r?`n", "`r`n"
        $content = $head + $separator + "`r`n" + $normalizedEntry + "`r`n" + $tail
        [System.IO.File]::WriteAllText($keybindingsPath, $content, $script:Utf8NoBom)
        Write-Ok '已写入 F12 -> 编译并生成 exe（仅在 C++ 源文件中生效）。'
        $script:Changes.Add('F12 快捷键: ' + $keybindingsPath)
    } else {
        $normalizedEntry = $entryText.TrimEnd() -replace "`r?`n", "`r`n"
        $content = '[' + "`r`n" + $normalizedEntry + "`r`n]" + "`r`n"
        Write-TextFile -Path $keybindingsPath -Content $content
        Write-Ok '已创建 keybindings.json 并写入 F12 -> 编译。'
    }
}

# ---------------------------------------------------------------------------
# 示例文件与编译验证
# ---------------------------------------------------------------------------

function New-SampleSource {
    param([string]$WorkspacePath)

    if (-not (Test-Path -LiteralPath $WorkspacePath)) { return }
    $cppFiles = @(Get-ChildItem -LiteralPath $WorkspacePath -Filter '*.cpp' -File -ErrorAction SilentlyContinue)
    if ($cppFiles.Count -gt 0) {
        Write-Note '工作区已有 .cpp 文件，未创建示例。'
        return
    }

    if ($script:CheckOnly) {
        Write-Note '工作区没有 .cpp 文件；完整运行时可选择创建示例 main.cpp。'
        return
    }

    if (-not (Confirm-Action '工作区没有 .cpp 文件，创建一个示例 main.cpp 吗？')) { return }

    $samplePath = Join-Path $WorkspacePath 'main.cpp'
    if (Test-Path -LiteralPath $samplePath) { return }

    $sampleCode = @'
#include <iostream>

int main() {
    std::cout << "Hello, VS Code C++!" << std::endl;
    return 0;
}
'@
    $sampleCode = $sampleCode -replace "`r?`n", "`r`n"
    Write-TextFile -Path $samplePath -Content ($sampleCode + "`r`n")
    Write-Ok ('已创建示例: ' + $samplePath)
}

function Test-Toolchain {
    param(
        $Compiler,
        [string]$WorkspacePath
    )

    if ($script:CheckOnly) {
        Write-Note '仅检查模式：不执行编译测试。'
        return
    }

    $testRoot = Join-Path $env:TEMP ('vscode-cpp-setup-' + [guid]::NewGuid().ToString('N'))

    try {
        New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

        $sourcePath = Join-Path $testRoot 'hello.cpp'
        $sourceCode = @'
#include <iostream>

int main() {
    std::cout << "Hello, VS Code C++!" << std::endl;
    return 0;
}
'@
        $sourceCode = ($sourceCode -replace "`r?`n", "`r`n") + "`r`n"
        [System.IO.File]::WriteAllText($sourcePath, $sourceCode, $script:Utf8NoBom)

        $exePath = Join-Path $testRoot 'hello.exe'

        Write-Note ('编译测试: ' + $sourcePath)
        if ($Compiler.Kind -eq 'msvc') {
            $wrapperPath = Join-Path $WorkspacePath '.vscode\build-msvc.cmd'
            & $wrapperPath $sourcePath
        } else {
            & $Compiler.Path '-g' $sourcePath '-o' $exePath
        }
        $compileExitCode = $LASTEXITCODE

        if ($compileExitCode -eq 0 -and (Test-Path -LiteralPath $exePath)) {
            Write-Ok '编译成功。'
            Write-Note '运行测试程序：'
            & $exePath | Out-Host
            $runExitCode = $LASTEXITCODE
            if ($runExitCode -eq 0) {
                Write-Ok '编译 + 运行测试通过，环境可用。'
            } else {
                Write-Warn ('测试程序退出码: ' + $runExitCode)
            }
        } else {
            Write-Err ('编译失败，编译器退出码: ' + $compileExitCode)
            $script:Problems.Add('编译测试失败')
        }
    } catch {
        Write-Err ('编译测试异常: ' + $_.Exception.Message)
        $script:Problems.Add('编译测试异常')
    } finally {
        if (Test-Path -LiteralPath $testRoot) {
            Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# ---------------------------------------------------------------------------
# 结果汇总
# ---------------------------------------------------------------------------

function Show-Summary {
    param([string]$WorkspacePath)

    Write-Title '配置结果'

    if ($script:Changes.Count -gt 0) {
        Write-Host '  已写入 / 修改：' -ForegroundColor White
        foreach ($item in $script:Changes) {
            Write-Host ('    - ' + $item) -ForegroundColor Green
        }
    } else {
        Write-Note '没有写入或修改任何文件。'
    }

    if ($script:Problems.Count -gt 0) {
        Write-Host ''
        Write-Host '  需要处理：' -ForegroundColor White
        foreach ($item in $script:Problems) {
            Write-Host ('    - ' + $item) -ForegroundColor Yellow
        }
    } else {
        Write-Host ''
        Write-Ok '未发现未解决的问题。'
    }

    Write-Host ''
    Write-Host '  使用方式：' -ForegroundColor White
    Write-Note ('1. 用 VS Code 打开文件夹: ' + $WorkspacePath)
    Write-Note '2. 打开 .cpp / .cc / .cxx 文件，按 F12：编译并在源文件旁生成同名 exe'
    Write-Note '3. 按 F5：先编译再调试（需要 launch.json 和调试器）'
    Write-Note '4. 所有被覆盖的文件都有 .bak-时间戳 备份，可随时还原'
    Write-Host ''
}

# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------

try {
    Write-Title 'VS Code C++ 环境配置工具'

    if ($script:CheckOnly) {
        Write-Warn '仅检查模式：不会安装软件，也不会修改任何文件。'
    }
    if ([string]::IsNullOrWhiteSpace($Workspace)) {
        $Workspace = (Get-Location).Path
    }
    Write-Note ('目标工作区: ' + $Workspace)

    if (Test-Path -LiteralPath $Workspace) {
        $workspaceItem = Get-Item -LiteralPath $Workspace
        if (-not $workspaceItem.PSIsContainer) {
            throw ('Workspace 不是文件夹: ' + $Workspace)
        }
    } elseif ($script:CheckOnly) {
        Write-Warn '目标工作区不存在。'
        $script:Problems.Add('工作区不存在')
    } else {
        New-Item -ItemType Directory -Path $Workspace -Force | Out-Null
        Write-Ok ('已创建工作区: ' + $Workspace)
        $script:Changes.Add($Workspace)
    }
    if (Test-Path -LiteralPath $Workspace) {
        $Workspace = (Resolve-Path -LiteralPath $Workspace).Path
    }

    # 1. VS Code
    Write-Step '1/6 检查 VS Code'
    $codeInfo = Get-VSCodeInfo
    if ($codeInfo.Found) {
        $displayPath = if ($codeInfo.Exe) { $codeInfo.Exe } else { $codeInfo.Cli }
        $versionText = if ($codeInfo.Version) { ' ' + $codeInfo.Version } else { '' }
        Write-Ok ('已安装 VS Code' + $versionText + '：' + $displayPath)
        if (-not $codeInfo.InPath -and $codeInfo.BinDir) {
            Add-ToUserPath -Dir $codeInfo.BinDir -Label 'VS Code 命令行 (code)'
        }
    } else {
        Write-Warn '未检测到 VS Code。'
        if ($script:CheckOnly) {
            Write-Note '完整运行时可使用 winget 自动安装。'
        } else {
            Install-VSCodePackage
            $codeInfo = Get-VSCodeInfo
            if ($codeInfo.Found) {
                $displayPath = if ($codeInfo.Exe) { $codeInfo.Exe } else { $codeInfo.Cli }
                $versionText = if ($codeInfo.Version) { ' ' + $codeInfo.Version } else { '' }
                Write-Ok ('VS Code 已就绪' + $versionText + '：' + $displayPath)
                if (-not $codeInfo.InPath -and $codeInfo.BinDir) {
                    Add-ToUserPath -Dir $codeInfo.BinDir -Label 'VS Code 命令行 (code)'
                }
            }
        }
    }
    if (-not $codeInfo.Found) {
        $script:Problems.Add('VS Code 未安装')
    }

    # 2. C/C++ 扩展
    Write-Step '2/6 检查 C/C++ 扩展'
    if (-not $codeInfo.Found) {
        Write-Warn 'VS Code 未安装，跳过 C/C++ 扩展检查。'
    } elseif ($script:CheckOnly) {
        if ($codeInfo.Cli -and (Test-CppToolsInstalled -Cli $codeInfo.Cli)) {
            Write-Ok '已安装 C/C++ 扩展 (ms-vscode.cpptools)。'
        } else {
            Write-Warn '未安装 C/C++ 扩展 (ms-vscode.cpptools)。完整运行时会提示安装。'
        }
    } else {
        Install-CppToolsPackage -CodeInfo $codeInfo
    }

    # 3. 编译器
    Write-Step '3/6 检查 C++ 编译器'
    $compilerInfo = Get-CompilerInfo
    if ($compilerInfo.Kind) {
        Write-Ok ('已找到编译器 [' + $compilerInfo.Kind + ']：' + $compilerInfo.Path)
        if ($compilerInfo.Version) { Write-Note $compilerInfo.Version }
        if ($compilerInfo.GdbPath) {
            Write-Note ('调试器: ' + $compilerInfo.GdbPath)
        } elseif ($compilerInfo.Kind -eq 'msvc') {
            Write-Note ('MSVC 环境: ' + $compilerInfo.VcvarsPath)
        } else {
            Write-Warn '未找到 gdb，F5 调试可能不可用（F12 编译不受影响）。'
        }
    } else {
        Write-Warn '未检测到 g++ / clang++ / MSVC 编译器。'
        if ($script:CheckOnly) {
            Write-Note '完整运行时可使用 winget 自动安装 MinGW-w64 (g++)。'
        } else {
            Install-MinGWPackage
            $compilerInfo = Get-CompilerInfo
            if ($compilerInfo.Kind) {
                Write-Ok ('编译器已就绪 [' + $compilerInfo.Kind + ']：' + $compilerInfo.Path)
                if ($compilerInfo.Version) { Write-Note $compilerInfo.Version }
            }
        }
    }
    if (-not $compilerInfo.Kind) {
        $script:Problems.Add('C++ 编译器未安装')
    }

    if ($compilerInfo.Kind -and $compilerInfo.Kind -ne 'msvc') {
        Add-ToUserPath -Dir (Split-Path -Parent $compilerInfo.Path) -Label '编译器目录'
    }

    # 4~6. 配置、快捷键、验证
    if ($compilerInfo.Kind) {
        Write-Step '4/6 生成 VS Code 工作区配置'
        Write-WorkspaceConfigs -Compiler $compilerInfo -WorkspacePath $Workspace

        Write-Step '5/6 配置 F12 编译快捷键'
        Add-F12BuildKeybinding -CodeInfo $codeInfo

        Write-Step '6/6 创建示例并编译验证'
        New-SampleSource -WorkspacePath $Workspace
        Test-Toolchain -Compiler $compilerInfo -WorkspacePath $Workspace
    } else {
        Write-Step '4/6 生成 VS Code 工作区配置'
        Write-Warn '缺少编译器，跳过。'
        Write-Step '5/6 配置 F12 编译快捷键'
        Write-Warn '缺少编译器，跳过。'
        Write-Step '6/6 编译验证'
        Write-Warn '缺少编译器，跳过。'
    }
} catch {
    Write-Host ''
    Write-Err ('配置过程中发生错误: ' + $_.Exception.Message)
    if ($_.ScriptStackTrace) {
        Write-Note $_.ScriptStackTrace
    }
    exit 1
}

Show-Summary -WorkspacePath $Workspace

if ($script:Problems.Count -gt 0) {
    exit 1
}
exit 0
