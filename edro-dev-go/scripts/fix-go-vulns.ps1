<#
.SYNOPSIS
    Audits and optionally remediates Go vulnerabilities across multiple Go services using govulncheck.
.DESCRIPTION
    Scans directories containing go.mod under -Path (filtered by -Services if provided),
    runs `govulncheck -format json ./...`, and writes a Markdown summary to -OutFile
    (default: go-vulns-report.md).
    Supports parallel execution via -Jobs (RunspacePool, PowerShell 5.1+ compatible),
    incremental report flushing, and -Resume to skip already Clean/Fixed services.
    Mutation modes follow the safe `go mod tidy` (with -go=<ver> when needed) ->
    `go get` (`-u ./...` or surgical `<mod>@<ver>`) -> `go mod tidy` cycle to prevent
    stale module cache and go.sum mismatches.
#>
[CmdletBinding()]
param(
    [string]$Path = ".",
    [string[]]$Services = @(),
    [switch]$Audit,
    [switch]$Fix,
    [switch]$FixStdlib,
    [string]$GoVersion = "",
    [switch]$UpgradeAll,
    [switch]$InstallTool,
    [switch]$Race,
    [switch]$SkipTests,
    [int]$Jobs = 1,
    [switch]$Resume,
    [string]$OutFile = "go-vulns-report.md",
    [switch]$Console,
    [int]$Depth = 1
)

$ErrorActionPreference = "SilentlyContinue"

function Resolve-Govulncheck {
    param([bool]$AutoInstall)

    $cmd = Get-Command govulncheck -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $gopath = (& go env GOPATH 2>$null | Out-String).Trim()
    if ($gopath) {
        $candidate = Join-Path $gopath "bin\govulncheck.exe"
        if (Test-Path $candidate) { return $candidate }
        $candidateUnix = Join-Path $gopath "bin/govulncheck"
        if (Test-Path $candidateUnix) { return $candidateUnix }
    }

    if ($AutoInstall) {
        & go install golang.org/x/vuln/cmd/govulncheck@latest 2>&1 | Out-Null
        $cmd = Get-Command govulncheck -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
        if ($gopath) {
            $candidate = Join-Path $gopath "bin\govulncheck.exe"
            if (Test-Path $candidate) { return $candidate }
        }
    }

    return $null
}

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

function Read-ExistingReport {
    param([string]$ReportPath)

    $existing = @{}
    if (-not (Test-Path $ReportPath)) { return $existing }

    $lines = Get-Content -Path $ReportPath -Encoding UTF8
    foreach ($line in $lines) {
        if ($line -match '^\|\s*`([^`]+)`\s*\|\s*(\d+)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*\|$') {
            $svc = $Matches[1].Trim()
            $existing[$svc] = [PSCustomObject]@{
                Service   = $svc
                Found     = [int]$Matches[2]
                Fixed     = $Matches[3].Trim()
                Remaining = $Matches[4].Trim()
                Tests     = $Matches[5].Trim()
                Status    = $Matches[6].Trim()
            }
        }
    }

    return $existing
}

