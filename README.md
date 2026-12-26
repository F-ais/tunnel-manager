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
| Info akun (tampilkan ulang detail / link) | ✔ | ✔ |
| Reset kredensial (password baru / UUID baru) | ✔ | ✔ |
| Akun trial (1 jam / 3 jam / 1 hari, hapus otomatis) | ✔ | ✔ |
| Trafik per akun (hari ini, 7 hari, riwayat harian) | – | ✔ |
| Blokir torrent | – | ✔ |
| Batas login bersamaan | ✔ | – |
| Kuota trafik per akun | – | ✔ |
| Hapus otomatis akun kadaluarsa (cron, tiap 5 menit) | ✔ | ✔ |
| Notifikasi Telegram | ✔ | ✔ |
| Backup & restore (opsional terenkripsi, bisa dikirim ke Telegram) | ✔ | ✔ |
| Menu Settings: restart, perpanjang TLS, ganti domain, sinkron Xray | ✔ | ✔ |
| Ganti port Dropbear + proteksi brute-force Dropbear (fail2ban) | ✔ | – |
| Dasbor ringkasan di menu utama | ✔ | ✔ |
| Dasbor otomatis saat login root | ✔ | ✔ |
| Ringkasan trafik harian (hari ini & kemarin) | – | ✔ |

Layanan yang dipasang:

| Layanan | Port / Path |
|---|---|
| OpenSSH | port sshd (default 22) |
| Dropbear | 109, 143 |
| SSH over WebSocket | 443 (TLS) atau 80, path bebas |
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

### Install tanpa pertanyaan (non-interaktif)

Domain dan email bisa langsung ditulis di perintah, tanpa ditanya satu per satu:

```bash
bash tunnel.sh install domainanda.com emailanda@contoh.com
```

Bentuk lain yang setara:

```bash
bash tunnel.sh install --domain domainanda.com --email emailanda@contoh.com
TUNNEL_DOMAIN=domainanda.com TUNNEL_EMAIL=emailanda@contoh.com bash tunnel.sh install
```

Tambahkan `--yes` (atau `-y`) untuk tetap melanjutkan walau DNS domain belum mengarah ke IP VPS; tanpa opsi ini script
akan bertanya dulu. Domain dan email divalidasi formatnya sebelum pemasangan dimulai. **Jangan menulis domain atau
email pribadi di dalam `tunnel.sh` di repositori publik**; cukup tulis di perintah seperti di atas.

### Upgrade dari versi 1

```bash
wget -O tunnel.sh https://raw.githubusercontent.com/F-ais/tunnel-manager/main/tunnel.sh
bash tunnel.sh upgrade
```

Akun lama tetap berfungsi; kuota akun lama otomatis menjadi tanpa batas.

Sebelum mengubah apa pun, `upgrade` menyimpan cadangan `pre-upgrade-*.tar.gz` (tidak terenkripsi, hanya bisa
dibaca root) di `/root/tunnel-backup/`. Lima cadangan terbaru disimpan.

## Penggunaan

```
tunnel            # menu interaktif (dengan dasbor ringkasan di bagian atas)
tunnel info       # tampilkan dasbor saja, lalu keluar
tunnel fix        # periksa & perbaiki Xray yang mati (izin log/config, validasi, restart)
tunnel motd on|off  # aktifkan / matikan dasbor otomatis saat login root
tunnel cron       # dipanggil otomatis oleh cron (tidak perlu dijalankan manual)
```

Dasbor di menu utama menampilkan:

- **System Info:** nama usaha, RAM, CPU, disk, IP, sisa sertifikat TLS, OS, uptime, ISP, domain,
  serta trafik server hari ini dan bulan ini (vnStat)
- **Service Status:** ON/OFF tiap layanan
- **Account List:** jumlah akun SSH dan Xray, yang online, dan yang habis dalam 3 hari (tanpa trial)
- **Warning** (hanya saat perlu): sertifikat TLS hampir habis, disk hampir penuh, backup belum ada / lebih dari 7 hari / otomatis macet,
  watchdog mati, atau server perlu reboot

