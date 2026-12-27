# Read only. Each checkpoint is a complete snapshot, joined by the local run ID.
function Get-HelloPublisherHistory {
    param([string]$Root,[int]$Count=20,[switch]$SignedOnly)
    $files = Get-ChildItem -LiteralPath $Root -Filter 'runs-????-??.jsonl' -File | Sort-Object Name -Descending
    $remaining = $Count
    foreach ($file in $files) {
        $latest = @{}
        foreach ($line in [System.IO.File]::ReadLines($file.FullName)) {
            try {
                $row = ConvertFrom-Json -InputObject $line -ErrorAction Stop
                if ($row.id) { $latest[$row.id] = $row }
            } catch { continue } # A write interrupted during a shutdown can be incomplete.
        }
        foreach ($row in ($latest.Values | Sort-Object started -Descending)) {
            if ($SignedOnly -and !$row.signed) { continue }
            $started = ([datetimeoffset]$row.started).LocalDateTime
            $result = $row.stage
            if (!$row.finished) {
                $result = if ($started -lt (Get-Date).AddMinutes(-11)) { 'Incomplete' } else { 'In progress or interrupted' }
            }
            [pscustomobject]@{
                Started = $started.ToString('yyyy-MM-dd HH:mm:ss')
                Result = $result
                Build = $row.build
                Signed = if ($row.signed) { ([datetimeoffset]$row.signed).LocalDateTime.ToString('HH:mm:ss') } else { '-' }
                Published = if ($row.published) { ([datetimeoffset]$row.published).LocalDateTime.ToString('HH:mm:ss') } else { '-' }
                Next = if ($row.next) { ([datetimeoffset]$row.next).LocalDateTime.ToString('MM-dd HH:mm:ss') } else { '-' }
                SourceRun = $row.sourceRun
            }
            $remaining--
            if ($remaining -le 0) { return }
        }
    }
}
function Show-HelloPublisherHistory {
    param([string]$Root,[string]$TaskName,[int]$Count=20,[switch]$SignedOnly)
    $job = Get-ScheduledTask -TaskName $TaskName -ErrorAction Stop
    $info = Get-ScheduledTaskInfo -TaskName $TaskName -ErrorAction Stop
    Write-Host "Hello, me. Android publisher  |  $($job.State)  |  Local time"
    Write-Host "Last run  $($info.LastRunTime)  |  Exit code  $($info.LastTaskResult)"
    Write-Host "Next scheduled run  $($info.NextRunTime)"
    if (Test-Path -LiteralPath "$Root\status.txt") { Get-Content -LiteralPath "$Root\status.txt" -Tail 1 }
    $history = @(Get-HelloPublisherHistory -Root $Root -Count $Count -SignedOnly:$SignedOnly)
    if ($history.Count) {
        $history | Format-Table Started,Result,Build,Signed,Published,Next,SourceRun -AutoSize | Out-String -Width 160 | Write-Host
    } else { Write-Host 'No matching publisher runs recorded yet.' }
    Write-Host "History files  $Root\runs-YYYY-MM.jsonl"
}
