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
for p in '/ssh a;reboot 3' '/ssh $(id) 3' '/ssh andi 0' '/ssh andi 99999' '/ssh andi 3 x' '/hapus takada' 'halo'; do bot_cmd "$p" >/dev/null; done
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
assert_contains "tombol: menu tampil" "$(<"$SENT")" '"text":"🔐 Buat SSH"'
ketik() { bot_proses 555 555 "$(date +%s)" "$1"; }
bot_klik m:ssh; ketik "Tombol1"; bot_klik d:30
assert_true "tombol: buat SSH" 'db_has "$SSHDB" 1 tombol1'
n=$(grep -c . "$SSHDB"); bot_klik d:30
assert_eq "tombol: tekan dua kali tidak menggandakan" "$(grep -c . "$SSHDB")" "$n"
bot_klik m:xray; bot_klik p:trojan; ketik tombol2; ketik 15; bot_klik q:50
assert_eq "tombol: buat Trojan" "$(db_get "$XDB" 2 tombol2 1)|$(db_get "$XDB" 2 tombol2 6)" "trojan|53687091200"
n=$(grep -c . "$XDB"); bot_klik m:trial; bot_klik t:vmess; bot_klik j:1
assert_eq "tombol: trial VMess" "$(grep -c . "$XDB")" "$((n + 1))"
lama=$(db_get "$SSHDB" 1 tombol1 2); bot_klik m:renew; bot_klik k:ssh; ketik tombol1; bot_klik d:7
assert_eq "tombol: perpanjang" "$(db_get "$SSHDB" 1 tombol1 2)" "$(date -d "$lama +7 days" +%F)"
ketik /menu; bot_klik m:xray; bot_klik p:vless; ketik tombol1; ketik 5; ketik 0
lama=$(db_get "$SSHDB" 1 tombol1 2); xlama=$(db_get "$XDB" 2 tombol1 4)
bot_klik m:renew; bot_klik k:xray; ketik tombol1; bot_klik d:7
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

# ---- info, kelola, server ----
bot_api() { printf '%s\n' "$*" >> "$SENT"; }; BOT_WAKTU=0; BOT_MSG=""
assert_contains "info: daftar akun" "$(bot_cmd /akun)" "tombol1"
assert_contains "info: online" "$(bot_cmd /online)" "Xray online"
assert_contains "info: trafik" "$(bot_cmd /trafik)" "Trafik Xray"
ketik "/ssh kelola 30"
bot_cmd "/limit kelola 4" >/dev/null; assert_eq "kelola: limit" "$(db_get "$SSHDB" 1 kelola 3)" 4
bot_cmd "/kunci kelola" >/dev/null; assert_eq "kelola: kunci" "$(db_get "$SSHDB" 1 kelola 4)" locked
bot_cmd "/buka kelola" >/dev/null; assert_eq "kelola: buka" "$(db_get "$SSHDB" 1 kelola 4)" active
bot_cmd "/vmess kuotaku 30" >/dev/null; bot_cmd "/kuota kuotaku 5" >/dev/null
assert_eq "kelola: kuota" "$(db_get "$XDB" 2 kuotaku 6)" 5368709120
bot_cmd "/kunci kuotaku" >/dev/null; assert_eq "kelola: kunci Xray" "$(db_get "$XDB" 2 kuotaku 5)" locked
bot_cmd "/buka kuotaku" >/dev/null; assert_eq "kelola: buka Xray" "$(db_get "$XDB" 2 kuotaku 5)" active
ketik "/hapus kelola"; assert_true "hapus: belum terhapus sebelum Ya" 'db_has "$SSHDB" 1 kelola'
lama_ya="y:$BOT_KODE"; bot_klik x; bot_klik "$lama_ya"
assert_true "hapus: Ya lama setelah batal diabaikan" 'db_has "$SSHDB" 1 kelola'
ketik "/hapus kelola"; bot_klik "$lama_ya"
assert_true "hapus: Ya lama tidak mengonfirmasi yang baru" 'db_has "$SSHDB" 1 kelola'
ketik "/hapus kelola"; bot_klik "y:$BOT_KODE"
assert_true "hapus: terhapus setelah Ya" '! db_has "$SSHDB" 1 kelola'
bot_klik a:hapus; bot_klik k:xray; ketik kuotaku; bot_klik "y:$BOT_KODE"
assert_true "tombol: hapus Xray" '! db_has "$XDB" 2 kuotaku'
: > "$CALLS"; bot_klik m:restart; bot_klik s:nginx
assert_not_contains "restart: menunggu konfirmasi" "$(<"$CALLS")" "restart nginx"
bot_klik "y:$BOT_KODE"; assert_contains "restart: dijalankan" "$(<"$CALLS")" "restart nginx"
BACKUP_PASS=$T/bpass
assert_contains "backup: tanpa passphrase ditolak" "$(bot_cmd /backup)" "belum diatur"
echo rahasia > "$BACKUP_PASS"; tg_send_file() { echo "$1" >> "$T/file"; }
assert_contains "backup: terkirim" "$(bot_cmd /backup)" "terkirim"
assert_contains "backup: terenkripsi" "$(<"$T/file")" ".enc"
: > "$SENT"; BOT_MSG=77; bot_klik m:info
assert_contains "tombol: pesan diedit di tempat" "$(<"$SENT")" "editMessageText 10 -d message_id=77"

