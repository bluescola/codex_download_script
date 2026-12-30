if ($args.Count -eq 1 -and $args[0] -in '-Help', '-h', '--help') {
    Write-Host '用法：.\check-codex-env.ps1  只读检查 Codex 认证、代理和 app-server 状态。'
    exit 0
}
if ($args.Count -ne 0) {
    [Console]::Error.WriteLine('[ERROR] 不支持该参数，请使用 -Help 查看用法。')
    exit 2
}
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    [Console]::Error.WriteLine('[ERROR] 此脚本仅适用于 Windows。')
    exit 2
}

$core = Join-Path $PSScriptRoot '..\script-modules\diagnostics\check-codex-env.cjs'
if (-not (Test-Path -LiteralPath $core -PathType Leaf)) {
    $core = Join-Path $PSScriptRoot 'check-codex-env.cjs'
}
if (-not (Test-Path -LiteralPath $core -PathType Leaf)) {
    [Console]::Error.WriteLine('[ERROR] 缺少诊断程序，请把 script-modules\diagnostics\check-codex-env.cjs 复制到脚本目录。')
    exit 2
}

$node = Get-Command node.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $node -or (& $node.Source --version 2>$null) -notmatch '^v(\d+)\.' -or [int]$Matches[1] -lt 18) {
    [Console]::Error.WriteLine('[ERROR] 请确保 PATH 中有可用的 Node.js 18 或更高版本。')
    exit 2
}
& $node.Source $core
exit $LASTEXITCODE
