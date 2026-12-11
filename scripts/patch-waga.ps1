$ErrorActionPreference = "Stop"

$repoRoot = if ((Split-Path -Leaf (Get-Location)) -eq "scripts") {
    Split-Path -Parent (Get-Location)
} else {
    (Get-Location).Path
}

$wagaSh    = Join-Path $repoRoot "scripts\waga.sh"
$installSh = Join-Path $repoRoot "waga-install.sh"

if (-not (Test-Path -LiteralPath $wagaSh)) {
    throw "File not found: $wagaSh"
}

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$backupDir = Join-Path $repoRoot "waga-patch-backup-$stamp"
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null

Copy-Item -LiteralPath $wagaSh -Destination (Join-Path $backupDir "waga.sh.bak") -Force
if (Test-Path -LiteralPath $installSh) {
    Copy-Item -LiteralPath $installSh -Destination (Join-Path $backupDir "waga-install.sh.bak") -Force
}
Write-Host "[1/3] Backups saved to $backupDir" -ForegroundColor Cyan

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# 1. Patch scripts/waga.sh
$wagaText = [System.IO.File]::ReadAllText($wagaSh, [System.Text.Encoding]::UTF8)

$brokenPattern = 'echo;\s*echo\s+"\$\{Y\}waga_fix_broken_reality_sni[\r\n]+\s*echo\s+"[^"]*"'
$fixedLine     = 'echo; echo "${Y}Auto-fix is not available for these items; see details above.${N}"; return 1; fi'

if ($wagaText -match $brokenPattern) {
    $wagaText = [System.Text.RegularExpressions.Regex]::Replace($wagaText, $brokenPattern, $fixedLine, 1)
    Write-Host "  [OK] Fixed syntax error in cmd_fix()" -ForegroundColor Green
} else {
    Write-Host "  [WARN] Block waga_fix_broken_reality_sni not found (maybe already patched)" -ForegroundColor Yellow
}

$oldPerms = 'for f in "$XUI_ENV" /etc/waga/waga.env /etc/waga-sub/config.json "$RESULT"; do'
$newPerms = 'for f in "$XUI_ENV" /etc/waga/waga.env /etc/waga/ddns.env /etc/waga-sub/config.json "$RESULT"; do'
if ($wagaText.Contains($oldPerms)) {
    $wagaText = $wagaText.Replace($oldPerms, $newPerms)
    Write-Host "  [OK] Added /etc/waga/ddns.env to fix_action()" -ForegroundColor Green
}

$oldLegacy = 'proxy_pass http://127.0.0.1:10460${SUB_PATH}$1;'
$newLegacy = 'proxy_pass http://127.0.0.1:$(jq -r ".port // 10460" /etc/waga-sub/config.json 2>/dev/null || echo 10460)${SUB_PATH}$1;'
if ($wagaText.Contains($oldLegacy)) {
    $wagaText = $wagaText.Replace($oldLegacy, $newLegacy)
    Write-Host "  [OK] Port in net_sub_legacy() now reads from config.json" -ForegroundColor Green
}

[System.IO.File]::WriteAllText($wagaSh, $wagaText, $utf8NoBom)

# 2. Patch waga-install.sh if present
if (Test-Path -LiteralPath $installSh) {
    $instText = [System.IO.File]::ReadAllText($installSh, [System.Text.Encoding]::UTF8)

    $oldRestore = 'for f in "$XUI_ENV" /etc/waga/waga.env "$RESULT"; do if [[ -f $f ]]; then files+=("$f"); fi; done'
    $newRestore = 'for f in "$XUI_ENV" /etc/waga/waga.env /etc/waga-sub/config.json "$RESULT"; do if [[ -f $f ]]; then files+=("$f"); fi; done'
    if ($instText.Contains($oldRestore)) {
        $instText = $instText.Replace($oldRestore, $newRestore)
        Write-Host "  [OK] Added /etc/waga-sub/config.json to restore_main()" -ForegroundColor Green
    }

    $marker = "`nmain `"`$@`"`n"
    $idx = $instText.IndexOf($marker)
    if ($idx -ge 0) {
        $tail = $instText.Substring($idx + $marker.Length)
        if ($tail.Trim().Length -gt 0) {
            $instText = $instText.Substring(0, $idx + $marker.Length)
            Write-Host "  [OK] Removed unreachable code after main `"$@`" in waga-install.sh" -ForegroundColor Green
        }
    }

    [System.IO.File]::WriteAllText($installSh, $instText, $utf8NoBom)
}

Write-Host "[2/3] Checking quote balance in waga.sh..." -ForegroundColor Cyan
$quotes = ([regex]::Matches($wagaText, '(?<!\\)"')).Count
if (($quotes % 2) -ne 0) {
    Write-Host "  [WARN] Odd number of double quotes ($quotes) - check the end of waga.sh" -ForegroundColor Yellow
} else {
    Write-Host "  [OK] Double quotes balanced ($quotes)" -ForegroundColor Green
}

Write-Host "[3/3] Done. Upload updated files to server and run: bash -n scripts/waga.sh" -ForegroundColor Cyan