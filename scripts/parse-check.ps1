# 无 Xcode 时的最低验证：只做语法解析（不类型检查、不编译）
#
# 用法：pwsh -File scripts/parse-check.ps1 [目标目录...]
# 默认依次解析 Sources、Tests/FileReaderPureTests、Tests/FileReaderCoreTests。
# 三个目录要分开跑：两个 CoreLogicTests.swift 同名，一次性传入会报 "filename used twice"。

$ErrorActionPreference = 'Stop'

function Resolve-SwiftRoot {
    foreach ($root in @("$env:LOCALAPPDATA\Programs\Swift", 'C:\Program Files\Swift')) {
        if (Test-Path -LiteralPath "$root\Toolchains") { return $root }
    }
    return $null
}

function Import-MsvcEnvironment {
    $vcvars = 'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
    if (-not (Test-Path -LiteralPath $vcvars)) { throw "找不到 $vcvars" }
    foreach ($line in (cmd /c "`"$vcvars`" >nul 2>&1 && set")) {
        if ($line -match '^([^=]+)=(.*)$') { Set-Item -Path "Env:$($Matches[1])" -Value $Matches[2] }
    }
}

$root = Resolve-SwiftRoot
if (-not $root) { throw '未找到 Swift 工具链。' }

$toolBin = Get-ChildItem -LiteralPath "$root\Toolchains" -Directory |
    ForEach-Object { Join-Path $_.FullName 'usr\bin' } |
    Where-Object { Test-Path -LiteralPath (Join-Path $_ 'swiftc.exe') } |
    Select-Object -First 1
$runBin = Get-ChildItem -LiteralPath "$root\Runtimes" -Directory -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName 'usr\bin' } |
    Where-Object { Test-Path -LiteralPath $_ } |
    Select-Object -First 1
$sdk = Get-ChildItem -LiteralPath "$root\Platforms" -Directory -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName 'Windows.platform\Developer\SDKs\Windows.sdk' } |
    Where-Object { Test-Path -LiteralPath $_ } |
    Select-Object -First 1

if (-not $toolBin) { throw "找不到 swiftc.exe" }
if (-not $sdk) { throw "找不到 Windows.sdk" }

Import-MsvcEnvironment
$env:Path = (@($toolBin, $runBin, $env:Path) | Where-Object { $_ }) -join ';'
$env:SDKROOT = $sdk

$repoRoot = Split-Path -Parent $PSScriptRoot
$targets = if ($args.Count -gt 0) { $args } else {
    @('Sources', 'Tests\FileReaderPureTests', 'Tests\FileReaderCoreTests', 'Packages\FileReaderEPUB\Sources', 'UITests')
}

$failed = 0
foreach ($target in $targets) {
    $dir = if ([IO.Path]::IsPathRooted($target)) { $target } else { Join-Path $repoRoot $target }
    if (-not (Test-Path -LiteralPath $dir)) { Write-Host "跳过（不存在）：$target" -ForegroundColor Yellow; continue }

    $files = Get-ChildItem -LiteralPath $dir -Recurse -Filter *.swift | ForEach-Object { $_.FullName }
    if (-not $files) { continue }

    Write-Host "解析 $target（$($files.Count) 个文件）…" -ForegroundColor Cyan
    # 注意：这里不能写 @files。那是 PowerShell 的 splatting 运算符，
    # $files 只有一个元素（UITests 就一个文件）时会退化成把字符串按字符拆开，
    # swiftc 会报一堆 "unexpected input file: s/w/i/f/t"。
    & (Join-Path $toolBin 'swiftc.exe') -parse $files
    if ($LASTEXITCODE -ne 0) {
        Write-Host "失败：$target" -ForegroundColor Red
        $failed++
    }
}

if ($failed -gt 0) { exit 1 }
Write-Host '全部解析通过' -ForegroundColor Green
