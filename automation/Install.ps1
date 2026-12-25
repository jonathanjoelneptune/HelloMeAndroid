# Windows PowerShell 5.1. Run as the user who signed the original APKs.
[CmdletBinding()]
param([switch]$Check,[switch]$Remove)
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
if ($Check) {
    Get-ScheduledTask -TaskName $task | Select-Object TaskName,State
    Get-Content -LiteralPath "$root\status.txt"
    return
}
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'Windows is required.' }
$node = (Get-Command node.exe -CommandType Application).Source
if ([int](& $node -p 'process.versions.node.split(".")[0]') -lt 22) { throw 'Install Node 22 or later.' }
if (!(Get-Command gh.exe -ErrorAction SilentlyContinue)) {
    Write-Host 'Installing the official GitHub CLI with Windows Package Manager.'
    winget install --id GitHub.cli --exact --source winget
    $env:Path += ";$env:ProgramFiles\GitHub CLI"
}
$gh = (Get-Command gh.exe -CommandType Application).Source
& $gh auth status --hostname github.com *> $null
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
# Verify the existing key without ever passing a password on the command line.
$keytool=Join-Path (Split-Path $java) 'keytool.exe'
$oldEncoding=$OutputEncoding
try {
    $OutputEncoding=[Text.UTF8Encoding]::new($false)
    $report=$credential.GetNetworkCredential().Password | & $keytool -exportcert -rfc -keystore $key -alias hello
    if ($LASTEXITCODE -or (($report -join '') -notmatch '-----BEGIN CERTIFICATE-----([a-zA-Z0-9+/=\s]+)-----END CERTIFICATE-----')) { throw 'Cannot open signing certificate. Check your keystore password.' }
    $der=[Convert]::FromBase64String($Matches[1])
    $fingerprint=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($der)).Replace('-','')
    if ($fingerprint -ne $expected) { throw 'Unexpected signing certificate. Nothing saved.' }
} finally { $OutputEncoding=$oldEncoding }
$credential | Export-Clixml -LiteralPath "$root\password.xml" -Force
$secure.Dispose()
$user=[Security.Principal.WindowsIdentity]::GetCurrent().Name
$principal=New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$login=New-ScheduledTaskTrigger -AtLogOn -User $user
$interval=New-ScheduledTaskTrigger -Once -At ((Get-Date).AddMinutes(15)) -RepetitionInterval (New-TimeSpan -Minutes 15)
$settings=New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
$action=New-ScheduledTaskAction -Execute $node -Argument ('"'+$root+'\release.mjs"') -WorkingDirectory $root
Register-ScheduledTask -TaskName $task -Action $action -Trigger @($login,$interval) -Settings $settings -Principal $principal -Force | Out-Null
& $node "$root\release.mjs"
if ($LASTEXITCODE) { throw "First publish failed. Check $root\status.txt. The task will retry." }
Write-Host 'Publisher enabled. Phone link: https://github.com/jonathanjoelneptune/HelloMeAndroid/releases/latest'
