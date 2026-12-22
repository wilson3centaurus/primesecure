<#
.SYNOPSIS
  Builds a Prime mobile app (PrimeFind, PrimeAdmin or PrimeParent) as a release APK.

.DESCRIPTION
  Reads the server URL and the public anon key the same way the PrimeSecure agent build does
  (PRIMESECURE_URL/PRIMESECURE_ANON_KEY, then ~/.gradle/gradle.properties), passes them through a temporary
  --dart-define-from-file, and copies the APKs (arm64 + arm32) to apps/dist/<App>-<version>-<abi>[-TEST].apk with their SHA-256.

  Without <app>/android/key.properties the APK is signed with the debug key and named -TEST:
  fine for trying on phones, NOT for handing out (a phone cannot update from it to a properly
  signed build). See apps/README.md for creating the release key.

.EXAMPLE
  .\apps\build-android.ps1 -App prime_find
  .\apps\build-android.ps1 -App prime_admin
#>
param(
  [ValidateSet('prime_find', 'prime_admin', 'prime_parent')] [string] $App = 'prime_find',
  [string] $Flutter = 'C:\tools\flutter\bin\flutter.bat',
  [switch] $Aab
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$appDir = Join-Path $PSScriptRoot $App

# Same sources as the agent build, first non-empty wins: environment, ~/.gradle, agent/.
$props = @{ 'primesecure.url' = $env:PRIMESECURE_URL; 'primesecure.anonKey' = $env:PRIMESECURE_ANON_KEY }
foreach ($file in @((Join-Path $env:USERPROFILE '.gradle\gradle.properties'), (Join-Path $repo 'agent\gradle.properties'))) {
  if (-not (Test-Path $file)) { continue }
  Get-Content $file | ForEach-Object {
    if ($_ -match '^\s*(primesecure\.(url|anonKey))\s*=\s*(.+?)\s*$' -and -not $props[$Matches[1]]) { $props[$Matches[1]] = $Matches[3] }
  }
}
if (-not $props['primesecure.url'] -or -not $props['primesecure.anonKey']) {
  throw 'No server settings: set PRIMESECURE_URL / PRIMESECURE_ANON_KEY or primesecure.url / primesecure.anonKey in ~/.gradle/gradle.properties'
}

$envFile = Join-Path ([IO.Path]::GetTempPath()) "prime-$App-env-$PID.json"
$json = @{ PRIME_SUPABASE_URL = $props['primesecure.url']; PRIME_SUPABASE_ANON_KEY = $props['primesecure.anonKey'] } | ConvertTo-Json
# UTF-8 without a byte-order mark (Windows PowerShell's -Encoding utf8 adds one, which breaks the JSON reader).
[IO.File]::WriteAllText($envFile, $json, (New-Object Text.UTF8Encoding $false))

# Gradle needs a JDK 17. JAVA_HOME on this PC has pointed at a removed Android Studio JBR before.
if (-not $env:JAVA_HOME -or -not (Test-Path (Join-Path $env:JAVA_HOME 'bin\java.exe'))) {
  $jdk = Get-ChildItem 'C:\Program Files\Eclipse Adoptium' -Directory -Filter 'jdk-17*' -ErrorAction SilentlyContinue | Select-Object -Last 1
  if (-not $jdk) { throw 'JAVA_HOME is invalid and no JDK 17 was found under C:\Program Files\Eclipse Adoptium' }
  $env:JAVA_HOME = $jdk.FullName
}

$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
Push-Location $appDir
try {
  # APKs: one per processor type (arm64-v8a covers almost every current phone, armeabi-v7a
  # older ones), about a third the size of a universal APK. Google Play splits an AAB itself.
  if ($Aab) { & $Flutter build appbundle --release --suppress-analytics "--dart-define-from-file=$envFile" }
  else { & $Flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64 --suppress-analytics "--dart-define-from-file=$envFile" }
  if ($LASTEXITCODE -ne 0) { throw "flutter build failed ($LASTEXITCODE)" }
} finally {
  Remove-Item $envFile -ErrorAction SilentlyContinue
  Pop-Location
}

$version = (Select-String -Path (Join-Path $appDir 'pubspec.yaml') -Pattern '^version:\s*(\S+)').Matches[0].Groups[1].Value
$signed = Test-Path (Join-Path $appDir 'android\key.properties')
$names = @{ prime_find = 'PrimeFind'; prime_admin = 'PrimeAdmin'; prime_parent = 'PrimeParent' }
$suffix = if ($signed) { '' } else { '-TEST' }
$dist = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Force $dist | Out-Null
$base = '{0}-{1}' -f $names[$App], ($version -replace '\+', '-b')
$outputs = if ($Aab) {
  @(@{ src = 'build\app\outputs\bundle\release\app-release.aab'; name = "$base$suffix.aab" })
} else {
  @(@{ src = 'build\app\outputs\flutter-apk\app-arm64-v8a-release.apk'; name = "$base-arm64$suffix.apk" },
    @{ src = 'build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk'; name = "$base-arm32$suffix.apk" })
}
foreach ($o in $outputs) {
  $out = Join-Path $dist $o.name
  Copy-Item (Join-Path $appDir $o.src) $out -Force
  $hash = (Get-FileHash $out -Algorithm SHA256).Hash
  "$hash  $($o.name)" | Set-Content -Path "$out.sha256" -Encoding ascii
  Write-Host ("Built {0} ({1:N1} MB) sha256 {2}" -f $out, ((Get-Item $out).Length / 1MB), $hash)
}
if (-not $signed) { Write-Warning 'Signed with the debug key: for testing only. Create the release key before handing it out (apps/README.md).' }
