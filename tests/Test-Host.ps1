# SPDX-License-Identifier: MIT
[CmdletBinding()]
param(
    [ValidateSet('x64', 'x86', 'ARM64')][string]$Architecture = 'x64',
    [string]$HostDirectory,
    [string]$Extractor = (Join-Path $env:ProgramFiles '7-Zip\7z.exe'),
    [switch]$NoPause,
    [switch]$Silent,
    [ValidateNotNullOrEmpty()][string]$InstallerPath,
    [Parameter(DontShow)][string]$ProjectRoot
)
$ErrorActionPreference = 'Stop'
$temporaryPath = Join-Path ([IO.Path]::GetTempPath()) ('vzip-cli-host-' + [guid]::NewGuid().ToString('N'))
$exitCode = 0
$checks = New-Object 'Collections.Generic.List[string]'
function Run-Host([string[]]$Arguments, [int]$Expected = 0) {
    # Windows PowerShell represents redirected native stderr as ErrorRecord.
    # Expected CRC/data failures must be checked by exit code in both shells.
    $ErrorActionPreference = 'Continue'
    $hostOutput = (& $script:hostExecutable @Arguments 2>&1) -join "`n"
    $nativeExitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($nativeExitCode -ne $Expected) { throw ('Host exit code {0}, expected {1}: {2}' -f $nativeExitCode, $Expected, $hostOutput) }
    return $hostOutput
}
function Run-Cli([string[]]$Arguments, [int]$Expected = 0) {
    $ErrorActionPreference = 'Continue'
    $cliOutput = (& $script:cliExecutable @Arguments 2>&1) -join "`n"
    $nativeExitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($nativeExitCode -ne $Expected) { throw ('CLI exit code {0}, expected {1}: {2}' -f $nativeExitCode, $Expected, $cliOutput) }
    return $cliOutput
}
function Test-OrdinaryZip([string]$Archive, [string]$Stage, [string]$ExpectedHash) {
    $listing = Run-Host @('l', '-slt', $Archive)
    if ($listing -notmatch '(?m)^Type = zip\r?$' -or $listing -notmatch '(?m)^Path = expected\.bin\r?$') {
        throw 'Unexpected ZIP handler or entry / ZIP 处理器或条目不符。'
    }
    $checks.Add("$Stage ZIP list")
    $null = Run-Host @('t', $Archive)
    $checks.Add("$Stage ZIP test")
    $destination = Join-Path $temporaryPath ('zip-' + $Stage)
    $null = Run-Host @('x', '-y', ('-o' + $destination), $Archive)
    $items = @(Get-ChildItem -LiteralPath $destination -Force)
    if ($items.Count -ne 1 -or $items[0].PSIsContainer -or $items[0].Name -cne 'expected.bin' -or
        (Get-FileHash -LiteralPath $items[0].FullName -Algorithm SHA256).Hash -ine $ExpectedHash) {
        throw 'ZIP output differs / ZIP 解压内容不符。'
    }
    $checks.Add("$Stage ZIP extraction")
}
try {
    if ($PSVersionTable.PSVersion.Major -eq 5) {
        Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1') -ErrorAction Stop
    }
    if ($HostDirectory -and $InstallerPath) {
        throw 'Use either HostDirectory or InstallerPath / 宿主目录和安装器文件只能指定一项。'
    }
    if ($HostDirectory -and $env:GITHUB_ACTIONS -eq 'true') {
        throw 'CI requires a pinned host installer / CI 必须使用已锁定的宿主安装器。'
    }
    if (!$ProjectRoot) { $ProjectRoot = Split-Path $PSScriptRoot -Parent }
    $projectPath = (Resolve-Path -LiteralPath $ProjectRoot).ProviderPath
    $helper = Join-Path $projectPath 'scripts\Package.Common.ps1'
    if (!(Test-Path -LiteralPath $helper -PathType Leaf)) {
        # The standalone template keeps its helper next to the test script.
        $helper = Join-Path $PSScriptRoot 'scripts\Package.Common.ps1'
    }
    . $helper
    $lock = Get-Content -LiteralPath (Join-Path $projectPath 'dependencies.lock.json') -Raw | ConvertFrom-Json
    $asset = $lock.host.$Architecture
    if ($lock.host.version -notmatch '^\d+\.\d+$' -or $asset.sha256 -notmatch '^[0-9a-f]{64}$' -or
        $asset.file -notmatch '^7z[0-9]+(?:-x64|-arm64)?\.exe$') {
        throw 'Invalid host lock entry / 宿主锁定信息无效。'
    }
    $build = Get-Content -LiteralPath (Join-Path $projectPath ('.local\build-' + $Architecture + '.json')) -Raw | ConvertFrom-Json
    $buildPath = Join-Path $projectPath ('.local\msvc-' + $Architecture + '\Release')
    $dllPath = Join-Path $buildPath 'VZip.dll'
    $script:cliExecutable = Join-Path $buildPath 'vzip.exe'
    $testExecutable = Join-Path $buildPath 'vzip_tests.exe'
    $dllHash = (Get-FileHash -LiteralPath $dllPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $cliHash = (Get-FileHash -LiteralPath $script:cliExecutable -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($build.architecture -ne $Architecture -or $build.plugin_sha256 -ine $dllHash -or $build.cli_sha256 -ine $cliHash) {
        throw 'Build record or binaries differ / 构建记录或二进制文件不符。'
    }
    foreach ($path in @($dllPath, $script:cliExecutable, $testExecutable)) {
        if ((Get-PeArchitecture ([IO.File]::ReadAllBytes($path))) -ine $Architecture) {
            throw 'Target architecture differs / 目标程序架构不符。'
        }
    }
    New-Item -ItemType Directory -Path $temporaryPath | Out-Null
    $privateHost = Join-Path $temporaryPath 'host'
    New-Item -ItemType Directory -Path $privateHost | Out-Null
    $installerHash = $null
    if ($HostDirectory) {
        $hostSource = 'directory'
        foreach ($name in @('7z.exe', '7z.dll')) {
            Copy-Item -LiteralPath (Join-Path $HostDirectory $name) -Destination $privateHost
        }
    } else {
        $installer = Join-Path $temporaryPath $asset.file
        if ($InstallerPath) {
            $hostSource = 'cached-installer'
            if (!(Test-Path -LiteralPath $InstallerPath -PathType Leaf)) {
                throw 'Cached installer missing / 找不到缓存安装器。'
            }
            Copy-Item -LiteralPath $InstallerPath -Destination $installer
        } else {
            $hostSource = 'downloaded-installer'
            Invoke-WebRequest -Uri ($lock.host.base_url + $asset.file) -OutFile $installer -TimeoutSec 60 -UseBasicParsing
        }
        $installerHash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($installerHash -ine $asset.sha256) { throw 'Host hash mismatch / 宿主散列不符。' }
        if (!(Test-Path -LiteralPath $Extractor -PathType Leaf)) { throw 'Supply a full 7-Zip extractor / 请指定完整 7-Zip 解包器。' }
        $cleanExtractor = Join-Path $temporaryPath 'extractor'
        New-Item -ItemType Directory -Path $cleanExtractor | Out-Null
        Copy-Item -LiteralPath $Extractor -Destination (Join-Path $cleanExtractor '7z.exe')
        Copy-Item -LiteralPath (Join-Path (Split-Path $Extractor -Parent) '7z.dll') -Destination $cleanExtractor
        # Avoid loading unrelated or older plugins from the system extractor.
        $extraction = (& (Join-Path $cleanExtractor '7z.exe') x -y ('-o' + $privateHost) $installer '7z.exe' '7z.dll' 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0) { throw ('Static host extraction failed / 宿主静态提取失败: ' + $extraction) }
    }
    foreach ($name in @('7z.exe', '7z.dll')) {
        $path = Join-Path $privateHost $name
        $version = [Diagnostics.FileVersionInfo]::GetVersionInfo($path).FileVersion
        if ($version -cne $lock.host.version -or (Get-PeArchitecture ([IO.File]::ReadAllBytes($path))) -ine $Architecture) {
            throw ('Host version or PE architecture differs / 宿主版本或架构不符: ' + $name)
        }
    }
    $script:hostExecutable = Join-Path $privateHost '7z.exe'
    $fixturePath = Join-Path $temporaryPath 'fixtures'
    & $testExecutable --fixtures $fixturePath *> $null
    if ($LASTEXITCODE -ne 0) { throw 'Fixture/core tests failed / 夹具与核心测试失败。' }
    $bare = Run-Host @('i')
    $bareFormatRows = ($bare -split 'Formats:', 2)[-1]
    if ($bareFormatRows -match '(?m)^[^\r\n]*\s(?:VZip|VZstd|VZstdDelta)\s') { throw 'Host baseline is not isolated / 宿主基线非独立副本。' }
    $checks.Add('clean host baseline')
    $zip = Join-Path $temporaryPath 'ordinary.zip'
    $plain = Join-Path $fixturePath 'expected.bin'
    $plainHash = (Get-FileHash -LiteralPath $plain -Algorithm SHA256).Hash
    $null = Run-Host @('a', '-tzip', $zip, $plain)
    Test-OrdinaryZip $zip 'clean' $plainHash
    $ordinary = Join-Path $temporaryPath 'ordinary.7z'
    $prefixed = Join-Path $temporaryPath 'prefixed.exe'
    $null = Run-Host @('a', '-t7z', $ordinary, $plain)
    # A valid PE prefix exercises SFX probing without executing the prefix.
    [IO.File]::WriteAllBytes($prefixed, ([IO.File]::ReadAllBytes($script:hostExecutable) + [IO.File]::ReadAllBytes($ordinary)))
    $null = Run-Host @('t', $prefixed)
    $checks.Add('clean host opens PE-prefixed 7z archive')
    New-Item -ItemType Directory -Path (Join-Path $privateHost 'Formats') | Out-Null
    Copy-Item -LiteralPath $dllPath -Destination (Join-Path $privateHost 'Formats\VZip.dll')
    $formats = Run-Host @('i')
    $formatRows = ($formats -split 'Formats:', 2)[-1]
    if ($formatRows -notmatch '(?m)^[^\r\n]*\sVZip\s' -or $formatRows -notmatch '(?m)^[^\r\n]*\sVZstd\s' -or
        $formatRows -notmatch '(?m)^[^\r\n]*\sVZstdDelta\s') { throw 'Plugin not loaded / 插件未加载。' }
    $checks.Add('all three formats registered')
    Test-OrdinaryZip $zip 'plugin' $plainHash
    $null = Run-Host @('t', $ordinary)
    $null = Run-Host @('t', $prefixed)
    $checks.Add('plugin preserves ordinary and PE-prefixed 7z detection')
    $prefixedOutput = Join-Path $temporaryPath 'prefixed-output'
    $null = Run-Host @('x', '-y', ('-o' + $prefixedOutput), $prefixed)
    if ((Get-FileHash -LiteralPath (Join-Path $prefixedOutput 'expected.bin') -Algorithm SHA256).Hash -ne $plainHash) {
        throw 'Prefixed archive output differs / 带前缀压缩包的内容不符。'
    }
    $checks.Add('plugin preserves PE-prefixed 7z extraction')
    foreach ($extension in @('vz', 'vsz')) {
        $source = Join-Path $fixturePath ('sample.' + $extension)
        $listing = Run-Host @('l', '-slt', $source)
        if ($listing -notmatch 'Size = 16') { throw 'Unexpected item listing / 条目列表不符。' }
        $checks.Add($extension + ' list')
        $null = Run-Host @('t', $source)
        $checks.Add($extension + ' test')
        $destination = Join-Path $temporaryPath ('中文 & ! ' + $extension)
        $null = Run-Host @('x', '-y', ('-o' + $destination), $source)
        $files = @(Get-ChildItem -LiteralPath $destination -File)
        if ($files.Count -ne 1 -or (Get-FileHash -LiteralPath $files[0].FullName -Algorithm SHA256).Hash -ne $plainHash) {
            throw 'Extracted bytes differ / 解压内容不符。'
        }
        $checks.Add($extension + ' extraction and special output path')
        $bad = Join-Path $fixturePath ('bad-crc.' + $extension)
        $null = Run-Host @('t', $bad) 2
        $checks.Add($extension + ' CRC failure exit code')
        # Content detection must work for Steam names with a suffix after .vz.
        $renamed = Join-Path $fixturePath ('资源 & !.zip.vz.' + $extension + '_123')
        Copy-Item -LiteralPath $source -Destination $renamed
        $null = Run-Host @('t', $renamed)
        $checks.Add($extension + ' signature detection and special input path')
        $inspection = Run-Cli @('inspect', $source)
        if ($inspection -notmatch 'integrity_checked=false') { throw 'Inspection claimed integrity / 结构检查误报完整性。' }
        $checks.Add($extension + ' CLI inspect boundary')
        $null = Run-Cli @('test', $source)
        $checks.Add($extension + ' CLI test')
        $cliOutputPath = Join-Path $temporaryPath ('独立 & ! ' + $extension + '.bin')
        $null = Run-Cli @('extract', $renamed, $cliOutputPath)
        if ((Get-FileHash -LiteralPath $cliOutputPath -Algorithm SHA256).Hash -ne $plainHash) { throw 'CLI bytes differ / CLI 内容不符。' }
        $checks.Add($extension + ' CLI extraction and Unicode paths')
        $null = Run-Cli @('extract', $source, $cliOutputPath) 1
        if ((Get-FileHash -LiteralPath $cliOutputPath -Algorithm SHA256).Hash -ne $plainHash) { throw 'Existing output changed / 已有输出被改变。' }
        $checks.Add($extension + ' CLI refuses overwrite')
        $failedOutputPath = Join-Path $temporaryPath ('failed-' + $extension)
        $null = Run-Cli @('extract', $bad, $failedOutputPath) 1
        if ((Test-Path -LiteralPath $failedOutputPath) -or @(Get-ChildItem -LiteralPath $temporaryPath -Filter '*.vzip-tmp-*').Count) { throw 'Failed CLI output retained / 失败后输出未清理。' }
        $checks.Add($extension + ' CLI failed-output cleanup')
    }
    $delta = Join-Path $fixturePath 'sample.vszd'
    $base = $delta + '.base'
    $expectedHash = (Get-FileHash -LiteralPath (Join-Path $fixturePath 'expected-delta.bin') -Algorithm SHA256).Hash
    $listing = Run-Host @('l', '-slt', $delta)
    if ($listing -notmatch 'Size = 784') { throw 'Delta listing mismatch / 差分条目列表不符。' }
    $checks.Add('VSZd list')
    $null = Run-Host @('t', $delta)
    $checks.Add('VSZd test with companion')
    $destination = Join-Path $temporaryPath '差分 & ! output'
    $null = Run-Host @('x', '-y', ('-o' + $destination), $delta)
    $files = @(Get-ChildItem -LiteralPath $destination -File)
    if ($files.Count -ne 1 -or (Get-FileHash -LiteralPath $files[0].FullName -Algorithm SHA256).Hash -ne $expectedHash) {
        throw 'Delta extracted bytes differ / 差分解压内容不符。'
    }
    $checks.Add('VSZd host extraction')
    $renamed = Join-Path $fixturePath '差分 & !.zip.vz_123'
    Copy-Item -LiteralPath $delta -Destination $renamed
    Copy-Item -LiteralPath $base -Destination ($renamed + '.base')
    $null = Run-Host @('t', $renamed)
    $checks.Add('VSZd signature detection and Unicode companion')
    Remove-Item -LiteralPath $base
    $null = Run-Host @('l', $delta)
    $null = Run-Host @('t', $delta) 2
    $checks.Add('VSZd lists without base and test reports failure')
    $null = Run-Cli @('inspect', $delta)
    $null = Run-Cli @('test', $delta) 1
    $checks.Add('VSZd CLI inspect without base and missing-base error')
    $old = Join-Path $fixturePath '原始 & ! 块.bin'
    Copy-Item -LiteralPath ($renamed + '.base') -Destination $old
    $null = Run-Cli @('test', $delta, '--base', $old)
    $output = Join-Path $temporaryPath '差分 CLI & !.bin'
    $null = Run-Cli @('extract', '--base', $old, $renamed, $output)
    if ((Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash -ne $expectedHash) { throw 'Delta CLI output mismatch / 差分 CLI 内容不符。' }
    $checks.Add('VSZd CLI explicit base and Unicode paths')
    $null = Run-Cli @('extract', $delta, $output, '--base', $old) 1
    if ((Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash -ne $expectedHash) { throw 'Delta output overwritten / 差分输出被覆盖。' }
    $checks.Add('VSZd CLI refuses overwrite')
    [IO.File]::WriteAllBytes($base, (New-Object byte[] 1024))
    $null = Run-Host @('t', $delta) 2
    $failed = Join-Path $temporaryPath 'delta-failed.bin'
    $null = Run-Cli @('extract', $delta, $failed, '--base', $base) 1
    if ((Test-Path -LiteralPath $failed) -or @(Get-ChildItem -LiteralPath $temporaryPath -Filter '*.vzip-tmp-*').Count) {
        throw 'Delta failure left output / 差分失败后残留输出。'
    }
    $checks.Add('VSZd wrong-base host error and CLI atomic cleanup')
    $null = Run-Cli @('test', (Join-Path $fixturePath 'sample.vz'), '--base', $old) 2
    $null = Run-Cli @('test', $delta, '--base') 2
    $null = Run-Cli @('test', $delta, '--base', $old, '--base', $old) 2
    $null = Run-Cli @('inspect', $delta, '--base', $old) 2
    $null = Run-Cli @('test', '--unknown', $delta) 2
    $checks.Add('VSZd unused duplicate missing and unknown option errors')
    $null = Run-Cli @('test', (Join-Path $fixturePath 'bad-crc.vszd'), '--base', $old) 1
    $null = Run-Host @('t', (Join-Path $fixturePath 'bad-crc.vszd')) 2
    $checks.Add('VSZd CRC failures')
    $null = Run-Cli @('invalid') 2
    $checks.Add('CLI argument exit code')
    $evidencePath = Join-Path $projectPath '.local\test-results'
    New-Item -ItemType Directory -Path $evidencePath -Force | Out-Null
    $record = [ordered]@{
        observed_utc = [DateTime]::UtcNow.ToString('o')
        architecture = $Architecture
        powershell_version = $PSVersionTable.PSVersion.ToString()
        host_banner = ($formats -split "`n" | Where-Object { $_ -match '^7-Zip ' } | Select-Object -First 1)
        host_version = $version
        host_source = $hostSource
        host_installer_sha256 = $installerHash
        host_exe_sha256 = (Get-FileHash -LiteralPath $script:hostExecutable -Algorithm SHA256).Hash.ToLowerInvariant()
        host_dll_sha256 = (Get-FileHash -LiteralPath (Join-Path $privateHost '7z.dll') -Algorithm SHA256).Hash.ToLowerInvariant()
        passed = $checks.Count
        checks = @($checks.ToArray())
        dll_sha256 = $dllHash
        cli_sha256 = $cliHash
        scope = 'Synthetic vectors, ordinary ZIP, ordinary and PE-prefixed 7z. No GUI or Valve client execution.'
    }
    [IO.File]::WriteAllText((Join-Path $evidencePath ('host-' + $Architecture + '.json')), ($record | ConvertTo-Json -Depth 4), [Text.UTF8Encoding]::new($false))
    if (!$Silent) { Write-Host ('Host checks passed / 宿主检查通过: ' + $checks.Count) }
} catch {
    $exitCode = 1
    if (!$Silent) { [Console]::Error.WriteLine($_.Exception.Message) }
} finally {
    if (Test-Path -LiteralPath $temporaryPath) {
        $resolved = [IO.Path]::GetFullPath($temporaryPath)
        $expectedParent = [IO.Path]::GetTempPath().TrimEnd('\')
        if ((Split-Path $resolved -Parent) -ne $expectedParent -or (Split-Path $resolved -Leaf) -notlike 'vzip-cli-host-*' -or
            ((Get-Item -LiteralPath $resolved -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { $exitCode = 1 }
        else {
            try { Remove-Item -LiteralPath $resolved -Recurse -Force } catch { $exitCode = 1; if (!$Silent) { [Console]::Error.WriteLine('Temporary cleanup failed / 临时目录清理失败。') } }
        }
    }
    if (!$NoPause -and !$Silent) { $null = Read-Host 'Enter to finish / 按 Enter 结束' }
}
# 0: all checks and cleanup succeeded; 1: precondition/check/cleanup failed.
exit $exitCode
