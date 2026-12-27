# Installer otomatis backup mpv & mpv-music untuk Windows 10/11 (PowerShell)
$ErrorActionPreference = "Stop"

$RepoDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$MpvTarget = Join-Path $env:APPDATA "mpv"
$Stamp     = Get-Date -Format "yyyyMMdd-HHmmss"

Write-Host "==> [1/4] Memeriksa mpv di sistem..." -ForegroundColor Cyan
$MpvExe = (Get-Command mpv.exe -ErrorAction SilentlyContinue).Source
if (-not $MpvExe) {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host "    mpv belum terpasang. Memasang via winget..."
        winget install --id shinchiro.mpv -e --accept-package-agreements --accept-source-agreements
        $MpvExe = (Get-Command mpv.exe -ErrorAction SilentlyContinue).Source
    } else {
        Write-Warning "mpv.exe dan winget tidak ditemukan. Pasang mpv manual dari https://mpv.io lalu jalankan ulang script ini."
    }
} else {
    Write-Host "    Ditemukan: $MpvExe" -ForegroundColor Green
}

Write-Host "==> [2/4] Backup konfigurasi mpv lama (jika ada)..." -ForegroundColor Cyan
if (Test-Path $MpvTarget) {
    $BackupPath = "${MpvTarget}.bak-${Stamp}"
    Write-Host "    Backup: $MpvTarget -> $BackupPath"
    Move-Item -Path $MpvTarget -Destination $BackupPath
}

Write-Host "==> [3/4] Menyalin konfigurasi mpv Windows..." -ForegroundColor Cyan
$SrcMpv = Join-Path $RepoDir "mpv-config-windows"
if (-not (Test-Path $SrcMpv)) {
    $SrcMpv = Join-Path $RepoDir "mpv"
}
if (-not (Test-Path $SrcMpv)) {
    throw "Folder 'mpv' atau 'mpv-config-windows' tidak ditemukan di $RepoDir"
}

Copy-Item -Path $SrcMpv -Destination $MpvTarget -Recurse -Force

# Bersihkan cache shader & log lama jika ikut tersalin
$CleanDirs = @("shaders\cache", "watch_later", "watch_later_audio")
foreach ($d in $CleanDirs) {
    $p = Join-Path $MpvTarget $d
    if (Test-Path $p) { Remove-Item -Path $p -Recurse -Force }
}
Remove-Item -Path (Join-Path $MpvTarget "*.log") -Force -ErrorAction SilentlyContinue
Remove-Item -Path (Join-Path $MpvTarget ".log") -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path (Join-Path $MpvTarget "watch_later") -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $MpvTarget "watch_later_audio") -Force | Out-Null

# Pastikan mpv.conf memakai versi Windows bersih jika file mpv-windows.conf tersedia di root repo
$WinConf = Join-Path $RepoDir "mpv-windows.conf"
if (Test-Path $WinConf) {
    Copy-Item -Path $WinConf -Destination (Join-Path $MpvTarget "mpv.conf") -Force
    Write-Host "    mpv.conf Windows bersih diterapkan." -ForegroundColor Green
}

Write-Host "==> [4/4] Membuat shortcut Desktop 'mpv-music'..." -ForegroundColor Cyan
if ($MpvExe) {
    $Desktop  = [Environment]::GetFolderPath("Desktop")
    $Shortcut = Join-Path $Desktop "mpv-music.lnk"
    $WshShell = New-Object -ComObject WScript.Shell
    $Lnk      = $WshShell.CreateShortcut($Shortcut)
    $Lnk.TargetPath       = $MpvExe
    $Lnk.Arguments        = "--profile=audio-only-mode"
    $Lnk.WorkingDirectory = Split-Path -Parent $MpvExe
    $IconIco = Join-Path $RepoDir "assets\mpv-music.ico"
    if (Test-Path $IconIco) {
        $Lnk.IconLocation = $IconIco
    }
    $Lnk.Save()
    Write-Host "    Shortcut dibuat: $Shortcut" -ForegroundColor Green
} else {
    Write-Warning "Shortcut dilewati karena mpv.exe belum ada di PATH."
}

Write-Host "`nSelesai! Untuk melihat ID DAC USB (WASAPI Exclusive), jalankan:" -ForegroundColor Yellow
Write-Host "  mpv --audio-device=help"
