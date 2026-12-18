# Windows PowerShell 5.1+; ASCII source to avoid encoding problems.
# Run from the extracted web project folder. Creates .env only once.
param([ValidateSet('contour','contour_pr9_check')][string]$Database='contour', [switch]$UseExistingPasswords)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
if (Test-Path '.env') { throw '.env already exists. Keep it; setup must not rotate credentials silently.' }
$container = 'contour-db'
$network = 'contour-web-net'
$running = docker inspect -f '{{.State.Running}}' $container 2>$null
if ($LASTEXITCODE -ne 0 -or $running -ne 'true') { throw 'Start the existing PostgreSQL container contour-db first. Run docker ps to verify its name.' }
$roles = @('AUTH','MANAGER','ACCOUNTANT','GUIDE','ADMIN','SYSTEM')
$check = docker exec $container psql -X -U postgres -d $Database -v ON_ERROR_STOP=1 -Atc "SELECT count(*) FROM pg_roles WHERE rolname IN ('contour_login_auth','contour_login_manager','contour_login_accountant','contour_login_guide','contour_login_admin','contour_login_system');"
if ($LASTEXITCODE -ne 0 -or $check -ne '6') { throw 'PR9 LOGIN roles are missing. Install the tested PR9 scripts first.' }
$check = docker exec $container psql -X -U postgres -d $Database -v ON_ERROR_STOP=1 -Atc "SELECT to_regclass('contour_security.sessions') IS NOT NULL AND to_regprocedure('public.issue_session(integer,text)') IS NOT NULL;"
if ($LASTEXITCODE -ne 0 -or $check -ne 't') { throw 'PR9 security schema is missing in the selected database.' }
if (-not $UseExistingPasswords) {
  Write-Host 'This sets NEW passwords for six technical LOGIN roles, globally in the PostgreSQL instance.'
  Write-Host 'It does NOT change employee passwords, tables, bookings, or business rules.'
  if ((Read-Host 'Type YES to continue') -cne 'YES') { throw 'Cancelled.' }
}
function New-Secret {
  $b=New-Object byte[] 32
  $rng=[Security.Cryptography.RandomNumberGenerator]::Create()
  try { $rng.GetBytes($b) } finally { $rng.Dispose() }
  return [BitConverter]::ToString($b).Replace('-','').ToLowerInvariant()
}
$lines=@("DB_NAME=$Database",'DB_HOST=localhost','DB_PORT=5433',('SECRET_KEY='+(New-Secret)), 'COOKIE_SECURE=0','WORKER_INTERVAL=60')
$sql=@('BEGIN;','SET LOCAL password_encryption = ''scram-sha-256'';')
foreach($role in $roles) {
  if ($UseExistingPasswords) {
    $secure = Read-Host "Existing DB password for contour_login_$($role.ToLower())" -AsSecureString
    $ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { $password=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    # Use hex passwords only for simple, unambiguous dotenv storage.
    if ($password -notmatch '^[A-Za-z0-9_-]+$') { throw 'For existing passwords use letters, digits, underscore or hyphen only. Otherwise use manual .env configuration.' }
  } else {
    $password=New-Secret
    $sql += "ALTER ROLE contour_login_$($role.ToLower()) PASSWORD '$password';"
  }
  if (-not $password) { throw 'Empty password is not permitted.' }
  $lines += "DB_PASSWORD_$role=$password"
}
$sql += 'COMMIT;'
if (-not $UseExistingPasswords) {
  # Send passwords via STDIN, not CLI arguments or a SQL file. psql never echoes them on success.
  ($sql -join "`n") | docker exec -i $container psql -X -q -U postgres -d $Database -v ON_ERROR_STOP=1
  if ($LASTEXITCODE -ne 0) { throw 'Role password configuration failed. Check PostgreSQL.' }
}
[IO.File]::WriteAllLines((Join-Path $PSScriptRoot '.env'), [string[]]$lines, (New-Object Text.UTF8Encoding($false)))
# Restrict .env to current Windows user and SYSTEM where possible.
try {
  $identity=[System.Security.Principal.WindowsIdentity]::GetCurrent().Name
  & icacls (Join-Path $PSScriptRoot '.env') /inheritance:r /grant:r "${identity}:(F)" "*S-1-5-18:(F)" | Out-Null
} catch { Write-Warning 'Check file permissions for .env manually.' }
$null = docker network ls --filter "name=^${network}$" --format '{{.Name}}'
$networks = @(docker network ls --format '{{.Name}}')
if ($networks -notcontains $network) { docker network create $network | Out-Null; if ($LASTEXITCODE -ne 0) { throw 'Cannot create Docker network.' } }
$attached = docker inspect -f '{{json .NetworkSettings.Networks}}' $container | ConvertFrom-Json
if (-not ($attached.PSObject.Properties.Name -contains $network)) {
  docker network connect $network $container
  if ($LASTEXITCODE -ne 0) { throw 'Cannot attach PostgreSQL to Docker network. .env was saved; retry network connect manually.' }
}
Write-Host '.env created; existing PostgreSQL attached to contour-web-net.'
Write-Host 'Next: docker compose -f compose.web.yaml up -d --build web'
