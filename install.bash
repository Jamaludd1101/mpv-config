#!/usr/bin/env bash
set -euo pipefail

# Installer lengkap untuk backup dotfiles mpv + mpv-music + cava (CachyOS / Arch Linux)
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
BIN_DIR="$HOME/.local/bin"
STAMP="$(date +%Y%m%d-%H%M%S)"

echo "==> [1/6] Memeriksa dependensi paket (Arch/CachyOS)..."
PKGS=(mpv cava luajit ffmpeg)
MISSING=()
for pkg in "${PKGS[@]}"; do
    if ! pacman -Qi "$pkg" >/dev/null 2>&1; then
        MISSING+=("$pkg")
    fi
done

if (( ${#MISSING[@]} > 0 )); then
    echo "    Memasang paket yang belum ada: ${MISSING[*]}"
    sudo pacman -S --needed --noconfirm "${MISSING[@]}"
else
    echo "    Semua paket inti sudah terpasang."
fi

echo "==> [2/6] Backup konfigurasi lama (jika ada)..."
backup_if_exists() {
    local target="$1"
    if [[ -e "$target" || -L "$target" ]]; then
        local bak="${target}.bak-${STAMP}"
        echo "    Backup: $target -> $bak"
        mv "$target" "$bak"
    fi
}

mkdir -p "$CONFIG_DIR" "$DATA_DIR/applications" "$DATA_DIR/icons/hicolor/256x256/apps" "$BIN_DIR"
backup_if_exists "$CONFIG_DIR/mpv"
backup_if_exists "$CONFIG_DIR/cava"

echo "==> [3/6] Menyalin konfigurasi mpv & cava..."
cp -a "$REPO_DIR/mpv" "$CONFIG_DIR/mpv"
cp -a "$REPO_DIR/cava" "$CONFIG_DIR/cava"

# Bersihkan direktori cache/riwayat lokal & file backup script jika ikut tersalin
rm -rf "$CONFIG_DIR/mpv/shaders/cache" \
       "$CONFIG_DIR/mpv/watch_later" \
       "$CONFIG_DIR/mpv/watch_later_audio" \
       "$CONFIG_DIR/mpv/chapters" \
       "$CONFIG_DIR/mpv/scripts/"*.bak
mkdir -p "$CONFIG_DIR/mpv/watch_later" "$CONFIG_DIR/mpv/watch_later_audio"

# Pastikan jumlah bar cava selaras dengan cava_osd.lua v11.0 (64 bar)
if [[ -f "$CONFIG_DIR/cava/mpv-bars.conf" ]]; then
    if grep -qE '^bars\s*=' "$CONFIG_DIR/cava/mpv-bars.conf"; then
        sed -i 's/^bars\s*=.*/bars = 64/' "$CONFIG_DIR/cava/mpv-bars.conf"
    else
        printf '\n[general]\nbars = 64\n' >> "$CONFIG_DIR/cava/mpv-bars.conf"
    fi
fi

echo "==> [4/6] Memvalidasi sintaks LuaJIT..."
if [[ -f "$CONFIG_DIR/mpv/scripts/cava_osd.lua" ]]; then
    luajit -bl "$CONFIG_DIR/mpv/scripts/cava_osd.lua" >/dev/null
    echo "    cava_osd.lua: OK"
fi
if [[ -f "$CONFIG_DIR/mpv/scripts-music/cava_osd.lua" ]]; then
    luajit -bl "$CONFIG_DIR/mpv/scripts-music/cava_osd.lua" >/dev/null
    echo "    scripts-music/cava_osd.lua: OK"
fi

echo "==> [5/6] Memasang wrapper, ikon & launcher desktop mpv-music..."
ICON_SRC="$REPO_DIR/assets/mpv-music.png"
ICON_DST="$DATA_DIR/icons/hicolor/256x256/apps/mpv-music.png"
if [[ -f "$ICON_SRC" ]]; then
    cp -f "$ICON_SRC" "$ICON_DST"
    echo "    Ikon dipasang: $ICON_DST"
else
    echo "    Info: assets/mpv-music.png tidak ditemukan (lewati ikon)."
fi

# Wrapper POSIX agar bekerja konsisten dari menu KDE, Dolphin Open With, maupun terminal.
# Menggunakan XWayland OpenGL + geometry tetap untuk menghindari bug ikon Plasma 6.8 Wayland
# dan mencegah jendela minimize/re-init saat ganti lagu (F12 / playlist-next).
WRAPPER_FILE="$BIN_DIR/mpv-music"
cat > "$WRAPPER_FILE" << 'EOF'
#!/usr/bin/env bash
config_dir="$HOME/.config/mpv-music"
if [[ ! -d "$config_dir" ]]; then
    config_dir="$HOME/.config/mpv"
fi
playlist="/tmp/mpv-music.m3u"

opts=(
    --config-dir="$config_dir"
    --wayland-app-id=mpv-music
    --x11-name=mpv-music
    --gpu-api=opengl
    --gpu-context=x11
    --force-window=immediate
    --no-auto-window-resize
    --geometry=800x920
    --autofit-larger=800x920
    --profile=dac-bitperfect,audio-only-mode
)

if (( $# > 0 )); then
    exec mpv "${opts[@]}" "$@"
fi

find "$HOME/Musik" -type f \( \
    -iname '*.flac' -o -iname '*.mp3' -o -iname '*.m4a' -o \
    -iname '*.opus' -o -iname '*.wav' -o -iname '*.ogg' \
\) | sort > "$playlist"

if [[ ! -s "$playlist" ]]; then
    echo "Playlist kosong: tidak ada file audio di ~/Musik" >&2
    exit 1
fi

exec mpv "${opts[@]}" --playlist="$playlist"
EOF
chmod +x "$WRAPPER_FILE"

DESKTOP_FILE="$DATA_DIR/applications/mpv-music.desktop"
cat > "$DESKTOP_FILE" << EOF
[Desktop Entry]
Type=Application
Name=mpv-music
Comment=High-resolution music player with cava visualizer and synced lyrics
Exec=$WRAPPER_FILE %F
Icon=mpv-music
StartupWMClass=mpv-music
Categories=AudioVideo;Audio;Player;
Terminal=false
NoDisplay=false
EOF

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$DATA_DIR/applications" >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f "$DATA_DIR/icons/hicolor" >/dev/null 2>&1 || true
fi
if command -v kbuildsycoca6 >/dev/null 2>&1; then
    kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
fi

echo "==> [6/6] Selesai!"
echo "    - Wrapper terpasang: $WRAPPER_FILE"
echo "    - Pastikan ~/.local/bin ada di PATH shell kamu."
echo "    - Jika pindah ke PC/DAC lain, cek ulang baris 'audio-device=' pada"
echo "      $CONFIG_DIR/mpv/mpv.conf menggunakan: mpv --audio-device=help"
echo "    - Di KDE Plasma 6.8, bila ikon masih tergabung dengan mpv, buat Window Rule:"
echo "      Kelas jendela (aplikasi): 'mpv mpv-music' (Exact match, Cocokkan seluruh kelas: Ya)"
echo "      Nama file desktop: Paksa -> mpv-music"