# ---- chat rapi ----
N_ID=100
: > "$T/nid"
bot_api() {   # tiap sendMessage mendapat id baru (lewat berkas karena dipanggil di subshell)
  printf '%s\n' "$*" >> "$SENT"
  [[ $1 == sendMessage ]] && { echo >> "$T/nid"; echo "{\"ok\":true,\"result\":{\"message_id\":$((100 + $(wc -l < "$T/nid")))}}"; }
}
BOT_SAMPAH=(); BOT_SEMENTARA=(); BOT_MSG=""
dihapus() { grep -o 'message_ids=\[[0-9,]*\]' "$SENT" | grep -o '[0-9]*' | tr '\n' ' '; }
: > "$SENT"; bot_klik m:ssh; p1=${BOT_SAMPAH[0]}
BOT_MASUK=900; ketik rapi1; p2=${BOT_SAMPAH[0]}
assert_contains "rapi: pertanyaan & ketikan lama dihapus" " $(dihapus)" " $p1 900 "
: > "$SENT"; bot_klik d:30
assert_contains "rapi: pertanyaan terakhir dihapus" " $(dihapus)" " $p2 "
assert_eq "rapi: kartu akun disimpan" "${#BOT_SEMENTARA[@]}" 0
: > "$SENT"; bot_klik c:akun:ssh; s1=${BOT_SEMENTARA[0]}
assert_true "rapi: daftar bersifat sementara" '[[ -n $s1 ]]'
: > "$SENT"; bot_klik m:info
assert_contains "rapi: daftar dihapus pada tindakan berikutnya" " $(dihapus)" " $s1 "
BOT_MASUK=901; : > "$SENT"; ketik "/ssh x 0"
assert_true "rapi: pesan salah bersifat sementara" '(( ${#BOT_SEMENTARA[@]} ))'
assert_contains "rapi: ketikan perintah dihapus" " $(dihapus)" " 901 "

