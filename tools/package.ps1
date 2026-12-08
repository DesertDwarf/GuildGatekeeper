# Builds a shareable zip of the addon: .release\GuildGatekeeper-<version>.zip
# The zip contains one GuildGatekeeper\ folder (TOC, Lua files, Media, CHANGELOG.md),
# ready to unzip into Interface\AddOns. Run from anywhere:
#   powershell -NoProfile -File tools\package.ps1
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$addon = Join-Path $repo 'GuildGatekeeper'

$version = (Select-String -Path (Join-Path $addon 'GuildGatekeeper.toc') -Pattern '^## Version:\s*(.+)$').Matches[0].Groups[1].Value.Trim()
if (-not $version) { throw 'No ## Version in GuildGatekeeper.toc' }

# Every release needs its own CHANGELOG.md section (rename '## Unreleased'
# to '## <version> (<date>)'), or the in-game "What's new" has nothing for it.
$changelogMd = Get-Content -Raw (Join-Path $repo 'CHANGELOG.md')
if ($changelogMd -notmatch ('(?m)^## ' + [regex]::Escape($version) + '(\s|$)')) {
    throw "CHANGELOG.md has no '## $version' section. Rename '## Unreleased' first."
}

# The in-game "What's new" reads Changelog.lua; regenerate it from CHANGELOG.md.
node (Join-Path $PSScriptRoot 'gen-changelog.js')
if ($LASTEXITCODE -ne 0) { throw 'gen-changelog.js failed' }

$release = Join-Path $repo '.release'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$stage = Join-Path $release "stage-$stamp"          # fresh folder each run; no deletes
$target = Join-Path $stage 'GuildGatekeeper'
New-Item -ItemType Directory -Force -Path $target | Out-Null

Copy-Item (Join-Path $addon '*.toc'), (Join-Path $addon '*.lua'), (Join-Path $addon '*.xml') -Destination $target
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

# Leave only the new zip in .release so an older build can't be uploaded by
# mistake: older zips and staging folders move to .release\archive (moved, not deleted).
$archiveDir = Join-Path $release 'archive'
New-Item -ItemType Directory -Force -Path $archiveDir | Out-Null
Get-ChildItem -LiteralPath $release | Where-Object {
    $_.FullName -ne $zip -and $_.FullName -ne $archiveDir -and
    (($_.PSIsContainer -and $_.Name -like 'stage-*') -or (-not $_.PSIsContainer -and $_.Extension -eq '.zip'))
} | ForEach-Object {
    $dest = Join-Path $archiveDir $_.Name
    if (Test-Path -LiteralPath $dest) { $dest = Join-Path $archiveDir ("{0}-{1}{2}" -f $_.BaseName, $stamp, $_.Extension) }
    Move-Item -LiteralPath $_.FullName -Destination $dest
}
Write-Output $zip
