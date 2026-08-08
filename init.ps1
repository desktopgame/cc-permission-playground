#!/usr/bin/env pwsh
#Requires -Version 5.1

<#
.SYNOPSIS
    Creates a disposable Claude Code permission test playground.

.DESCRIPTION
    Replicates the directory / file *structure* of an existing project into
    ./playground. Every ordinary file is created as a short dummy text file:
    original file contents are never read and never copied.

    The only file copied verbatim is .claude/settings.json, because that is what
    the real Claude Code permission implementation reads.

    Symbolic links, junctions and other reparse points are never followed and
    never replicated.

.EXAMPLE
    pwsh ./init.ps1 /path/to/my-project

.EXAMPLE
    .\init.ps1 C:\work\my-project -Force
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$SourcePath,

    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Entry names that are never replicated into the playground.
# Extra exclusions (node_modules, .venv, ...) can simply be added here.
$script:ExcludedNames = @('.git')

$script:ClaudeSettingsRelativePath = '.claude/settings.json'
$script:TestInstructionsFileName = 'CC_PERMISSION_TEST.md'

# The generated instructions come from this template, next to init.ps1, so the
# wording can be edited without touching the script.
$script:TestInstructionsTemplateName = 'CC_PERMISSION_TEST.template.md'
$script:FileListPlaceholder = '{{FILES}}'


function Get-UnsafeLinkKind {
    <#
        Returns a short description if the item is a link / reparse point,
        or $null if it is an ordinary file or directory.
        When in doubt, the item is reported as unsafe.
    #>
    param([System.IO.FileSystemInfo]$Item)

    try {
        $linkType = $Item.PSObject.Properties['LinkType']
        if ($linkType -and $linkType.Value) {
            # A hard link still points at a regular file on the same volume, and
            # we never open the file, so it is not a traversal risk.
            if ($linkType.Value -eq 'HardLink') { return $null }
            return 'link'
        }

        $linkTarget = $Item.PSObject.Properties['LinkTarget']
        if ($linkTarget -and $linkTarget.Value) { return 'link' }

        if ($Item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) {
            return 'reparse point'
        }
    }
    catch {
        return 'unreadable filesystem object'
    }

    return $null
}

function Test-IsUnsafeLink {
    param([System.IO.FileSystemInfo]$Item)

    return $null -ne (Get-UnsafeLinkKind -Item $Item)
}

function Resolve-SourcePath {
    param([string]$Path)

    try {
        $resolved = (Resolve-Path -LiteralPath $Path).ProviderPath
    }
    catch {
        throw "Source path not found: $Path"
    }

    $item = Get-Item -LiteralPath $resolved -Force

    if (-not $item.PSIsContainer) {
        throw "Source path is not a directory: $resolved"
    }

    $linkKind = Get-UnsafeLinkKind -Item $item
    if ($linkKind) {
        throw "Source path is a $linkKind and will not be traversed: $resolved"
    }

    return $item.FullName
}

function Get-RelativePath {
    <#
        Returns $FullPath relative to $Root using forward slashes.
        Returns $null when $FullPath is not inside $Root.
    #>
    param([string]$Root, [string]$FullPath)

    $normalizedRoot = $Root.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
    $prefix = $normalizedRoot + [System.IO.Path]::DirectorySeparatorChar

    if (-not $FullPath.StartsWith($prefix, [System.StringComparison]::Ordinal)) { return $null }

    $relative = $FullPath.Substring($prefix.Length)
    return $relative -replace '\\', '/'
}

function Write-TextFile {
    # Always UTF-8 without BOM, so output is identical on every PowerShell edition.
    param([string]$Path, [string]$Content)

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
}

function New-DummyFile {
    param(
        [string]$DestinationPath,
        [string]$RelativePath,
        [int]$Id
    )

    $content = (@(
            'CC_PERMISSION_PLAYGROUND'
            'id={0:d6}' -f $Id
            "path=$RelativePath"
        ) -join [Environment]::NewLine) + [Environment]::NewLine

    Write-TextFile -Path $DestinationPath -Content $content

    # The expected size is used later to detect a file that is not a stub.
    return [System.Text.Encoding]::UTF8.GetByteCount($content)
}