function Write-VulnReport {
    param(
        [System.Collections.Generic.List[PSCustomObject]]$AllResults,
        [string]$ReportPath,
        [string]$ModeLabel
    )

    $sorted = @($AllResults | Sort-Object Service)
    $totalFound = 0
    $fixedRepos = 0
    $cleanRepos = 0
    $needsAi = [System.Collections.Generic.List[string]]::new()

    foreach ($r in $sorted) {
        $totalFound += [int]$r.Found
        if ($r.Status -eq "Fixed") { $fixedRepos++ }
        elseif ($r.Status -eq "Clean") { $cleanRepos++ }
        elseif ($r.Status -ne "Vulns found (audit)") { $needsAi.Add($r.Service) }
    }

    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("# Go Vulnerabilities Report ($ModeLabel)")
    $lines.Add("")
    $lines.Add("Generated: $timestamp | Services: $($sorted.Count) | Total vulns found: $totalFound | Clean: $cleanRepos | Fixed: $fixedRepos | Needs AI/Manual: $($needsAi.Count)")
    $lines.Add("")
    $lines.Add("| Service | Found | Fixed Modules | Remaining | Tests | Status |")
    $lines.Add("| --- | --- | --- | --- | --- | --- |")

    foreach ($r in $sorted) {
        $lines.Add("| ``$($r.Service)`` | $($r.Found) | $($r.Fixed) | $($r.Remaining) | $($r.Tests) | $($r.Status) |")
    }

    if ($needsAi.Count -gt 0) {
        $lines.Add("")
        $lines.Add("## Needs AI / Manual Follow-up ($($needsAi.Count))")
        $lines.Add("")
        $lines.Add(($needsAi -join ", "))
    }

    $outDir = Split-Path -Path $ReportPath -Parent
    if ($outDir -and -not (Test-Path $outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }
    $lines | Set-Content -Path $ReportPath -Encoding UTF8

    return [PSCustomObject]@{
        TotalServices = $sorted.Count
        TotalFound    = $totalFound
        CleanRepos    = $cleanRepos
        FixedRepos    = $fixedRepos
        NeedsAiCount  = $needsAi.Count
    }
}

$workerScript = {
    param(
        [string]$RepoName,
        [string]$RepoPath,
        [string]$VulnBin,
        [bool]$IsAudit,
        [bool]$DoFix,
        [bool]$DoFixStdlib,
        [string]$TargetGoVersion,
        [bool]$DoUpgradeAll,
        [bool]$UseRace,
        [bool]$DoSkipTests
    )

    $ErrorActionPreference = "SilentlyContinue"

    function Parse-GovulncheckStream {
        param([string[]]$Lines)

        $findings = [System.Collections.Generic.List[PSCustomObject]]::new()
        $buffer = [System.Text.StringBuilder]::new()
        $depth = 0
        $inString = $false
        $escaped = $false

        foreach ($line in $Lines) {
            if (-not $line) { continue }
            [void]$buffer.AppendLine($line)

            foreach ($ch in $line.ToCharArray()) {
                if ($escaped) {
                    $escaped = $false
                    continue
                }
                if ($ch -eq '\') {
                    if ($inString) { $escaped = $true }
                    continue
                }
                if ($ch -eq '"') {
                    $inString = -not $inString
                    continue
                }
                if (-not $inString) {
                    if ($ch -eq '{') { $depth++ }
                    elseif ($ch -eq '}') { $depth-- }
                }
            }

            if ($depth -eq 0 -and $buffer.Length -gt 0) {
                $raw = $buffer.ToString().Trim()
                [void]$buffer.Clear()
                if ($raw.StartsWith("{")) {
                    try {
                        $obj = $raw | ConvertFrom-Json
                        if ($obj.finding) {
                            $f = $obj.finding
                            $mod = $null
                            if ($f.trace -and $f.trace.Count -gt 0) {
                                $mod = $f.trace[0].module
                            }
                            $findings.Add([PSCustomObject]@{
                                Osv          = $f.osv
                                Module       = $mod
                                FixedVersion = $f.fixed_version
                            })
                        }
                    }
                    catch { }
                }
            }
        }

        return $findings
    }

    function Invoke-Govulncheck {
        param(
            [string]$BinPath,
            [string]$TargetPath
        )

        Push-Location $TargetPath
        try {
            $rawOut = & $BinPath -format json ./... 2>&1
            $exitCode = $LASTEXITCODE
        }
        finally {
            Pop-Location
        }

        $findings = Parse-GovulncheckStream -Lines ($rawOut | ForEach-Object { "$_" })
        return [PSCustomObject]@{
            ExitCode = $exitCode
            Findings = $findings
        }
    }

    $scan = Invoke-Govulncheck -BinPath $VulnBin -TargetPath $RepoPath
    $uniqueOsv = @($scan.Findings | Select-Object -ExpandProperty Osv -Unique)
    $foundCount = $uniqueOsv.Count

    $fixable = @{}
    $stdlibFixes = [System.Collections.Generic.List[string]]::new()
    $stdlibCount = 0
    $noFixCount = 0

    $seenFixOsv = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($f in $scan.Findings) {
        if ($f.Module -eq "stdlib") {
            if ($seenFixOsv.Add("stdlib:" + $f.Osv)) { $stdlibCount++ }
            if ($f.FixedVersion) {
                $stdlibFixes.Add(($f.FixedVersion -replace '^go', ''))
            }
        }
        elseif ($f.Module -and $f.FixedVersion) {
            $fixable[$f.Module] = $f.FixedVersion
        }
        elseif ($f.Osv) {
            if ($seenFixOsv.Add("nofix:" + $f.Osv)) { $noFixCount++ }
        }
    }

    $fixedModules = [System.Collections.Generic.List[string]]::new()
    $remainingCount = $foundCount
    $testsStatus = "-"
    $status = if ($foundCount -eq 0) { "Clean" } else { "Vulns found (audit)" }

    $shouldApply = (-not $IsAudit) -and ($DoFix -or $DoFixStdlib -or $DoUpgradeAll -or [bool]$TargetGoVersion)

    if ($shouldApply -and ($fixable.Count -gt 0 -or $DoUpgradeAll -or [bool]$TargetGoVersion -or ($DoFixStdlib -and $stdlibFixes.Count -gt 0))) {
        $upgradeFailed = $false
        Push-Location $RepoPath
        try {
            # Phase 1: Pre-tidy (with new Go version if requested) to avoid stale cache / go.sum errors
            if ($TargetGoVersion) {
                $cleanGoVer = $TargetGoVersion -replace '^go', ''
                & go mod tidy "-go=$cleanGoVer" 2>&1 | Out-Null
                if ($LASTEXITCODE -eq 0) {
                    $fixedModules.Add("go@$cleanGoVer")
                }
                else {
                    $upgradeFailed = $true
                }
            }
            elseif ($DoFixStdlib -and $stdlibFixes.Count -gt 0) {
                $highestStdlib = ($stdlibFixes | Sort-Object {
                    try { [version]($_ -replace '[^0-9.].*$', '') } catch { [version]"0.0" }
                } | Select-Object -Last 1)
                if ($highestStdlib) {
                    & go mod tidy "-go=$highestStdlib" 2>&1 | Out-Null
                    if ($LASTEXITCODE -ne 0) {
                        & go get "go@$highestStdlib" 2>&1 | Out-Null
                    }
                    if ($LASTEXITCODE -eq 0) {
                        $fixedModules.Add("go@$highestStdlib")
                    }
                    else {
                        $upgradeFailed = $true
                    }
                }
            }
            else {
                & go mod tidy 2>&1 | Out-Null
                if ($LASTEXITCODE -ne 0) {
                    $upgradeFailed = $true
                }
            }

            # Phase 2: Dependency upgrades (-UpgradeAll or surgical -Fix)
            if ($DoUpgradeAll) {
                & go get -u ./... 2>&1 | Out-Null
                if ($LASTEXITCODE -eq 0) {
                    $fixedModules.Add("all(-u)")
                }
                else {
                    $upgradeFailed = $true
                }
            }
            elseif ($DoFix -and $fixable.Count -gt 0) {
                foreach ($mod in ($fixable.Keys | Sort-Object)) {
                    $ver = $fixable[$mod]
                    & go get "$mod@$ver" 2>&1 | Out-Null
                    if ($LASTEXITCODE -eq 0) {
                        $fixedModules.Add("$mod@$ver")
                    }
                    else {
                        $upgradeFailed = $true
                    }
                }
            }

            # Phase 3: Final tidy to reconcile go.mod and go.sum after upgrades
            & go mod tidy 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) {
                $upgradeFailed = $true
            }

            # Phase 4: Verification (go vet + go test)
            & go vet ./... 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) {
                $testsStatus = "vet failed"
            }
            elseif ($DoSkipTests) {
                $testsStatus = "vet OK (tests skipped)"
            }
            else {
                if ($UseRace) { & go test -race ./... 2>&1 | Out-Null }
                else { & go test ./... 2>&1 | Out-Null }
                $testsStatus = if ($LASTEXITCODE -eq 0) { "PASS" } else { "FAIL" }
            }
        }
        finally {
            Pop-Location
        }

        $rescan = Invoke-Govulncheck -BinPath $VulnBin -TargetPath $RepoPath
        $remainingCount = @($rescan.Findings | Select-Object -ExpandProperty Osv -Unique).Count

        if ($upgradeFailed -or $testsStatus -eq "FAIL" -or $testsStatus -eq "vet failed") {
            $status = "Partial/Check tests"
        }
        elseif ($remainingCount -eq 0) {
            $status = "Fixed"
        }
        else {
            $status = "Remaining ($remainingCount)"
        }
    }
    elseif ($shouldApply -and $foundCount -gt 0) {
        $status = "Manual (stdlib/no fix)"
    }

    $notes = @()
    if ($stdlibCount -gt 0) { $notes += "stdlib:$stdlibCount" }
    if ($noFixCount -gt 0) { $notes += "no-fix:$noFixCount" }
    $noteStr = if ($notes.Count -gt 0) { " ($($notes -join ', '))" } else { "" }

    return [PSCustomObject]@{
        Service   = $RepoName
        Found     = $foundCount
        Fixed     = if ($fixedModules.Count -gt 0) { ($fixedModules | ForEach-Object { "``$_``" }) -join ", " } else { "-" }
        Remaining = "$remainingCount$noteStr"
        Tests     = $testsStatus
        Status    = $status
    }
}

