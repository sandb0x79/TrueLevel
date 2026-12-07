# Install the working copy into the WoW: Forever AddOns folder.
# Same file set as tools/package.sh (no tests/, tools/, .git, .github).
# Mirrors, so files removed from the repo are removed from the install too.
# SavedVariables live under WTF\, not AddOns\, so settings are untouched.
# Usage: powershell -File tools/install.ps1 [-AddOns <path>]
param(
  [string]$AddOns = 'C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path $AddOns)) { throw "AddOns folder not found: $AddOns" }
$dest = Join-Path $AddOns 'TrueLevel'

robocopy $root $dest /MIR /NFL /NDL /NJH /NJS /NP `
  /XD (Join-Path $root 'tests') (Join-Path $root 'tools') (Join-Path $root '.git') (Join-Path $root '.github') (Join-Path $root '.claude') __pycache__ `
  /XF .gitignore *.zip *.pyc *.luac .DS_Store | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed with code $LASTEXITCODE" }

$ver = (Select-String -Path (Join-Path $dest 'TrueLevel.toc') -Pattern '^## Version:\s*(.+)$').Matches[0].Groups[1].Value
Write-Output "Installed TrueLevel $ver to $dest"
