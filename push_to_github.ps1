param (
    [string]$CommitMessage = "Update project"
)

$ErrorActionPreference = "Stop"
$RepoUrl = "https://github.com/lvl853137-bot/3X-UI_Waga.git"
$Branch = "main"

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Error "Ошибка: Git не установлен."
    exit 1
}

if (-not (Test-Path ".git")) {
    git init -b $Branch
    git remote add origin $RepoUrl
} else {
    $remotes = git remote
    if ($remotes -contains "origin") {
        git remote set-url origin $RepoUrl
    } else {
        git remote add origin $RepoUrl
    }
    git checkout -B $Branch
}

git add .

git diff --cached --quiet
if ($LASTEXITCODE -eq 0) {
    Write-Host "Нет новых изменений для коммита."
} else {
    git commit -m $CommitMessage
}

git push -u origin $Branch
Write-Host "Готово: изменения отправлены в $RepoUrl (ветка $Branch)."