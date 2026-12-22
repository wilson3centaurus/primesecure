<#
.SYNOPSIS
  Publishes a release-signed Prime app (built by build-android.ps1) to our server for direct download.

.DESCRIPTION
  Uploads apps/dist/<App>-<version>-arm64.apk and -arm32.apk to the public Storage bucket
  'primesecure-apps' on https://api.robokorda.duckdns.org, the same way publish-agent-release.py
  publishes the agent: the files go over SSH, and the server's own Storage API is called with the
  service key read on the server (never printed or copied here).

  Fixed links, so a WhatsApp link never changes (most phones: the first one):
    .../storage/v1/object/public/primesecure-apps/PrimeAdmin.apk                 (arm64)
    .../storage/v1/object/public/primesecure-apps/PrimeAdmin-older-phones.apk    (arm32)
  plus versioned copies (PrimeAdmin-1.0.0-b1-arm64.apk ...) and PrimeAdmin.json (version, SHA-256,
  links) for a later in-app update check. Each file is downloaded back through its public link and
  its SHA-256 checked. Creates the bucket the first time (public, APK and JSON only, 150 MB max).

  Refuses -TEST (debug-signed) builds.

.EXAMPLE
  .\apps\build-android.ps1 -App prime_admin; .\apps\publish-android.ps1 -App prime_admin
#>
param(
  [Parameter(Mandatory)] [ValidateSet('prime_find', 'prime_admin', 'prime_parent')] [string] $App,
  [string] $Notes = ''   # shown in the app's update banner (What's new)
)
$ErrorActionPreference = 'Stop'

$names = @{ prime_find = 'PrimeFind'; prime_admin = 'PrimeAdmin'; prime_parent = 'PrimeParent' }
$name = $names[$App]
$server = 'root@178.238.227.229'
$sshKey = Join-Path $env:USERPROFILE '.ssh\primesecure_support_ed25519'
$api = 'https://api.robokorda.duckdns.org'
$bucket = 'primesecure-apps'
$dist = Join-Path $PSScriptRoot 'dist'

$version = ((Get-Content (Join-Path $PSScriptRoot "$App\pubspec.yaml")) | Where-Object { $_ -match '^version:\s*(\S+)' } | Select-Object -First 1) -replace '^version:\s*', ''
$base = '{0}-{1}' -f $name, ($version -replace '\+', '-b')
$shortVersion, $buildNumber = $version -split '\+'
$buildNumber = [int]$buildNumber
$files = @(
  @{ abi = 'arm64'; local = Join-Path $dist "$base-arm64.apk"; fixed = "$name.apk" },
  @{ abi = 'arm32'; local = Join-Path $dist "$base-arm32.apk"; fixed = "$name-older-phones.apk" }
)
foreach ($f in $files) {
  if (-not (Test-Path $f.local)) { throw "Missing $($f.local). Build it first: .\apps\build-android.ps1 -App $App (needs android\key.properties)." }
  $f.sha = (Get-FileHash $f.local -Algorithm SHA256).Hash.ToLower()
  $f.versioned = Split-Path $f.local -Leaf
}
if (Get-ChildItem $dist -Filter "$base-*-TEST.apk" -ErrorAction SilentlyContinue) {
  Write-Warning "Ignoring -TEST builds in dist; only the release-signed files above are published."
}

