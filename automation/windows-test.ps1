$ErrorActionPreference = 'Stop'
$null=[scriptblock]::Create((Get-Content "$PSScriptRoot\Install.ps1" -Raw))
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
$OutputEncoding=[Text.UTF8Encoding]::new($false)
$report=$credential.GetNetworkCredential().Password | & $keytool -exportcert -rfc -keystore $env:TEST_APK_KEY -alias hello
if ($LASTEXITCODE -or (($report -join '') -notmatch '-----BEGIN CERTIFICATE-----([a-zA-Z0-9+/=\s]+)-----END CERTIFICATE-----')) { throw 'Cannot open signing certificate. Check your keystore password.' }
    $der=[Convert]::FromBase64String($Matches[1])
    $fingerprint=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($der)).Replace('-','')
Set-Content $env:TEST_APK_PIN $fingerprint -Encoding ASCII
node --test "$PSScriptRoot\test.mjs"
if ($LASTEXITCODE) {throw 'Tests failed'}
