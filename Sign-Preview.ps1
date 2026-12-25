# Sign only a trusted workflow build you reviewed. The key stays on the PC.
param(
    [Parameter(Mandatory=$true)][string]$Apk,
    [string]$KeyStore = (Join-Path $HOME '.hello-me/preview.p12'),
    [string]$Output = (Join-Path $PWD 'Hello-me-update.apk'),
    [switch]$FirstBuild
)
$ErrorActionPreference = 'Stop'
if (Test-Path $Output) { throw 'Choose a new output path.' }
$tools = Join-Path $env:ANDROID_HOME 'build-tools/35.0.0'
$signer = Join-Path $tools 'apksigner'
if ($env:OS -eq 'Windows_NT') { $signer += '.bat' }
& $signer verify $Apk
if ($LASTEXITCODE) { throw 'Input APK signature failed.' }
$info = & (Join-Path $tools 'aapt2') dump badging $Apk
if ($LASTEXITCODE -or $info[0] -notmatch "^package: name='com.neptune.hellome.preview' versionCode='([0-9]+)'") {
    throw 'Unexpected package.'
}
Write-Host "Version code $($Matches[1]). Confirm this exceeds the installed version before release."
if ($FirstBuild) {
    if (Test-Path $KeyStore) { throw 'Key exists. Omit -FirstBuild.' }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $KeyStore) | Out-Null
    & keytool -genkeypair -keystore $KeyStore -storetype PKCS12 -alias hello -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=Hello Me Preview'
    if ($LASTEXITCODE) { throw 'Key creation failed.' }
}
if (!(Test-Path $KeyStore)) { throw 'Restore the original key. Only use -FirstBuild for a new installation.' }
& $signer sign --ks $KeyStore --ks-key-alias hello --out $Output $Apk
if ($LASTEXITCODE) { throw 'Signing failed.' }
& $signer verify --verbose --print-certs $Output
if ($LASTEXITCODE) { throw 'Verification failed. Do not distribute.' }
