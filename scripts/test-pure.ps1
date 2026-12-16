# 在 Windows 上跑纯逻辑层测试（FileReaderPure）
#
# 前置：
#   1. Swift 工具链已安装（默认 %LOCALAPPDATA%\Programs\Swift）
#   2. Visual Studio 2022 Build Tools 已装，且包含「使用 C++ 的桌面开发」工作负载
#   3. Smart App Control 已关闭——开启时会直接拦截未签名的 swiftc.exe
#      （错误信息：应用程序控制策略已阻止此文件）
#
# 用法：pwsh -File scripts/test-pure.ps1 [额外的 swift test 参数]

$ErrorActionPreference = 'Stop'

function Resolve-SwiftBin {
    $roots = @(
        "$env:LOCALAPPDATA\Programs\Swift",
        'C:\Program Files\Swift',
        'C:\Library\Developer\Toolchains'
    )
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $hit = Get-ChildItem -LiteralPath $root -Recurse -Filter 'swift.exe' -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($hit) { return $hit.Directory.FullName }
    }
    return $null
}

function Import-MsvcEnvironment {
    $vcvars = 'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
    if (-not (Test-Path -LiteralPath $vcvars)) {
        throw "找不到 $vcvars，请先安装 Visual Studio 2022 Build Tools 的 C++ 工作负载。"
    }
    $lines = cmd /c "`"$vcvars`" >nul 2>&1 && set"
    foreach ($line in $lines) {
        if ($line -match '^([^=]+)=(.*)$') {
            Set-Item -Path "Env:$($Matches[1])" -Value $Matches[2]
        }
    }
}

$swiftBin = Resolve-SwiftBin
if (-not $swiftBin) {
    throw '未找到 Swift 工具链。请安装 https://www.swift.org/install/windows/ 的官方安装包。'
}

Import-MsvcEnvironment
$env:Path = "$swiftBin;$env:Path"

Write-Host "Swift: $((& "$swiftBin\swift.exe" --version) -join ' ')" -ForegroundColor Cyan

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
try {
    & "$swiftBin\swift.exe" test --filter FileReaderPureTests @args
    exit $LASTEXITCODE
}
finally {
    Pop-Location
}