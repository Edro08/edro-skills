<#
.SYNOPSIS
    Runs `go vet` and `go test` across multiple Go services and writes a compact Markdown report.
.DESCRIPTION
    Scans directories containing go.mod under -Path (filtered by -Services if provided),
    executes `go vet ./...` (unless -SkipVet) and `go test ./...` (or `-race` with -Race),
    supports parallel execution via -Jobs (RunspacePool, PowerShell 5.1+ compatible),
    and writes a summary table plus failure details to -OutFile (default: go-tests-report.md).
#>
[CmdletBinding()]
param(
    [string]$Path = ".",
    [string[]]$Services = @(),
    [switch]$Race,
    [switch]$SkipVet,
    [int]$Jobs = 1,
    [string]$OutFile = "go-tests-report.md",
    [switch]$Console,
    [int]$Depth = 1
)

$ErrorActionPreference = "SilentlyContinue"

function Find-GoRepos {
    param(
        [string]$RootPath,
        [string[]]$FilterServices,
        [int]$MaxDepth
    )

    $resolved = (Resolve-Path -Path $RootPath -ErrorAction Stop).Path
    $repos = [System.Collections.Generic.List[System.IO.DirectoryInfo]]::new()

    if ((Test-Path (Join-Path $resolved "go.mod")) -and $FilterServices.Count -eq 0) {
        $repos.Add((Get-Item -Path $resolved))
        return $repos
    }

    $queue = [System.Collections.Queue]::new()
    $queue.Enqueue(@{ Dir = (Get-Item -Path $resolved); Level = 0 })

    while ($queue.Count -gt 0) {
        $item = $queue.Dequeue()
        $dir = $item.Dir
        $level = $item.Level
        if ($level -ge $MaxDepth) { continue }

        $children = Get-ChildItem -Path $dir.FullName -Directory | Where-Object {
            -not $_.Name.StartsWith(".") -and $_.Name -notin @("node_modules", "vendor", "target", "dist", "build")
        } | Sort-Object Name

        foreach ($child in $children) {
            if (Test-Path (Join-Path $child.FullName "go.mod")) {
                $repos.Add($child)
            }
            elseif ($level + 1 -lt $MaxDepth) {
                $queue.Enqueue(@{ Dir = $child; Level = $level + 1 })
            }
        }
    }

    if ($FilterServices.Count -gt 0) {
        $normalized = $FilterServices | ForEach-Object { $_.Trim().ToLowerInvariant() }
        $repos = [System.Collections.Generic.List[System.IO.DirectoryInfo]](
            $repos | Where-Object { $normalized -contains $_.Name.ToLowerInvariant() }
        )
    }

    return $repos
}

$workerScript = {
    param(
        [string]$RepoName,
        [string]$RepoPath,
        [bool]$UseRace,
        [bool]$DoSkipVet
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $vetStatus = "Skipped"
    $testStatus = "PASS"
    $failDetails = [System.Collections.Generic.List[string]]::new()

    Push-Location $RepoPath
    $prevEAP = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        if (-not $DoSkipVet) {
            $vetOut = & go vet ./... 2>&1
            if ($LASTEXITCODE -eq 0) {
                $vetStatus = "PASS"
            }
            else {
                $vetStatus = "FAIL"
                $vetText = ($vetOut | ForEach-Object { "$_" }) -join "`n"
                $failDetails.Add("### $RepoName — go vet`n`n``````text`n$($vetText.Trim())`n``````")
            }
        }

        $testOut = if ($UseRace) { & go test -race ./... 2>&1 } else { & go test ./... 2>&1 }
        if ($LASTEXITCODE -eq 0) {
            $testStatus = "PASS"
        }
        else {
            $testStatus = "FAIL"
            $testText = ($testOut | ForEach-Object { "$_" }) -join "`n"
            $failDetails.Add("### $RepoName — go test`n`n``````text`n$($testText.Trim())`n``````")
        }
    }
    finally {
        $ErrorActionPreference = $prevEAP
        Pop-Location
        $sw.Stop()
    }

    $overall = if ($vetStatus -eq "FAIL" -or $testStatus -eq "FAIL") { "FAIL" } else { "PASS" }
    $duration = "{0:N1}s" -f $sw.Elapsed.TotalSeconds

    return [PSCustomObject]@{
        Service     = $RepoName
        Vet         = $vetStatus
        Tests       = $testStatus
        Duration    = $duration
        Status      = $overall
        FailureBody = if ($failDetails.Count -gt 0) { ($failDetails -join "`n`n") } else { $null }
    }
}

$repos = Find-GoRepos -RootPath $Path -FilterServices $Services -MaxDepth $Depth
if ($repos.Count -eq 0) {
    Write-Output "No Go modules (go.mod) found."
    exit 0
}

