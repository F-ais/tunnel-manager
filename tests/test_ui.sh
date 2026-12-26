#!/usr/bin/env bash
# Uji: dasbor (lebar, peringatan), bar, menu, penanganan EOF, dasbor saat login
source "$(dirname "$0")/helpers.sh"; setup
echo "● Tampilan: dasbor, menu, EOF, motd"

maxlen() { local m=0 l; while IFS= read -r l; do (( ${#l} > m )) && m=${#l}; done; echo "$m"; }
IN1=$(date -d "+1 day" +%F); IN3=$(date -d "+3 days" +%F)
printf "andi|%s|2|active\nbudi|%s|1|locked\nsari|%s|2|active\n" "$FAR" "$IN1" "$IN3" > "$SSHDB"
printf "vless|siti|U1|%s|active|1000|950\nvmess|dewi|U2|%s|quota|1000|1000\ntrojan|rudi|U3|%s|active|0|0\n" "$FAR" "$FAR" "$IN1" > "$XDB"
cert_days() { echo 9; }; svc_up() { [[ $1 != dropbear ]]; }; TG_TOKEN=x

assert_eq "dasbor: fungsi nama_isp tersedia" "$(type -t nama_isp)" function
assert_not_contains "dasbor: tanpa command not found" "$(dashboard 2>&1)" "command not found"
nama_isp() { echo "PT Contoh"; }
out=$(COLUMNS=44 dashboard | strip)
assert_eq "dasbor 44 kolom: tak ada baris > 44 karakter" "$(maxlen <<<"$out")" 44
assert_contains "dasbor: bagian peringatan muncul" "$out" "WARNING"
assert_contains "dasbor: peringatan TLS"        "$out" "Sertifikat TLS tinggal 9 hari"
assert_not_contains "dasbor: layanan mati tidak diulang di WARNING" "$out" "Layanan dropbear mati"
assert_contains "dasbor: EXPIRING per jenis" "$(tr -s ' ' <<<"$out")" "EXPIRING : 2 EXPIRING : 1"
assert_contains "dasbor: ada nama akun hampir habis" "$out" "Nama     : "
assert_contains "dasbor: baris backup" "$(tr -s ' ' <<<"$out")" "BACKUP :"
echo "budi|ssh|9999999999" > "$TRIALDB"
assert_not_contains "dasbor: nama trial tidak disebut" "$(COLUMNS=44 dashboard | strip | grep 'Nama ')" "budi"
assert_contains "dasbor: trial tidak dihitung" "$(COLUMNS=44 dashboard | strip | tr -s ' ')" "EXPIRING : 1 EXPIRING : 1"
: > "$TRIALDB"
assert_contains "dasbor: status layanan"        "$out" "SERVICE STATUS - 1 DOWN"
assert_not_contains "dasbor: tanpa info kadaluarsa akun" "$out" "habis besok"

cert_days() { echo 62; }; svc_up() { return 0; }
cp "$SSHDB" "$SSHDB.t"; cp "$XDB" "$XDB.t"; : > "$SSHDB"; : > "$XDB"; : > "$BACKUP_DIR/tunnel-backup-x"
out=$(COLUMNS=44 dashboard | strip)
mv "$SSHDB.t" "$SSHDB"; mv "$XDB.t" "$XDB"
assert_not_contains "dasbor sehat: tanpa bagian peringatan" "$out" "WARNING"
assert_contains "dasbor sehat: status baik" "$out" "SERVICE STATUS - GOOD"
out=$(COLUMNS=90 dashboard | strip)
assert_eq "dasbor lebar: tak melebihi 60" "$(maxlen <<<"$(grep -v '[╭│╰]' <<<"$out")")" 60
for l in SYSTEM\ INFO ACCOUNT\ LIST ISP ONLINE XRAY; do assert_contains "dasbor: ada $l" "$out" "$l"; done

# ---- bar berwarna ----
assert_contains "bar 95% merah"   "$(mkbar 95 10)" "$R"
assert_contains "bar 75% kuning"  "$(mkbar 75 10)" "$Y"
assert_contains "bar 10% hijau"   "$(mkbar 10 10)" "$G"
assert_eq "bar 50%: 5 blok terisi" "$(mkbar 50 10 | strip | grep -o '━' | wc -l | tr -d ' ')" 5
assert_eq "bar >100% dibatasi"     "$(mkbar 500 10 | strip | grep -o '━' | wc -l | tr -d ' ')" 10

# ---- menu @44 kolom ----
export COLUMNS=44; torrent_state() { echo on; }
out=$({ menu_block; echo 0 | submenu xray "AKUN XRAY" "Atur kuota" "Trafik akun"; echo 0 | submenu ssh "AKUN SSH" "Batas login" ""; echo 0 | settings_menu; echo 0 | telegram_menu; echo 0 | backup_menu; } 2>&1 | strip)
assert_eq "semua menu muat 44 kolom" "$(maxlen <<<"$out")" 44
assert_eq "menu SSH tanpa 'Trafik akun'" "$(echo 0 | submenu ssh "AKUN SSH" "Batas login" "" 2>&1 | strip | grep -c 'Traffic')" 0
assert_contains "menu utama: Telegram" "$(menu_block | strip)" "(3) Telegram"
TG_TOKEN=""; MOTD=off
assert_contains "menu Telegram: off" "$(echo 0 | telegram_menu 2>&1 | strip)" "TELEGRAM (off)"
assert_contains "settings: dasbor login off" "$(echo 0 | settings_menu 2>&1 | strip)" "Login Dashboard (off)"

assert_contains "halaman: judul sesuai pilihan" "$(JUDUL="DELETE ACCOUNT"; ssh_list | strip)" "[ DELETE ACCOUNT ]"
# ---- menu harus berhenti saat input tertutup (bukan berputar tanpa henti) ----
assert_terminates "submenu berhenti saat EOF"  submenu xray "AKUN XRAY" "Atur kuota" "Trafik akun"
assert_terminates "settings_menu berhenti saat EOF" settings_menu
assert_terminates "telegram_menu berhenti saat EOF" telegram_menu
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
assert_contains "daftar: bernomor"  "$out" "2. budi"
assert_contains "daftar: tanggal & sisa hari" "$out" "$(LC_ALL=C date -d "$IN1" '+%d %b') (1 day)"
assert_contains "daftar: ringkasan" "$out" "Expiring:"
assert_eq "daftar: muat 44 kolom" "$(maxlen <<<"$out")" 44
assert_contains "daftar Xray: bernomor" "$(xray_list | strip)" "1. siti"
# ---- pilihan menu berupa angka (huruf lama tetap diterima) ----
ssh_reset() { echo AKSI-reset; }; ssh_trial() { echo AKSI-trial; }; xray_top() { echo AKSI-top; }; pause() { :; }
jalan() { printf '%s\n0\n' "$2" | submenu "$1" JUDUL Label "$3" 2>&1 | strip; }
for k in 11 a; do assert_contains "menu akun: $k = reset" "$(jalan ssh "$k" "")" AKSI-reset; done
for k in 7 b; do assert_contains "menu akun: $k = trial" "$(jalan ssh "$k" "")" AKSI-trial; done
ssh_extra() { echo AKSI-batas; }
assert_contains "menu akun: 10 = batas login" "$(jalan ssh 10 "")" AKSI-batas
xray_lock() { echo AKSI-kunci; }; xray_reset() { echo AKSI-resetx; }
assert_contains "menu Xray: 9 = kunci" "$(jalan xray 9 "Trafik akun")" AKSI-kunci
assert_contains "menu Xray: 12 = reset" "$(jalan xray 12 "Trafik akun")" AKSI-resetx
for k in 8 c; do assert_contains "menu akun: $k = trafik" "$(jalan xray "$k" "Trafik akun")" AKSI-top; done
watchdog_toggle() { echo AKSI-watchdog; }
for k in 6 w; do assert_contains "settings: $k = watchdog" "$(printf '%s\n0\n' "$k" | settings_menu 2>&1)" AKSI-watchdog; done
for m in "submenu ssh J L ''" settings_menu telegram_menu backup_menu log_menu; do
  assert_eq "x = keluar: $m" "$(eval "( $m <<<x >/dev/null 2>&1; echo lanjut )")" ""
  assert_eq "0 = kembali: $m" "$(eval "( $m <<<0 >/dev/null 2>&1; echo lanjut )")" lanjut
done
# ---- Enter = batal ----
for f in ask_user ask_days; do
  out=$($f <<<"" 2>&1 | strip); assert_contains "$f: Enter membatalkan" "$out" "Dibatalkan"
  assert_not_contains "$f: Enter bukan error" "$out" "valid"
done

# ---- layar info akun ----
ssh_port() { echo 22; }; : > "$TRIALDB"
out=$(ssh_info andi rahasia "$FAR" 0 | strip | tr -s ' ')
assert_contains "akun SSH: password"    "$out" "Password : rahasia"
assert_contains "akun SSH: dropbear"    "$out" "Dropbear : 109, 143"
assert_contains "akun SSH: port 443"    "$out" "Port 443 : vpn.contoh.com:443@andi:rahasia"
assert_contains "akun SSH: port 80"     "$out" "Port 80 : vpn.contoh.com:80@andi:rahasia"
assert_contains "akun SSH: tanpa batas" "$out" "Login Limit : unlimited"
assert_not_contains "akun SSH: tanpa data ganda" "$out" "salin"
assert_not_contains "info tanpa password: tanpa format cepat" "$(ssh_info andi "" "$FAR" 2 | strip)" "@andi:"
ask_days <<<"30" >/dev/null 2>&1; assert_eq "warna D tidak tertimpa jumlah hari" "${D//[0-9]/}${HARI}" "${D//[0-9]/}30"
assert_not_contains "warna D bukan jumlah hari" "x$D" "x30"
printf "vless|siti|U1|%s|active|0|0\n" "$FAR" > "$XDB"
out=$(xray_show siti | strip | tr -s ' ')
assert_contains "akun Xray: link utuh" "$out" "Link TLS : vless://U1@"
assert_contains "akun Xray: kuota"     "$out" "unlimited"
echo "siti|xray|$(date -d '2030-01-02 03:04' +%s)" > "$TRIALDB"
assert_contains "trial: jam habis sebenarnya" "$(xray_show siti | strip | tr -s ' ')" "Valid Until : 2030-01-02 03:04"
printf "vmess|vina|U9|%s|active|0|0\n" "$FAR" > "$XDB"
v80=$(xray_link vmess vina U9 80); v443=$(xray_link vmess vina U9)
assert_eq "VMess 80: port & tanpa TLS" "$(base64 -d <<<"${v80#vmess://}" | jq -r '"\(.port)|\(.tls)|\(.sni)"')" "80||"
assert_eq "VMess 443: tetap TLS" "$(base64 -d <<<"${v443#vmess://}" | jq -r '"\(.port)|\(.tls)"')" "443|tls"
for p in vless trojan; do l=$(xray_link $p vina U9 80); assert_contains "$p 80: tanpa TLS" "$l" "@vpn.contoh.com:80?"; assert_not_contains "$p 80: tanpa sni" "$l" "sni="; assert_contains "$p 443: tetap TLS" "$(xray_link $p vina U9)" "security=tls"; done
assert_contains "layar VMess: link non-TLS" "$(xray_show vina | strip)" "Link non-TLS"
# ---- halaman utama ----
export COLUMNS=44; svc_up() { [[ $1 != sshws ]]; }; cert_days() { echo 62; }; rm -f "$BACKUP_DIR"/*
out=$(dashboard menu | strip)
assert_contains "home: sshws mati terlihat" "$(tr -s ' ' <<<"$out")" "SSHWS : OFF"
assert_contains "home: belum ada backup" "$(tr -s ' ' <<<"$out")" "Belum ada backup"
assert_contains "home: tombol reboot" "$out" "(7) Reboot Server"
assert_contains "home: tombol exit" "$out" "(x) Exit"
assert_eq "home: muat 44 kolom" "$(maxlen <<<"$out")" 44
svc_up() { return 0; }; AUTOBACKUP=on; : > "$BACKUP_DIR/auto-backup-x"; touch -d '-5 days' "$BACKUP_DIR/auto-backup-x"
out=$(dashboard | strip)
assert_contains "home: umur backup"         "$out" "Backup otomatis macet"
assert_contains "home: backup basi diperingatkan" "$out" "Backup otomatis macet"
DOMAIN=subdomain-yang-sangat-panjang.contoh.co.id; out=$(dashboard | strip)
assert_eq "home: domain panjang tetap rapi" "$(maxlen <<<"$out")" 44
DOMAIN=vpn.contoh.com
# ---- nama usaha, protokol, trafik server ----
BRAND=""
nama_set "Susanto VPN & Co" >/dev/null
assert_eq "nama: tersimpan utuh" "$(source "$CONF"; echo "$BRAND")" "Susanto VPN & Co"
assert_contains "nama: jadi judul"      "$(dashboard | strip)" "[ Susanto VPN & Co - V$VERSION ]"
assert_contains "nama: di layar akun"   "$(ssh_info andi x "$FAR" 1 | strip)" "SCRIPT BY Susanto VPN & Co"
assert_eq "nama: karakter aneh ditolak" "$(nama_set 'a$(id)' >/dev/null 2>&1 || echo tolak)" tolak
nama_set "" >/dev/null
assert_contains "nama: kembali bawaan"  "$(dashboard | strip)" "TUNNEL MANAGER - V$VERSION"
printf "vless|a|U|%s|active|0|0\ntrojan|b|U|%s|active|0|0\ntrojan|c|U|%s|active|0|0\n" "$FAR" "$FAR" "$FAR" > "$XDB"
out=$(dashboard | strip | tr -s ' ')
assert_contains "home: jumlah akun Xray" "$out" "XRAY : 3"
assert_contains "home: jumlah online" "$out" "ONLINE : 0"
ip() { echo "default via 10.0.0.1 dev eth0"; }
vnstat() { echo "1;eth0;d;1;2;1073741824;9;m;1;2;5368709120;9;1;2;3"; }
out=$(dashboard | strip | tr -s ' ')
assert_contains "home: trafik server hari ini"  "$out" "TODAY : 1.00 GB"
assert_contains "home: trafik server bulan ini" "$out" "MONTH : 5.00 GB"
ip() { :; }; urut=$(dashboard menu | strip | grep -oE '^ \[ [A-Z]+' | awk '{print $2}' | tr '\n' ' ')
assert_contains "home: urutan bagian" "$urut" "SYSTEM SERVICE ACCOUNT WARNING MENU"
finish