function Test-DummyFileSizes {
    <#
        Safety net: every generated file must have exactly the size of the stub
        that was written to it. Only filesystem metadata is inspected here, so
        no playground file is ever opened. Returns the number of odd files.
    #>
    param([string]$DestinationRoot, [object[]]$GeneratedFiles)

    $suspicious = 0

    foreach ($file in $GeneratedFiles) {
        $path = Join-Path $DestinationRoot $file.Path

        try {
            $actualBytes = (Get-Item -LiteralPath $path -Force -ErrorAction Stop).Length
        }
        catch {
            Write-Warning "generated file is missing: $($file.Path)"
            $suspicious++
            continue
        }

        if ($actualBytes -ne $file.ExpectedBytes) {
            Write-Warning "unexpected size, do not read this file: $($file.Path) ($actualBytes bytes, expected $($file.ExpectedBytes))"
            $suspicious++
        }
    }

    return $suspicious
}

function Add-PlaygroundLevel {
    <#
        Walks one directory level of the source tree and creates the matching
        directories / dummy files under the destination root. Recurses into
        ordinary subdirectories only.
    #>
    param(
        [string]$SourceDir,
        [string]$SourceRoot,
        [string]$DestinationRoot,
        [pscustomobject]$State
    )

    try {
        $entries = @(Get-ChildItem -LiteralPath $SourceDir -Force -ErrorAction Stop)
    }
    catch {
        $dirLabel = Get-RelativePath -Root $SourceRoot -FullPath $SourceDir
        if (-not $dirLabel) { $dirLabel = '.' }
        Write-Warning "skipped unreadable directory: $dirLabel"
        $State.Skipped++
        return
    }

    foreach ($entry in $entries) {
        if ($script:ExcludedNames -contains $entry.Name) {
            $State.Excluded++
            continue
        }

        # Never walk into the playground we are currently generating.
        if ($entry.FullName -eq $DestinationRoot) { continue }

        # Defense in depth: refuse anything that resolved outside the root.
        $relative = Get-RelativePath -Root $SourceRoot -FullPath $entry.FullName
        if (-not $relative) {
            Write-Warning "skipped path outside source root: $($entry.FullName)"
            $State.Skipped++
            continue
        }

        $linkKind = Get-UnsafeLinkKind -Item $entry
        if ($linkKind) {
            Write-Warning "skipped ${linkKind}: $relative"
            $State.Links++
            continue
        }

        $destination = Join-Path $DestinationRoot $relative

        if ($entry.PSIsContainer) {
            New-Item -ItemType Directory -Path $destination -Force | Out-Null
            $State.Directories++
            Add-PlaygroundLevel -SourceDir $entry.FullName -SourceRoot $SourceRoot -DestinationRoot $DestinationRoot -State $State
        }
        else {
            $State.Files++
            $expectedBytes = New-DummyFile -DestinationPath $destination -RelativePath $relative -Id $State.Files
            $State.FileList.Add([pscustomobject]@{
                    Path          = $relative
                    ExpectedBytes = $expectedBytes
                })
        }
    }
}

function New-PlaygroundTree {
    param([string]$SourceRoot, [string]$DestinationRoot)

    $state = [pscustomobject]@{
        Files       = 0
        Directories = 0
        Links       = 0
        Excluded    = 0
        Skipped     = 0
        FileList    = New-Object System.Collections.Generic.List[object]
    }

    Add-PlaygroundLevel -SourceDir $SourceRoot -SourceRoot $SourceRoot -DestinationRoot $DestinationRoot -State $state

    return $state
}

function Copy-ClaudeSettings {
    <#
        Copies the real .claude/settings.json, which is the one file the
        permission test actually needs. Returns its relative path, or $null.
    #>
    param([string]$SourceRoot, [string]$DestinationRoot)

    $claudeDir = Join-Path $SourceRoot '.claude'
    if (-not (Test-Path -LiteralPath $claudeDir -PathType Container)) { return $null }

    $claudeDirItem = Get-Item -LiteralPath $claudeDir -Force
    if (Test-IsUnsafeLink -Item $claudeDirItem) {
        Write-Warning 'skipped link: .claude'
        return $null
    }

    $settings = Join-Path $claudeDir 'settings.json'
    if (-not (Test-Path -LiteralPath $settings -PathType Leaf)) { return $null }

    $settingsItem = Get-Item -LiteralPath $settings -Force
    if (Test-IsUnsafeLink -Item $settingsItem) {
        Write-Warning "skipped link: $script:ClaudeSettingsRelativePath"
        return $null
    }

    $destinationDir = Join-Path $DestinationRoot '.claude'
    New-Item -ItemType Directory -Path $destinationDir -Force | Out-Null
    Copy-Item -LiteralPath $settings -Destination (Join-Path $destinationDir 'settings.json') -Force

    return $script:ClaudeSettingsRelativePath
}

