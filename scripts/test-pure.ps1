# 在 Windows 上跑纯逻辑层测试（FileReaderPure）
#
# 前置：
#   1. Swift 官方 Windows 工具链（默认 %LOCALAPPDATA%\Programs\Swift）
#   2. Visual Studio 2022 Build Tools，含「使用 C++ 的桌面开发」工作负载
#   3. Smart App Control 已关闭——开启时会直接拦截未签名的 swiftc.exe
#      （错误信息：应用程序控制策略已阻止此文件）
#
# 用法：pwsh -File scripts/test-pure.ps1 [额外的 swift test 参数]

$ErrorActionPreference = 'Stop'

function Resolve-SwiftRoot {
    foreach ($root in @("$env:LOCALAPPDATA\Programs\Swift", 'C:\Program Files\Swift')) {
        if (Test-Path -LiteralPath "$root\Toolchains") { return $root }
    }
    return $null
}

function Import-MsvcEnvironment {
    $vcvars = 'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
    if (-not (Test-Path -LiteralPath $vcvars)) {
        throw "找不到 $vcvars，请先安装 Visual Studio 2022 Build Tools 的 C++ 工作负载。"
    }
    foreach ($line in (cmd /c "`"$vcvars`" >nul 2>&1 && set")) {
        if ($line -match '^([^=]+)=(.*)$') { Set-Item -Path "Env:$($Matches[1])" -Value $Matches[2] }
    }
}

$root = Resolve-SwiftRoot
if (-not $root) {
    throw '未找到 Swift 工具链。请安装 https://www.swift.org/install/windows/ 的官方安装包。'
}

# 工具链 bin 之外还必须带上 Runtimes（否则 swiftc 起来就是 0xC0000135 缺 DLL），
# 以及 SDKROOT 指向 Platforms 下的 Windows.sdk（否则报 unable to load standard library）
$toolBin = Get-ChildItem -LiteralPath "$root\Toolchains" -Directory |
    ForEach-Object { Join-Path $_.FullName 'usr\bin' } |
    Where-Object { Test-Path -LiteralPath (Join-Path $_ 'swift.exe') } |
    Select-Object -First 1
$runBin = Get-ChildItem -LiteralPath "$root\Runtimes" -Directory -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName 'usr\bin' } |
    Where-Object { Test-Path -LiteralPath $_ } |
    Select-Object -First 1
$sdk = Get-ChildItem -LiteralPath "$root\Platforms" -Directory -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName 'Windows.platform\Developer\SDKs\Windows.sdk' } |
    Where-Object { Test-Path -LiteralPath $_ } |
    Select-Object -First 1

if (-not $toolBin) { throw "在 $root\Toolchains 下找不到 swift.exe。" }
if (-not $sdk) { throw "在 $root\Platforms 下找不到 Windows.sdk。" }

Import-MsvcEnvironment
$env:Path = (@($toolBin, $runBin, $env:Path) | Where-Object { $_ }) -join ';'
$env:SDKROOT = $sdk

Write-Host "Swift: $((& (Join-Path $toolBin 'swift.exe') --version | Select-Object -First 1))" -ForegroundColor Cyan

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
try {
    & (Join-Path $toolBin 'swift.exe') test @args
    exit $LASTEXITCODE
}
finally {
    Pop-Location
}