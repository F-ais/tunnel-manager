#!/usr/bin/env bash
# Uji: dasbor (lebar, peringatan), bar, menu, penanganan EOF, dasbor saat login
source "$(dirname "$0")/helpers.sh"; setup
echo "● Tampilan: dasbor, menu, EOF, motd"

maxlen() { local m=0 l; while IFS= read -r l; do (( ${#l} > m )) && m=${#l}; done; echo "$m"; }
IN1=$(date -d "+1 day" +%F); IN3=$(date -d "+3 days" +%F)
printf "andi|%s|2|active\nbudi|%s|1|locked\nsari|%s|2|active\n" "$FAR" "$IN1" "$IN3" > "$SSHDB"
printf "vless|siti|U1|%s|active|1000|950\nvmess|dewi|U2|%s|quota|1000|1000\ntrojan|rudi|U3|%s|active|0|0\n" "$FAR" "$FAR" "$IN1" > "$XDB"
cert_days() { echo 9; }; svc_up() { [[ $1 != dropbear ]]; }; TG_TOKEN=x

out=$(COLUMNS=44 dashboard | strip)
assert_eq "dasbor 44 kolom: tak ada baris > 44 karakter" "$(maxlen <<<"$out")" 44
assert_contains "dasbor: bagian peringatan muncul" "$out" "PERHATIAN"
assert_contains "dasbor: peringatan TLS"        "$out" "Sertifikat TLS tinggal 9 hari"
assert_contains "dasbor: peringatan layanan mati" "$out" "Layanan dropbear mati"
assert_contains "dasbor: SSH hampir kadaluarsa"  "$out" "budi (SSH) habis besok"
assert_contains "dasbor: SSH 3 hari"             "$out" "sari (SSH) habis 3 hari lagi"
assert_contains "dasbor: kuota hampir habis"     "$out" "siti (95%)"
assert_contains "dasbor: kuota habis"            "$out" "Xray kuota habis: dewi"
assert_contains "dasbor: tabel akun"             "$(tr -s ' ' <<<"$out")" "TOTAL AKTIF KUNCI HABIS ONLINE"
assert_contains "dasbor: trafik harian"          "$out" "TRAFIK"

cert_days() { echo 62; }; svc_up() { return 0; }
printf "andi|%s|2|active\n" "$FAR" > "$SSHDB"; printf "vless|siti|U1|%s|active|0|0\n" "$FAR" > "$XDB"
out=$(COLUMNS=44 dashboard | strip)
assert_not_contains "dasbor sehat: tanpa bagian peringatan" "$out" "PERHATIAN"
out=$(COLUMNS=90 dashboard | strip)
assert_eq "dasbor lebar: banner 60 karakter" "$(head -1 <<<"$out" | wc -m | tr -d ' ')" 61   # 60 + newline
assert_eq "dasbor lebar: tak melebihi 60" "$(maxlen <<<"$out")" 60

# ---- bar berwarna ----
assert_contains "bar 95% merah"   "$(mkbar 95 10)" "$R"
assert_contains "bar 75% kuning"  "$(mkbar 75 10)" "$Y"
assert_contains "bar 10% hijau"   "$(mkbar 10 10)" "$G"
assert_eq "bar 50%: 5 blok terisi" "$(mkbar 50 10 | strip | grep -o '━' | wc -l | tr -d ' ')" 5
assert_eq "bar >100% dibatasi"     "$(mkbar 500 10 | strip | grep -o '━' | wc -l | tr -d ' ')" 10

# ---- menu @44 kolom ----
export COLUMNS=44; torrent_state() { echo on; }
out=$({ menu_block; echo 0 | submenu xray "AKUN XRAY" "Atur kuota" "Trafik akun"; echo 0 | submenu ssh "AKUN SSH" "Batas login" ""; echo 0 | svc_menu; echo 0 | backup_menu; } 2>&1 | strip)
assert_eq "semua menu muat 44 kolom" "$(maxlen <<<"$out")" 44
assert_eq "menu SSH tanpa 'Trafik akun'" "$(echo 0 | submenu ssh "AKUN SSH" "Batas login" "" 2>&1 | strip | grep -c 'Trafik akun')" 0
assert_contains "menu utama: status Telegram" "$(menu_block | strip)" "Telegram (on)"
TG_TOKEN=""; MOTD=off
assert_contains "menu utama: Telegram off" "$(menu_block | strip)" "Telegram (off)"
assert_contains "menu utama: dasbor login off" "$(menu_block | strip)" "Dasbor login (off)"

# ---- menu harus berhenti saat input tertutup (bukan berputar tanpa henti) ----
assert_terminates "submenu berhenti saat EOF"  submenu xray "AKUN XRAY" "Atur kuota" "Trafik akun"
assert_terminates "svc_menu berhenti saat EOF" svc_menu
assert_terminates "backup_menu berhenti saat EOF" backup_menu
assert_terminates "main_menu berhenti saat EOF" main_menu

# ---- dasbor saat login ----
MOTD=on; motd_apply
assert_true "motd: file dibuat" '[[ -f $MOTD_FILE ]]'
assert_true "motd: sintaks sh valid" 'sh -n "$MOTD_FILE"'
assert_eq "motd: sesi non-interaktif tidak menampilkan apa pun" "$(bash -c ". $MOTD_FILE" </dev/null 2>&1)" ""
motd_toggle >/dev/null 2>&1
assert_true "motd: toggle -> file dihapus" '[[ ! -f $MOTD_FILE ]]'
assert_eq "motd: pilihan tersimpan" "$(grep '^MOTD=' "$CONF")" "MOTD=off"
motd_toggle >/dev/null 2>&1
assert_true "motd: toggle lagi -> file dibuat" '[[ -f $MOTD_FILE ]]'
# ---- pilih akun dengan nomor & daftar akun ----
printf "andi|%s|2|active\nbudi|%s|1|locked\n" "$FAR" "$IN1" > "$SSHDB"
pilih() { choose "$SSHDB" 1 ssh_list >/dev/null 2>&1 <<<"$1" && echo "$U" || echo GAGAL; }
assert_eq "pilih nomor 2"        "$(pilih 2)" budi
assert_eq "pilih username"       "$(pilih andi)" andi
assert_eq "nomor 0 ditolak"      "$(pilih 0)" GAGAL
assert_eq "nomor di luar daftar" "$(pilih 3)" GAGAL
assert_eq "Enter = batal"        "$(pilih '')" GAGAL
out=$(ssh_list | strip)
assert_contains "daftar: bernomor"  "$out" "2  budi"
assert_contains "daftar: sisa hari" "$out" "1 hari lagi"
assert_eq "daftar: muat 44 kolom" "$(maxlen <<<"$out")" 44
assert_contains "daftar Xray: bernomor" "$(xray_list | strip)" "1  siti"
# ---- pilihan menu berupa angka (huruf lama tetap diterima) ----
ssh_reset() { echo AKSI-reset; }; ssh_trial() { echo AKSI-trial; }; xray_top() { echo AKSI-top; }; pause() { :; }
jalan() { printf '%s\n0\n' "$2" | submenu "$1" JUDUL Label "$3" 2>&1 | strip; }
for k in 10 a; do assert_contains "menu akun: $k = reset" "$(jalan ssh "$k" "")" AKSI-reset; done
for k in 11 b; do assert_contains "menu akun: $k = trial" "$(jalan ssh "$k" "")" AKSI-trial; done
for k in 12 c; do assert_contains "menu akun: $k = trafik" "$(jalan xray "$k" "Trafik akun")" AKSI-top; done
watchdog_toggle() { echo AKSI-watchdog; }
for k in 10 w; do assert_contains "menu layanan: $k = watchdog" "$(printf '%s\n0\n' "$k" | svc_menu 2>&1)" AKSI-watchdog; done
# ---- Enter = batal ----
for f in ask_user ask_days; do
  out=$($f <<<"" 2>&1 | strip); assert_contains "$f: Enter membatalkan" "$out" "Dibatalkan"
  assert_not_contains "$f: Enter bukan error" "$out" "valid"
done

# ---- teks siap kirim ----
ssh_port() { echo 22; }; : > "$TRIALDB"
out=$(ssh_info andi rahasia "$FAR" 0 | strip)
assert_contains "kirim SSH: password"   "$out" "Password: rahasia"
assert_contains "kirim SSH: dropbear"   "$out" "Port Dropbear: 109, 143"
assert_contains "kirim SSH: port 80"    "$out" "SSH WebSocket non-TLS: 80"
assert_contains "format cepat 443" "$out" $'\nvpn.contoh.com:443@andi:rahasia\n'
assert_contains "format cepat 80"  "$out" $'\nvpn.contoh.com:80@andi:rahasia\n'
assert_contains "kirim SSH: tanpa batas" "$out" "Maks login: tanpa batas"
assert_not_contains "info tanpa password: tanpa blok kirim" "$(ssh_info andi "" "$FAR" 2 | strip)" "salin"
printf "vless|siti|U1|%s|active|0|0\n" "$FAR" > "$XDB"
out=$(xray_show siti | strip)
assert_contains "kirim Xray: link utuh" "$out" $'Link:\nvless://U1@'
assert_contains "kirim Xray: kuota"     "$out" "Kuota: tanpa batas"
echo "siti|xray|$(date -d '2030-01-02 03:04' +%s)" > "$TRIALDB"
assert_contains "kirim trial: jam habis sebenarnya" "$(xray_show siti | strip)" "Berlaku s/d: 2030-01-02 03:04"
# ---- halaman utama ----
export COLUMNS=44; svc_up() { [[ $1 != sshws ]]; }; cert_days() { echo 62; }; rm -f "$BACKUP_DIR"/*
out=$(dashboard menu | strip)
assert_contains "home: sshws mati diperingatkan" "$out" "Layanan sshws mati"
assert_contains "home: baris port"    "$out" "WS 80/443 · SSH 22 · DB 109,143"
assert_contains "home: belum ada backup" "$(tr -s ' ' <<<"$out")" "Backup belum ada"
assert_eq "home: muat 44 kolom" "$(maxlen <<<"$out")" 44
svc_up() { return 0; }; AUTOBACKUP=on; : > "$BACKUP_DIR/auto-backup-x"; touch -d '-5 days' "$BACKUP_DIR/auto-backup-x"
out=$(dashboard | strip)
assert_contains "home: umur backup"         "$out" "5 hari lalu"
assert_contains "home: backup basi diperingatkan" "$out" "Backup otomatis macet"
DOMAIN=subdomain-yang-sangat-panjang.contoh.co.id; out=$(dashboard | strip)
assert_eq "home: domain panjang tetap rapi" "$(maxlen <<<"$out")" 44
DOMAIN=vpn.contoh.com; soon=$(date -d "+2 days" +%F)
printf "aris|%s|2|active\n" "$soon" > "$SSHDB"; printf "vless|aris|U|%s|active|0|0\n" "$soon" > "$XDB"
out=$(dashboard | strip)
assert_contains "home: peringatan SSH+Xray digabung" "$out" "aris (SSH, Xray) habis 2 hari lagi"
assert_eq "home: hanya satu baris untuk aris" "$(grep -c 'aris' <<<"$out")" 1
# ---- nama usaha, protokol, trafik server ----
export COLUMNS=44; BRAND=""
nama_set "Susanto VPN & Co" >/dev/null
assert_eq "nama: tersimpan utuh" "$(source "$CONF"; echo "$BRAND")" "Susanto VPN & Co"
assert_contains "nama: jadi judul"      "$(dashboard | strip)" "Susanto VPN & Co"
assert_contains "nama: di teks kirim"   "$(ssh_info andi x "$FAR" 1 | strip)" "AKUN SSH - Susanto VPN & Co"
assert_eq "nama: karakter aneh ditolak" "$(nama_set 'a$(id)' >/dev/null 2>&1 || echo tolak)" tolak
nama_set "" >/dev/null
assert_contains "nama: kembali bawaan"  "$(dashboard | strip)" "T U N N E L   M A N A G E R"
printf "vless|a|U|%s|active|0|0\ntrojan|b|U|%s|active|0|0\ntrojan|c|U|%s|active|0|0\n" "$FAR" "$FAR" "$FAR" > "$XDB"
assert_contains "home: per protokol" "$(dashboard | strip)" "VLESS 1 · VMess 0 · Trojan 2"
ip() { echo "default via 10.0.0.1 dev eth0"; }
vnstat() { echo "1;eth0;d;1;2;1073741824;9;m;1;2;5368709120;9;1;2;3"; }
out=$(dashboard menu | strip)
assert_contains "home: trafik server hari ini"  "$(tr -s ' ' <<<"$out")" "Hari ini 1.00 GB"
assert_contains "home: trafik server bulan ini" "$(tr -s ' ' <<<"$out")" "Bln ini 5.00 GB"
assert_not_contains "home: trafik tidak dobel" "$out" "TRAFIK XRAY"
assert_eq "home: tetap 44 kolom" "$(maxlen <<<"$out")" 44
vnstat() { echo "eth0: Not enough data available yet."; }
assert_contains "home: vnstat belum ada data" "$(dashboard | strip)" "Sedang mengumpulkan data"
# ---- urutan bagian, menu terpisah, spanduk ----
ip() { :; }; out=$(dashboard menu | strip)
urut=$(grep -oE '^(╭|├)─ [^─]+' <<<"$out" | awk '{print $2}' | tr '\n' ' ')
assert_contains "home: urutan bagian" "$urut" "JARINGAN SERVER LAYANAN AKUN TRAFIK"
assert_contains "home: menu kotak terpisah" "$out" "╭─ MENU  v$VERSION"
assert_eq "home: dua kotak" "$(grep -c '^╰' <<<"$out")" 2
assert_contains "home: waktu server" "$out" "Waktu"
assert_eq "spanduk: selebar bingkai" "$(spanduk X | strip | awk '{print length($0)}')" 44
assert_eq "spanduk: tanpa warna saat NO_COLOR" "$(N=""; spanduk abc | grep -c $'\e')" 0
finish
