<#
.SYNOPSIS
    Creates a directory junction for ForeverAuctionUpgrades in World of Warcraft: Forever's AddOns folder.

.DESCRIPTION
    Links the local ForeverAuctionUpgrades/ addon folder into _forever_\Interface\AddOns\ForeverAuctionUpgrades
    using a Windows NTFS directory junction (no Administrator privileges required).

.PARAMETER WowPath
    Path to your 'World of Warcraft' root folder, '_forever_' folder, or '_forever_\Interface\AddOns' folder.
    Defaults to $env:WOW_PATH or auto-detected common Windows installation paths.

.PARAMETER Force
    Replace an existing non-junction directory or file at the target path (or remove it with -Uninstall).

.PARAMETER Uninstall
    Remove the installed directory junction from _forever_\Interface\AddOns\ForeverAuctionUpgrades.

.EXAMPLE
    .\scripts\install-local.ps1

.EXAMPLE
    .\scripts\install-local.ps1 -WowPath "D:\Games\World of Warcraft"

.EXAMPLE
    .\scripts\install-local.ps1 -Uninstall
#>

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$WowPath = $env:WOW_PATH,

    [switch]$Force,

    [switch]$Uninstall
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$AddonName = "ForeverAuctionUpgrades"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$SourceDir = Join-Path $RepoRoot $AddonName
$TocPath = Join-Path $SourceDir "$AddonName.toc"

if (-not (Test-Path -LiteralPath $TocPath -PathType Leaf)) {
    Write-Error "Could not find addon TOC file at '$TocPath'."
    exit 1
}

function Find-WowPath {
    $candidates = @(
        "C:\Program Files (x86)\World of Warcraft",
        "C:\Program Files\World of Warcraft",
        "D:\World of Warcraft",
        "D:\Games\World of Warcraft",
        "E:\World of Warcraft",
        "E:\Games\World of Warcraft"
    )

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath (Join-Path $candidate "_forever_") -PathType Container) {
            return $candidate
        }
    }
    return $null
}

function Resolve-AddOnsDir {
    param([string]$InputPath)

    $trimmed = $InputPath.TrimEnd("\", "/")

    if ($trimmed -match '(?i)[\\/]Interface[\\/]AddOns$') {
        return $trimmed
    }

    if ($trimmed -match '(?i)(^|[\\/])_forever_$') {
        return Join-Path $trimmed "Interface\AddOns"
    }

    $foreverDir = Join-Path $trimmed "_forever_"
    if (Test-Path -LiteralPath $foreverDir -PathType Container) {
        return Join-Path $foreverDir "Interface\AddOns"
    }

    $directAddOns = Join-Path $trimmed "Interface\AddOns"
    if (Test-Path -LiteralPath $directAddOns -PathType Container) {
        return $directAddOns
    }

    throw "Could not locate '_forever_' inside '$trimmed'. Pass the path to 'World of Warcraft', '_forever_', or '_forever_\Interface\AddOns'."
}

function Test-IsReparsePoint {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        return $false
    }
    $item = Get-Item -LiteralPath $Path -Force
    return [bool]($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
}

if ([string]::IsNullOrWhiteSpace($WowPath)) {
    $WowPath = Find-WowPath
    if ($null -eq $WowPath) {
        Write-Error "Could not auto-detect World of Warcraft: Forever. Run: .\scripts\install-local.ps1 -WowPath `"C:\Program Files (x86)\World of Warcraft`""
        exit 1
    }
    Write-Host "Auto-detected WoW installation: $WowPath"
}

$AddOnsDir = Resolve-AddOnsDir -InputPath $WowPath
$TargetPath = Join-Path $AddOnsDir $AddonName

if ($Uninstall) {
    if (-not (Test-Path -LiteralPath $TargetPath)) {
        Write-Host "Nothing to uninstall at '$TargetPath'."
        exit 0
    }

    if (Test-IsReparsePoint -Path $TargetPath) {
        # Remove the junction itself without deleting files in the source repo
        [System.IO.Directory]::Delete($TargetPath, $false)
        Write-Host "Removed junction: $TargetPath"
    }
    elseif ($Force) {
        Remove-Item -LiteralPath $TargetPath -Recurse -Force
        Write-Host "Removed directory/file: $TargetPath"
    }
    else {
        Write-Error "Refusing to remove non-junction '$TargetPath'. Re-run with -Force to delete it."
        exit 1
    }
    exit 0
}

if (-not (Test-Path -LiteralPath $AddOnsDir -PathType Container)) {
    New-Item -ItemType Directory -Path $AddOnsDir -Force | Out-Null
}

if (Test-Path -LiteralPath $TargetPath) {
    if (Test-IsReparsePoint -Path $TargetPath) {
        $existingItem = Get-Item -LiteralPath $TargetPath -Force
        $existingTarget = $existingItem.Target
        if ($existingTarget -is [array]) {
            $existingTarget = $existingTarget[0]
        }
        $resolvedSource = [System.IO.Path]::GetFullPath($SourceDir).TrimEnd("\", "/")
        $resolvedExisting = if ($existingTarget) {
            [System.IO.Path]::GetFullPath($existingTarget).TrimEnd("\", "/")
        } else {
            ""
        }
        if ($resolvedExisting -and $resolvedExisting.Equals($resolvedSource, [System.StringComparison]::OrdinalIgnoreCase)) {
            Write-Host "Already linked: $TargetPath -> $resolvedSource"
        }
        else {
            [System.IO.Directory]::Delete($TargetPath, $false)
            New-Item -ItemType Junction -Path $TargetPath -Target $SourceDir | Out-Null
            Write-Host "Updated junction: $TargetPath -> $SourceDir"
        }
    }
    elseif ($Force) {
        Remove-Item -LiteralPath $TargetPath -Recurse -Force
        New-Item -ItemType Junction -Path $TargetPath -Target $SourceDir | Out-Null
        Write-Host "Replaced existing path with junction: $TargetPath -> $SourceDir"
    }
    else {
        Write-Error "'$TargetPath' already exists and is not a junction. Remove it manually or re-run with -Force."
        exit 1
    }
}
else {
    New-Item -ItemType Junction -Path $TargetPath -Target $SourceDir | Out-Null
    Write-Host "Created junction: $TargetPath -> $SourceDir"
}

$FlbDir = Join-Path $AddOnsDir "ForeverLevelingBiS"
if (-not (Test-Path -LiteralPath $FlbDir -PathType Container)) {
    Write-Host ""
    Write-Host "Note: 'ForeverLevelingBiS' was not found in '$AddOnsDir'." -ForegroundColor Yellow
    Write-Host "ForeverAuctionUpgrades requires ForeverLevelingBiS (API v4+, recommended v8 / v1.19.0+)."
    Write-Host "Install it from CurseForge (Project ID 1719370) or https://github.com/thunder426/ForeverLevelingBiS-releases"
}

Write-Host ""
Write-Host "Next steps in-game:"
Write-Host "  1. Run /reload (or launch World of Warcraft: Forever)"
Write-Host "  2. Enable script errors for testing: /console scriptErrors 1"
Write-Host "  3. Open the Auction House or run /fau"
