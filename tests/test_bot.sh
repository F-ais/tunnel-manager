#!/usr/bin/env bash
# Uji bot admin Telegram.
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"
setup
BOT_UNIT=$T/bot.service; SENT=$T/sent; : > "$SENT"
tg_send() { printf '%s\n' "$1" >> "$SENT"; }
bot_api() { printf '%s\n' "$*" >> "$SENT"; }
nama_isp() { echo "PT Contoh"; }; svc_up() { return 0; }; cert_days() { echo 60; }; xray_verify() { :; }
TG_TOKEN=123:abc; TG_CHAT=555

out=$(bot_cmd "/ssh Budi 30")
assert_contains "bot: akun SSH dibuat" "$out" "AKUN SSH"
assert_contains "bot: ada password"    "$out" "Password"
assert_true "bot: masuk database" 'db_has "$SSHDB" 1 budi'
assert_not_contains "bot: tanpa kode warna" "$out" $'\e['
assert_not_contains "bot: tanpa garis" "$out" "════"
out=$(bot_cmd "/vmess sari 30 100")
for x in "CREATE" "Kosongkan" "1.)" "Back"; do assert_not_contains "bot: tanpa sisa layar terminal ($x)" "$out" "$x"; done
assert_contains "bot: link VMess" "$out" "vmess://"
assert_eq "bot: protokol & kuota" "$(db_get "$XDB" 2 sari 1)|$(db_get "$XDB" 2 sari 6)" "vmess|107374182400"
bot_cmd "/vless vina 5" >/dev/null; bot_cmd "/trojan tono 5" >/dev/null
assert_eq "bot: VLESS & Trojan" "$(db_get "$XDB" 2 vina 1)|$(db_get "$XDB" 2 tono 1)" "vless|trojan"
assert_contains "bot: nama ganda ditolak" "$(bot_cmd "/ssh budi 30")" "sudah ada"
n=$(grep -c . "$SSHDB")
for p in '/ssh a;reboot 3' '/ssh $(id) 3' '/ssh andi 0' '/ssh andi 99999' '/ssh andi 3 x' '/hapus budi' 'halo'; do bot_cmd "$p" >/dev/null; done
assert_eq "bot: masukan salah tidak membuat akun" "$(grep -c . "$SSHDB")" "$n"
assert_contains "bot: trial SSH" "$(bot_cmd "/trial ssh")" "trial"
assert_contains "bot: trial VLESS 3 jam" "$(bot_cmd "/trial vless 3")" "vless://"
assert_contains "bot: cek" "$(bot_cmd "/cek sari")" "vmess://"
lama=$(db_get "$SSHDB" 1 budi 2)
assert_contains "bot: perpanjang" "$(bot_cmd "/perpanjang budi 10")" "Diperpanjang"
assert_eq "bot: tanggal maju 10 hari" "$(db_get "$SSHDB" 1 budi 2)" "$(date -d "$lama +10 days" +%F)"
bot_cmd "/vless budi 5" >/dev/null
assert_contains "bot: nama di dua jenis harus dipilih" "$(bot_cmd "/perpanjang budi 1")" "SSH dan Xray"
assert_contains "bot: status" "$(bot_cmd /status)" "Semua layanan aktif"

# ---- format HTML ----
: > "$SENT"; bot_kirim "$(tb "A<b>") & $(ts "x>y")"
assert_contains "bot: karakter khusus di-escape" "$(<"$SENT")" "text=<b>A&lt;b&gt;</b> &amp; <code>x&gt;y</code>"

# ---- hak akses ----
n=$(grep -c . "$SSHDB"); : > "$SENT"; now=$(date +%s)
bot_proses 999 999 "$now" "/ssh asing 3"
bot_proses 555 999 "$now" "/ssh asing 3"
bot_proses 555 555 "$((now - 600))" "/ssh basi 3"
assert_eq "bot: orang lain & pesan basi diabaikan" "$(grep -c . "$SSHDB")|$(wc -c < "$SENT")" "$n|0"
bot_proses 555 555 "$now" "/help"
assert_contains "bot: pemilik dijawab" "$(<"$SENT")" "/perpanjang"