Nama ISP diambil dari `ipinfo.io` dan disimpan 7 hari. Menu **7) Reboot Server** meminta ketikan `REBOOT`.

### Dasbor otomatis saat login

Setelah instalasi, dasbor langsung tampil setiap kali Anda login sebagai root lewat SSH
(hanya sesi interaktif; `scp`/`sftp` dan akun tunnel tidak terpengaruh). Untuk mematikannya,
gunakan menu **6) Settings > Login Dash** atau perintah `tunnel motd off`. Skrip pemicunya ada di
`/etc/profile.d/tunnel-motd.sh`.

Tampilan menyesuaikan lebar terminal: ringkas (42 kolom) untuk HP portrait, dan lebih lebar
untuk layar landscape atau PC (64 kolom ke atas).

### Telegram

Menu **3) Telegram**: buat bot lewat `@BotFather`, kirim satu pesan ke bot
tersebut, lalu masukkan token dan chat ID. Notifikasi dikirim saat akun dibuat,
diperpanjang, dikunci, dihapus, kadaluarsa, kuota habis, batas login terlampaui,
serta pengingat satu hari sebelum akun kadaluarsa.

Menu **3) Telegram > 6** mengisi kontak pelanggan yang tampil di kartu akun dan pesan pengingat.

### Bot admin

Aktifkan lewat menu **3) Telegram > 5** atau `tunnel bot on`. Bot hanya menjawab chat pribadi dengan Chat ID yang
tersimpan. Kirim `/menu` untuk memunculkan keyboard menu di bawah layar, atau ketik perintah: `/ssh`, `/vmess`, `/vless`, `/trojan`, `/trial`, `/cek`, `/perpanjang`, `/status`, `/akun`, `/habis`, `/online`, `/trafik`, `/kunci`, `/buka`, `/hapus`, `/reset`,
`/limit`, `/kuota`, `/restart`, `/backup` (`/help` untuk contoh). Hapus, kunci, reset, dan restart meminta konfirmasi.
`/backup` memakai passphrase backup otomatis yang tersimpan di server. Reboot sengaja tidak disediakan.

- Aktifkan verifikasi dua langkah di Telegram: siapa pun yang menguasai akun itu bisa membuat dan menghapus akun di server.
- Password akun tersimpan di riwayat chat.
- Satu token bot hanya untuk satu VPS; dua server dengan token yang sama akan saling berebut pesan.

### Contoh sambungan klien

- **Xray**: salin link `vless://`, `vmess://`, atau `trojan://` yang ditampilkan saat akun
  dibuat ke aplikasi klien (v2rayNG, Nekoray, v2rayN, dan sejenisnya).
- **SSH biasa**: `ssh user@DOMAIN -p 22` (atau port Dropbear 109 / 143).
- **SSH over WebSocket** (HTTP Custom dan sejenisnya): host `DOMAIN`, port 443 (SSL, SNI `DOMAIN`) atau 80, payload:
  `GET / HTTP/1.1[crlf]Host: DOMAIN[crlf]Upgrade: websocket[crlf][crlf]`

Semua akun Xray juga bisa dipakai di port **80** (WebSocket tanpa TLS); linknya tampil di info akun.
**VLESS dan Trojan di port 80 tidak terenkripsi**, jadi utamakan port 443.

### Info akun

Menu **6) Info** di bagian SSH dan Xray menampilkan ulang detail akun. Untuk Xray, link
`vless://` / `vmess://` / `trojan://` ikut ditampilkan. Untuk SSH, password **tidak disimpan**
sehingga tidak bisa ditampilkan; menu ini menawarkan pembuatan password baru (akun yang sedang
dikunci tetap terkunci).

### Reset kredensial

Menu **11) Reset Credential** (Xray: **12**) dipakai saat link atau password akun bocor:

- **Xray:** UUID/password diganti dalam satu langkah; link lama langsung berhenti berfungsi dan link baru ditampilkan.
- **SSH:** password diganti dan sesi login akun yang sedang berjalan diputus. Akun yang terkunci tetap terkunci.

### Masa tenggang

