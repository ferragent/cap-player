# Creates the Google Play upload key for Cap (run once, in PowerShell):
#   powershell -ExecutionPolicy Bypass -File android\create-upload-key.ps1
# If the key already exists, it only asks for its password, checks it, and
# writes android\key.properties (what the release build reads).
# Keep the .jks file and password safe and backed up (e.g. a password manager).
# If you lose them you need Google Play support to reset the upload key.
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:USERPROFILE '.cap-keys'
New-Item -ItemType Directory -Force $dir | Out-Null
$jks = Join-Path $dir 'cap-upload.jks'

$keytool = if ($env:JAVA_HOME) { Join-Path $env:JAVA_HOME 'bin\keytool.exe' } else { '' }
if (-not $keytool -or -not (Test-Path $keytool)) {
  $as = 'C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe'
  if (Test-Path $as) { $keytool = $as } else { $keytool = 'keytool' }
}

function Read-Password([string]$prompt) {
  $sec = Read-Host $prompt -AsSecureString
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
  try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
  finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

# keytool prints notices on stderr even when it succeeds; Windows PowerShell
# would treat that as a fatal error under 'Stop', so run it under 'Continue'
# and judge only by its exit code.
function Invoke-Keytool {
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try { $out = & $keytool @args 2>&1 | ForEach-Object { "$_" } }
  finally { $ErrorActionPreference = $old }
  return @{ Code = $LASTEXITCODE; Output = ($out -join "`n") }
}

if (Test-Path $jks) {
  Write-Host "Using your existing key: $jks"
  $pw = Read-Password 'Enter the key password you chose'
  $r = Invoke-Keytool -list -keystore $jks -storepass $pw -alias upload
  if ($r.Code -ne 0) {
    Write-Host 'That password does not open the key.' -ForegroundColor Red
    Write-Host ($r.Output -replace [regex]::Escape($pw), '***')
    exit 1
  }
} else {
  $pw = Read-Password 'Choose a strong key password (min 8 chars)'
  if ($pw.Length -lt 8) { Write-Host 'Password must be at least 8 characters.' -ForegroundColor Red; exit 1 }
  $pw2 = Read-Password 'Type it again'
  if ($pw -ne $pw2) { Write-Host 'The passwords do not match.' -ForegroundColor Red; exit 1 }
  $r = Invoke-Keytool -genkeypair -keystore $jks -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 `
    -alias upload -storepass $pw -keypass $pw -dname 'CN=Cap, O=Cap, C=IN'
  if ($r.Code -ne 0) { Write-Host 'keytool failed:' -ForegroundColor Red; Write-Host $r.Output; exit 1 }
}

$props = Join-Path $PSScriptRoot 'key.properties'
$store = $jks.Replace([char]92, [char]47)   # backslashes -> forward slashes for Gradle
@(
  "storePassword=$pw"
  "keyPassword=$pw"
  'keyAlias=upload'
  "storeFile=$store"
) | Set-Content -Encoding ascii $props
Write-Host ''
Write-Host "Done. Key:      $jks" -ForegroundColor Green
Write-Host "      Settings: $props (do not share or commit)" -ForegroundColor Green
