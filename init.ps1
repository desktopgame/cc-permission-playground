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

    # Exclude preset(s) from the presets directory, e.g. -Preset node,rust
    [string[]]$Preset,

    # Additional names/paths to exclude for this run only
    [string[]]$Exclude,

    # Replicate everything, including .git
    [switch]$NoExclude,

    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Excluded by default. Everything else is opt-in via -Preset / -Exclude, so the
# playground stays a faithful copy of the source tree unless asked otherwise.
$script:DefaultExcludes = @('.git')

# Preset files live next to init.ps1, one name/path per line.
$script:PresetDirName = 'presets'

# Copied verbatim, because these are the files the real Claude Code permission
# implementation reads. settings.local.json takes precedence over settings.json,
# so leaving it out would test a different configuration than the real project.
$script:ClaudeSettingsRelativePaths = @(
    '.claude/settings.json'
    '.claude/settings.local.json'
)

# Parsed by Claude Code but deliberately NOT reproduced: a dummy would be
# invalid JSON, and a real copy would start actual MCP servers inside the
# playground.
$script:NeverGeneratedRelativePaths = @(
    '.mcp.json'
)
$script:TestInstructionsFileName = 'CC_PERMISSION_TEST.md'

# The generated instructions come from this template, next to init.ps1, so the
# wording can be edited without touching the script.
$script:TestInstructionsTemplateName = 'CC_PERMISSION_TEST.template.md'
$script:FileListPlaceholder = '{{FILES}}'
$script:ExcludedListPlaceholder = '{{EXCLUDED}}'


function Get-PresetEntries {
    <#
        Reads presets/<Name>.txt. Blank lines and # comments are ignored.
    #>
    param([string]$PresetDir, [string]$Name)

    $path = Join-Path $PresetDir "$Name.txt"

    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        $available = @(Get-ChildItem -LiteralPath $PresetDir -Filter '*.txt' -ErrorAction SilentlyContinue |
                ForEach-Object { $_.BaseName } | Sort-Object) -join ', '
        if (-not $available) { $available = '(none found in ' + $PresetDir + ')' }
        throw "Unknown preset '$Name'. Available presets: $available"
    }

    return @(Get-Content -LiteralPath $path |
            ForEach-Object { $_.Trim() } |
            Where-Object { $_ -and -not $_.StartsWith('#') })
}

function Expand-CommaList {
    <#
        Splits comma separated values. Running "pwsh ./init.ps1 -Preset node,rust"
        passes a single string, while calling the script from an existing session
        passes a real array; this makes both behave the same.
    #>
    param([string[]]$Values)

    $expanded = New-Object System.Collections.Generic.List[string]

    foreach ($value in $Values) {
        foreach ($part in $value.Split(',')) {
            $trimmed = $part.Trim()
            if ($trimmed) { $expanded.Add($trimmed) }
        }
    }

    return $expanded
}

function New-ExcludeRules {
    <#
        Builds the exclusion list from the defaults, the chosen presets and any
        -Exclude values. Each rule remembers where it came from, so the run can
        report exactly what was left out and why.

        An entry containing '/' is matched against the path relative to the
        source root; anything else is matched against the entry name at any
        depth.
    #>
    param(
        [string]$PresetDir,
        [string[]]$PresetNames,
        [string[]]$ExtraEntries,
        [switch]$None
    )

    $rules = New-Object System.Collections.Generic.List[object]
    if ($None) { return $rules }

    $seen = New-Object System.Collections.Generic.HashSet[string]

    $add = {
        param([string]$Entry, [string]$Source)

        $Entry = $Entry -replace '\\', '/'
        $isPath = $Entry.Contains('/')
        $pattern = if ($isPath) { $Entry.Trim('/') } else { $Entry }
        if (-not $pattern) { return }

        # The same name may appear in several presets; keep the first source.
        if (-not $seen.Add("$isPath|$pattern".ToLowerInvariant())) { return }

        $rules.Add([pscustomobject]@{
                Pattern = $pattern
                IsPath  = $isPath
                Source  = $Source
            })
    }

    foreach ($entry in $script:DefaultExcludes) { & $add $entry 'default' }

    foreach ($name in (Expand-CommaList -Values $PresetNames)) {
        foreach ($entry in (Get-PresetEntries -PresetDir $PresetDir -Name $name)) {
            & $add $entry "preset: $name"
        }
    }

    foreach ($entry in (Expand-CommaList -Values $ExtraEntries)) { & $add $entry '-Exclude' }

    return $rules
}