$vulnBin = Resolve-Govulncheck -AutoInstall:$InstallTool.IsPresent
if (-not $vulnBin) {
    Write-Output "Error: govulncheck not found. Install it with: go install golang.org/x/vuln/cmd/govulncheck@latest (or pass -InstallTool)."
    exit 1
}

$repos = Find-GoRepos -RootPath $Path -FilterServices $Services -MaxDepth $Depth
if ($repos.Count -eq 0) {
    Write-Output "No Go modules (go.mod) found."
    exit 0
}

$shouldApply = (-not $Audit) -and ($Fix -or $FixStdlib -or $UpgradeAll -or [bool]$GoVersion)
$modeLabel = if ($shouldApply) { "Fix" } else { "Audit" }
$outFullPath = if ([System.IO.Path]::IsPathRooted($OutFile)) { $OutFile } else { Join-Path (Get-Location).Path $OutFile }

$resultsByService = @{}
$pendingRepos = [System.Collections.Generic.List[System.IO.DirectoryInfo]]::new()

if ($Resume -and (-not $Console) -and (Test-Path $outFullPath)) {
    $existingRows = Read-ExistingReport -ReportPath $outFullPath
    foreach ($repo in $repos) {
        if ($existingRows.ContainsKey($repo.Name) -and ($existingRows[$repo.Name].Status -in @("Clean", "Fixed"))) {
            $resultsByService[$repo.Name] = $existingRows[$repo.Name]
        }
        else {
            $pendingRepos.Add($repo)
        }
    }
}
else {
    foreach ($repo in $repos) { $pendingRepos.Add($repo) }
}

