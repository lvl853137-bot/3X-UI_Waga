param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [switch]$Push
)

$ErrorActionPreference = "Stop"
$env:PYTHONUTF8 = "1"
$cleanVer = $Version.TrimStart("v")

$bashExe = @(
    (Get-Command bash -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source),
    "C:\Program Files\Git\bin\bash.exe",
    "C:\Program Files\Git\usr\bin\bash.exe"
) | Where-Object { $_ -and (Test-Path $_) -and ($_ -notmatch "system32") } | Select-Object -First 1
if (-not $bashExe) { throw "Git Bash не найден" }

$verFile = Join-Path (Get-Location).Path "VERSION"
[System.IO.File]::WriteAllText($verFile, "$cleanVer`n", [System.Text.UTF8Encoding]::new($false))

$buildCmd = @(
    'set -e',
    'bash tools/build-waga.sh',
    'read -r h1 _ < <(sha256sum scripts/waga.sh)',
    'bash tools/build-waga.sh',
    'read -r h2 _ < <(sha256sum scripts/waga.sh)',
    '[ "$h1" = "$h2" ] || { echo "build-waga.sh is not idempotent" >&2; exit 1; }',
    'find scripts tools -name "*.sh" -exec bash -n {} +'
) -join "`n"
$buildCmd | & $bashExe -e
if ($LASTEXITCODE -ne 0) { throw "Ошибка воспроизводимой сборки или bash -n" }

$pySums = @(
    'import hashlib',
    'from pathlib import Path',
    'mandatory = ["VERSION", "scripts/waga.sh", "scripts/waga-install.sh", "scripts/waga-sub.py", "tools/backup_crypto.py", "tools/core-compat.sh", "tools/waga_bot.py", "data/domains.json", "data/routing.json"]',
    'lines = [f"{hashlib.sha256(Path(p).read_bytes()).hexdigest()}  {p}" for p in sorted(mandatory)]',
    'Path("SHA256SUMS").write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")'
) -join "`n"
$pySums | python -
if ($LASTEXITCODE -ne 0) { throw "Ошибка генерации SHA256SUMS" }

python -m pytest -v tests/
if ($LASTEXITCODE -ne 0) { throw "Тесты pytest не пройдены" }

$privKey = Join-Path $env:USERPROFILE ".ssh\waga_release_ed25519"
$pubKey  = Join-Path $env:USERPROFILE ".ssh\waga_release_ed25519.pub"
$sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
& icacls $privKey /reset | Out-Null
& icacls $privKey /inheritance:r /grant:r "*${sid}:(F)" | Out-Null

Remove-Item -Force -ErrorAction SilentlyContinue "SHA256SUMS.sig"
& ssh-keygen -Y sign -f $privKey -n waga-release SHA256SUMS
if ($LASTEXITCODE -ne 0) { throw "Ошибка подписи SHA256SUMS" }

$pubLine = ((Get-Content -Raw $pubKey).Trim() -split '\s+')[0..1] -join ' '
$tmpSigners = Join-Path $env:TEMP ("waga_signers_" + [guid]::NewGuid().ToString("N"))
[System.IO.File]::WriteAllText($tmpSigners, "waga-release $pubLine`n", [System.Text.UTF8Encoding]::new($false))
try {
    $env:WAGA_VERIFY_SIGNERS = $tmpSigners -replace '\\', '/'
    $verifyCmd = @(
        'set -e',
        'sha256sum -c SHA256SUMS',
        'ssh-keygen -Y verify -f "$WAGA_VERIFY_SIGNERS" -I waga-release -n waga-release -s SHA256SUMS.sig < SHA256SUMS'
    ) -join "`n"
    $verifyCmd | & $bashExe -e
    if ($LASTEXITCODE -ne 0) { throw "Ошибка верификации SHA256SUMS.sig" }
} finally {
    Remove-Item Env:WAGA_VERIFY_SIGNERS -ErrorAction SilentlyContinue
    Remove-Item -Force -ErrorAction SilentlyContinue $tmpSigners
}

Write-Host "[OK] Релиз v$cleanVer собран, протестирован и подписан." -ForegroundColor Green
if ($Push) {
    git add -A
    git commit -m "release: v$cleanVer"
    git tag -a "v$cleanVer" -m "WAGA v$cleanVer"
    git push origin main
    git push origin "v$cleanVer"
}