Akun yang habis dinonaktifkan selama 3 hari sebelum dihapus. Diperpanjang dalam masa itu, password, UUID, dan
link tetap sama. Ubah dengan `tunnel tenggang 0-30` (0 = langsung dihapus).

### Akun trial

Menu **7) Trial** membuat akun percobaan hanya dengan memilih durasi (1 jam, 3 jam, atau 1 hari); nama
dibuat otomatis (`trial1234`). Akun SSH trial dibatasi 1 login, akun Xray trial berkuota 1 GB
(ubah lewat variabel `TRIAL_QUOTA_GB` di bagian atas script). Cron menghapusnya begitu waktunya habis
(keterlambatan maksimal 5 menit), dan di daftar akun ia ditandai `*`. Jika akun trial **diperpanjang**,
ia menjadi akun biasa dan tidak dihapus otomatis.

### Trafik per akun (Xray)

Menu **8) Traffic** menampilkan tabel pemakaian per akun (hari ini, 7 hari terakhir, total) diurutkan dari
yang terbesar, lalu riwayat 7 hari satu akun dalam bentuk bar. Data harian disimpan 14 hari di
`/etc/tunnel/usage.db` dan ikut dibackup.

### Blokir torrent (Xray)

Menu **Settings > Anti-Torrent** mengaktifkan sniffing pada inbound Xray dan aturan routing yang memblokir
protokol BitTorrent, supaya server tidak bermasalah dengan penyedia VPS karena keluhan abuse.
Aktif secara default pada instalasi baru dan upgrade (bisa dimatikan). Pemblokiran bersifat
*best effort*: torrent yang terenkripsi penuh atau lewat port acak kadang lolos deteksi, dan **akun SSH tidak
terpengaruh**.

### Menu 6) Settings

| Menu | Fungsi |
|---|---|
| Status | Ringkasan layanan, port, dan sisa masa sertifikat |
| Restart All / Restart One | Memuat ulang layanan. OpenSSH hanya di-reload agar sesi login tidak terputus; pemakaian Xray disimpan dulu sebelum restart |
| Renew TLS | Menjalankan `certbot renew`; ada opsi paksa perpanjang (perhatikan batas 5x/minggu Let's Encrypt) |
| Change Domain | Menambah domain baru ke Nginx, mengambil sertifikat, lalu berpindah. Bila gagal, konfigurasi lama dikembalikan otomatis |
| Sync Xray | Menulis ulang daftar klien di config Xray sesuai database (berguna untuk memperbaiki ketidaksesuaian) |
| Dropbear Port | Mengganti kedua port Dropbear (bawaan 109 dan 143): memeriksa bentrok dengan layanan lain atau proses yang sedang berjalan, memperbarui `ufw` dan fail2ban, dan memulihkan port lama otomatis bila Dropbear gagal start. Pilihan tersimpan sehingga tidak kembali ke bawaan saat `upgrade` |
| Fix Xray | Memperbaiki izin log/config untuk user layanan, memvalidasi konfigurasi, me-restart, dan menampilkan log bila Xray masih mati (juga: `tunnel fix`) |

Setelah mengganti domain, UUID/password akun tetap sama tetapi **link harus dibagikan ulang**.

### Backup & restore

Menu **4) Backup & Restore** menyimpan ke `/root/tunnel-backup/` (10 backup terbaru dipertahankan):
database akun SSH dan Xray, hash password akun SSH, riwayat trafik, dan pengaturan Telegram.

- **Buat backup**: isi passphrase untuk enkripsi AES-256 (sangat disarankan). Pengiriman ke Telegram
  hanya ditawarkan untuk backup yang terenkripsi. Unduh lewat `scp root@DOMAIN:/root/tunnel-backup/FILE .`
- **Restore** (misalnya di VPS baru): pasang dulu dengan `bash tunnel.sh install`, unggah file backup
  ke VPS, lalu pilih *Restore*. Password SSH dipulihkan dari hash-nya, klien Xray ditulis ulang dari
  database. Sebelum menimpa, script otomatis membuat cadangan kondisi saat ini (`pre-restore-*`).