$effectiveJobs = if ($Jobs -lt 1) { 1 } else { $Jobs }
$totalCount = $repos.Count
$completedCount = $resultsByService.Count

if ($completedCount -gt 0) {
    Write-Output "Resuming: $completedCount/$totalCount already Clean/Fixed, running $($pendingRepos.Count) remaining (Jobs=$effectiveJobs)"
}

if ($pendingRepos.Count -gt 0) {
    if ($effectiveJobs -eq 1) {
        foreach ($repo in $pendingRepos) {
            $res = & $workerScript `
                -RepoName $repo.Name `
                -RepoPath $repo.FullName `
                -VulnBin $vulnBin `
                -IsAudit $Audit.IsPresent `
                -DoFix $Fix.IsPresent `
                -DoFixStdlib $FixStdlib.IsPresent `
                -TargetGoVersion $GoVersion `
                -DoUpgradeAll $UpgradeAll.IsPresent `
                -UseRace $Race.IsPresent `
                -DoSkipTests $SkipTests.IsPresent

            $resultsByService[$res.Service] = $res
            $completedCount++
            if (-not $Console) {
                Write-Output "[$completedCount/$totalCount] $($res.Service) -> $($res.Status)"
                $currentList = [System.Collections.Generic.List[PSCustomObject]]::new()
                foreach ($v in $resultsByService.Values) { $currentList.Add($v) }
                [void](Write-VulnReport -AllResults $currentList -ReportPath $outFullPath -ModeLabel $modeLabel)
            }
        }
    }
    else {
        $pool = [runspacefactory]::CreateRunspacePool(1, $effectiveJobs)
        $pool.Open()
        $tasks = [System.Collections.Generic.List[PSCustomObject]]::new()

        try {
            foreach ($repo in $pendingRepos) {
                $ps = [powershell]::Create()
                $ps.RunspacePool = $pool
                [void]$ps.AddScript($workerScript)
                [void]$ps.AddParameter("RepoName", $repo.Name)
                [void]$ps.AddParameter("RepoPath", $repo.FullName)
                [void]$ps.AddParameter("VulnBin", $vulnBin)
                [void]$ps.AddParameter("IsAudit", $Audit.IsPresent)
                [void]$ps.AddParameter("DoFix", $Fix.IsPresent)
                [void]$ps.AddParameter("DoFixStdlib", $FixStdlib.IsPresent)
                [void]$ps.AddParameter("TargetGoVersion", $GoVersion)
                [void]$ps.AddParameter("DoUpgradeAll", $UpgradeAll.IsPresent)
                [void]$ps.AddParameter("UseRace", $Race.IsPresent)
                [void]$ps.AddParameter("DoSkipTests", $SkipTests.IsPresent)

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
                                Service   = $t.Service
                                Found     = 0
                                Fixed     = "-"
                                Remaining = "error"
                                Tests     = "worker error"
                                Status    = "Partial/Check tests"
                            }
                        }
                        finally {
                            $t.PowerShell.Dispose()
                        }

                        if ($res) {
                            $resultsByService[$res.Service] = $res
                            $completedCount++
                            if (-not $Console) {
                                Write-Output "[$completedCount/$totalCount] $($res.Service) -> $($res.Status)"
                                $currentList = [System.Collections.Generic.List[PSCustomObject]]::new()
                                foreach ($v in $resultsByService.Values) { $currentList.Add($v) }
                                [void](Write-VulnReport -AllResults $currentList -ReportPath $outFullPath -ModeLabel $modeLabel)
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
}

$finalResults = [System.Collections.Generic.List[PSCustomObject]]::new()
foreach ($v in ($resultsByService.Values | Sort-Object Service)) { $finalResults.Add($v) }

if ($Console) {
    foreach ($r in $finalResults) {
        Write-Output "$($r.Service): found=$($r.Found) remaining=$($r.Remaining) tests=$($r.Tests) [$($r.Status)]"
    }
    exit 0
}

$summary = Write-VulnReport -AllResults $finalResults -ReportPath $outFullPath -ModeLabel $modeLabel
Write-Output "Go vuln report ($modeLabel) written to $outFullPath ($($summary.TotalServices) services, $($summary.TotalFound) vulns found, $($summary.CleanRepos) clean, $($summary.FixedRepos) fixed, $($summary.NeedsAiCount) needs AI/manual)"
