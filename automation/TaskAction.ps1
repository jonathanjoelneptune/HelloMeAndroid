# Launch without a persistent console and propagate the publisher's exit code.
function New-HelloPublisherAction {
    param([Parameter(Mandatory=$true)][string]$Root)
    $shell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $command = '$ErrorActionPreference = ''Stop''; $homeDir = Join-Path $env:LOCALAPPDATA ''HelloMeAndroid-Publisher''; $config = Get-Content -LiteralPath (Join-Path $homeDir ''config.json'') -Raw | ConvertFrom-Json; & $config.node (Join-Path $homeDir ''release.mjs''); exit $LASTEXITCODE'
    New-ScheduledTaskAction -Execute $shell -Argument ('-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -Command "' + $command + '"') -WorkingDirectory $Root
}