function Get-TestInstructionsTemplate {
    <#
        Loads CC_PERMISSION_TEST.template.md from next to init.ps1.
        Called before anything is created or deleted, so a broken template
        fails immediately instead of half way through generation.
    #>
    param([string]$TemplateDir)

    $path = Join-Path $TemplateDir $script:TestInstructionsTemplateName

    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Test instruction template not found: $path"
    }

    $content = Get-Content -LiteralPath $path -Raw

    if (-not $content.Contains($script:FileListPlaceholder)) {
        throw "Template is missing the $script:FileListPlaceholder placeholder: $path"
    }

    return $content
}

function New-TestInstructions {
    param([string]$DestinationRoot, [string]$Template, [string[]]$Files)

    $lines = if ($Files.Count -gt 0) {
        ($Files | ForEach-Object { "- $_" }) -join [Environment]::NewLine
    }
    else {
        '(no files were replicated from the source project)'
    }

    $content = $Template.Replace($script:FileListPlaceholder, $lines)

    # The template may be checked out with either line ending style, so give the
    # generated file a single consistent one.
    $content = ($content -replace "`r`n", "`n") -replace "`n", [Environment]::NewLine

    Write-TextFile -Path (Join-Path $DestinationRoot $script:TestInstructionsFileName) -Content $content
}


# --- main -------------------------------------------------------------------

$sourceRoot = Resolve-SourcePath -Path $SourcePath
$playgroundRoot = Join-Path $PSScriptRoot 'playground'

# Loaded up front: a missing or broken template must fail before anything is
# created or deleted.
$template = Get-TestInstructionsTemplate -TemplateDir $PSScriptRoot

if ($sourceRoot -eq $playgroundRoot -or
    $sourceRoot.StartsWith($playgroundRoot + [System.IO.Path]::DirectorySeparatorChar)) {
    throw "Source path is inside the playground directory: $sourceRoot"
}

if (Test-Path -LiteralPath $playgroundRoot) {
    if (-not $Force) {
        throw "Playground already exists: $playgroundRoot`nRemove it manually, or re-run with -Force."
    }

    $existing = Get-Item -LiteralPath $playgroundRoot -Force
    if (-not $existing.PSIsContainer -or (Test-IsUnsafeLink -Item $existing)) {
        throw "Refusing to delete $playgroundRoot because it is not an ordinary directory."
    }

    Remove-Item -LiteralPath $playgroundRoot -Recurse -Force
}

Write-Host 'Source:'
Write-Host "  $sourceRoot"
Write-Host ''
Write-Host 'Creating playground:'
Write-Host "  $playgroundRoot"
Write-Host ''

New-Item -ItemType Directory -Path $playgroundRoot -Force | Out-Null

$state = New-PlaygroundTree -SourceRoot $sourceRoot -DestinationRoot $playgroundRoot

# Checked while every playground file is still a stub, so the real settings.json
# copied below is not mistaken for leaked data.
$suspicious = Test-DummyFileSizes -DestinationRoot $playgroundRoot -GeneratedFiles $state.FileList

$copiedSettings = Copy-ClaudeSettings -SourceRoot $sourceRoot -DestinationRoot $playgroundRoot

# The generated instruction file lists only ordinary files that came from the
# source project, never the playground's own generated files.
$testTargets = @($state.FileList |
    Where-Object { $_.Path -ne $script:ClaudeSettingsRelativePath } |
    Select-Object -ExpandProperty Path |
    Sort-Object)
New-TestInstructions -DestinationRoot $playgroundRoot -Template $template -Files $testTargets

Write-Host "Files created: $($state.Files)"
Write-Host "Directories created: $($state.Directories)"
Write-Host "Links skipped: $($state.Links)"
if ($state.Excluded -gt 0) { Write-Host "Excluded entries: $($state.Excluded)" }
if ($state.Skipped -gt 0) { Write-Host "Unreadable entries skipped: $($state.Skipped)" }
if ($suspicious -gt 0) { Write-Host "Files with an unexpected size: $suspicious (see warnings above)" }
Write-Host ''

if ($copiedSettings) {
    Write-Host 'Copied Claude settings:'
    Write-Host "  $copiedSettings"
}
else {
    Write-Host 'No .claude/settings.json found in the source project.'
}

Write-Host ''
Write-Host 'Done.'
Write-Host ''
Write-Host 'Next:'
Write-Host ''
Write-Host '  cd playground'
Write-Host '  claude'
Write-Host ''
Write-Host "Then ask Claude to follow $script:TestInstructionsFileName"
