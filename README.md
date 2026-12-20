# Tunnel Manager

Script bash tunggal untuk memasang dan mengelola server tunneling pribadi di VPS:
akun **SSH** dan **Xray** (VLESS / VMess / Trojan) lengkap dengan menu pembuatan,
perpanjangan, penguncian, penghapusan akun, cek user login, kuota trafik, dan
notifikasi Telegram.

- Satu file, **tanpa obfuskasi, tanpa lisensi IP, tanpa panggilan ke server pihak ketiga**
  (selain sumber resmi: Let's Encrypt, repositori Xray-core, dan API Telegram bila diaktifkan).
- Seluruh kode bisa dibaca dan diaudit sebelum dijalankan sebagai root.

## Fitur

| Fitur | SSH | Xray |
|---|:---:|:---:|
| Buat akun | ✔ | ✔ |
| Daftar akun | ✔ | ✔ |
| Cek user login (jumlah sesi / IP klien) | ✔ | ✔ |
| Perpanjang akun | ✔ | ✔ |
| Kunci / buka kunci akun | ✔ | ✔ |
| Hapus akun | ✔ | ✔ |
| Batas login bersamaan | ✔ | – |
| Kuota trafik per akun | – | ✔ |
| Hapus otomatis akun kadaluarsa (cron, tiap 5 menit) | ✔ | ✔ |
| Notifikasi Telegram | ✔ | ✔ |
| Dasbor ringkasan di menu utama | ✔ | ✔ |

Layanan yang dipasang:

| Layanan | Port / Path |
|---|---|
| OpenSSH | port sshd (default 22) |
| Dropbear | 109, 143 |
| SSH over WebSocket + TLS | 443, path `/ssh-ws` |
| Xray VLESS WS + TLS | 443, path `/vless` |
| Xray VMess WS + TLS | 443, path `/vmess` |
| Xray Trojan WS + TLS | 443, path `/trojan` |

Nginx menerima koneksi di port 443 (sertifikat Let's Encrypt, diperbarui otomatis)
lalu meneruskan tiap path ke inbound Xray yang hanya mendengarkan di `127.0.0.1`.

## Persyaratan

- VPS dengan **Debian 11/12** atau **Ubuntu 20.04/22.04/24.04**, akses **root**
- Sebuah **domain** dengan A record yang sudah mengarah ke IP VPS
- Port 80 dan 443 terbuka (untuk validasi sertifikat dan layanan)

## Instalasi

Unduh dulu, baca isinya, baru jalankan. Jangan dijalankan lewat pipe
(`curl ... | bash`), karena script menyalin dirinya ke `/usr/local/bin/tunnel`.

```bash
wget -O tunnel.sh https://raw.githubusercontent.com/F-ais/tunnel-manager/main/tunnel.sh
less tunnel.sh              # periksa isinya
bash tunnel.sh install      # akan menanyakan domain dan email
```

Setelah selesai, buka menu dengan perintah:

```bash
tunnel
```

### Upgrade dari versi 1

```bash
wget -O tunnel.sh https://raw.githubusercontent.com/F-ais/tunnel-manager/main/tunnel.sh
bash tunnel.sh upgrade
```

Akun lama tetap berfungsi; kuota akun lama otomatis menjadi tanpa batas.

## Penggunaan

```
tunnel            # menu interaktif (dengan dasbor ringkasan di bagian atas)
tunnel info       # tampilkan dasbor saja, lalu keluar
tunnel cron       # dipanggil otomatis oleh cron (tidak perlu dijalankan manual)
```

Dasbor di menu utama menampilkan:

- **Bar penggunaan** CPU, RAM, dan Disk (hijau di bawah 70%, kuning di bawah 90%, merah di atasnya)
- OS, domain, IP, uptime, dan sisa masa berlaku sertifikat TLS
- Status layanan (hijau = aktif, merah = mati)
- **Tabel akun** SSH dan Xray: total, aktif, terkunci, kuota habis, dan jumlah yang sedang online
- **Bagian peringatan** yang hanya muncul saat perlu: sertifikat TLS hampir habis, layanan mati,
  akun yang kadaluarsa dalam 3 hari, serta kuota Xray yang terpakai 90% atau sudah habis

Tampilan menyesuaikan lebar terminal: ringkas (42 kolom) untuk HP portrait, dan lebih lebar
untuk layar landscape atau PC (64 kolom ke atas).

### Telegram

Menu **4) Notifikasi Telegram**: buat bot lewat `@BotFather`, kirim satu pesan ke bot
tersebut, lalu masukkan token dan chat ID. Notifikasi dikirim saat akun dibuat,
diperpanjang, dikunci, dihapus, kadaluarsa, kuota habis, batas login terlampaui,
serta pengingat satu hari sebelum akun kadaluarsa.

### Restart layanan dan backup

Menu **5) Restart layanan** me-restart Xray, Nginx, Dropbear, atau me-reload SSH
(sesi SSH yang berjalan tetap hidup). Konfigurasi Nginx dan sshd diuji dulu sebelum dipakai.