- Restore **tidak menimpa domain** VPS tujuan, dan akun SSH yang namanya bentrok dengan user sistem
  non-tunnel akan dilewati. Sertifikat TLS tidak ikut dibackup; sertifikat baru dibuat saat `install`.

### Watchdog, backup otomatis, uninstall

- `tunnel watchdog on|off` (atau menu Settings > `6`). Matikan dulu bila ingin menghentikan layanan dengan sengaja.
- Backup otomatis: menu Backup & Restore > 4. Passphrase disimpan di `/etc/tunnel/backup.pass` (hanya root).
- `tunnel uninstall`: melepas Tunnel Manager. Paket, Nginx, OpenSSH, fail2ban, dan folder backup dipertahankan.

## Cara kerja singkat

- Akun SSH adalah user Linux tanpa shell (`/usr/sbin/nologin`) dengan tanggal kadaluarsa
  (`chage -E`). Akun dikunci dengan `usermod -L` dan sesinya langsung diputus.
- Akun Xray disimpan di `/etc/tunnel/xray.db` dan ditulis ke `config.json` Xray
  lewat `jq`. Setiap perubahan divalidasi dengan `xray run -test` sebelum dipakai.
- Kuota dihitung dari Stats API Xray (hanya `127.0.0.1`) dan diakumulasikan ke database
  setiap 5 menit serta sebelum setiap restart Xray.
- Cek login Xray membaca `/var/log/xray/access.log`. IP klien asli didapat karena Nginx
  meneruskan `X-Forwarded-For` (menimpa header kiriman klien, jadi tidak bisa dipalsukan) dan Xray
  memercayainya lewat `sockopt.trustedXForwardedFor` pada setiap inbound WebSocket.

## Keterbatasan yang perlu diketahui

- Akun trial dihapus oleh cron per 5 menit, bukan tepat di detik habisnya.
- Ringkasan trafik hanya mencakup **Xray** (bukan SSH) dan diperbarui tiap 5 menit oleh cron,
  sehingga angka "hari ini" bisa tertinggal hingga 5 menit. Pergantian hari mengikuti zona waktu server.
- Setiap perubahan akun Xray me-restart layanan Xray, sehingga koneksi Xray yang sedang
  berjalan terputus sebentar.
- Pemakaian kuota bisa terlambat hingga 5 menit dari kondisi sebenarnya.
- Jika cek login Xray hanya menampilkan `127.0.0.1`, konfigurasi Xray Anda belum memuat
  `trustedXForwardedFor` (instalasi lama); jalankan `bash tunnel.sh upgrade`. Koneksi baru akan menampilkan IP asli.
- Xray-core 26.x menampilkan peringatan bahwa Trojan tanpa *flow* dan transport WebSocket "deprecated" dan
  "might be removed". Keduanya masih berfungsi, tetapi bila suatu rilis menghapusnya, protokol terkait perlu diganti.
- Sesi SSH lewat WebSocket tampil sebagai `127.0.0.1(ws)` dan tidak terlihat oleh fail2ban.
- Dropbear tidak memeriksa tanggal kadaluarsa; akun kadaluarsa dihapus oleh cron dalam
  maksimal 5 menit.
- Belum diuji di semua kombinasi distro dan versi. Laporkan masalah lewat Issues
  beserta output errornya.

## Keamanan

- **Dropbear dilindungi fail2ban.** Script memasang jail `tunnel-dropbear` (8 kegagalan dalam 10 menit = blokir 1 jam)
  dengan filter khusus. Filter bawaan fail2ban untuk Dropbear melewatkan serangan lewat user yang tidak ada, karena Dropbear
  terbaru tidak mencatat IP pada baris itu; filter khusus menghitung baris `Exit before auth from <IP>` sebagai gantinya.

- Berkas data di VPS (`/etc/tunnel/*`, `/usr/local/etc/xray/config.json`, log) berisi
  password, UUID, dan token bot. **Jangan di-commit atau dibagikan.**
