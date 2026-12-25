# Run inside the extracted kit. No key or password is uploaded.
[CmdletBinding()]
param([switch]$FirstBuild, [switch]$FromGitHub, [switch]$Publish)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repo = 'jonathanjoelneptune/hello-me'
$branch = 'android/offline-preview'
$homeDir = Join-Path $HOME '.hello-me'
$key = Join-Path $homeDir 'preview.p12'
$stamp = Join-Path $homeDir 'preview.sha256'
if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
    $jbr = Join-Path $env:ProgramFiles 'Android/Android Studio/jbr'
    if (Test-Path "$jbr/bin/keytool.exe") {
        $env:JAVA_HOME = $jbr
        $env:PATH = "$jbr/bin;$env:PATH"
    }
    if (!$env:ANDROID_HOME) { $env:ANDROID_HOME = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
}
if (!$env:ANDROID_HOME -or !(Test-Path "$env:ANDROID_HOME/build-tools/35.0.0/lib/apksigner.jar")) {
    throw 'Install Android SDK Build-Tools 35.0.0 in SDK Manager. Set ANDROID_HOME if you use a custom SDK location.'
}
if (!(Get-Command keytool -ErrorAction SilentlyContinue)) { throw 'Install Android Studio or add JDK 17+ to PATH.' }
if ($Publish -and !$FromGitHub) { throw 'Publishing requires -FromGitHub to identify the source revision.' }
if ($FirstBuild -and ((Test-Path $key) -or (Test-Path $stamp))) { throw 'A signing identity already exists. Omit -FirstBuild.' }
if (!$FirstBuild -and !(Test-Path $key)) { throw 'Restore the existing key. Use -FirstBuild only for a brand new installation.' }
$inputDir = Join-Path $PSScriptRoot 'input'
$revision = ''
if ($FromGitHub) {
    $run = gh run list --repo $repo --branch $branch --status success --limit 50 --json databaseId,workflowName,headSha | ConvertFrom-Json |
        ForEach-Object { $_ } | Where-Object { $_.workflowName -eq 'Android preview' } | Select-Object -First 1
    if ($LASTEXITCODE -or !$run) { throw 'No successful GitHub build. Check gh auth status.' }
    $revision = $run.headSha
    Write-Host "Review build $($run.databaseId) at https://github.com/$repo/commit/$revision"
    if ((Read-Host 'Type SIGN to sign this trusted revision') -cne 'SIGN') { throw 'Canceled.' }
    $inputDir = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
    gh run download $run.databaseId --repo $repo --name Hello-me-disposable-preview --dir $inputDir
    if ($LASTEXITCODE) { throw 'Could not download the build.' }
} else {
    foreach ($name in 'First.apk','Update.apk') {
        $expected = (Get-Content "$inputDir/$name.sha256" -Raw).Trim()
        if ((Get-FileHash "$inputDir/$name").Hash -ne $expected) { throw "Damaged kit file $name" }
    }
}
$dest = Join-Path $PSScriptRoot ('signed-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $dest | Out-Null
$tools = "$env:ANDROID_HOME/build-tools/35.0.0"
$previous = 0
foreach ($name in 'First.apk','Update.apk') {
    $apk = Join-Path $inputDir $name
    $out = Join-Path $dest $name
    & "$PSScriptRoot/Sign-Preview.ps1" -Apk $apk -Output $out -KeyStore $key -FirstBuild:$FirstBuild
    $FirstBuild = [switch]$false
    $cert = & "$tools/apksigner" verify --print-certs $out
    if ($LASTEXITCODE -or (($cert -join " ") -notmatch 'certificate SHA-256 digest: ([0-9a-fA-F]{64})')) { throw 'Cannot verify certificate.' }
    $fingerprint = $Matches[1]
    if (Test-Path $stamp) {
        if ((Get-Content $stamp -Raw).Trim() -ne $fingerprint) { throw 'Signing certificate changed. Do not install.' }
    } else { Set-Content $stamp $fingerprint -Encoding ASCII }
    $info = & "$tools/aapt2" dump badging $out
    if ($LASTEXITCODE -or $info[0] -notmatch "versionCode='([0-9]+)'") { throw 'Cannot read build number.' }
    $build = [int]$Matches[1]
    if ($build -le $previous) { throw 'Invalid upgrade order.' }
    $previous = $build
}
Write-Host "Verified both APKs. Use only the signed files in $dest"
Write-Host "Back up $key and $stamp securely. Keep the password separate."
if ($Publish) {
    $tag = "android-0.04-$build"
    if ((Read-Host "Type $tag to publish the signed Update.apk as the latest release of $repo") -cne $tag) { throw 'Not published.' }
    gh release create $tag "$dest/Update.apk" --repo $repo --target $revision --latest --title "Android 0.04 build $build" --notes "Fictional preview only. Verify your encrypted backup before updating. Signing certificate SHA-256 $fingerprint"
    if ($LASTEXITCODE) { throw 'Release failed. Check GitHub before retrying.' }
}
