# mpv & mpv-music Dotfiles (CachyOS / Arch Linux)

Backup konfigurasi `mpv` (anime/video upscaling + mode musik hi-res `mpv-music` dengan `cava_osd.lua` v11.0 64-bar, lirik bilingual rata tengah, dan Signal Path otomatis berbasis status hardware ALSA/PipeWire).

## Struktur Repositori

```text
.
├── install.bash            # Script instalasi, wrapper mpv-music, & validasi otomatis
├── .gitignore              # Kecualikan cache shader, watch_later, dan .bak
├── assets/
│   └── mpv-music.png       # Ikon khusus taskbar mpv-music
├── cava/
│   ├── mpv-bars.conf       # Konfigurasi cava (bars = 64)
│   ├── shaders/
│   └── themes/
└── mpv/
    ├── mpv.conf            # Profil video + audio-only-mode (tanpa profile-restore agar aman di XWayland)
    ├── input.conf
    ├── default-cover.png
    ├── fonts/
    ├── script-opts/
    ├── scripts/            # Termasuk cava_osd.lua v11.0
    ├── scripts-music/
    └── shaders/            # Tanpa folder cache/
```

## Dependensi

- `mpv`
- `cava`
- `luajit`
- `ffmpeg`
- `pipewire` / `wireplumber` (opsional, untuk pembacaan sink audio aktual)

## Cara Pasang (Restore di Sistem Baru)

```fish
git clone -b linux https://github.com/USERNAME/mpv-config.git
cd mpv-config
chmod +x install.bash
./install.bash
```

Script otomatis:
1. Memasang paket yang belum ada lewat `pacman`.
2. Mem-backup `~/.config/mpv` dan `~/.config/cava` lama dengan timestamp.
3. Menyalin konfigurasi bersih, menghapus `scripts/*.bak`, dan memastikan `bars = 64` di `mpv-bars.conf`.
4. Memvalidasi sintaks `cava_osd.lua` dengan `luajit -bl`.
5. Memasang wrapper `~/.local/bin/mpv-music` (otomatis memuat `~/Musik` atau file yang dipilih dari Dolphin), ikon, dan `mpv-music.desktop` dengan `StartupWMClass=mpv-music`.

## Catatan KDE Plasma 6.8 (Ikon Terpisah & Anti-Minimize)

- Wrapper `mpv-music` menggunakan `--x11-name=mpv-music --gpu-api=opengl --gpu-context=x11 --force-window=immediate --no-auto-window-resize --geometry=800x920 --autofit-larger=800x920` agar ikon vinyl `mpv-music` terpisah dari ikon `mpv` biasa (workaround regresi `--wayland-app-id` di Plasma 6.8).
- Baris `profile-restore=copy` pada `[audio-only-mode]` di `mpv.conf` dinonaktifkan agar perpindahan lagu (`F12` / `playlist-next`) tidak me-*reset* atau meminimalkan jendela di XWayland.
- Jika masih ingin memastikan pengelompokan taskbar lewat **System Settings → Window Management → Window Rules**:
  - **Cocokkan seluruh kelas jendela:** `Ya`
  - **Kelas jendela (aplikasi):** `Exact match` → `mpv mpv-music`
  - **Nama file desktop:** `Paksa` → `mpv-music`

## Shortcut `mpv-music`

| Shortcut | Fungsi |
| :--- | :--- |
| `F12` | Lagu berikutnya (`playlist-next`) |
| `Alt+i` | Toggle kartu **Signal Path** (status real-time ALSA/DAC) |
| `Alt+l` | Toggle mode fokus (sembunyikan/tampilkan kartu samping) |
| `Alt+,` / `Alt+.` | Geser timing lirik `±0.05s` |
| `Alt+0` | Reset offset lirik |
| `Space` | Play / Pause (menampilkan hint shortcut saat pause) |

## Catatan Sebelum Publikasi ke GitHub

- Cek ulang lisensi font (`Netflix Sans`) jika repositori bersifat **public** (lebih aman jadikan repositori **private** jika ikut meng-upload file `.otf` proprietary).
- `mpv.conf` berisi ID perangkat USB DAC (`TRN TE-C`); aman untuk backup pribadi, atau ganti ke placeholder jika ingin dibagikan umum.
- Pastikan folder `mpv/shaders/cache/`, `mpv/watch_later/`, `mpv/chapters/`, dan `*.bak` tidak ikut di-commit (sudah diatur di `.gitignore`).