# ---- pilih akun lewat tombol ----
: > "$SSHDB"; : > "$XDB"; : > "$SYSUSERS"
for i in 01 02 03 04 05 06 07 08 09 10; do bot_cmd "/ssh pilih$i 30" >/dev/null; done
BOT_SAMPAH=(); BOT_SEMENTARA=(); BOT_MSG=""; BOT_WAKTU=0
: > "$SENT"; bot_klik m:cek; bot_klik k:ssh
assert_contains "pilih: tombol akun" "$(<"$SENT")" '"callback_data":"u:pilih01"'
assert_not_contains "pilih: maksimal 8 per halaman" "$(<"$SENT")" '"u:pilih09"'
: > "$SENT"; bot_klik g:1; assert_contains "pilih: halaman 2" "$(<"$SENT")" '"u:pilih09"'
: > "$SENT"; bot_klik u:pilih09; assert_contains "pilih: cek lewat tombol" "$(<"$SENT")" "AKUN SSH"
bot_cmd "/kunci pilih02" >/dev/null
assert_eq "pilih: buka hanya yang terkunci" "$(bot_nama /buka)" pilih02
assert_not_contains "pilih: kunci hanya yang aktif" "$(bot_nama /kunci)" pilih02
bot_klik m:renew; bot_klik k:ssh; bot_klik u:pilih03; lama=$(db_get "$SSHDB" 1 pilih03 2); bot_klik d:7
assert_eq "pilih: perpanjang lewat tombol" "$(db_get "$SSHDB" 1 pilih03 2)" "$(date -d "$lama +7 days" +%F)"

# ---- tombol di notifikasi ----
BOT=on
assert_contains "notif: ada tombol" "$(tg_aksi_renew ssh pilih04)" '"callback_data":"w:ssh:pilih04"'
BOT=off; assert_eq "notif: tanpa tombol bila bot mati" "$(tg_aksi_renew ssh pilih04)" ""
lama=$(db_get "$SSHDB" 1 pilih04 2); : > "$SENT"; BOT_MSG=555; bot_klik w:ssh:pilih04
assert_eq "notif: menunggu konfirmasi" "$(db_get "$SSHDB" 1 pilih04 2)" "$lama"
assert_not_contains "notif: pesan notifikasi tidak diubah" "$(<"$SENT")" "message_id=555"
bot_klik "y:$BOT_KODE"
assert_eq "notif: diperpanjang 30 hari" "$(db_get "$SSHDB" 1 pilih04 2)" "$(date -d "$lama +30 days" +%F)"
lama=$(db_get "$SSHDB" 1 pilih05 2); bot_klik h:ssh:pilih05; bot_klik d:60
assert_eq "notif: hari lain" "$(db_get "$SSHDB" 1 pilih05 2)" "$(date -d "$lama +60 days" +%F)"
: > "$SENT"; bot_klik w:ssh:hilang; assert_contains "notif: akun sudah dihapus" "$(<"$SENT")" "sudah tidak ada"

# ---- SSH & Xray terpisah ----
bot_cmd "/vmess hanyax 30" >/dev/null; bot_cmd "/vmess pilih01 30" >/dev/null; BOT_MSG=""
: > "$SENT"; bot_klik c:akun:ssh
assert_not_contains "pisah: daftar SSH tanpa Xray" "$(<"$SENT")" "Akun Xray"
: > "$SENT"; bot_klik c:akun:xray
assert_not_contains "pisah: daftar Xray tanpa SSH" "$(<"$SENT")" "Akun SSH"
: > "$SENT"; bot_klik m:cek; bot_klik k:xray
assert_contains "pisah: tombol akun Xray" "$(<"$SENT")" '"u:hanyax"'
assert_not_contains "pisah: tanpa akun SSH" "$(<"$SENT")" '"u:pilih05"'
: > "$SENT"; bot_klik u:pilih01
assert_not_contains "pisah: cek Xray tanpa kartu SSH" "$(<"$SENT")" "AKUN SSH"
: > "$SENT"; ketik "/cek pilih01"
assert_eq "pisah: cek ketik jadi dua pesan" "$(grep -c parse_mode=HTML "$SENT")" 2

