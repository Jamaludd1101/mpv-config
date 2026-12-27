# mpv & mpv-music Dotfiles (CachyOS / Arch Linux)

Backup konfigurasi `mpv` (anime/video upscaling + mode musik hi-res `mpv-music` dengan `cava_osd.lua` v11.0 64-bar, lirik bilingual rata tengah, dan Signal Path otomatis berbasis status hardware ALSA/PipeWire).

## Struktur Repositori

```text
.
├── install.sh              # Script instalasi & validasi otomatis
├── .gitignore              # Kecualikan cache shader, watch_later, dan .bak
├── assets/
│   └── mpv-music.png       # Ikon khusus taskbar mpv-music (256x256 atau 1024x1024)
├── cava/
│   ├── mpv-bars.conf       # Konfigurasi cava (bars = 64)
│   ├── shaders/
│   └── themes/
└── mpv/
    ├── mpv.conf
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
git clone https://github.com/USERNAME/mpv-music-dotfiles.git
cd mpv-music-dotfiles
chmod +x install.sh
./install.sh
```

Script otomatis:
1. Memasang paket yang belum ada lewat `pacman`.
2. Mem-backup `~/.config/mpv` dan `~/.config/cava` lama dengan timestamp.
3. Menyalin konfigurasi bersih dan memastikan `bars = 64` di `mpv-bars.conf`.
4. Memvalidasi sintaks `cava_osd.lua` dengan `luajit -bl`.
5. Memasang ikon dan launcher desktop `mpv-music.desktop` (`--wayland-app-id=mpv-music`).

## Shortcut `mpv-music`

| Shortcut | Fungsi |
| :--- | :--- |
| `Alt+i` | Toggle kartu **Signal Path** (status real-time ALSA/DAC) |
| `Alt+l` | Toggle mode fokus (sembunyikan/tampilkan kartu samping) |
| `Alt+,` / `Alt+.` | Geser timing lirik `±0.05s` |
| `Alt+0` | Reset offset lirik |
| `Space` | Play / Pause (menampilkan hint shortcut saat pause) |

## Catatan Sebelum Publikasi ke GitHub

- Cek ulang lisensi font (`Netflix Sans`) jika repositori bersifat **public** (lebih aman jadikan repositori **private** jika ikut meng-upload file `.otf` proprietary).
- `mpv.conf` berisi ID perangkat USB DAC (`TRN TE-C`); aman untuk backup pribadi, atau ganti ke placeholder jika ingin dibagikan umum.
- Pastikan folder `mpv/shaders/cache/`, `mpv/watch_later/`, `mpv/chapters/`, dan `*.bak` tidak ikut di-commit (sudah diatur di `.gitignore`).
