<#
.SYNOPSIS
    Audits a repository for hardcoded host paths or non-portable file:// URIs.

.DESCRIPTION
    Scans text files under the target repository root for absolute host paths
    (e.g., Windows drive paths, /home/<user>/, /Users/<user>/, or file:/// URIs)
    while pruning common VCS, dependency, and build output directories.
    Uses ripgrep (rg) when available for fast scanning, falling back to a
    directory-pruned PowerShell scanner with a single compiled regex.
    Lines containing "portability-ignore" are skipped.

.PARAMETER Root
    Target directory to scan. Defaults to the current working directory.

.PARAMETER NoRipgrep
    Forces the pure PowerShell fallback scanner even when ripgrep (rg) is installed.

.EXAMPLE
    .\audit-paths.ps1
    .\audit-paths.ps1 -Root .
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Root = (Get-Location).Path,

    [switch]$NoRipgrep
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
    Write-Error "Target root directory does not exist: $Root"
    exit 2
}

$resolvedRoot = (Resolve-Path -LiteralPath $Root).Path

$excludedDirs = @(
    '.git', 'node_modules', 'dist', 'bin', 'obj', 'build',
    'target', '.gradle', '.idea', '.vs', '.venv', 'venv',
    '__pycache__', 'vendor', 'coverage'
)

$binaryExtensions = @(
    '.png', '.jpg', '.jpeg', '.gif', '.webp', '.ico', '.svg',
    '.pdf', '.zip', '.tar', '.gz', '.7z', '.exe', '.dll',
    '.so', '.dylib', '.jar', '.apk', '.aab', '.woff', '.woff2',
    '.ttf', '.eot', '.mp3', '.mp4', '.mov', '.db', '.sqlite'
)
$binarySet = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]$binaryExtensions,
    [System.StringComparer]::OrdinalIgnoreCase
)

$violations = [System.Collections.Generic.List[string]]::new()
$rgCmd = if (-not $NoRipgrep) { Get-Command rg -ErrorAction SilentlyContinue } else { $null }

if ($rgCmd) {
    $rgPattern = '([A-Za-z]:[/\\]+(Users|Projects|home|Documents|Desktop|Downloads|OneDrive|Repos|Workspace|dev)\b|file:///[A-Za-z]:|file:///(home|Users)/|(^|[^A-Za-z0-9_])/(home|Users)/[A-Za-z0-9_.-]+/)'
    $rgArgs = @(
        '--line-number', '--with-filename', '--no-heading',
        '--hidden', '--no-ignore', '--ignore-case', '--color', 'never'
    )
    foreach ($dir in $excludedDirs) {
        $rgArgs += @('--glob', "!**/$dir/**")
    }
    $rgArgs += @('-e', $rgPattern, '.')

    Push-Location -LiteralPath $resolvedRoot
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $rgOutput = & $rgCmd.Source @rgArgs 2>$null
    }
    finally {
        $ErrorActionPreference = $prevEap
        Pop-Location
    }

    foreach ($entry in $rgOutput) {
        $raw = "$entry"
        if (-not $raw -or $raw.IndexOf('portability-ignore', [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
            continue
        }
        if ($raw -match '^(?:\.[\\/])?(.+?):(\d+):(.*)$') {
            $relPath = $Matches[1]
            $ext = [System.IO.Path]::GetExtension($relPath)
            if ($ext -and $binarySet.Contains($ext)) {
                continue
            }
            $lineNum = $Matches[2]
            $trimmed = $Matches[3].Trim()
            if ($trimmed.Length -gt 140) {
                $trimmed = $trimmed.Substring(0, 140) + '...'
            }
            $violations.Add("${relPath}:${lineNum}: $trimmed")
        }
    }
}
else {
    $excludedSet = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]$excludedDirs,
        [System.StringComparer]::OrdinalIgnoreCase
    )
    $combinedRegex = [regex]::new(
        '(\b[A-Za-z]:[\\/]+(Users|Projects|home|Documents|Desktop|Downloads|OneDrive|Repos|Workspace|dev)\b|file:///[A-Za-z]:|file:///(home|Users)/|(?<![A-Za-z0-9_])/(home|Users)/[A-Za-z0-9_.-]+/)',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::Compiled
    )

    $dirQueue = [System.Collections.Generic.Queue[string]]::new()
    $dirQueue.Enqueue($resolvedRoot)

    while ($dirQueue.Count -gt 0) {
        $currentDir = $dirQueue.Dequeue()

        try {
            foreach ($subDir in [System.IO.Directory]::EnumerateDirectories($currentDir)) {
                $dirName = [System.IO.Path]::GetFileName($subDir)
                if (-not $excludedSet.Contains($dirName)) {
                    $dirQueue.Enqueue($subDir)
                }
            }
        }
        catch {
            continue
        }

        try {
            $filePaths = [System.IO.Directory]::EnumerateFiles($currentDir)
        }
        catch {
            continue
        }

        foreach ($filePath in $filePaths) {
            $ext = [System.IO.Path]::GetExtension($filePath)
            if ($ext -and $binarySet.Contains($ext)) {
                continue
            }

            $relativePath = $filePath.Substring($resolvedRoot.Length).TrimStart('\', '/')
            $lineNumber = 0

            try {
                foreach ($line in [System.IO.File]::ReadLines($filePath)) {
                    $lineNumber++
                    if ($line.IndexOf('portability-ignore', [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                        continue
                    }
                    if ($combinedRegex.IsMatch($line)) {
                        $trimmed = $line.Trim()
                        if ($trimmed.Length -gt 140) {
                            $trimmed = $trimmed.Substring(0, 140) + '...'
                        }
                        $violations.Add("${relativePath}:${lineNumber}: $trimmed")
                    }
                }
            }
            catch {
                continue
            }
        }
    }
}

if ($violations.Count -gt 0) {
    Write-Host "FAIL: Found $($violations.Count) potential non-portable path(s):" -ForegroundColor Red
    foreach ($v in $violations) {
        Write-Host "  - $v"
    }
    exit 1
}

Write-Host "PASS: No hardcoded host paths detected under '$resolvedRoot'." -ForegroundColor Green
exit 0
