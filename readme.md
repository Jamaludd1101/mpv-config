# mpv & mpv-music Dotfiles — Branch `windows`

Konfigurasi `mpv` untuk **Windows 10/11** (GPU hybrid AMD iGPU + NVIDIA, backend `d3d11`, `ao=wasapi`, serta profil `dac-bitperfect` WASAPI Exclusive dan `audio-only-mode`).

## Cara Pasang (PowerShell)

```powershell
git clone -b windows https://github.com/USERNAME/mpv-music-dotfiles.git
cd mpv-music-dotfiles
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

## Perbaikan dari `mpv.conf` Windows Lama

- Menghapus **`audio-exclusive=yes` global** (dipindah hanya ke `[dac-bitperfect]`) agar browser/Discord tetap bersuara saat memakai speaker biasa.
- Menghapus **komentar `#` di akhir baris nilai** yang sebelumnya bisa mematahkan parsing `glsl-shaders-append`.
- Mengganti nama profil **`[default]` → `[safe-mode]`** agar tidak bentrok dengan profil bawaan mpv.
- Menormalkan skala **`contrast` / `saturation` / `gamma`** ke integer mpv (`-100..100`, bukan desimal `0.05` / `1.00`).
- Menambahkan **`[dac-bitperfect]`** (WASAPI Exclusive, `volume=100`, `autosync=0`, `af=""`) dan **`[audio-only-mode]`** (cover bulat `360x360`, latar blur `800x920`, `osd-playing-msg=""`).

## File yang Sebaiknya Tidak Di-upload ke Branch `windows`

Tambahkan di `.gitignore` pada branch `windows`:
- `.log`, `mpv.log`, `mpvHistory.log`
- `shaders/cache/`, `watch_later/`, `watch_later_audio/`

## Catatan `cava_osd.lua` di Windows

Script `cava_osd.lua` v11.0 pada branch `linux` memakai utilitas khusus Linux (`exec cava`, `pkill`, `wpctl`, dan `/proc/asound`), sehingga **tidak berjalan langsung di Windows**. Pada branch `windows`, tetap gunakan `audio_visualizer.lua` bawaan atau profil `[audio-only-mode]` tanpa `cava_osd.lua`.
