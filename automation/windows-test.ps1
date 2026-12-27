$ErrorActionPreference = 'Stop'
& "$PSScriptRoot\Install.ps1" -CheckNode
if ($LASTEXITCODE) { throw "Node preflight failed" }
$dir=Join-Path $env:RUNNER_TEMP 'test publisher'
New-Item -ItemType Directory -Force $dir | Out-Null
Set-Location $dir
$tools="$env:ANDROID_HOME\build-tools\35.0.0"
if (!(Test-Path "$tools\aapt2.exe")) { throw 'Android build tools missing' }
$env:TEST_APK_TOOLS=$tools
$env:TEST_APK_DIR=$dir
$env:TEST_APK_PIN="$dir\pin"
$env:TEST_APK_JAVA=(Get-Command java.exe).Source
$env:TEST_APK_KEY="$dir\test.p12"
$env:TEST_APK_ZIP="$dir\test.zip"
$pass=[guid]::NewGuid().ToString()
$credential=[pscredential]::new('hello',(ConvertTo-SecureString $pass -AsPlainText -Force))
$credential | Export-Clixml "$dir\password.xml"
$env:TESTPASSWORD=$pass
'<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.neptune.hellome.preview"><uses-sdk android:minSdkVersion="28" android:targetSdkVersion="35"/><application android:hasCode="false"/></manifest>' | Set-Content AndroidManifest.xml -Encoding ASCII
& "$tools\aapt2.exe" link -I "$env:ANDROID_HOME\platforms\android-35\android.jar" --manifest AndroidManifest.xml --version-code 20 --version-name 0.04.3.20 -o unsigned.apk
if ($LASTEXITCODE) {throw 'Fixture build failed'}
foreach ($id in 'build','test') {
    keytool -genkeypair -keystore "$id.p12" -storetype PKCS12 -alias hello -keyalg RSA -keysize 2048 -validity 2 -storepass:env TESTPASSWORD -dname CN=Test
    if ($LASTEXITCODE) {throw 'Fixture keystore failed'}
}
java -jar "$tools\lib\apksigner.jar" sign --ks build.p12 --ks-pass env:TESTPASSWORD --ks-key-alias hello --out Update.apk unsigned.apk
if ($LASTEXITCODE) {throw 'Disposable signature failed'}
Compress-Archive -Path Update.apk -DestinationPath $env:TEST_APK_ZIP
$keytool=(Get-Command keytool.exe).Source
& $keytool -exportcert -keystore $env:TEST_APK_KEY -alias hello -storepass:env TESTPASSWORD -file test.cer
if ($LASTEXITCODE) { throw 'Fixture export failed' }
Set-Content $env:TEST_APK_PIN (Get-FileHash test.cer).Hash -Encoding ASCII
node --test "$PSScriptRoot\test.mjs"
if ($LASTEXITCODE) {throw 'Tests failed'}

# Exercise the real task command in a disposable profile, without scheduling or publishing.
. "$PSScriptRoot\TaskAction.ps1"
$env:LOCALAPPDATA=$dir
$testRoot=Join-Path $dir 'HelloMeAndroid-Publisher'
New-Item -ItemType Directory -Force $testRoot | Out-Null
@{node=(Get-Command node.exe).Source} | ConvertTo-Json | Set-Content "$testRoot\config.json" -Encoding UTF8
$action=New-HelloPublisherAction -Root $testRoot
$bytes=[IO.File]::ReadAllBytes($action.Execute)
$pe=[BitConverter]::ToInt32($bytes,0x3c)
if ([BitConverter]::ToUInt16($bytes,$pe+24+68) -ne 2) { throw 'Launcher has a console subsystem' }
foreach ($code in 42,0) {
    @"
import {writeFileSync} from 'node:fs';
if(process.stdout.isTTY || process.stderr.isTTY || process.stdin.isTTY) process.exit(77);
writeFileSync('status.txt','ran $code');
process.stdout.write('x'.repeat(100000));
process.stderr.write('y'.repeat(100000));
process.exitCode=$code;
"@ | Set-Content "$testRoot\release.mjs" -Encoding ASCII
    $child=Start-Process -FilePath $action.Execute -ArgumentList $action.Arguments -WorkingDirectory $action.WorkingDirectory -Wait -PassThru
    if ($child.ExitCode -ne $code) { throw "Wrong publisher exit code $($child.ExitCode)" }
    if ((Get-Content "$testRoot\status.txt" -Raw) -ne "ran $code") { throw 'Missing status' }
}
Write-Host 'Windowless publisher verified, including success and failure exit codes'

. "$PSScriptRoot\History.ps1"
$file = Join-Path $testRoot 'runs-2026-12.jsonl'
@'
{"id":"one","started":"2026-12-27T01:02:03.000Z","stage":"Checking"}
{"id":"one","started":"2026-12-27T01:02:03.000Z","stage":"Published","signed":"2026-12-27T01:02:04.000Z","published":"2026-12-27T01:02:10.000Z","finished":"2026-12-27T01:02:11.000Z","build":112,"next":"2026-12-27T01:17:03.000Z"}
{"id":"two","started":"2026-12-27T01:17:03.000Z","stage":"Up to date","finished":"2026-12-27T01:17:05.000Z"}
'@ | Set-Content $file -Encoding UTF8
$rows = @(Get-HelloPublisherHistory -Root $testRoot)
if ($rows.Count -ne 2 -or $rows[0].Result -ne 'Up to date' -or $rows[1].Next -eq '-') {throw 'Missing history'}
$signed = @(Get-HelloPublisherHistory -Root $testRoot -SignedOnly)
if ($signed.Count -ne 1 -or $signed[0].Build -ne 112 -or $signed[0].Published -eq '-') {throw 'Signed filter failed'}
Write-Host 'Publisher history and signed-only view verified'
