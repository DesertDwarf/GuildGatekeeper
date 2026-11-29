# Builds a shareable zip of the addon: .release\GuildGatekeeper-<version>.zip
# The zip contains one GuildGatekeeper\ folder (TOC, Lua files, Media, TESTERS.txt, CHANGELOG.md),
# ready to unzip into Interface\AddOns. Run from anywhere:
#   powershell -NoProfile -File tools\package.ps1
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$addon = Join-Path $repo 'GuildGatekeeper'

$version = (Select-String -Path (Join-Path $addon 'GuildGatekeeper.toc') -Pattern '^## Version:\s*(.+)$').Matches[0].Groups[1].Value.Trim()
if (-not $version) { throw 'No ## Version in GuildGatekeeper.toc' }

$release = Join-Path $repo '.release'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$stage = Join-Path $release "stage-$stamp"          # fresh folder each run; no deletes
$target = Join-Path $stage 'GuildGatekeeper'
New-Item -ItemType Directory -Force -Path $target | Out-Null

Copy-Item (Join-Path $addon '*.toc'), (Join-Path $addon '*.lua'), (Join-Path $addon '*.xml') -Destination $target
Copy-Item (Join-Path $repo 'docs\TESTERS.txt') -Destination $target
Copy-Item (Join-Path $repo 'CHANGELOG.md') -Destination $target
New-Item -ItemType Directory -Force -Path (Join-Path $target 'Media') | Out-Null
Copy-Item (Join-Path $addon 'Media\*.tga') -Destination (Join-Path $target 'Media')

$zip = Join-Path $release "GuildGatekeeper-$version.zip"
# Entries are named explicitly with forward slashes: Compress-Archive and
# ZipFile.CreateFromDirectory on this .NET write backslashes, which unzip
# badly outside Windows.
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
if (Test-Path $zip) { Remove-Item -LiteralPath $zip }   # single file, same name
$archive = [IO.Compression.ZipFile]::Open($zip, 'Create')
try {
    Get-ChildItem -LiteralPath $target -File -Recurse | ForEach-Object {
        $rel = $_.FullName.Substring($target.Length + 1).Replace([char]92, [char]47)
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $_.FullName, "GuildGatekeeper/$rel") | Out-Null
    }
} finally { $archive.Dispose() }
Write-Output $zip
