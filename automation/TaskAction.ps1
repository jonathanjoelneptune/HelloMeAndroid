# Compile once on the signed-in user's PC, never on the recurring task.
function New-HelloPublisherAction {
    param([Parameter(Mandatory=$true)][string]$Root)
    $config = Get-Content -LiteralPath (Join-Path $Root 'config.json') -Raw | ConvertFrom-Json
    $runtime = [string]$config.node
    if (!$runtime -or !(Test-Path -LiteralPath $runtime -PathType Leaf)) {
        throw 'The configured Node executable is missing. The task was not changed.'
    }
    $compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
    if (!(Test-Path -LiteralPath $compiler)) {
        $compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    }
    $source = Join-Path $PSScriptRoot 'PublisherLauncher.cs'
    $id = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.Substring(0,16)
    $launcher = Join-Path $Root "HelloMePublisher-$id.exe"
    $temp = Join-Path $Root ("Build-" + [guid]::NewGuid().ToString('N') + '.exe')
    try {
        $messages = & $compiler /nologo /target:winexe /optimize+ "/out:$temp" $source
        if ($LASTEXITCODE -ne 0) { throw "Launcher compilation failed. $messages" }
        Move-Item -LiteralPath $temp -Destination $launcher -Force -ErrorAction Stop
    } finally {
        Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    }
    New-ScheduledTaskAction -Execute $launcher -Argument ('"' + $runtime + '"') -WorkingDirectory $Root
}
