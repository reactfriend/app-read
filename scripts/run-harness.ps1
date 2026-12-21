# 在 Windows 上跑「实测」：FileReaderHarness（真实文件系统上的端到端脚本）
#
# 与 test-pure.ps1 的区别：
#   - test-pure.ps1 跑单元测试（判断语句对错）
#   - run-harness.ps1 跑一条完整用户路径（真的建文件、改名、移动、进回收站、恢复、搜索），
#     打印每一步的 ✓ / ✗，可直接当冒烟门槛
#
# 用法：pwsh -File scripts/run-harness.ps1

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

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
try {
    & (Join-Path $toolBin 'swift.exe') run --quiet FileReaderHarness
    exit $LASTEXITCODE
}
finally {
    Pop-Location
}