Menu **6) Backup/Restore**:

- **Backup** membuat `/root/tunnel-backup-<waktu>.tgz` (izin `600`) berisi daftar akun SSH
  dan Xray beserta hash password akun SSH. Berkas ini berisi data sensitif; simpan dengan aman.
- **Restore** mengganti semua akun saat ini dengan isi backup, membuat ulang user SSH dengan
  password lamanya, dan membangun ulang klien Xray dari database. Sebelum menimpa, script
  otomatis membuat `tunnel-prerestore-<waktu>.tgz` sebagai cadangan kondisi saat ini.
- Untuk pindah ke VPS baru: jalankan `bash tunnel.sh install` dulu, baru restore.

Di menu akun, pilih akun cukup dengan **nomor** dari daftar atau dengan username.

### Contoh sambungan klien

- **Xray**: salin link `vless://`, `vmess://`, atau `trojan://` yang ditampilkan saat akun
  dibuat ke aplikasi klien (v2rayNG, Nekoray, v2rayN, dan sejenisnya).
- **SSH biasa**: `ssh user@DOMAIN -p 22` (atau port Dropbear 109 / 143).
- **SSH over WebSocket dari PC**:
  ```bash
  ssh -o ProxyCommand="websocat --binary wss://DOMAIN/ssh-ws" user@DOMAIN
  ```

## Cara kerja singkat

- Akun SSH adalah user Linux tanpa shell (`/usr/sbin/nologin`) dengan tanggal kadaluarsa
  (`chage -E`). Akun dikunci dengan `usermod -L` dan sesinya langsung diputus.
- Akun Xray disimpan di `/etc/tunnel/xray.db` dan ditulis ke `config.json` Xray
  lewat `jq`. Setiap perubahan divalidasi dengan `xray run -test` sebelum dipakai.
- Kuota dihitung dari Stats API Xray (hanya `127.0.0.1`) dan diakumulasikan ke database
  setiap 5 menit serta sebelum setiap restart Xray.
- Cek login Xray membaca `/var/log/xray/access.log`. IP klien asli didapat karena Nginx
  meneruskan `X-Forwarded-For` dan Xray membacanya.

## Keterbatasan yang perlu diketahui

- Setiap perubahan akun Xray me-restart layanan Xray, sehingga koneksi Xray yang sedang
  berjalan terputus sebentar.
- Pemakaian kuota bisa terlambat hingga 5 menit dari kondisi sebenarnya.
- Jika cek login Xray hanya menampilkan `127.0.0.1`, versi Xray-core Anda belum membaca
  `X-Forwarded-For`; perbarui Xray-core.
- Sesi SSH lewat WebSocket tampil sebagai `127.0.0.1(ws)` dan tidak terlihat oleh fail2ban.
- Dropbear tidak memeriksa tanggal kadaluarsa; akun kadaluarsa dihapus oleh cron dalam
  maksimal 5 menit.
- Belum diuji di semua kombinasi distro dan versi. Laporkan masalah lewat Issues
  beserta output errornya.

## Keamanan

- Berkas data di VPS (`/etc/tunnel/*`, `/usr/local/etc/xray/config.json`, log) berisi
  password, UUID, dan token bot. **Jangan di-commit atau dibagikan.**
- `/etc/tunnel/tunnel.conf` dibuat dengan izin `600`.
- Amankan VPS Anda: gunakan firewall, perbarui paket secara berkala, dan pertimbangkan
  login SSH admin dengan kunci publik.

## Penafian

Script ini adalah alat untuk mengelola server VPN/proxy pribadi Anda sendiri, misalnya untuk
mengamankan koneksi di jaringan publik atau berbagi akses dengan keluarga dan tim. Proyek ini
**tidak menyediakan dan tidak mendukung** konfigurasi untuk mengakali tagihan atau kuota
operator seluler. Anda bertanggung jawab atas penggunaan server Anda serta kepatuhan terhadap
hukum dan ketentuan layanan penyedia VPS maupun operator jaringan.

## Lisensi

[GNU General Public License v3.0 atau lebih baru](LICENSE). Anda bebas memakai, mempelajari,
mengubah, dan membagikannya; karya turunan wajib tetap berlisensi GPL dengan kode sumber
yang terbuka.