function Get-ExcludeMatch {
    <#
        Returns the rule that excludes this entry, or $null.
    #>
    param([object[]]$Rules, [string]$RelativePath, [string]$Name)

    foreach ($rule in $Rules) {
        if ($rule.IsPath) {
            if ($RelativePath -eq $rule.Pattern) { return $rule }
        }
        elseif ($Name -eq $rule.Pattern) {
            return $rule
        }
    }

    return $null
}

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
        # Never walk into the playground we are currently generating.
        if ($entry.FullName -eq $DestinationRoot) { continue }

        # Defense in depth: refuse anything that resolved outside the root.
        $relative = Get-RelativePath -Root $SourceRoot -FullPath $entry.FullName
        if (-not $relative) {
            Write-Warning "skipped path outside source root: $($entry.FullName)"
            $State.Skipped++
            continue
        }

        $excludeRule = Get-ExcludeMatch -Rules $State.ExcludeRules -RelativePath $relative -Name $entry.Name
        if ($excludeRule) {
            $State.ExcludedList.Add([pscustomobject]@{
                    Path   = $relative
                    Source = $excludeRule.Source
                })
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
            # Never leave a text stub where Claude Code expects JSON config.
            if ($script:ClaudeSettingsRelativePaths -contains $relative) {
                # Copied verbatim after the walk.
                continue
            }

            if ($script:NeverGeneratedRelativePaths -contains $relative) {
                $State.ExcludedList.Add([pscustomobject]@{
                        Path   = $relative
                        Source = 'not generated: Claude Code would parse it'
                    })
                continue
            }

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
    param([string]$SourceRoot, [string]$DestinationRoot, [object[]]$ExcludeRules)

    $state = [pscustomobject]@{
        Files        = 0
        Directories  = 0
        Links        = 0
        Skipped      = 0
        ExcludeRules = $ExcludeRules
        ExcludedList = New-Object System.Collections.Generic.List[object]
        FileList     = New-Object System.Collections.Generic.List[object]
    }

    Add-PlaygroundLevel -SourceDir $SourceRoot -SourceRoot $SourceRoot -DestinationRoot $DestinationRoot -State $state

    return $state
}