$effectiveJobs = if ($Jobs -lt 1) { 1 } else { $Jobs }
$totalCount = $repos.Count
$completedCount = 0
$rawResults = [System.Collections.Generic.List[PSCustomObject]]::new()

if ($effectiveJobs -eq 1) {
    foreach ($repo in $repos) {
        $res = & $workerScript `
            -RepoName $repo.Name `
            -RepoPath $repo.FullName `
            -UseRace $Race.IsPresent `
            -DoSkipVet $SkipVet.IsPresent

        $rawResults.Add($res)
        $completedCount++
        if (-not $Console) {
            Write-Output "[$completedCount/$totalCount] $($res.Service) -> $($res.Status) ($($res.Duration))"
        }
    }
}
else {
    $pool = [runspacefactory]::CreateRunspacePool(1, $effectiveJobs)
    $pool.Open()
    $tasks = [System.Collections.Generic.List[PSCustomObject]]::new()

    try {
        foreach ($repo in $repos) {
            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript($workerScript)
            [void]$ps.AddParameter("RepoName", $repo.Name)
            [void]$ps.AddParameter("RepoPath", $repo.FullName)
            [void]$ps.AddParameter("UseRace", $Race.IsPresent)
            [void]$ps.AddParameter("DoSkipVet", $SkipVet.IsPresent)

            $tasks.Add([PSCustomObject]@{
                Service    = $repo.Name
                PowerShell = $ps
                Handle     = $ps.BeginInvoke()
                Done       = $false
            })
        }

        $remainingTasks = $tasks.Count
        while ($remainingTasks -gt 0) {
            $progressed = $false
            foreach ($t in $tasks) {
                if ($t.Done) { continue }
                if ($t.Handle.IsCompleted) {
                    $t.Done = $true
                    $remainingTasks--
                    $progressed = $true

                    try {
                        $output = $t.PowerShell.EndInvoke($t.Handle)
                        $res = $output | Select-Object -Last 1
                    }
                    catch {
                        $res = [PSCustomObject]@{
                            Service     = $t.Service
                            Vet         = "ERR"
                            Tests       = "ERR"
                            Duration    = "0.0s"
                            Status      = "FAIL"
                            FailureBody = "### $($t.Service) — worker error`n`n``````text`n$($_.Exception.Message)`n``````"
                        }
                    }
                    finally {
                        $t.PowerShell.Dispose()
                    }

                    if ($res) {
                        $rawResults.Add($res)
                        $completedCount++
                        if (-not $Console) {
                            Write-Output "[$completedCount/$totalCount] $($res.Service) -> $($res.Status) ($($res.Duration))"
                        }
                    }
                }
            }
            if (-not $progressed -and $remainingTasks -gt 0) {
                Start-Sleep -Milliseconds 200
            }
        }
    }
    finally {
        foreach ($t in $tasks) {
            if (-not $t.Done) {
                try { $t.PowerShell.Stop(); $t.PowerShell.Dispose() } catch { }
            }
        }
        $pool.Close()
        $pool.Dispose()
    }
}

$results = @($rawResults | Sort-Object Service)
$failures = @($results | Where-Object { $_.FailureBody })
$passCount = @($results | Where-Object { $_.Status -eq "PASS" }).Count
$failCount = @($results | Where-Object { $_.Status -eq "FAIL" }).Count

if ($Console) {
    foreach ($r in $results) {
        Write-Output "$($r.Service): vet=$($r.Vet) tests=$($r.Tests) ($($r.Duration)) [$($r.Status)]"
    }
    exit $(if ($failCount -gt 0) { 1 } else { 0 })
}

$timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
$raceLabel = if ($Race) { "with -race" } else { "standard" }

$lines = [System.Collections.Generic.List[string]]::new()
$lines.Add("# Go Verification Report ($raceLabel)")
$lines.Add("")
$lines.Add("Generated: $timestamp | Services: $($results.Count) | Passed: $passCount | Failed: $failCount")
$lines.Add("")
$lines.Add("| Service | Vet | Tests | Duration | Status |")
$lines.Add("| --- | --- | --- | --- | --- |")

foreach ($r in $results) {
    $lines.Add("| ``$($r.Service)`` | $($r.Vet) | $($r.Tests) | $($r.Duration) | $($r.Status) |")
}

if ($failures.Count -gt 0) {
    $lines.Add("")
    $lines.Add("## Failure Details")
    $lines.Add("")
    foreach ($f in $failures) {
        $lines.Add($f.FailureBody)
        $lines.Add("")
    }
}

$outFullPath = if ([System.IO.Path]::IsPathRooted($OutFile)) { $OutFile } else { Join-Path (Get-Location).Path $OutFile }
$outDir = Split-Path -Path $outFullPath -Parent
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}
$lines | Set-Content -Path $outFullPath -Encoding UTF8

Write-Output "Go test report ($raceLabel) written to $outFullPath ($($results.Count) services: $passCount passed, $failCount failed)"
