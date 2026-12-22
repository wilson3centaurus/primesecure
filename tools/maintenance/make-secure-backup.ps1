<#
.SYNOPSIS
  Packs the PrimeOS / PrimeSecure "crown jewels" into one AES-256 encrypted 7z archive,
  and copies the encrypted archive to the VPS.

.DESCRIPTION
  Run it yourself in a PowerShell window (it asks for the passphrase twice; nobody else,
  including Claude, ever sees it). Contents:

    keys\fleet-agent\debug.keystore        Signs the PrimeSecure agent on EVERY PrimeBook.
                                           Lost = no agent update can ever install again
                                           without reflashing each device.
    keys\student-ui\primesecure-ui-signing.pem   Signs student UI releases (release.json).
    keys\prime-apps\                       %USERPROFILE%\.prime-apps: the release key and its password
                                           for the phone apps (PrimeFind, PrimeAdmin, PrimeParent).
                                           Lost = installed apps can never be updated.
    keys\ssh\primesecure_support_ed25519*  Root SSH access to the VPS (178.238.227.229).
    keys\firmware-dev\                     PrimeOS-RoboKorda\keys\development (AVB + APK dev keys
                                           used to re-sign vbmeta_system and firmware APKs).
    env\                                   Local .env files incl. the pulled Vercel production env.
    database\                              The newest nightly database dump pulled from the VPS
                                           (all PrimeBook logins, enrolments, guardians, vault).

  Output: C:\Users\XO\Desktop\PrimeOS-Backups\secure\primesecure-secure-<date>.7z (+ .sha256)
  The plaintext staging folder is deleted at the end, even on error.

  Keep three copies: this PC, a flash drive kept off-site, and Google Drive (or the VPS copy
  this script makes). Give the passphrase to a second trusted person, sealed. Without the
  passphrase the archive is useless; there is no recovery.

.PARAMETER SkipUpload
  Do not copy the encrypted archive to the VPS.
#>
param([switch]$SkipUpload)
$ErrorActionPreference = 'Stop'
$date = Get-Date -Format 'yyyy-MM-dd'
$outDir = 'C:\Users\XO\Desktop\PrimeOS-Backups\secure'
$stage = Join-Path $env:TEMP "primesecure-secure-$([guid]::NewGuid().ToString('N'))"
$archive = Join-Path $outDir "primesecure-secure-$date.7z"
$sshKey = "$env:USERPROFILE\.ssh\primesecure_support_ed25519"
$server = 'root@178.238.227.229'
$sevenZip = (Get-Command 7z -ErrorAction SilentlyContinue).Source
if (-not $sevenZip) { $sevenZip = 'C:\Program Files\7-Zip\7z.exe' }
if (-not (Test-Path $sevenZip)) { throw '7-Zip not found. Install it (scoop install 7zip) and run again.' }

function Copy-Required($source, $target) {
  if (-not (Test-Path $source)) { throw "Missing: $source" }
  New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
  Copy-Item -Recurse -Force $source $target
}
function Copy-Optional($source, $target) {
  if (Test-Path $source) { New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null; Copy-Item -Recurse -Force $source $target }
  else { Write-Warning "Not found (skipped): $source" }
}

New-Item -ItemType Directory -Force $outDir, $stage | Out-Null
try {
  Copy-Required "$env:USERPROFILE\.android\debug.keystore" "$stage\keys\fleet-agent\debug.keystore"
  Copy-Required "$env:USERPROFILE\.ssh\primesecure-ui-signing.pem" "$stage\keys\student-ui\primesecure-ui-signing.pem"
  Copy-Required "$env:USERPROFILE\.prime-apps" "$stage\keys\prime-apps"
  Copy-Required $sshKey "$stage\keys\ssh\primesecure_support_ed25519"
  Copy-Required "$sshKey.pub" "$stage\keys\ssh\primesecure_support_ed25519.pub"
  Copy-Required 'C:\Users\XO\Desktop\PrimeOS-RoboKorda\keys\development' "$stage\keys\firmware-dev"
  Copy-Optional 'C:\Users\XO\Desktop\PrimeOS\primesecure\.env' "$stage\env\primesecure.env"
  Copy-Optional 'C:\Users\XO\Desktop\PrimeOS\primesecure\.vercel\.env.production.local' "$stage\env\vercel.env.production.local"

  Write-Host 'Pulling the newest database dump from the VPS...'
  $latest = (& ssh -i $sshKey -o BatchMode=yes $server 'ls -1d /root/primesecure-db-backups/daily/primesecure-* | sort | tail -1').Trim()
  if (-not $latest) { throw 'No database dump found on the VPS.' }
  New-Item -ItemType Directory -Force "$stage\database" | Out-Null
  & scp -i $sshKey -o BatchMode=yes -r "${server}:$latest" "$stage\database\"
  if ($LASTEXITCODE -ne 0) { throw 'Could not download the database dump.' }

  @"
PrimeSecure secure backup $date
Restore steps: docs\OPERATIONS_BACKUP_AND_RECOVERY.md in the primesecure repo.
Fleet agent signer SHA-256 (must match installed agents): 9f83efe0a3d3399f899619ef35eb43df4f51f8c61e237bf1b547dce3482eaa79
"@ | Set-Content -Encoding utf8 "$stage\README.txt"

  if (Test-Path $archive) { Remove-Item $archive }
  Write-Host ''
  Write-Host 'Choose a long passphrase (5+ random words). 7-Zip asks for it twice.' -ForegroundColor Yellow
  Push-Location $stage
  & $sevenZip a -t7z -mhe=on -mx=9 -p $archive '*'
  $code = $LASTEXITCODE
  Pop-Location
  if ($code -ne 0) { throw "7-Zip failed ($code)." }
  & $sevenZip t -p $archive | Out-Null
  Write-Host 'Archive tested with your passphrase.'
} finally {
  if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
}

$hash = (Get-FileHash -Algorithm SHA256 $archive).Hash.ToLower()
"$hash  $(Split-Path -Leaf $archive)" | Set-Content -Encoding ascii "$archive.sha256"
Write-Host "Encrypted archive: $archive"
Write-Host "SHA-256: $hash"

if (-not $SkipUpload) {
  & ssh -i $sshKey -o BatchMode=yes $server 'mkdir -p /root/primeos-backups/secure && chmod 700 /root/primeos-backups /root/primeos-backups/secure'
  & scp -i $sshKey -o BatchMode=yes $archive "$archive.sha256" "${server}:/root/primeos-backups/secure/"
  if ($LASTEXITCODE -ne 0) { throw 'Upload to the VPS failed; the local archive is fine.' }
  $remote = (& ssh -i $sshKey -o BatchMode=yes $server "cd /root/primeos-backups/secure && sha256sum -c $(Split-Path -Leaf $archive).sha256").Trim()
  Write-Host "VPS copy: $remote"
}
Write-Host ''
Write-Host 'Next: copy the .7z to a flash drive and to Google Drive. Store the passphrase separately.' -ForegroundColor Green
