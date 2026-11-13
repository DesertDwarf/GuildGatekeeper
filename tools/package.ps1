# Builds a shareable zip of the addon: .release\GuildGuardian-<version>.zip
# The zip contains one GuildGuardian\ folder (TOC, Lua files, TESTERS.txt),
# ready to unzip into Interface\AddOns. Run from anywhere:
#   powershell -NoProfile -File tools\package.ps1
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$addon = Join-Path $repo 'GuildGuardian'

$version = (Select-String -Path (Join-Path $addon 'GuildGuardian.toc') -Pattern '^## Version:\s*(.+)$').Matches[0].Groups[1].Value.Trim()
if (-not $version) { throw 'No ## Version in GuildGuardian.toc' }

$release = Join-Path $repo '.release'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$stage = Join-Path $release "stage-$stamp"          # fresh folder each run; no deletes
$target = Join-Path $stage 'GuildGuardian'
New-Item -ItemType Directory -Force -Path $target | Out-Null

Copy-Item (Join-Path $addon '*.toc'), (Join-Path $addon '*.lua'), (Join-Path $addon '*.xml') -Destination $target
Copy-Item (Join-Path $repo 'docs\TESTERS.txt') -Destination $target

$zip = Join-Path $release "GuildGuardian-$version.zip"
# Entries are named explicitly with forward slashes: Compress-Archive and
# ZipFile.CreateFromDirectory on this .NET write backslashes, which unzip
# badly outside Windows.
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
if (Test-Path $zip) { Remove-Item -LiteralPath $zip }   # single file, same name
$archive = [IO.Compression.ZipFile]::Open($zip, 'Create')
try {
    Get-ChildItem -LiteralPath $target -File | ForEach-Object {
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $_.FullName, "GuildGuardian/$($_.Name)") | Out-Null
    }
} finally { $archive.Dispose() }
Write-Output $zip