# ---- urutan, ringkasan, Kembali, aksi ----
: > "$SSHDB"; : > "$XDB"; : > "$SYSUSERS"; BOT_MSG=""; BOT_WAKTU=0
bot_cmd "/ssh lama 60" >/dev/null; bot_cmd "/ssh segera 2" >/dev/null
out=$(bot_cmd "/akun ssh")
assert_true "urut: yang cepat habis di atas" '[[ $out == *segera*lama* ]]'
assert_contains "urut: tanda hampir habis" "$out" "⚠️"
r=$(bot_ringkas); assert_contains "ringkasan: jumlah akun" "$r" "SSH: 2 akun"
assert_contains "ringkasan: hampir habis" "$r" "1 akun habis dalam 7 hari"
bot_klik m:cek; bot_klik k:ssh; bot_klik b; assert_eq "kembali: ke pilih jenis" "$BOT_TUNGGU" pilihjenis
bot_klik k:ssh; bot_klik u:lama; assert_contains "aksi: tombol di detail" "$(<"$SENT")" '"e:renew:ssh:lama"'
bot_klik e:renew:ssh:lama; assert_eq "aksi: minta hari" "$BOT_TUNGGU" hari
bot_klik b; assert_eq "kembali: ke pilih akun" "$BOT_TUNGGU|$BOT_ALUR|$BOT_JENIS" "user|/perpanjang|ssh"
bot_klik m:ssh; ketik baru1; bot_klik b; assert_eq "kembali: dari hari ke username" "$BOT_TUNGGU|$BOT_ALUR" "user|/ssh"
bot_klik x; ketik "/vmess sementara 5"; bot_klik m:xray; bot_klik p:vmess; ketik baru2; ketik 5; bot_klik b
assert_eq "kembali: dari kuota ke hari" "$BOT_TUNGGU|$BOT_ALUR" "hari|/vmess baru2"
bot_klik x; bot_klik e:kunci:ssh:lama; bot_klik "y:$BOT_KODE"; assert_eq "aksi: kunci" "$(db_get "$SSHDB" 1 lama 4)" locked
bot_klik e:buka:ssh:lama; assert_eq "aksi: buka" "$(db_get "$SSHDB" 1 lama 4)" active
bot_klik e:limit:ssh:lama; bot_klik n:3; assert_eq "aksi: limit" "$(db_get "$SSHDB" 1 lama 3)" 3
bot_klik e:hapus:ssh:lama; assert_true "aksi: hapus menunggu Ya" 'db_has "$SSHDB" 1 lama'
bot_klik "y:$BOT_KODE"; assert_true "aksi: terhapus" '! db_has "$SSHDB" 1 lama'
: > "$SENT"; bot_klik e:renew:ssh:lama; assert_contains "aksi: akun hilang" "$(<"$SENT")" "sudah tidak ada"

# ---- keyboard bawah & garis pelebar ----
BOT_MSG=""; BOT_WAKTU=0; : > "$SENT"; ketik "/menu"
assert_contains "papan: keyboard dipasang" "$(<"$SENT")" '"is_persistent":false'
assert_not_contains "papan: menu tanpa garis" "$(<"$SENT")" "━━━━"
for x in "🔐 Buat SSH|user" "🚀 Buat Xray|proto" "⏱ Trial|tipe" "🔍 Cek akun|pilihjenis" "📅 Perpanjang|pilihjenis"; do
  ketik "${x%|*}"; assert_eq "papan: ${x%|*}" "$BOT_TUNGGU" "${x#*|}"
done
for x in "📊 Status|TLS" "👥 Info|c:akun:ssh" "🛠 Kelola|a:kunci" "⚙️ Server|m:restart"; do
  : > "$SENT"; ketik "${x%|*}"; assert_contains "papan: ${x%|*}" "$(<"$SENT")" "${x#*|}"
done
ketik "🔐 Buat SSH"; ketik "📊 Status"; assert_eq "papan: tombol menu membatalkan isian" "$BOT_TUNGGU" ""

# ---- aktif / mati ----
TG_CHAT=-100123
assert_contains "bot: chat grup ditolak" "$(bot_set on 2>&1)" "grup"
TG_CHAT=555; bot_set on >/dev/null 2>&1
assert_true "bot: layanan dibuat" '[[ -f $BOT_UNIT ]]'
bot_set off >/dev/null 2>&1
assert_true "bot: layanan dihapus" '[[ ! -f $BOT_UNIT ]]'
finish
