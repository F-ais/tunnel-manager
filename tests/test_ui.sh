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
assert_contains "dasbor: SSH hampir kadaluarsa"  "$out" "budi (besok)"
assert_contains "dasbor: SSH 3 hari"             "$out" "sari (3 hari)"
assert_contains "dasbor: kuota hampir habis"     "$out" "siti (95%)"
assert_contains "dasbor: kuota habis"            "$out" "Xray kuota habis: dewi"
assert_contains "dasbor: tabel akun"             "$(tr -s ' ' <<<"$out")" "TOTAL AKTIF KUNCI HABIS ONLINE"
assert_contains "dasbor: trafik harian"          "$out" "Trafik Xray"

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
assert_eq "bar 50%: 5 blok terisi" "$(mkbar 50 10 | strip | tr -cd '█' | wc -m | tr -d ' ')" 5
assert_eq "bar >100% dibatasi"     "$(mkbar 500 10 | strip | tr -cd '█' | wc -m | tr -d ' ')" 10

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
finish