- `/etc/tunnel/tunnel.conf` dibuat dengan izin `600`.
- File backup berisi hash password dan UUID. Gunakan passphrase, simpan di tempat aman, dan jangan di-commit.
- Amankan VPS Anda: gunakan firewall, perbarui paket secara berkala, dan pertimbangkan
  login SSH admin dengan kunci publik.

## Pengujian

Repositori menyertakan paket uji otomatis di folder `tests/`. Semua perintah sistem (`useradd`, `systemctl`,
`certbot`, `nginx`, dan sebagainya) di-*mock*, sehingga uji **tidak mengubah sistem Anda**.

```bash
bash tests/run.sh          # jalankan semuanya (sintaks, shellcheck bila ada, lalu semua test_*.sh)
bash tests/test_backup.sh  # atau satu berkas saja
```

GitHub Actions (`.github/workflows/test.yml`) menjalankan paket yang sama di setiap push dan pull request.

Kebutuhan: `bash` 4+, `jq`, `openssl`, `tar`; sebaiknya dijalankan sebagai root (atau `/var/lock` dapat ditulis).

**Uji dengan Xray asli.** Berkas `tests/test_realxray.sh` memvalidasi konfigurasi buatan script memakai Xray
sungguhan, menjalankan server+klien lokal, dan memeriksa lalu lintas VLESS+WS, statistik kuota, IP asli klien,
serta jalur SSH-WS. Berkas ini otomatis dilewati bila Xray tidak ada. Untuk menjalankannya:

```bash
# unduh Xray-core (contoh Linux 64-bit), lalu:
XRAY_BIN=/jalur/ke/xray bash tests/test_realxray.sh
```

Uji dengan perintah tiruan saja tidak cukup: Xray asli menolak berkas konfigurasi tanpa ekstensi `.json`
dan memblokir tujuan loopback secara bawaan, hal-hal yang tidak terlihat bila Xray ditiru.

**Uji Dropbear + fail2ban dengan log asli.** `tests/test_realdropbear.sh` menjalankan Dropbear sungguhan, melakukan login
salah dengan klien SSH, lalu menguji filter dan jail fail2ban terhadap log yang dihasilkan. Otomatis dilewati bila
`dropbear`, fail2ban, atau modul python `paramiko` tidak ada (perlu root untuk menguji "Bad password attempt").

## Pemecahan masalah

**Xray mati setelah install / upgrade.** Jalankan `tunnel fix` (atau menu Settings → Fix Xray). Perintah ini memperbaiki
izin log/config, memvalidasi konfigurasi, me-restart, dan menampilkan log bila masih gagal. Log lengkap:
`journalctl -u xray -n 50 --no-pager`. Penyebab yang pernah ditemukan: log dimiliki user yang salah
(layanan berjalan sebagai user `xray`, bukan `nobody`) dan berkas konfigurasi sementara tanpa ekstensi `.json`.

**Install terhenti di tengah jalan.** Perbaiki penyebabnya lalu jalankan `bash tunnel.sh install` lagi. Pemasangan ulang
aman: sertifikat yang masih berlaku dipertahankan dan akun yang ada dipulihkan dari database.

**Nginx gagal start.** Periksa `nginx -t`. Script otomatis tidak menulis `listen [::]` bila IPv6 dimatikan di VPS.

Cakupan: patch konfigurasi Xray, blokir torrent, reset kredensial, akun trial, cron (kadaluarsa, kuota, batas login),
trafik per akun, backup/restore (termasuk enkripsi dan penolakan konfigurasi berbahaya), ganti domain beserta
rollback-nya, lebar tampilan dasbor/menu, dan penanganan input tertutup (EOF).

Jalankan `bash tests/run.sh` setiap kali mengubah `tunnel.sh` sebelum membuat commit atau rilis.

## Struktur repositori

```
tunnel.sh        script utama (satu berkas, itulah yang dipasang pengguna)
README.md        dokumentasi
CHANGELOG.md     riwayat perubahan per versi
LICENSE          GNU GPL v3
.gitignore       mencegah data VPS ikut ter-commit
tests/           paket uji otomatis (run.sh, helpers.sh, test_*.sh)
```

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