$public = "$api/storage/v1/object/public/$bucket"
$json = [ordered]@{
  app = $name; version = $shortVersion; build_number = $buildNumber; notes = $Notes; published_at = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  arm64 = [ordered]@{ url = "$public/$($files[0].fixed)"; versioned_url = "$public/$($files[0].versioned)"; sha256 = $files[0].sha }
  arm32 = [ordered]@{ url = "$public/$($files[1].fixed)"; versioned_url = "$public/$($files[1].versioned)"; sha256 = $files[1].sha }
} | ConvertTo-Json -Depth 4
$stage = Join-Path $env:TEMP "prime-apps-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory $stage | Out-Null
try {
  $utf8 = New-Object Text.UTF8Encoding $false
  [IO.File]::WriteAllText((Join-Path $stage "$name.json"), $json, $utf8)
  $jsonSha = (Get-FileHash (Join-Path $stage "$name.json") -Algorithm SHA256).Hash.ToLower()
  # A copy per version (the dashboard's App updates page lists these and can roll back to them).
  $tagJson = "$base.json"
  Copy-Item (Join-Path $stage "$name.json") (Join-Path $stage $tagJson)

  # Runs on the server. Arguments: remote dir, then triples of <file> <object name> <sha256> <content type>.
  $remote = @'
set -euo pipefail
API=https://api.robokorda.duckdns.org; BUCKET=primesecure-apps; DIR="$1"; shift
K="$(sed -n 's/^SERVICE_ROLE_KEY=//p' /root/supabase/docker/.env | tail -n1 | tr -d '\r' | sed 's/^"//;s/"$//')"
[ -n "$K" ] || { echo "No service key on the server." >&2; exit 1; }
code=$(curl -sS -o /dev/null -w '%{http_code}' "$API/storage/v1/bucket/$BUCKET" -H "apikey: $K" -H "Authorization: Bearer $K")
if [ "$code" != 200 ]; then
  code=$(curl -sS -o /dev/null -w '%{http_code}' -X POST "$API/storage/v1/bucket" -H "apikey: $K" -H "Authorization: Bearer $K" -H 'content-type: application/json' \
    --data '{"id":"primesecure-apps","name":"primesecure-apps","public":true,"file_size_limit":157286400,"allowed_mime_types":["application/vnd.android.package-archive","application/json"]}')
  [ "$code" = 200 ] || { echo "Creating the bucket returned HTTP $code." >&2; exit 1; }
  echo "Created public bucket $BUCKET."
fi
while [ $# -gt 0 ]; do
  file="$DIR/$1"; obj="$2"; sha="$3"; type="$4"; shift 4
  [ "$(sha256sum "$file" | cut -d' ' -f1)" = "$sha" ] || { echo "Upload hash mismatch for $obj." >&2; exit 1; }
  code=$(curl -sS -o /dev/null -w '%{http_code}' -X POST "$API/storage/v1/object/$BUCKET/$obj" -H "apikey: $K" -H "Authorization: Bearer $K" \
    -H "content-type: $type" -H 'x-upsert: true' -H 'cache-control: max-age=300' --data-binary @"$file")
  [ "$code" = 200 ] || { echo "Uploading $obj returned HTTP $code." >&2; exit 1; }
  back=$(curl -sS "$API/storage/v1/object/public/$BUCKET/$obj?v=$sha" | sha256sum | cut -d' ' -f1)
  [ "$back" = "$sha" ] || { echo "Public download of $obj does not match." >&2; exit 1; }
  echo "OK $API/storage/v1/object/public/$BUCKET/$obj"
done
rm -rf "$DIR"
'@
  [IO.File]::WriteAllText((Join-Path $stage 'publish.sh'), $remote.Replace("`r`n", "`n"), $utf8)
  foreach ($f in $files) { Copy-Item $f.local (Join-Path $stage $f.versioned) }

  $dir = "/root/primesecure-deployments/prime-apps-$([guid]::NewGuid().ToString('N'))"
  $sshArgs = @('-i', $sshKey, '-o', 'BatchMode=yes', '-o', 'IdentitiesOnly=yes', '-o', 'StrictHostKeyChecking=yes', '-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=10')
  & ssh.exe @sshArgs $server "install -d -m 700 $dir"
  if ($LASTEXITCODE) { throw 'SSH to the server failed.' }
  # The link from this PC is slow and can drop mid-file: send one file at a time and retry each (a file
  # that arrived whole is skipped on the next try, because the server holds it and we compare sizes).
  foreach ($file in Get-ChildItem $stage -File) {
    $sent = $false
    for ($try = 1; $try -le 4 -and -not $sent; $try++) {
      $have = (& ssh.exe @sshArgs $server "stat -c %s $dir/$($file.Name) 2>/dev/null || echo 0") | Select-Object -Last 1
      if ([int64]$have -eq $file.Length) { $sent = $true; break }
      Write-Host "Sending $($file.Name) ($([math]::Round($file.Length / 1MB, 1)) MB), attempt $try..."
      & scp.exe @sshArgs -q $file.FullName "${server}:$dir/$($file.Name)"
      if ($LASTEXITCODE -eq 0) { $sent = $true }
    }
    if (-not $sent) { throw "Copying $($file.Name) to the server failed after 4 tries. Nothing was published; run it again." }
  }
  $apk = 'application/vnd.android.package-archive'
  $list = @()
  foreach ($f in $files) {
    $list += $f.versioned, $f.fixed, $f.sha, $apk
    $list += $f.versioned, $f.versioned, $f.sha, $apk
  }
  $list += $tagJson, $tagJson, $jsonSha, 'application/json'
  $list += "$name.json", "$name.json", $jsonSha, 'application/json'
  & ssh.exe @sshArgs $server "bash $dir/publish.sh $dir $($list -join ' ')"
  if ($LASTEXITCODE) { throw 'Publishing failed on the server (see the message above). Nothing was announced.' }
} finally {
  Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
}
Write-Host ''
Write-Host "Published $name $version. Share this link (most phones):"
Write-Host "  $public/$($files[0].fixed)"
Write-Host "Older phones (if the first says 'App not installed'):"
Write-Host "  $public/$($files[1].fixed)"
Write-Host "SHA-256 (arm64): $($files[0].sha)"
