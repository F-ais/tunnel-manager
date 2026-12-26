# Changelog

Semua perubahan penting pada Tunnel Manager dicatat di sini.
Format mengikuti [Keep a Changelog](https://keepachangelog.com/id-ID/1.1.0/) dan penomoran versi
mengikuti [Semantic Versioning](https://semver.org/lang/id/) secara garis besar.
Tanggal rilis diisi saat tag versi dibuat di GitHub.

**Cara memperbarui VPS yang sudah terpasang** (berlaku untuk semua versi di bawah):

```bash
wget -O tunnel.sh https://raw.githubusercontent.com/F-ais/tunnel-manager/main/tunnel.sh
bash tunnel.sh upgrade
```

## [Belum dirilis]

### Ditambah
- `upgrade` membuat cadangan `pre-upgrade-*` lebih dulu (5 terbaru disimpan); bila backup gagal, upgrade dibatalkan.
- GitHub Actions menjalankan `tests/run.sh` di setiap push dan pull request.

### Diperbaiki
- Menu Settings di layar 44 kolom: nomor kolom kanan tidak lagi menempel ("Login Dashboard" jadi "Login Dash").
- Trafik Xray: riwayat bisa dipilih dengan nomor.

### Tampilan
- Format pilihan diseragamkan menjadi (1), (2), dan seterusnya.
- Restart One, atur kuota, Scheduled Report, dan daftar backup memakai bingkai.
- Pesan untuk daftar akun dan log yang kosong.
- Nama layanan di Service Status memakai huruf besar; "Kontak Pelanggan" jadi "Customer Contact".

## [4.28]

### Menu Traffic (VPS)
- Tampilan bernomor seperti daftar Xray, baris tidak patah, username utuh, sisa kuota tampil.
- Riwayat bisa dipilih dengan nomor.

### Ditambah
- Masa tenggang (bawaan 3 hari): akun SSH/Xray yang habis dinonaktifkan dulu, baru dihapus. Atur dengan `tunnel tenggang 0-30`. Akun trial tetap langsung dihapus.
- Daftar "Akan habis" berhalaman, 10 akun per halaman.

## [4.27]

### Tampilan bot
- Ringkasan menu bergaya dasbor dengan nama toko (judul skrip).
- Kartu akun menampilkan nama toko dan, bila diisi, kontak pelanggan.
- Keyboard menu bisa dilipat.
- Menu utama memisahkan akun yang sudah lewat, tanpa kalimat ajakan dan tanpa garis bila tak bertombol.

### Ditambah
- Tombol "Pengingat" di menu "Akan habis": pesan siap salin untuk pelanggan.
- Menu Telegram > 6: kontak pelanggan.

### Diperbaiki
- Akun yang lewat masa aktif tampil "lewat N hari".
- `/cek` untuk nama yang ada di SSH dan Xray kini menampilkan tombol aksi.

## [4.26]

### Navigasi
- Bot: tombol "Kembali" mundur satu langkah menggantikan "Menu", dan "Kembali ke akun" setelah tindakan selesai.

### Keyboard diringkas
- Bot: keyboard menjadi 3x3. Perpanjang dan Kelola dilakukan lewat Cek akun, Backup lewat Server. Perintah ketik tetap ada.

### Status server
- Bot: Status menampilkan spesifikasi VPS dan penggunaan CPU; home memberi peringatan bila disk atau RAM di atas 85%.

### Kejelasan
- Bot: keterangan di tiap submenu dan konfirmasi, konfirmasi sebelum backup, serta jalan keluar saat akun tidak ditemukan.

### QR code
- Bot: tombol QR (TLS dan non-TLS) pada detail akun Xray. `install` dan `upgrade` memasang `qrencode`.

### Reset kredensial
- Bot: Reset password/UUID lewat menu Kelola, detail akun, atau `/reset`.

### Ditambah
- Bot: menu "Akan habis" (`/habis`) dengan tombol perpanjang per akun, dan tombol "Bantuan".
- Bot: home menampilkan status layanan, peringatan 7 hari, dan jam pembaruan; keyboard 4x3 dengan tombol "Backup"; nama bulan berbahasa Indonesia; "Info" menjadi "Daftar".
- Bot: judul langkah saat membuat akun, masa aktif saat memperpanjang, dan indikator "mengetik".

### Diubah
- Bot: status menampilkan uptime, semua layanan (termasuk fail2ban), dan bar disk/RAM.
- Bot: daftar akun menampilkan sisa hari dan keterangan ikon; bantuan dikelompokkan.

## [4.25]

### Diubah
- Bot: menu utama pindah ke keyboard di bawah layar; pesan bertombol dilebarkan.

## [4.24]

### Ditambah
- Bot: ringkasan di menu utama, tombol Kembali di tiap langkah, dan tombol aksi setelah Cek akun.

### Diubah
- Bot: daftar akun diurutkan menurut masa aktif, dengan tanda untuk yang habis <= 3 hari; baris SSH diringkas.

## [4.23]

### Diubah
- Bot: daftar akun Xray dikelompokkan per protokol dengan baris lebih pendek.

## [4.21]

### Diubah
- Bot: info, cek, perpanjang, dan kelola akun dipisah antara SSH dan Xray.

## [4.20]

### Diubah
- Dasbor: daftar nama di bawah `EXPIRING` dihapus; jumlahnya tetap tampil.

## [4.19]

### Ditambah
- Bot: akun bisa dipilih lewat tombol (8 per halaman) untuk cek, perpanjang, kunci, buka, hapus, batas login, dan kuota.
- Pengingat H-1 kadaluarsa punya tombol Perpanjang (bila bot admin aktif).

## [4.18]

### Diubah
- Bot: pertanyaan, menu lama, dan ketikan dihapus setelah selesai. Kartu akun, perpanjangan, dan hasil kelola tetap tersimpan; daftar, status, dan pesan salah hilang pada tindakan berikutnya.

## [4.17]

### Ditambah
- Bot: daftar akun, user login, trafik, kunci/buka, hapus, batas login, kuota, restart layanan, dan kirim backup terenkripsi.
- Bot: konfirmasi untuk hapus, kunci, dan restart; daftar perintah di tombol "/" Telegram.

### Diubah
- Navigasi tombol bot memperbarui pesan yang sama, tidak menumpuk pesan baru.

## [4.16]

### Ditambah
- Bot admin Telegram (menu 3 > 5 atau `tunnel bot on`): buat akun, trial, cek, perpanjang, dan status, lewat tombol (`/menu`) atau perintah ketik. Pesan bot memakai format khusus Telegram.

## [4.15]

### Diubah
- Dasbor: baris `NAME` (mengulang judul) diganti `BACKUP`.
- Nama akun yang hampir habis tampil di bawah `EXPIRING`.
- README: nama menu Settings disamakan dengan yang tampil di layar.

## [4.14]

### Diubah
- Total, Expiring, dan Locked disebar mengikuti lebar daftar akun.

### Ditambah
- Ringkasan setelah Renew (tanggal lama dan baru) untuk dikirim ke pelanggan.

## [4.13]

### Diubah
- Setiap pilihan di submenu tampil di halaman baru dengan judulnya sendiri.
- Enter kosong saat memilih akun langsung kembali ke submenu.

## [4.12]

### Diubah
- Daftar akun SSH dan Xray menampilkan tanggal habis beserta sisa hari.
- Baris ringkasan Total, Expiring, dan Locked di bawah daftar akun.

### Diperbaiki
- "1 days" menjadi "1 day".

## [4.11]

### Diubah
- Back dan Exit di submenu sejajar dengan baris bawah menu utama; Exit berwarna merah.
- Kotak "SCRIPT BY" hanya tampil di layar info akun.
- Daftar akun SSH: 2 baris per akun, seperti Xray.
- Cek user login SSH mengikuti gaya Xray; IP tampil hanya bila lebih dari 3 sesi atau melewati batas.
- Label layar memakai bahasa Inggris; penjelasan tetap bahasa Indonesia.

### Ditambah
- WARNING bila layanan fail2ban mati.

## [4.10]

### Diubah
- Telegram menjadi menu utama sendiri (nomor 3).
- Menu Services dan Settings digabung menjadi Settings (12 pilihan).
- Menu akun memakai label "... Account"; tombol kembali menjadi "Back".
- Akun yang habis dalam 3 hari tampil sebagai EXPIRING di ACCOUNT LIST (trial tidak dihitung).
- WARNING diawali tanda ●; layanan mati tidak lagi diulang di sana.

### Diperbaiki
- ISP kosong dan error "nama_isp: command not found" di dasbor.

## [4.9]

### Diubah
- Menu utama: SSH Account, Xray Account, Services, Backup & Restore, Logs, Settings; Reboot Server pindah ke nomor 7.
- Telegram, Login Dashboard, dan Business Name digabung ke menu Settings.
- Label menu memakai bahasa Inggris; penjelasan tetap bahasa Indonesia.
- Dasbor: SPEED, RX, TX, BACKUP, dan kotak kalimat penyemangat dihapus.
- Dasbor: ACCOUNT LIST menampilkan total akun SSH dan Xray beserta jumlah online.
- Umur backup terakhir tampil di menu Backup & Restore.

### Ditambah
- WARNING: akun yang habis dalam 3 hari, serta backup belum ada atau lebih dari 7 hari.

### Diperbaiki
- Pesan kuota habis di akun Xray menunjuk ke nomor menu yang salah.

## [4.8]

### Diubah
- Daftar akun Xray: 2 baris per akun.
- Cek Login Xray menampilkan alamat IP hanya bila lebih dari 3 atau melewati batas.
- Info akun Xray tidak lagi menampilkan IP aktif.

## [4.7]

### Diubah
- Cek Login Xray: jumlah IP berwarna kuning (lebih dari 3) atau merah (melewati batas IP akun); pemakaian hari ini putih.

## [4.6]

### Diubah
- Cek Login Xray: kolom disebar rata selebar garis (kiri, tengah, rata kanan).

## [4.5]

### Diubah
- Cek Login Xray ringkas: 2 baris per akun. Daftar alamat IP pindah ke Info akun.

## [4.4]

### Diubah
- Cek Login Xray jauh lebih cepat untuk banyak akun (log dibaca sekali).

## [4.3]

### Diubah
- Judul kolom PROTO menjadi PROTOKOL; nama protokol ditulis VMess, VLESS, Trojan.

## [4.2]

### Diubah
- Daftar akun, Cek Login, dan Trafik akun tampil di halaman sendiri.
- Cek Login Xray: kolom REQ/5MNT dihapus, AKTIF menjadi TERAKHIR.

## [4.1]

### Diubah
- Cek Login Xray menampilkan IP satu per baris (maksimal 5), tidak lagi terlipat.

## [4.0]

### Diubah
- Cek Login Xray: warna per informasi, label sejajar, sisa kuota dan masa aktif, judul kolom REQ/5MNT.

## [3.9]

### Ditambahkan
- Cek Login Xray menampilkan pemakaian hari ini dan kuota tiap akun aktif.

## [3.8]

### Diperbaiki
- Domain lewat Cloudflare: Cek Login Xray, batas IP, dan pembatas SSH-WS kini memakai IP asli pelanggan.

### Diubah
- Cek Login Xray menampilkan jumlah IP dan maksimal 5 alamat.

## [3.7]

### Diperbaiki
- Sesi Dropbear kini terhitung pada batas login dan Cek Login, serta ikut terputus saat akun dikunci, dihapus, direset, atau kadaluarsa.
- Akun Xray tidak lagi hilang dari daftar bila gagal dicabut dari konfigurasi (sebelumnya masih bisa dipakai).
- Notifikasi kuota habis hanya dikirim bila akun benar-benar dinonaktifkan.
- Ganti password dari menu Info kini memakai kunci data.

## [3.6]

### Diubah
- Tampilan baru: garis bergradasi, dasbor dua kolom (System Info, Service Status, Account List), submenu berkelompok.
- Nomor submenu akun: Hapus 5, Info 6, Trial 7, Kunci 8, Buka kunci 9, Batas login/kuota 10, Reset 11. Khusus Xray: Trafik akun 8, Kunci 9, Buka kunci 10, Kuota 11, Reset 12.
- Nomor menu Layanan: Sinkron 4, Perbaiki Xray 5, TLS 6, Domain 7, Dropbear 8, Anti-torrent 9 (ditulis "Antitorrent").
- Pilihan lain ditulis `[1]`.
- Pilihan protokol Xray jadi daftar ke bawah; urutan 1 VMess, 2 VLESS, 3 Trojan, 0 kembali, x exit.
- Semua menu: `0` kembali, `x` keluar ke terminal (di menu utama `0` tetap diterima).
- Layar buat akun, trial, dan info akun memakai format baru; link dan payload tidak dilipat.

### Ditambahkan
- VLESS, VMess, dan Trojan WebSocket non-TLS di port 80, dengan link kedua di layar akun.
- Info ISP, RX, TX, dan kecepatan saat ini di dasbor.
- Menu 9: reboot server, dengan konfirmasi.
- Peringatan disk hampir penuh dan server perlu reboot.

### Diperbaiki
- Jumlah hari yang diketik tidak lagi menimpa warna teks (angka nyasar di depan garis).

### Dihapus
- Blok teks "salin & kirim" di layar akun.
- Peringatan akun akan kadaluarsa dan kuota di dasbor (notifikasi Telegram tidak berubah).
- Baris port, jam server, dan tabel akun di dasbor.

## [3.5]

### Diubah
- Halaman utama: judul bergradasi; urutan Jaringan, Server (dengan jam server), Layanan, Akun, Trafik, Perhatian; menu dalam kotak terpisah.
- Pilihan menu berupa angka semua (`a`, `b`, `c`, `w` menjadi 10, 11, 12, 10); huruf lama tetap diterima.
- Tampilan baru: bingkai tipis membulat, judul bagian pada garis pemisah, palet 256 warna, menu dan pesan lebih rapi,
  penanda tahap saat pemasangan.
- Menu "Blok torrent" menjadi "Anti-torrent".

### Ditambahkan
- Judul berblok warna dengan nama usaha sendiri (menu 8 atau `tunnel nama`).
- Trafik seluruh server (hari ini & bulan ini) lewat vnStat (tanpa vnStat: trafik Xray), dan jumlah akun Xray per protokol.
- Halaman utama: status `sshws`, baris port, status watchdog, umur backup, dan peringatan bila backup otomatis macet.
- Format cepat `host:port@username:password` (443 dan 80) pada info akun SSH.
- Teks akun polos siap salin setelah akun dibuat/direset; akun trial menampilkan jam habis sebenarnya.
- Enter membatalkan pertanyaan yang tidak punya nilai bawaan.
- Akun bisa dipilih dengan nomor urut (username tetap bisa dipakai); Enter untuk batal.
- Daftar akun menampilkan sisa hari dan status berwarna.
- `NO_COLOR=1` mematikan warna.

### Diperbaiki
- Bar pemakaian memakai garis tipis agar antarbaris tidak menyatu; baris trafik disejajarkan; peringatan akun SSH dan Xray yang sama digabung.
- Info akun SSH kini mencantumkan WebSocket non-TLS di port 80.
- Baris status layanan di dasbor tidak lagi terlipat dan kehilangan warna pada layar sempit.

## [3.4]

### Diubah
- Pemisah di dalam bingkai dibuat tipis; dasbor dan menu utama menjadi satu bingkai; menu utama dua kolom penuh.

## [3.3]

### Diubah
- Menu, dasbor, daftar, dan info akun memakai bingkai seragam (atas, pemisah, bawah). Link Xray dan isi log tetap polos agar mudah disalin.

## [3.2]

### Ditambahkan
- Batas koneksi baru SSH WebSocket per IP di Nginx (20/menit, burst 20).
- Akun Xray > Atur kuota: reset pemakaian bulanan otomatis, dan notifikasi bila jumlah IP melewati batas.
- Laporan harian/mingguan ke Telegram (menu Telegram), dan menu Log.

## [3.1]

### Diperbaiki
- Menu tidak lagi menahan kunci selama menunggu ketikan. Sesi yang terputus tidak membuat menu, cron, atau watchdog macet.

## [3.0]

### Diubah
- SSH WebSocket kini memakai proxy `sshws` (balasan 101 lalu SSH mentah), cocok untuk HTTP Custom dan sejenisnya.
  Berlaku di port 80 dan 443, path bebas. Klien WebSocket berframe (websocat, wstunnel) tidak lagi didukung di jalur ini.

## [2.9]

### Ditambahkan
- **Watchdog**: tiap menit memeriksa Xray, Nginx, Dropbear, dan OpenSSH, menghidupkan yang mati, dan memberi tahu lewat
  Telegram. Matikan dengan `tunnel watchdog off` (misalnya saat sengaja menghentikan layanan).
- **Backup otomatis** harian terenkripsi (menu Backup & restore), menyimpan 7 berkas terbaru, dikirim ke Telegram bila diatur.
- **`tunnel uninstall`**: melepas akun, cron, konfigurasi, dan aturan ufw buatan script, dengan konfirmasi dan backup.

## [2.8]

### Ditambahkan
- **Install non-interaktif**: `bash tunnel.sh install DOMAIN EMAIL [--yes]`, juga lewat `--domain`/`--email` atau variabel
  `TUNNEL_DOMAIN`/`TUNNEL_EMAIL`. Format domain dan email divalidasi sebelum pemasangan; `--yes` melewati pertanyaan
  konfirmasi saat DNS belum cocok. Tanpa argumen, perilaku lama (bertanya satu per satu) tetap sama.
- `tests/test_install.sh`: uji parsing argumen dan validasi domain/email.

## [2.7]

### Ditambahkan
- **Menu Layanan → Port Dropbear**: mengganti kedua port Dropbear (bawaan 109 dan 143). Memeriksa port tidak sama,
  1-65535, bukan port SSH/Nginx/Xray, dan tidak sedang dipakai proses lain. Memperbarui `ufw` (membuka yang baru,
  menutup yang lama) dan jail fail2ban. Bila Dropbear gagal start dengan port baru, port lama dipulihkan otomatis.
  Pilihan disimpan di conf sehingga `upgrade` tidak mengembalikannya ke bawaan.
- **Proteksi brute-force Dropbear** lewat fail2ban (jail `tunnel-dropbear`, filter khusus). Filter bawaan fail2ban hanya
  menangkap sebagian kegagalan: Dropbear terbaru tidak mencatat IP pada "Login attempt for nonexistent user" dan format
  "Exit before auth" berubah. Diuji terhadap log Dropbear asli (filter khusus: 6 baris tertangkap, filter bawaan: 3).
- `tests/test_realdropbear.sh`: uji dengan Dropbear dan fail2ban asli (otomatis dilewati bila tidak terpasang).

### Diperbaiki
- Deteksi `ufw`: status "inactive" sebelumnya dianggap aktif karena mengandung kata "active".
- `python3-systemd` dipasang eksplisit agar backend journald fail2ban berfungsi di semua distro yang didukung.

### Catatan upgrade
- Jalankan `bash tunnel.sh upgrade`: jail fail2ban untuk Dropbear dipasang otomatis.

## [2.6]

### Diperbaiki (penting: instalasi gagal / Xray mati)
- **Semua perubahan konfigurasi Xray ditolak** oleh Xray terbaru karena berkas sementara tidak berekstensi `.json`
  ("Failed to get format of ..."). Akibatnya `install` berhenti di tengah jalan sebelum Xray dijalankan, dan menambah
  atau mengubah akun juga gagal. Kini berkas sementara berekstensi `.json`, dan alasan penolakan dari Xray ditampilkan.
- **Izin log dan config Xray salah**: skrip instal resmi Xray menjalankan layanan sebagai user `xray`, sedangkan script
  memberikan log kepada `nobody`, sehingga Xray tidak bisa menulis log dan gagal start. User layanan kini dibaca
  dari unit systemd (cadangan: `xray`, lalu `nobody`); folder log mode 700, config mode 640.
- **Restart Xray kini diverifikasi**: bila gagal aktif, script memperbaiki izin, mencoba lagi, lalu mengembalikan
  konfigurasi sebelumnya dan menampilkan log. Install juga menjalankan Xray dengan konfigurasi dasar sebelum menambah
  fitur dan menutup dengan pengecekan "Xray berjalan".
- **Nginx gagal start di VPS tanpa IPv6** (`listen [::]` tanpa dukungan IPv6). Baris IPv6 kini hanya ditulis bila IPv6 aktif.
- **IP asli klien tidak tercatat**: Xray mengabaikan `X-Forwarded-For` kecuali `sockopt.trustedXForwardedFor`
  dikonfigurasi. Kini diatur pada semua inbound WebSocket (Nginx menimpa header dari klien, jadi tidak bisa dipalsukan).
- Pemasangan ulang aman: sertifikat yang masih berlaku dipertahankan (`--keep-until-expiring`) dan akun Xray dipulihkan
  dari database.
- Kolom "AKTIF" pada cek login Xray tidak lagi menampilkan mikrodetik.

### Ditambahkan
- `tunnel fix` dan menu **Layanan → Perbaiki Xray** untuk memeriksa dan memperbaiki Xray yang mati.
- `tests/test_realxray.sh`: uji integrasi dengan Xray asli (validasi konfigurasi, lalu lintas VLESS+WS, statistik kuota,
  IP asli klien, jalur SSH-WS). Otomatis dilewati bila Xray tidak tersedia. Tiruan Xray di uji lain kini juga menolak
  berkas tanpa `.json`.

### Catatan upgrade
- Jalankan `bash tunnel.sh upgrade`: izin log/config diperbaiki dan konfigurasi Xray diperbarui. Bila Xray sudah mati,
  `tunnel fix` juga bisa dipakai.
- Xray 26.x memberi peringatan bahwa Trojan tanpa flow dan WebSocket "deprecated"; keduanya masih berfungsi.

## [2.5]

### Ditambahkan
- **Blokir torrent** untuk akun Xray (sniffing + aturan routing BitTorrent). Menu: Layanan → Blok torrent.
- **Reset kredensial**: UUID/password Xray baru (link lama langsung mati) dan password SSH baru
  (sesi yang sedang berjalan diputus; akun terkunci tetap terkunci).
- **Akun trial** SSH dan Xray: durasi 1 jam / 3 jam / 1 hari, nama otomatis, dihapus otomatis oleh cron.
  Trial yang diperpanjang menjadi akun biasa.
- **Trafik per akun** (Xray): tabel hari ini / 7 hari / total dan riwayat 7 hari per akun. Data harian
  disimpan 14 hari di `/etc/tunnel/usage.db`.
- Paket uji otomatis di folder `tests/` (`bash tests/run.sh`).

### Diperbaiki
- Menu berputar tanpa henti dan menghabiskan CPU bila input tertutup (misalnya koneksi SSH terputus
  saat menu terbuka). Semua menu kini keluar sendiri.
- Port OpenSSH kosong bila `sshd -T` gagal, yang bisa merusak konfigurasi Xray. Kini memakai port 22 sebagai cadangan.

### Catatan upgrade
- Blokir torrent otomatis **aktif** saat upgrade. Matikan lewat Layanan → Blok torrent bila tidak diinginkan.
- `trial.db` dan `usage.db` ikut dibackup dan dipulihkan.

## [2.4]

### Ditambahkan
- **Info akun**: tampilkan ulang detail akun dan link Xray. Untuk SSH, tersedia pembuatan password baru
  (password lama tidak disimpan sehingga tidak bisa ditampilkan).
- **Backup & restore**: backup akun, hash password SSH, riwayat trafik, dan pengaturan Telegram; enkripsi
  AES-256 opsional; kirim ke Telegram (hanya yang terenkripsi); restore dengan cadangan otomatis
  `pre-restore-*`. Restore tidak menimpa domain dan tidak menyentuh user sistem non-tunnel.
- **Menu Layanan**: status, restart semua/satu layanan, perpanjang sertifikat TLS, ganti domain
  (dengan rollback otomatis bila sertifikat gagal), dan sinkronisasi klien Xray dari database.

## [2.3]

### Ditambahkan
- **Dasbor otomatis saat login root** lewat `/etc/profile.d` (`tunnel motd on|off`, atau menu 5).
- **Ringkasan trafik Xray harian** (hari ini dan kemarin) di dasbor; riwayat 14 hari.

## [2.2]

### Diubah
- Dasbor dirombak: bar penggunaan CPU/RAM/Disk berwarna, tabel akun SSH dan Xray, bagian peringatan yang
  hanya muncul saat perlu (TLS hampir habis, layanan mati, akun hampir kadaluarsa, kuota hampir/sudah habis),
  menu dikelompokkan, dan lebar menyesuaikan terminal (ringkas 44 kolom / lebar 64+ kolom).

### Diperbaiki
- Spasi sisa di baris status layanan yang bisa membuat baris berpindah di terminal 44 kolom.
- Subjudul banner tidak rata tengah pada locale non-UTF-8.
- Peringatan panjang dipecah ke beberapa baris, tidak lagi terpotong.

## [2.1]

### Ditambahkan
- Dasbor ringkasan di menu utama (OS, domain, IP, uptime, CPU, RAM, disk, TLS, status layanan, jumlah akun
  dan yang sedang online) dan perintah `tunnel info`.

## [2.0]

### Ditambahkan
- **Kuota trafik per akun Xray** berdasarkan Stats API; akun dinonaktifkan otomatis saat kuota habis.
- **SSH over WebSocket** (`/ssh-ws` di port 443) dan **Dropbear** (port 109 dan 143).
- **Notifikasi Telegram** (akun dibuat, diperpanjang, dikunci, dihapus, kadaluarsa, kuota habis, batas login
  terlampaui, dan pengingat sehari sebelum kadaluarsa).
- **IP asli klien** pada cek login Xray (Nginx meneruskan `X-Forwarded-For`).
- Perintah `upgrade` untuk menaikkan instalasi lama tanpa kehilangan akun.
- Batas login bersamaan untuk SSH diterapkan oleh cron.

## [1.0]

### Ditambahkan
- Rilis awal: instalasi OpenSSH + Xray (VLESS, VMess, Trojan over WebSocket + TLS lewat Nginx dan Let's Encrypt).
- Menu buat akun, daftar akun, cek user login, perpanjang, kunci / buka kunci, dan hapus untuk SSH dan Xray.
- Penghapusan akun kadaluarsa otomatis lewat cron.
