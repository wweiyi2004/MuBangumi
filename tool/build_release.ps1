<#
.SYNOPSIS
Lightweight mobile release builder for MuBangumi v3 (ordinary APK / split ABI / Shorebird baseline & patch).
#>
param(
  [ValidateSet('apk', 'appbundle')]
  [string]$Target = 'apk',
  [switch]$SplitPerAbi,
  [switch]$Shorebird,
  [switch]$Patch,
  [string]$ReleaseVersion = '',
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

Write-Host '==> [1/3] Running architecture check, flutter analyze, and tests...' -ForegroundColor Cyan
python tool/check_arch.py --self-test
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

flutter analyze
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

flutter test
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

if ($Shorebird -or $Patch) {
  Write-Host '==> [2/3] Preparing Shorebird mobile build...' -ForegroundColor Cyan
  $cmd = @()
  if ($Patch) {
    if ([string]::IsNullOrWhiteSpace($ReleaseVersion)) {
      throw 'Shorebird patch requires -ReleaseVersion (e.g. 3.0.0+5000).'
    }
    $cmd = @('patch', 'android', "--release-version=$ReleaseVersion")
  } else {
    $artifact = if ($Target -eq 'appbundle') { 'aab' } else { 'apk' }
    $cmd = @('release', 'android', "--artifact=$artifact")
  }
  if ($DryRun) { $cmd += '--dry-run' }
  Write-Host ("shorebird " + ($cmd -join ' '))
  & shorebird @cmd
  exit $LASTEXITCODE
}

Write-Host "==> [2/3] Building Flutter $Target (--release)..." -ForegroundColor Cyan
$buildArgs = @('build', $Target, '--release', '--obfuscate', '--split-debug-info=release-symbols')
if ($Target -eq 'apk' -and $SplitPerAbi) {
  $buildArgs += '--split-per-abi'
}
Write-Host ("flutter " + ($buildArgs -join ' '))
& flutter @buildArgs
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host '==> [3/3] Computing SHA-256 digests for generated APKs...' -ForegroundColor Green
Get-ChildItem 'build/app/outputs/flutter-apk/*.apk' -ErrorAction SilentlyContinue | ForEach-Object {
  $hash = (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
  $mb = [math]::Round($_.Length / 1MB, 2)
  Write-Host "$($_.Name) ($mb MB)  SHA256=$hash"
}