function Copy-ClaudeSettings {
    <#
        Copies the real Claude settings files, which are the only files whose
        contents the permission test actually needs. Returns the relative paths
        that were copied.
    #>
    param([string]$SourceRoot, [string]$DestinationRoot)

    $copied = New-Object System.Collections.Generic.List[string]

    $claudeDir = Join-Path $SourceRoot '.claude'
    if (-not (Test-Path -LiteralPath $claudeDir -PathType Container)) { return $copied }

    $claudeDirItem = Get-Item -LiteralPath $claudeDir -Force
    if (Test-IsUnsafeLink -Item $claudeDirItem) {
        Write-Warning 'skipped link: .claude'
        return $copied
    }

    foreach ($relative in $script:ClaudeSettingsRelativePaths) {
        $name = Split-Path $relative -Leaf
        $source = Join-Path $claudeDir $name
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { continue }

        $sourceItem = Get-Item -LiteralPath $source -Force
        if (Test-IsUnsafeLink -Item $sourceItem) {
            Write-Warning "skipped link: $relative"
            continue
        }

        $destinationDir = Join-Path $DestinationRoot '.claude'
        New-Item -ItemType Directory -Path $destinationDir -Force | Out-Null
        Copy-Item -LiteralPath $source -Destination (Join-Path $destinationDir $name) -Force

        $copied.Add($relative)
    }

    return $copied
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
    param(
        [string]$DestinationRoot,
        [string]$Template,
        [string[]]$Files,
        [object[]]$Excluded
    )

    $lines = if ($Files.Count -gt 0) {
        ($Files | ForEach-Object { "- $_" }) -join [Environment]::NewLine
    }
    else {
        '(no files were replicated from the source project)'
    }

    $excludedLines = if ($Excluded.Count -gt 0) {
        ($Excluded | ForEach-Object { "- $($_.Path)  ($($_.Source))" }) -join [Environment]::NewLine
    }
    else {
        '(nothing was excluded)'
    }

    $content = $Template.Replace($script:FileListPlaceholder, $lines)

    # Recording what was left out is optional in the template, but without it a
    # reader cannot tell the difference between "denied" and "never generated".
    if ($Template.Contains($script:ExcludedListPlaceholder)) {
        $content = $content.Replace($script:ExcludedListPlaceholder, $excludedLines)
    }
    elseif ($Excluded.Count -gt 0) {
        Write-Warning "template has no $script:ExcludedListPlaceholder placeholder, so the excluded paths are not recorded in $script:TestInstructionsFileName"
    }

    # The template may be checked out with either line ending style, so give the
    # generated file a single consistent one.
    $content = ($content -replace "`r`n", "`n") -replace "`n", [Environment]::NewLine

    Write-TextFile -Path (Join-Path $DestinationRoot $script:TestInstructionsFileName) -Content $content
}


# --- main -------------------------------------------------------------------

$sourceRoot = Resolve-SourcePath -Path $SourcePath
$playgroundRoot = Join-Path $PSScriptRoot 'playground'

# Loaded up front: a missing or broken template, or an unknown preset name, must
# fail before anything is created or deleted.
$template = Get-TestInstructionsTemplate -TemplateDir $PSScriptRoot
$excludeRules = New-ExcludeRules -PresetDir (Join-Path $PSScriptRoot $script:PresetDirName) `
    -PresetNames $Preset -ExtraEntries $Exclude -None:$NoExclude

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

$state = New-PlaygroundTree -SourceRoot $sourceRoot -DestinationRoot $playgroundRoot -ExcludeRules $excludeRules

# Checked while every playground file is still a stub. The Claude settings files
# are never stubbed, so a real copy is not mistaken for leaked data.
$suspicious = Test-DummyFileSizes -DestinationRoot $playgroundRoot -GeneratedFiles $state.FileList

$copiedSettings = Copy-ClaudeSettings -SourceRoot $sourceRoot -DestinationRoot $playgroundRoot

# The generated instruction file lists only ordinary files that came from the
# source project, never the playground's own generated files.
$testTargets = @($state.FileList | Select-Object -ExpandProperty Path | Sort-Object)
New-TestInstructions -DestinationRoot $playgroundRoot -Template $template -Files $testTargets -Excluded $state.ExcludedList

Write-Host "Files created: $($state.Files)"
Write-Host "Directories created: $($state.Directories)"
Write-Host "Links skipped: $($state.Links)"
if ($state.Skipped -gt 0) { Write-Host "Unreadable entries skipped: $($state.Skipped)" }
if ($suspicious -gt 0) { Write-Host "Files with an unexpected size: $suspicious (see warnings above)" }
Write-Host ''

# Never leave this implicit: an excluded path is an untested path.
if ($state.ExcludedList.Count -gt 0) {
    Write-Host "Excluded (NOT part of the test): $($state.ExcludedList.Count)"
    foreach ($excluded in $state.ExcludedList) {
        Write-Host "  $($excluded.Path)  ($($excluded.Source))"
    }
    Write-Host ''
}

if ($copiedSettings.Count -gt 0) {
    Write-Host 'Copied Claude settings:'
    foreach ($setting in $copiedSettings) { Write-Host "  $setting" }
}
else {
    Write-Host 'No Claude settings files found in the source project.'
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