# ---- putaran polling: tiap pesan sekali saja ----
echo 10 > "$BASE/bot.offset"; : > "$SENT"; BOT=on
bot_api() {
  if [[ -f $T/sekali ]]; then BOT=off; echo '{"ok":true,"result":[]}'; return; fi
  : > "$T/sekali"
  printf '{"ok":true,"result":[{"update_id":10,"message":{"chat":{"id":555},"from":{"id":555},"date":%s,"text":"/ssh polling 3"}}]}' "$(date +%s)"
}
load_conf() { [[ -f $T/sekali.2 ]] && BOT=off; [[ -f $T/sekali ]] && : > "$T/sekali.2"; return 0; }
bot_run
assert_true "bot: perintah dari polling dijalankan" 'db_has "$SSHDB" 1 polling'
assert_eq "bot: offset maju" "$(<"$BASE/bot.offset")" 11

# ---- tombol ----
: > "$SENT"; BOT_WAKTU=0; TG_CHAT=555
bot_api() { printf '%s\n' "$*" >> "$SENT"; }
bot_proses 555 555 "$(date +%s)" "/menu"
assert_contains "tombol: menu tampil" "$(<"$SENT")" '"callback_data":"m:ssh"'
ketik() { bot_proses 555 555 "$(date +%s)" "$1"; }
bot_klik m:ssh; ketik "Tombol1"; bot_klik d:30
assert_true "tombol: buat SSH" 'db_has "$SSHDB" 1 tombol1'
n=$(grep -c . "$SSHDB"); bot_klik d:30
assert_eq "tombol: tekan dua kali tidak menggandakan" "$(grep -c . "$SSHDB")" "$n"
bot_klik m:xray; bot_klik p:trojan; ketik tombol2; ketik 15; bot_klik q:50
assert_eq "tombol: buat Trojan" "$(db_get "$XDB" 2 tombol2 1)|$(db_get "$XDB" 2 tombol2 6)" "trojan|53687091200"
n=$(grep -c . "$XDB"); bot_klik m:trial; bot_klik t:vmess; bot_klik j:1
assert_eq "tombol: trial VMess" "$(grep -c . "$XDB")" "$((n + 1))"
lama=$(db_get "$SSHDB" 1 tombol1 2); bot_klik m:renew; ketik tombol1; bot_klik d:7
assert_eq "tombol: perpanjang" "$(db_get "$SSHDB" 1 tombol1 2)" "$(date -d "$lama +7 days" +%F)"
ketik /menu; bot_klik m:xray; bot_klik p:vless; ketik tombol1; ketik 5; ketik 0
lama=$(db_get "$SSHDB" 1 tombol1 2); xlama=$(db_get "$XDB" 2 tombol1 4)
bot_klik m:renew; ketik tombol1; bot_klik r:xray; bot_klik d:7
assert_eq "tombol: pilih Xray saja" "$(db_get "$SSHDB" 1 tombol1 2)|$(db_get "$XDB" 2 tombol1 4)" "$lama|$(date -d "$xlama +7 days" +%F)"
n=$(grep -c . "$SSHDB"); bot_klik m:ssh; bot_klik x; ketik batalkan; bot_klik d:30
assert_eq "tombol: batal" "$(grep -c . "$SSHDB")" "$n"
bot_klik m:ssh; ketik lama1; BOT_WAKTU=0; bot_klik d:30
assert_eq "tombol: kedaluwarsa setelah 5 menit" "$(grep -c . "$SSHDB")" "$n"
# klik dari polling, termasuk dari orang lain
: > "$SENT"; echo 20 > "$BASE/bot.offset"; rm -f "$T/sekali" "$T/sekali.2"; BOT=on
bot_api() {
  [[ $1 == getUpdates ]] || { printf '%s\n' "$*" >> "$SENT"; return; }
  if [[ -f $T/sekali ]]; then BOT=off; echo '{"ok":true,"result":[]}'; return; fi
  : > "$T/sekali"
  echo '{"ok":true,"result":[{"update_id":20,"callback_query":{"id":"a1","from":{"id":999},"data":"m:status","message":{"chat":{"id":555},"date":1}}},{"update_id":21,"callback_query":{"id":"a2","from":{"id":555},"data":"m:status","message":{"chat":{"id":555},"date":1}}}]}'
}
bot_run
assert_contains "tombol: klik pemilik dijawab" "$(<"$SENT")" "callback_query_id=a2"
assert_not_contains "tombol: klik orang lain ditolak" "$(<"$SENT")" "callback_query_id=a1"

# ---- aktif / mati ----
TG_CHAT=-100123
assert_contains "bot: chat grup ditolak" "$(bot_set on 2>&1)" "grup"
TG_CHAT=555; bot_set on >/dev/null 2>&1
assert_true "bot: layanan dibuat" '[[ -f $BOT_UNIT ]]'
bot_set off >/dev/null 2>&1
assert_true "bot: layanan dihapus" '[[ ! -f $BOT_UNIT ]]'
finish
