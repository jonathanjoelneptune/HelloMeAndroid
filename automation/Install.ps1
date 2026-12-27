# Windows PowerShell 5.1. Run as the user who signed the original APKs.
[CmdletBinding()]
param([switch]$Check,[switch]$SignedOnly,[ValidateRange(1,10000)][int]$Count=20,[switch]$Remove,[switch]$CheckNode,[switch]$RepairTask,[switch]$UseMain,[ValidateSet("HelloMePages","HelloMeAndroid")][string]$Pages)
$ErrorActionPreference = 'Stop'
$task = 'HelloMeAndroid-Publisher'
$root = Join-Path $env:LOCALAPPDATA 'HelloMeAndroid-Publisher'
if ($Remove) {
    if (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue) {
        Stop-ScheduledTask -TaskName $task
        Unregister-ScheduledTask -TaskName $task -Confirm:$false
    }
    Remove-Item -LiteralPath "$root\password.xml" -Force -ErrorAction SilentlyContinue
    Write-Host 'Publisher stopped. Keystore and published APKs retained.'
    return
}
if ($Check -or $SignedOnly -or $PSBoundParameters.ContainsKey('Count')) {
    . "$PSScriptRoot\History.ps1"
    Show-HelloPublisherHistory -Root $root -TaskName $task -Count $Count -SignedOnly:$SignedOnly
    return
}
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'Windows is required.' }
$node = (Get-Command node.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (!$node) { throw 'Node.js was not found on PATH. Install Node 22 or later.' }
$nodeVersion = & $node --version
if ($LASTEXITCODE -ne 0 -or $nodeVersion -notmatch '^v([0-9]+)\.[0-9]+\.[0-9]+(?:[-+].*)?$') {
    throw "Cannot read the Node.js version from $node."
}
if ([int]$Matches[1] -lt 22) { throw "Found Node.js $nodeVersion. Install Node 22 or later." }
Write-Host "Node.js $nodeVersion verified."
if ($CheckNode) { return }
 . "$PSScriptRoot\TaskAction.ps1"
if ($UseMain -or $Pages) {
    $existing = Get-ScheduledTask -TaskName $task -ErrorAction Stop
    if ($existing.State -eq 'Running') { throw 'Wait for publication to finish and retry.' }
    foreach ($name in 'config.json','password.xml','release.mjs') {
        if (!(Test-Path -LiteralPath (Join-Path $root $name) -PathType Leaf)) { throw 'Existing publisher required.' }
    }
    if ($Pages) {
        Write-Host "Preparing signed public participant downloads in $Pages using your GitHub CLI account."
        & $node "$PSScriptRoot\SetupPages.mjs" $Pages
        if ($LASTEXITCODE) { throw 'Page setup is incomplete. The local APK signer was not replaced.' }
        if ((Get-ScheduledTask -TaskName $task).State -eq 'Running') {
            Start-Sleep -Seconds 20
            if ((Get-ScheduledTask -TaskName $task).State -eq 'Running') { throw 'Wait for the current task to finish, then retry.' }
        }
    }
    $next = Join-Path $root 'main-preflight.mjs' 
    Copy-Item -LiteralPath "$PSScriptRoot\release.mjs" -Destination $next -Force
    try {
        & $node $next --check
        if ($LASTEXITCODE) { throw 'Main build preflight failed. Current publisher retained.' }
        [System.IO.File]::Replace($next, (Join-Path $root 'release.mjs'), (Join-Path $root 'previous.mjs'))
    } finally { Remove-Item -LiteralPath $next -ErrorAction SilentlyContinue }
    Write-Host 'Publisher now tracks main. Existing key and schedule kept.'
    Start-ScheduledTask -TaskName $task
    return
}
if ($RepairTask) {
    $existing = Get-ScheduledTask -TaskName $task -ErrorAction Stop
    if ($existing.State -eq 'Running') { throw 'Wait for the publisher to finish, then retry.' }
    if (!(Test-Path "$root\password.xml") -or !(Test-Path "$root\release.mjs")) { throw 'Run the initial installation first.' }
    $action = New-HelloPublisherAction -Root $root
    Set-ScheduledTask -TaskName $task -Action $action -ErrorAction Stop | Out-Null
    Write-Host 'Windowless publisher installed. Existing signing key, password, account, settings and triggers kept.'
    Get-ScheduledTaskInfo -TaskName $task | Select-Object LastRunTime,LastTaskResult,NextRunTime
    return
}
if (!(Get-Command gh.exe -ErrorAction SilentlyContinue)) {
    Write-Host 'Installing the official GitHub CLI with Windows Package Manager.'
    winget install --id GitHub.cli --exact --source winget
    $env:Path += ";$env:ProgramFiles\GitHub CLI"
}
$gh = (Get-Command gh.exe -CommandType Application | Select-Object -First 1).Source
# The CLI may write normal status to stderr in Windows PowerShell.
& $gh auth status --hostname github.com
if ($LASTEXITCODE) {
    & $gh auth login --hostname github.com --web --git-protocol https
    if ($LASTEXITCODE) { throw 'Complete GitHub CLI sign-in first.' }
}
$sdk = $env:ANDROID_HOME
if (!$sdk) { $sdk = Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
$java = "$env:ProgramFiles\Android\Android Studio\jbr\bin\java.exe"
if (!(Test-Path $java)) { $java = (Get-Command java.exe -CommandType Application).Source }
$tools = Join-Path $sdk 'build-tools\35.0.0'
$key = Join-Path $HOME '.hello-me\preview.p12'
$pin = Join-Path $HOME '.hello-me\preview.sha256'
foreach ($file in $key,$pin,"$tools\aapt2.exe","$tools\lib\apksigner.jar") {
    if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Required file missing: $file. Keep the existing signing identity." }
}
$expected=(Get-Content -LiteralPath $pin -Raw).Trim()
if ($expected -notmatch '^[0-9a-fA-F]{64}$') { throw 'Missing trusted certificate fingerprint.' }
$dir=New-Item -ItemType Directory -Force -Path $root
Copy-Item -LiteralPath "$PSScriptRoot\release.mjs" -Destination "$root\release.mjs" -Force
@{node=$node;gh=$gh;java=$java;key=$key;tools=$tools;pin=$pin} | ConvertTo-Json | Set-Content "$root\config.json" -Encoding UTF8
& $node "$root\release.mjs" --check
if ($LASTEXITCODE) { throw 'GitHub preflight failed. Nothing was signed.' }
Write-Host 'Every 15 minutes while signed in, this PC will sign successful Android preview builds and publish Hello-me.apk to HelloMeAndroid.'
Write-Host 'If the distribution repository is public, anyone can download each APK. Windows protects the stored password for this Windows account.'
if ((Read-Host 'Type ENABLE to authorize recurring publication') -cne 'ENABLE') { throw 'Canceled.' }
$secure=Read-Host 'Existing Hello, me. keystore password' -AsSecureString
$credential=[pscredential]::new('hello',$secure)
$credential | Export-Clixml -LiteralPath "$root\pending.xml" -Force
$secure.Dispose()
try {
    & $node "$root\release.mjs" --verify-key
    if ($LASTEXITCODE) { throw 'Check the existing password and signing fingerprint. The task was not changed.' }
    Move-Item -LiteralPath "$root\pending.xml" -Destination "$root\password.xml" -Force
} finally { Remove-Item "$root\pending.xml" -ErrorAction SilentlyContinue }
$user=[Security.Principal.WindowsIdentity]::GetCurrent().Name
$principal=New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$login=New-ScheduledTaskTrigger -AtLogOn -User $user
$interval=New-ScheduledTaskTrigger -Once -At ((Get-Date).AddMinutes(15)) -RepetitionInterval (New-TimeSpan -Minutes 15)
$settings=New-ScheduledTaskSettingsSet -RestartCount 2 -RestartInterval (New-TimeSpan -Minutes 1) -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
$action=New-HelloPublisherAction -Root $root
Register-ScheduledTask -TaskName $task -Action $action -Trigger @($login,$interval) -Settings $settings -Principal $principal -Force | Out-Null
& $node "$root\release.mjs"
if ($LASTEXITCODE) { throw "First publish failed. Check $root\status.txt. The task will retry." }
Write-Host 'Publisher enabled. Phone link: https://github.com/jonathanjoelneptune/HelloMeAndroid/releases/latest'
