param(
    [string]$Tag,
    [string]$GiteeRepository = 'wweiyi/mu-bangumi',
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $PSScriptRoot 'toolchain.ps1')
$mirrorPython = Get-MuPython release_mirror

$previousToken = $env:GITEE_TOKEN
$secureToken = $null
try {
    if (-not $DryRun -and [string]::IsNullOrWhiteSpace($previousToken)) {
        $secureToken = Read-Host '请粘贴 Gitee 私人令牌（不会显示或保存到文件），然后按 Enter' -AsSecureString
        $tokenPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureToken)
        try {
            $env:GITEE_TOKEN = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($tokenPointer)
        } finally {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($tokenPointer)
        }
    }
    $arguments = @((Join-Path $PSScriptRoot 'mirror_release.py'), '--repository', $GiteeRepository)
    if ($Tag) { $arguments += @('--tag', $Tag) }
    if ($DryRun) { $arguments += '--dry-run' }
    & $mirrorPython @arguments
    if ($LASTEXITCODE -ne 0) { throw '发布未完成；上方日志包含具体原因。已存在的同名附件会在下次运行时校验复用。' }
} finally {
    $env:GITEE_TOKEN = $previousToken
    if ($null -ne $secureToken) { $secureToken.Dispose() }
}
