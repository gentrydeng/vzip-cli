# SPDX-License-Identifier: MIT
[CmdletBinding()]
param(
    [ValidateSet('x64', 'x86', 'ARM64')][string]$Architecture = 'x64',
    [string]$SdkSource,
    [string]$ZstdSource,
    [switch]$RequireTests,
    [switch]$SkipPackage,
    [switch]$IncludeSource,
    [switch]$NoPause,
    [switch]$Silent,
    [Parameter(DontShow)][string]$ProjectRoot
)
$ErrorActionPreference = 'Stop'
$exitCode = 0
function Status([string]$Message) { if (!$Silent) { Write-Host $Message } }
function Run-Checked([string]$Executable, [string[]]$Arguments) {
    if ($Silent) { & $Executable @Arguments *> $null } else { & $Executable @Arguments }
    if ($LASTEXITCODE -ne 0) { throw ('Command failed / 命令失败: {0} ({1})' -f [IO.Path]::GetFileName($Executable), $LASTEXITCODE) }
}
try {
    if ($PSVersionTable.PSVersion.Major -eq 5) {
        Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1') -ErrorAction Stop
    }
    if ($SkipPackage -and $IncludeSource) { throw 'IncludeSource requires packaging / IncludeSource 需要执行打包。' }
    if (!$ProjectRoot) { $ProjectRoot = Split-Path $PSScriptRoot -Parent }
    $projectPath = (Resolve-Path -LiteralPath $ProjectRoot).ProviderPath
    $lockPath = Join-Path $projectPath 'dependencies.lock.json'
    $lock = Get-Content -LiteralPath $lockPath -Raw | ConvertFrom-Json
    $vswherePath = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (!(Test-Path -LiteralPath $vswherePath)) { throw 'Visual Studio Build Tools not found / 未发现 Visual Studio 生成工具。' }
    $probe = [Diagnostics.ProcessStartInfo]::new($vswherePath)
    $required = 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64'
    if ($Architecture -eq 'ARM64') { $required += ' Microsoft.VisualStudio.Component.VC.Tools.ARM64' }
    $probe.Arguments = "-latest -products * -requires $required -format json -utf8"
    $probe.UseShellExecute = $false
    $probe.CreateNoWindow = $true
    $probe.RedirectStandardOutput = $true
    $probe.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $probe
    $null = $process.Start()
    $installationJson = $process.StandardOutput.ReadToEnd()
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) { throw 'Visual Studio discovery failed / Visual Studio 查找失败。' }
    $process.Dispose()
    $installation = ($installationJson | ConvertFrom-Json) | Select-Object -First 1
    if (!$installation) { throw 'MSVC C++ tools not found / 未发现 MSVC C++ 工具。' }
    $major = ([version]$installation.installationVersion).Major
    $generator = switch ($major) { 17 { 'Visual Studio 17 2022' } 18 { 'Visual Studio 18 2026' } default { throw 'Unsupported Visual Studio generator / 不支持此 Visual Studio 版本。' } }
    $minimum = if ($major -eq 18) { [version]'4.2' } else { [version]'3.24' }
    $cmakePath = $null
    $onPath = Get-Command cmake.exe -CommandType Application -ErrorAction SilentlyContinue
    $bundled = Join-Path $installation.installationPath 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
    foreach ($candidate in @($onPath.Source, $bundled)) {
        if (!$candidate -or !(Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
        $banner = @(& $candidate --version)[0]
        if ($LASTEXITCODE -eq 0 -and $banner -match '^cmake version (\d+\.\d+\.\d+)' -and [version]$Matches[1] -ge $minimum) {
            $cmakePath = $candidate
            $cmakeVersion = $Matches[1]
            break
        }
    }
    if (!$cmakePath) { throw "CMake $minimum+ required / 需要 CMake $minimum 或更高版本。" }
    $platform = if ($Architecture -eq 'x86') { 'Win32' } else { $Architecture }
    $buildPath = Join-Path $projectPath ('.local\msvc-' + $Architecture)
    $arguments = @('-S', $projectPath, '-B', $buildPath, '-G', $generator, '-A', $platform, '-DBUILD_TESTING:BOOL=ON',
        '-UFETCHCONTENT_SOURCE_DIR_LZMASDK', '-UFETCHCONTENT_SOURCE_DIR_ZSTD',
        ('-DCMAKE_GENERATOR_INSTANCE=' + $installation.installationPath + ',version=' + $installation.installationVersion))
    if ($SdkSource) {
        $SdkSource = (Resolve-Path -LiteralPath $SdkSource).ProviderPath
        $arguments += '-DFETCHCONTENT_SOURCE_DIR_LZMASDK:PATH=' + $SdkSource
    }
    if ($ZstdSource) {
        $ZstdSource = (Resolve-Path -LiteralPath $ZstdSource).ProviderPath
        $arguments += '-DFETCHCONTENT_SOURCE_DIR_ZSTD:PATH=' + $ZstdSource
    }
    Status ('Configure / 配置: ' + $Architecture)
    Run-Checked $cmakePath $arguments
    Run-Checked $cmakePath @('--build', $buildPath, '--config', 'Release', '--parallel', '4')
    $hostArchitecture = $env:PROCESSOR_ARCHITEW6432
    if (!$hostArchitecture) { $hostArchitecture = $env:PROCESSOR_ARCHITECTURE }
    $canRun = ($Architecture -eq 'ARM64' -and $hostArchitecture -eq 'ARM64') -or
        ($Architecture -eq 'x64' -and $hostArchitecture -eq 'AMD64') -or
        ($Architecture -eq 'x86' -and $hostArchitecture -in @('AMD64', 'x86'))
    if ($canRun) {
        $ctestPath = Join-Path (Split-Path $cmakePath -Parent) 'ctest.exe'
        Run-Checked $ctestPath @('--test-dir', $buildPath, '-C', 'Release', '--no-tests=error', '--output-on-failure')
    } elseif ($RequireTests) {
        throw 'Target cannot run on this host / 此宿主不能运行目标架构测试。'
    } else {
        Status 'Cross-compiled; runtime tests skipped / 已交叉编译，未运行目标架构测试。'
    }
    $sdkPath = if ($SdkSource) { $SdkSource } else { Join-Path $buildPath '_deps\lzmasdk-src' }
    $zstdPath = if ($ZstdSource) { $ZstdSource } else { Join-Path $buildPath '_deps\zstd-src' }
    $noticePath = Join-Path $projectPath ('.local\notices\' + $Architecture)
    New-Item -ItemType Directory -Path $noticePath -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $sdkPath 'DOC\lzma-sdk.txt') -Destination (Join-Path $noticePath 'LZMA-SDK-NOTICE.txt') -Force
    Copy-Item -LiteralPath (Join-Path $zstdPath 'LICENSE') -Destination (Join-Path $noticePath 'ZSTANDARD-LICENSE.txt') -Force
    $cache = Get-Content -LiteralPath (Join-Path $buildPath 'CMakeCache.txt') -Raw
    if ($cache -notmatch '(?m)^CMAKE_PROJECT_VERSION:STATIC=(\d+\.\d+\.\d+)\r?$') { throw 'Missing CMake project version.' }
    $record = [ordered]@{
        version = $Matches[1]
        architecture = $Architecture
        configuration = 'Release'
        tests_run = [bool]$canRun
        host_architecture = $hostArchitecture
        msvc_installation_version = $installation.installationVersion
        cmake_version = $cmakeVersion
        sdk = $lock.lzma_sdk.version
        zstd = $lock.zstandard.version
        sdk_override = [bool]$SdkSource
        zstd_override = [bool]$ZstdSource
        lock_sha256 = (Get-FileHash -LiteralPath $lockPath -Algorithm SHA256).Hash.ToLowerInvariant()
        cmake_sha256 = (Get-FileHash -LiteralPath (Join-Path $projectPath 'CMakeLists.txt') -Algorithm SHA256).Hash.ToLowerInvariant()
        cli_sha256 = (Get-FileHash -LiteralPath (Join-Path $buildPath 'Release\vzip.exe') -Algorithm SHA256).Hash.ToLowerInvariant()
        plugin_sha256 = (Get-FileHash -LiteralPath (Join-Path $buildPath 'Release\VZip.dll') -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    [IO.File]::WriteAllText((Join-Path $projectPath ('.local\build-' + $Architecture + '.json')), ($record | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
    if (!$SkipPackage) {
        $packageArguments = @{ Architecture = $Architecture; ProjectRoot = $projectPath; NoPause = $true; Silent = $Silent; IncludeSource = $IncludeSource }
        & (Join-Path $PSScriptRoot 'Package.ps1') @packageArguments
        if ($LASTEXITCODE -ne 0) { throw 'Packaging failed / 打包失败。' }
    }
    Status ('Built / 构建完成: ' + $Architecture)
} catch {
    $exitCode = 1
    if (!$Silent) { [Console]::Error.WriteLine($_.Exception.Message) }
} finally {
    if (!$NoPause -and !$Silent) { $null = Read-Host 'Enter to finish / 按 Enter 结束' }
}
# 0: build succeeded (tests_run states runtime coverage); 1: build/test/package failure.
# Parameter-binding errors occur before this body and normally return 1.
exit $exitCode
