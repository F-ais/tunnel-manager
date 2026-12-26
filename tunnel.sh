#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =====================================================================
#  TUNNEL MANAGER v2  -  manajemen akun SSH & Xray
#  OS     : Debian 11/12, Ubuntu 20.04/22.04/24.04
#
#  Layanan:
#    - OpenSSH (port sshd) + Dropbear (109, 143)
#    - SSH over WebSocket  : wss://DOMAIN:443/ssh-ws dan ws://DOMAIN:80/ssh-ws
#    - Xray VLESS/VMess/Trojan over WebSocket+TLS (443, via Nginx)
#
#  Pakai:
#    bash tunnel.sh install   pasang semua layanan (menanyakan domain & email)
#    bash tunnel.sh install DOMAIN EMAIL [--yes]   pasang tanpa pertanyaan (non-interaktif)
#    bash tunnel.sh upgrade   naikkan instalasi v1 ke v2 (akun tetap aman)
#    tunnel                   buka menu
#    tunnel info              tampilkan dasbor ringkasan saja
#    tunnel nama "NAMA"       ganti judul dengan nama usaha (kosong = bawaan)
#    tunnel fix               periksa & perbaiki Xray yang mati
#    tunnel motd on|off       dasbor otomatis saat login root (default: on)
#  Menu: SSH Account, Xray Account, Telegram, Backup & Restore, Logs, Settings
#  Per akun: info, reset kredensial, akun trial, trafik per akun (Xray); blokir torrent (Xray)
#    tunnel cron              dipanggil otomatis tiap 5 menit
#    tunnel watchdog [on|off] periksa layanan & hidupkan yang mati (cron tiap menit)
#    tunnel report            kirim laporan ringkas ke Telegram sekarang
#    tunnel autobackup        backup terjadwal (diatur di menu Backup & Restore)
#    tunnel uninstall [--yes] lepas Tunnel Manager dari VPS
# =====================================================================
set -u
shopt -s extglob   # dipakai bingkai() untuk menghitung lebar tanpa kode warna

VERSION=4.28
BASE=/etc/tunnel
CONF=$BASE/tunnel.conf
SSHDB=$BASE/ssh.db          # user|exp|limit|status
XDB=$BASE/xray.db           # proto|user|secret|exp|status|quota_bytes|used_bytes
XCFG=/usr/local/etc/xray/config.json
XLOGDIR=/var/log/xray
XLOG=$XLOGDIR/access.log
XRAY_WAIT=${XRAY_WAIT:-1}   # detik menunggu Xray start setelah restart
NGINX_CONF=/etc/nginx/conf.d/tunnel.conf
BIN=/usr/local/bin/tunnel
TRAFFIC=$BASE/traffic.db    # tanggal|total_byte (trafik Xray harian, simpan 14 hari)
MOTD_FILE=/etc/profile.d/tunnel-motd.sh
BACKUP_DIR=/root/tunnel-backup
TRIALDB=$BASE/trial.db      # user|jenis|epoch_kadaluarsa (akun trial)
USAGE=$BASE/usage.db        # tanggal:user|byte (trafik Xray per akun, simpan 14 hari)
TRIAL_QUOTA_GB=1            # kuota akun trial Xray
SERVICES=(ssh dropbear nginx xray sshws cron fail2ban)
LOG=/var/log/tunnel.log
LOCK=/var/lock/tunnel.lock
CRON_FILE=/etc/cron.d/tunnel
SSHD_DROPIN=/etc/ssh/sshd_config.d/00-tunnel.conf   # 00: OpenSSH memakai nilai yang dibaca pertama
XRAY_LOGROTATE=/etc/logrotate.d/xray
CERT_HOOK=/etc/letsencrypt/renewal-hooks/deploy/nginx.sh
NGINX_DEFAULT=/etc/nginx/sites-available/default
NGINX_DEFAULT_LINK=/etc/nginx/sites-enabled/default
ROOT_KEYS=/root/.ssh/authorized_keys
BACKUP_PASS=$BASE/backup.pass   # passphrase backup otomatis (600, tidak ikut di-backup)
AUTOBACKUP_KEEP=7
RESETDB=$BASE/reset.db      # user|tanggal(1-28)|bulan_reset_terakhir
IPDB=$BASE/iplimit.db       # user|maks_ip
NGINX_ERRLOG=/var/log/nginx/error.log
SSHWS_BIN=/usr/local/bin/tunnel-sshws
SSHWS_UNIT=/etc/systemd/system/sshws.service
DEFAULT_LIMIT=2             # batas login SSH bersamaan (0 = tanpa batas)
ACTIVE_WINDOW=5             # menit, jendela "aktif" untuk cek login Xray
API_PORT=10085              # Xray stats API (hanya 127.0.0.1)
SSHWS_PORT=10004            # inbound SSH-WS (hanya 127.0.0.1)
DB_PORTS=(109 143)          # port Dropbear (bisa diganti lewat menu Settings > Dropbear Port)
DROPBEAR_DEFAULT=/etc/default/dropbear
F2B_JAIL=/etc/fail2ban/jail.d/tunnel-dropbear.local
F2B_FILTER=/etc/fail2ban/filter.d/tunnel-dropbear.conf

# Palet tampilan (256 warna). Set NO_COLOR=1 untuk mematikan semua warna.
if [[ -z ${NO_COLOR:-} ]]; then
  R=$'\e[38;5;203m'; G=$'\e[38;5;78m'; Y=$'\e[38;5;221m'; C=$'\e[38;5;45m'
  D=$'\e[38;5;247m'; B=$'\e[1m'; N=$'\e[0m'; J=$'\e[48;5;24m\e[38;5;231m'   # J = blok judul
else
  R=""; G=""; Y=""; C=""; D=""; B=""; N=""; J=""
fi
PILIH=" ${G}Select Menu :${N} "

msg()  { echo -e " ${G}✔${N} $*"; }
warn() { echo -e " ${Y}▲${N} $*"; }
err()  { echo -e " ${R}✖${N} $*" >&2; }
langkah() { echo -e "\n ${C}${B}[$1]${N} ${B}$2${N}"; }   # penanda tahap pemasangan
log()  { echo "$(date '+%F %T') $*" >> "$LOG"; }
pause(){ read -rp " ${G}Tekan Enter untuk kembali ke menu...${N}" _; }
today(){ date +%F; }
batal(){ echo " ${D}Dibatalkan.${N}"; return 1; }
need_root() { [[ $EUID -eq 0 ]] || { err "Jalankan sebagai root."; exit 1; }; }

load_db_ports() {   # DB_PORTS dari conf (DROPBEAR_PORTS="109 143"); bila rusak, kembali ke bawaan
  local -a p=()
  if [[ -n ${DROPBEAR_PORTS:-} ]]; then
    read -ra p <<<"$DROPBEAR_PORTS"
    if (( ${#p[@]} == 2 )) && [[ ${p[0]} =~ ^[0-9]+$ && ${p[1]} =~ ^[0-9]+$ ]]; then DB_PORTS=("${p[@]}"); fi
  fi
  return 0
}
load_conf() {
  DOMAIN=""; EMAIL=""; TG_TOKEN=""; TG_CHAT=""; MOTD=""; TORRENT=""; DROPBEAR_PORTS=""
  WATCHDOG=""; AUTOBACKUP=""; REPORT=""; BRAND=""; KONTAK=""; TENGGANG=${TENGGANG_BAWAAN:-3}; BOT=""
  # shellcheck disable=SC1090
  [[ -f $CONF ]] && source "$CONF"
  load_db_ports
  return 0
}
conf_set() {   # conf_set KEY VALUE
  mkdir -p "$BASE"; touch "$CONF"; chmod 600 "$CONF"
  grep -v "^$1=" "$CONF" > "$CONF.tmp"
  printf '%s=%q\n' "$1" "$2" >> "$CONF.tmp"
  cat "$CONF.tmp" > "$CONF"; rm -f "$CONF.tmp"
}

# ---------------------------------------------------------------------
#  Telegram
# ---------------------------------------------------------------------
tg_send() {
  [[ -n ${TG_TOKEN:-} && -n ${TG_CHAT:-} ]] || return 0
  printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$TG_TOKEN" \
    | curl -s -m 8 -o /dev/null -K - -d "chat_id=$TG_CHAT" --data-urlencode "text=$1" ${2:+--data-urlencode "reply_markup=$2"} || true
}
tg_send_file() {   # tg_send_file <file> <keterangan>
  [[ -n ${TG_TOKEN:-} && -n ${TG_CHAT:-} ]] || return 1
  printf 'url = "https://api.telegram.org/bot%s/sendDocument"\n' "$TG_TOKEN" \
    | curl -s -m 120 -K - -F "chat_id=$TG_CHAT" -F "caption=$2" -F "document=@$1" \
    | jq -e .ok >/dev/null 2>&1
}
tg_once() {    # tg_once <kunci> <detik> <pesan>   -> kirim maksimal sekali per TTL
  local f=$BASE/.tgonce now last; now=$(date +%s); touch "$f"
  last=$(awk -v k="$1" '$1==k{print $2}' "$f")
  if [[ -n $last ]] && (( now - last < $2 )); then return 0; fi
  { grep -v "^$1 " "$f"; echo "$1 $now"; } > "$f.tmp"; cat "$f.tmp" > "$f"; rm -f "$f.tmp"
  tg_send "[${DOMAIN:-$(hostname)}] $3" "${4:-}"
}
tg_aksi_renew() {   # tg_aksi_renew <ssh|xray> <user>  -> tombol untuk notifikasi (hanya bila bot admin aktif)
  [[ ${BOT:-off} == on && ${TG_CHAT:-} =~ ^[0-9]+$ ]] && ! is_trial "$2" || return 0
  printf '{"inline_keyboard":[[{"text":"📅 Perpanjang 30 hari","callback_data":"w:%s:%s"},{"text":"Hari lain","callback_data":"h:%s:%s"}]]}' "$1" "$2" "$1" "$2"
}
evt() { log "$*"; tg_send "[${DOMAIN:-$(hostname)}] $*"; }   # catat + kirim ke Telegram

# ---------- bot admin Telegram (menerima perintah hanya dari chat ID pemilik) ----------
BOT_UNIT=/etc/systemd/system/tunnel-bot.service

bot_api() {   # bot_api <method> <batas-detik> [argumen curl]  -> token tidak muncul di daftar proses
  local m=$1 t=$2; shift 2
  printf 'url = "https://api.telegram.org/bot%s/%s"\n' "$TG_TOKEN" "$m" | curl -s -m "$t" -K - "$@"
}

bot_bantuan() {
  cat <<'H'
❓ Bantuan
Pakai tombol di bawah layar (/menu), atau ketik perintah.

➕ Buat akun
/ssh user hari [batas-login]
/vmess user hari [kuota-GB]
/vless user hari [kuota-GB]
/trojan user hari [kuota-GB]
/trial ssh|vmess|vless|trojan [1|3|24]  (jam)

👤 Kelola akun
/cek user [ssh|xray]
/perpanjang user hari [ssh|xray]
/kunci user [ssh|xray]
/buka user [ssh|xray]
/hapus user [ssh|xray]
/reset user [ssh|xray]  (password/UUID baru)
/limit user jumlah  (batas login SSH)
/kuota user GB  (kuota Xray)

📊 Pantau
/akun [ssh|xray]  daftar akun
/habis  akun habis dalam 7 hari
/online [ssh|xray]  user yang sedang login
/trafik  pemakaian Xray
/status

⚙️ Server
/restart layanan|semua
/backup  (kirim backup terenkripsi)

/kunci, /hapus, /reset, /restart, dan /backup selalu minta konfirmasi.
Contoh: /ssh budi 30
H
}

# ---------- bot: kartu khusus Telegram ----------
# Penanda \x01..\x02 = tebal, \x03..\x04 = teks sekali-ketuk-salin; diubah jadi HTML saat dikirim (setelah di-escape).
tb() { printf '\001%s\002' "$1"; }
ts() { printf '\003%s\004' "$1"; }

bot_bulan() { sed 's/May/Mei/g;s/Aug/Agu/g;s/Oct/Okt/g;s/Dec/Des/g'; }
bot_tgl() { LC_ALL=C date -d "$1" "${2:-+%d %b %Y}" | bot_bulan; }   # bot_tgl <tanggal> [format]

bot_masa() {   # bot_masa <user> <exp>
  local n t
  n=$(bot_sisa "$2")
  t=$(masa_berlaku "$1" "$2" | bot_bulan); [[ $t == "$2" ]] && t=$(bot_tgl "$2")
  if (( n < 0 )); then echo "📅 Berlaku s/d $(tb "$t") (lewat $(( -n )) hari)"; else echo "📅 Berlaku s/d $(tb "$t") ($n hari)"; fi
}

bot_toko() { echo "${BRAND:-TUNNEL MANAGER}"; }
bot_kaki_toko() {   # ajakan perpanjang di bawah kartu; hanya bila kontak diisi
  [[ -z ${KONTAK:-} ]] || printf '\n💬 Perpanjang atau bantuan: %s\n' "$KONTAK"
}

bot_kartu_ssh() {   # user pass exp limit
  local lim=$4 db="${DB_PORTS[*]}"
  [[ $lim == 0 ]] && lim="tanpa batas"
  echo "✨ $(tb "$(bot_toko)")"
  echo "🔐 $(tb "AKUN SSH")"
  echo "──────────"
  echo "👤 Username: $(ts "$1")"
  [[ -n $2 ]] && echo "🔑 Password: $(ts "$2")"
  echo "🌐 Domain: $(ts "$DOMAIN")"
  echo "👥 Batas login: $lim"
  [[ -n ${INFO_STATUS:-} ]] && echo "📌 Status: $INFO_STATUS"
  echo "──────────"
  echo "$(tb "Port")"
  echo "TLS 443 · non-TLS 80"
  echo "OpenSSH $(ssh_port) · Dropbear ${db// /, }"
  echo "Path WS: $(ts /ssh-ws)"
  if [[ -n $2 ]]; then
    echo "──────────"
    echo "$(tb "Port 443")"; ts "$DOMAIN:443@$1:$2"; echo
    echo "$(tb "Port 80")";  ts "$DOMAIN:80@$1:$2"; echo
  fi
  echo "$(tb "Payload WS")"; ts "GET / HTTP/1.1[crlf]Host: ${DOMAIN}[crlf]Upgrade: websocket[crlf][crlf]"; echo
  echo "──────────"
  bot_masa "$1" "$3"
  bot_kaki_toko
}

bot_kartu_xray() {   # user
  local p s exp q used st
  p=$(db_get "$XDB" 2 "$1" 1); s=$(db_get "$XDB" 2 "$1" 3); exp=$(db_get "$XDB" 2 "$1" 4); st=$(db_get "$XDB" 2 "$1" 5)
  q=$(db_get "$XDB" 2 "$1" 6); used=$(db_get "$XDB" 2 "$1" 7)
  echo "✨ $(tb "$(bot_toko)")"
  echo "🚀 $(tb "AKUN ${p^^}")"
  echo "──────────"
  echo "👤 Username: $(ts "$1")"
  echo "🌐 Domain: $(ts "$DOMAIN")"
  if [[ $p == trojan ]]; then echo "🔑 Password: $(ts "$s")"; else echo "🔑 UUID: $(ts "$s")"; fi
  echo "📊 Kuota: $(qtxt "$q" "$used")"
  echo "📌 Status: $st"
  echo "──────────"
  echo "Port TLS 443 · non-TLS 80"
  echo "Network ws · Path $(ts "/$p")"
  echo "──────────"
  echo "$(tb "Link TLS (443)")";    ts "$(xray_link "$p" "$1" "$s")"; echo
  echo "──────────"
  echo "$(tb "Link non-TLS (80)")"; ts "$(xray_link "$p" "$1" "$s" 80)"; echo
  echo "──────────"
  bot_masa "$1" "$exp"
  bot_kaki_toko
}

bot_kartu_renew() {   # user hari exp-lama exp-baru
  echo "✅ $(tb "Diperpanjang")"
  echo "👤 Username: $(ts "$1")"
  echo "➕ Tambah: $2 hari"
  echo "📅 Sebelumnya: $(bot_tgl "$3")"
  echo "📅 Sekarang: $(tb "$(bot_tgl "$4")")"
}

bot_env() {   # dipakai di dalam subshell: tanpa warna, tanpa notifikasi ganda
  R=""; G=""; Y=""; C=""; D=""; B=""; N=""; J=""; COLUMNS=60
  evt() { log "(bot) $*"; }
  # di dalam subshell ini, layar terminal diganti kartu Telegram
  kepala() { :; }; kaki() { :; }; kembali() { :; }; garis_akun() { :; }
  pilih_proto() { local pc; read -r pc; case $pc in 1) PROTO=vmess;; 2) PROTO=vless;; 3) PROTO=trojan;; *) return 1;; esac; }
  ssh_info() { bot_kartu_ssh "$@"; }
  xray_show() { bot_kartu_xray "$@"; }
  ringkas_renew() { bot_kartu_renew "$@"; }
  msg()  { echo "✅ $*"; }
  warn() { echo "⚠️ $*"; }
  err()  { echo "❌ $*"; }
}

bot_rapikan() {   # buang sisa isian terminal & baris kosong
  sed -E -e '/Kosongkan lalu Enter/d' -e '/^ *\[1\] 1 hour/d' -e '/^ *✅ Akun (SSH|Xray) dibuat:$/d' \
         -e 's/^ //' -e '/^[[:space:]]*$/d'
}

bot_bar() {   # bot_bar <persen>  -> ▰▰▰▱▱▱▱▱▱▱ 30%
  local p=${1:-0} i out=""
  [[ $p =~ ^[0-9]+$ ]] || { echo "-"; return; }
  for (( i = 0; i < 10; i++ )); do if (( i * 10 + 5 <= p )); then out+="▰"; else out+="▱"; fi; done
  echo "$out ${p}%"
}

bot_disk() { df -P / | awk 'NR==2{sub(/%/,"",$5); print $5}'; }   # persen terpakai
bot_ram() { awk '/^MemTotal/{t=$2} /^MemAvailable/{a=$2} END{if(t) printf "%d", (t-a)*100/t}' /proc/meminfo; }
bot_cpu() {   # persen CPU terpakai, dari dua cuplikan /proc/stat berjarak setengah detik
  local a b
  a=$(awk '/^cpu /{t=0; for(i=2;i<=9;i++) t+=$i; print t, $5+$6}' /proc/stat); sleep 0.5
  b=$(awk '/^cpu /{t=0; for(i=2;i<=9;i++) t+=$i; print t, $5+$6}' /proc/stat)
  awk -v a="$a" -v b="$b" 'BEGIN{split(a,x," "); split(b,y," "); t=y[1]-x[1]; if(t>0) printf "%d", (t-(y[2]-x[2]))*100/t; else print 0}'
}
bot_spek() {   # "2 vCPU · 2.0 GB RAM · 40 GB disk" lalu nama OS
  local ram disk os
  ram=$(awk '/^MemTotal/{printf "%.1f", $2/1048576}' /proc/meminfo)
  disk=$(df -Pk / | awk 'NR==2{printf "%.0f", $2/1048576}')
  os=$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-}")
  echo "$(nproc) vCPU · $ram GB RAM · $disk GB disk"
  [[ -z $os ]] || echo "$os"
}

bot_status() {
  local sv sc n=0 i=0 baris="" disk ram up
  sc=$(cert_days)
  disk=$(bot_disk); ram=$(bot_ram)
  up=$(uptime -p 2>/dev/null)
  echo "🖥 $(tb "${DOMAIN:-$(hostname)}")"
  [[ -z $up ]] || echo "⏲ Aktif $(lama_aktif "$up")"
  echo "──────────"
  for sv in "${SERVICES[@]}"; do
    if svc_up "$sv"; then baris+="🟢 $sv   "; else baris+="🔴 $sv   "; n=$(( n + 1 )); fi
    i=$(( i + 1 ))
    if (( i % 3 == 0 || i == ${#SERVICES[@]} )); then echo "$baris"; baris=""; fi
  done
  if (( n )); then echo "❌ $(tb "$n layanan mati") (⚙️ Server → Restart)"; else echo "✅ Semua layanan aktif"; fi
  echo "──────────"
  echo "⚙️ $(tb "Spesifikasi")"
  bot_spek
  echo "──────────"
  echo "🔲 CPU   $(bot_bar "$(bot_cpu)")"
  echo "🧠 RAM   $(bot_bar "$ram")"
  echo "💾 Disk  $(bot_bar "$disk")"
  echo "🔒 TLS   ${sc:--} hari lagi"
  echo "──────────"
  echo "👥 Akun SSH: $(grep -c . "$SSHDB") · Xray: $(grep -c . "$XDB")"
}

# ---------- bot: masa aktif ----------
bot_nj() { if [[ $1 == ssh ]]; then echo SSH; else echo Xray; fi; }
bot_sisa() {   # bot_sisa <tanggal>  -> jumlah hari dari hari ini
  local d=$(( $(date -d "$1" +%s) - $(date -d "$(today)" +%s) ))
  echo $(( (d < 0 ? d - 43200 : d + 43200) / 86400 ))   # pembulatan simetris, juga untuk tanggal lewat
}
bot_sisa_teks() {   # bot_sisa_teks <tanggal>  -> "sisa 5 hari" / "habis hari ini"
  local n; n=$(bot_sisa "$1")
  if (( n > 0 )); then echo "sisa $n hari"; elif (( n == 0 )); then echo "habis hari ini"; else echo "lewat $(( -n )) hari"; fi
}
bot_sisa_pendek() {   # bot_sisa_pendek <tanggal>  -> "5 hr" / "lewat 2 hr"
  local n; n=$(bot_sisa "$1")
  if (( n < 0 )); then echo "lewat $(( -n )) hr"; else echo "$n hr"; fi
}
bot_exp() { if [[ $1 == ssh ]]; then db_get "$SSHDB" 1 "$2" 2; else db_get "$XDB" 2 "$2" 4; fi; }   # bot_exp <ssh|xray> <user>

bot_habis_data() {   # baris "exp|jenis|user" untuk akun (bukan trial) yang habis <= 7 hari
  local batas u exp x
  batas=$(date -d "+7 days" +%F)
  { awk -F'|' '$1!=""{print $1 "|" $2 "|ssh"}' "$SSHDB"
    awk -F'|' '$2!=""{print $2 "|" $4 "|xray"}' "$XDB"
  } | while IFS='|' read -r u exp x; do
    [[ ! $exp > $batas ]] || continue
    is_trial "$u" || echo "$exp|$x|$u"
  done | sort
}

bot_pengingat() {   # bot_pengingat <ssh|xray> <user>  -> teks siap salin untuk pelanggan
  local exp kapan teks
  exp=$(bot_exp "$1" "$2")
  if (( $(bot_sisa "$exp") <= 0 )); then kapan="sudah habis pada"; else kapan="akan habis pada"; fi
  teks="Halo $2 👋"$'\n'"Akun $(bot_nj "$1") Anda di $(bot_toko) $kapan $(bot_tgl "$exp")."$'\n'"Balas pesan ini untuk perpanjang ya. Terima kasih 🙏"
  [[ -z ${KONTAK:-} ]] || teks+=$'\n'"Kontak: $KONTAK"
  echo "✉️ Ketuk teks di bawah untuk menyalin:"
  ts "$teks"; echo
}

bot_habis() {   # bot_habis [halaman]  -> 10 akun per halaman, tiap akun punya tombol
  local exp j u n=0 teks="" baris=() nav=() h=${1:-0} per=10 hal total tanda
  bot_reset
  total=$(bot_habis_data | grep -c .)
  if (( total == 0 )); then bot_tombol "✅ Tidak ada akun yang habis dalam 7 hari." "⬅️ Kembali=x"; return; fi
  hal=$(( (total + per - 1) / per ))
  (( h < hal )) || h=$(( hal - 1 ))
  while IFS='|' read -r exp j u; do
    [[ -n $u ]] || continue
    n=$(( n + 1 ))
    (( n > h * per && n <= (h + 1) * per )) || continue
    if (( $(bot_sisa "$exp") <= 0 )); then tanda="⛔"; else tanda="⚠️"; fi
    teks+=$'\n'"$tanda $u ($(bot_nj "$j")) · $(bot_sisa_teks "$exp")"
    baris+=("📅 $u · $(bot_nj "$j")=h:$j:$u|✉️ Pengingat=r:$j:$u")
  done < <(bot_habis_data)
  (( h == 0 )) || nav+=("⬅️ Sebelumnya=o:$(( h - 1 ))")
  (( h + 1 >= hal )) || nav+=("Berikutnya ➡️=o:$(( h + 1 ))")
  (( ${#nav[@]} == 0 )) || baris+=("$(IFS='|'; echo "${nav[*]}")")
  bot_tombol "⏳ Habis dalam 7 hari: $total akun ($(( h + 1 ))/$hal)$teks"$'\n\n'"Tekan akun untuk memperpanjang:" "${baris[@]}" "⬅️ Kembali=x"
}

# ---------- bot: info, kelola, server ----------
bot_tanda() {   # bot_tanda <status> <exp> <batas-3-hari>
  if [[ $1 == expired ]]; then echo "⛔"; elif [[ $1 != active ]]; then echo "🔒"; elif [[ ! $2 > $3 ]]; then echo "⚠️"; else echo "🟢"; fi
}
bot_akun() {   # bot_akun [ssh|xray]  -> yang paling cepat habis di atas
  local u exp lim st p sec q used n t3 pr isi
  t3=$(date -d "+3 days" +%F)
  if [[ ${1:-} != xray ]]; then
    n=$(grep -c . "$SSHDB"); echo "🔐 $(tb "Akun SSH") ($n)"
    while IFS='|' read -r u exp lim st; do
      [[ -n $u ]] || continue
      [[ $lim == 0 ]] && lim="∞"
      echo "$(bot_tanda "$st" "$exp" "$t3") $(ts "$u") · $(bot_tgl "$exp" '+%d %b') ($(bot_sisa_pendek "$exp")) · $lim login"
    done < <(sort -t'|' -k2,2 -k1,1 "$SSHDB")
  fi
  if [[ ${1:-} != ssh ]]; then
    n=$(grep -c . "$XDB"); echo "🚀 $(tb "Akun Xray") ($n)"
    for pr in vmess vless trojan; do   # dikelompokkan per protokol agar tiap baris pendek
      isi=""
      while IFS='|' read -r p u sec exp st q used; do
        [[ -n $u && $p == "$pr" ]] || continue
        isi+="$(bot_tanda "$st" "$exp" "$t3") $(ts "$u") · $(bot_tgl "$exp" '+%d %b') ($(bot_sisa_pendek "$exp")) · $(bot_kuota "${q:-0}" "${used:-0}")"$'\n'
      done < <(sort -t'|' -k4,4 -k2,2 "$XDB")
      [[ -z $isi ]] || printf '%s\n%s' "$(tb "$(nama_proto "$pr")")" "$isi"
    done
  fi
  echo "🟢 aktif · ⚠️ habis ≤3 hari · ⛔ sudah habis · 🔒 terkunci"
}
bot_kuota() {   # bot_kuota <kuota-byte> <pakai-byte>  -> "1.5/100 GB" atau "1.5 GB/∞"
  awk -v q="$1" -v u="$2" 'function g(b){ s=sprintf("%.1f", b/1073741824); sub(/\.0$/,"",s); return s }
    BEGIN{ if (q+0 == 0) print g(u) " GB/∞"; else print g(u) "/" g(q) " GB" }'
}

bot_online() {   # bot_online [ssh|xray]
  if [[ ${1:-} != xray ]]; then
    echo "🔐 $(tb "SSH online")"
    ( bot_env; ip_daftar() { :; }; _ssh_check ) 2>&1 | sed '/^─/d;/USERNAME/d;s/^ /• /'
  fi
  [[ ${1:-} != ssh ]] || return 0
  echo "🚀 $(tb "Xray online") (${ACTIVE_WINDOW} menit terakhir)"
  ( bot_env; kunci; xray_collect; buka ) >/dev/null 2>&1
  local since out=""
  since=$(date -d "-${ACTIVE_WINDOW} min" '+%Y/%m/%d %H:%M:%S')
  [[ -f $XLOG ]] && out=$(awk -v s="$since" '
    (($1" "$2) >= s) && $(NF-1)=="email:" {
      u=$NF; ip=""
      for(i=3;i<=NF;i++) if($i=="from"){ip=$(i+1); break}
      sub(/^(tcp|udp):/,"",ip); sub(/:[0-9]+$/,"",ip)
      seen[u]=1; if(ip!="" && !((u,ip) in d)){d[u,ip]=1; n[u]++}
    }
    END{for(u in seen) printf "• %s · %d IP\n", u, n[u]}' "$XLOG" | sort)
  echo "${out:-Tidak ada user Xray yang aktif.}"
}

bot_trafik() {
  [[ -s $XDB ]] || { echo "Belum ada akun Xray."; return; }
  ( bot_env; kunci; xray_collect; buka ) >/dev/null 2>&1
  local cut7 t p u s exp st q used td wk rows=""
  cut7=$(date -d "-6 days" +%F); t=$(today)
  while IFS='|' read -r p u s exp st q used; do
    [[ -n $u ]] || continue
    td=$(awk -F'|' -v k="$t:$u" '$1==k{n+=$2} END{printf "%.0f", n}' "$USAGE" 2>/dev/null)
    wk=$(awk -F'[:|]' -v c="$cut7" -v u="$u" '$1>=c && $2==u{n+=$3} END{printf "%.0f", n}' "$USAGE" 2>/dev/null)
    rows+="${wk:-0} ${td:-0} ${used:-0} $u"$'\n'
  done < "$XDB"
  echo "📈 $(tb "Trafik Xray") (15 teratas, 7 hari)"
  while read -r wk td used u; do
    [[ -n $u ]] || continue
    echo "👤 $(ts "$u")"
    echo "   hari ini $(hb "$td") · 7 hari $(hb "$wk") · total $(hb "$used")"
  done < <(printf '%s' "$rows" | sort -rn | head -15)
}

bot_jenis() {   # bot_jenis <user> [ssh|xray]  -> $JENIS; gagal = pesan sudah dicetak
  local s=0 v=0
  db_has "$SSHDB" 1 "$1" && s=1; db_has "$XDB" 2 "$1" && v=1
  (( s + v )) || { echo "Akun $1 tidak ada."; return 1; }
  case ${2:-} in
    ssh)  (( s )) || { echo "Akun $1 tidak ada di SSH."; return 1; }; JENIS=ssh;;
    xray) (( v )) || { echo "Akun $1 tidak ada di Xray."; return 1; }; JENIS=xray;;
    "")   (( s + v == 1 )) || { echo "$1 ada di SSH dan Xray. Tambahkan jenisnya: ssh atau xray."; return 1; }
          if (( s )); then JENIS=ssh; else JENIS=xray; fi;;
    *)    echo "Jenis: ssh atau xray."; return 1;;
  esac
}

bot_aksi() {   # bot_aksi <user> <fungsi-akun> [baris-jawaban...]  -> jalankan fungsi menu untuk user itu
  local nama=$1 fn=$2; shift 2
  ( bot_env
    choose() { U=$nama; }
    printf '%s\n' "$@" | "$fn" ) 2>&1 | bot_rapikan | sed -E '/^Current Quota:/d;/^ *\[[0-9]\] /d'
}

bot_restart() {   # bot_restart <layanan|semua>
  if [[ $1 == semua ]]; then ( bot_env; svc_restart_all ) 2>&1 | bot_rapikan; return; fi
  [[ " ${SERVICES[*]} " == *" $1 "* ]] || { echo "Layanan: ${SERVICES[*]} atau semua."; return; }
  ( bot_env; kunci; if svc_restart "$1" >/dev/null 2>&1; then msg "$1 di-restart."; else err "$1 gagal di-restart."; fi ) 2>&1
}

bot_backup() {   # passphrase diambil dari server, tidak pernah lewat chat
  local pw=""
  [[ -r $BACKUP_PASS ]] && IFS= read -r pw < "$BACKUP_PASS"
  [[ -n $pw ]] || { echo "Passphrase backup belum diatur. Aktifkan dulu backup otomatis lewat menu Backup di VPS."; return; }
  ( bot_env; kunci
    backup_make "$pw" tunnel-backup || { err "Backup gagal."; exit; }
    buka
    if tg_send_file "$BK_FILE" "Backup ${DOMAIN:-$(hostname)} $(date +%F)"; then msg "Backup terenkripsi terkirim."
    else err "Backup tersimpan di VPS ($BK_FILE), tetapi gagal dikirim."; fi ) 2>&1
}

bot_cmd() {   # bot_cmd "<teks pesan>"  -> teks balasan
  local -a a
  read -ra a <<<"${1,,}"
  local c=${a[0]:-} u=${a[1]:-} h=${a[2]:-} x=${a[3]:-} re_u='^[a-z][a-z0-9_-]{2,15}$' re_h='^[1-9][0-9]{0,3}$' n jam j
  c=${c%%@*}
  case $c in
    /start|/help) bot_bantuan; return;;
    /status) bot_status; return;;
    /habis) local d; d=$(bot_habis_data)
      [[ -n $d ]] || { echo "Tidak ada akun yang habis dalam 7 hari."; return; }
      awk -F'|' '{print "⚠️ " $3 " (" ($2=="ssh"?"SSH":"Xray") ") · " $1}' <<<"$d" | while IFS= read -r l; do echo "${l% · *} · $(bot_tgl "${l##* · }")"; done; return;;
    /akun) bot_akun "$u"; return;;
    /online) bot_online "$u"; return;;
    /trafik) bot_trafik; return;;
    /backup) bot_backup; return;;
    /restart) bot_restart "$u"; return;;
    /ssh|/vmess|/vless|/trojan|/perpanjang)
      [[ $u =~ $re_u ]] || { echo "Username 3-16 karakter, diawali huruf. Contoh: $c budi 30"; return; }
      [[ $h =~ $re_h ]] && (( h <= 3650 )) || { echo "Jumlah hari 1-3650. Contoh: $c budi 30"; return; };;
    /kunci|/buka|/hapus|/reset|/limit|/kuota)
      [[ $u =~ $re_u ]] || { echo "Contoh: $c budi"; return; };;
    /cek) [[ $u =~ $re_u ]] || { echo "Contoh: /cek budi"; return; };;
    /trial) ;;
    *) echo "Perintah tidak dikenal. Kirim /help"; return;;
  esac
  case $c in
    /ssh)
      [[ -z $x || $x =~ ^[0-9]{1,2}$ ]] || { echo "Batas login harus angka 0-99."; return; }
      ( bot_env; ssh_add <<<"$u"$'\n\n'"$h"$'\n'"$x" ) 2>&1 | bot_rapikan;;
    /vmess|/vless|/trojan)
      [[ -z $x || $x =~ ^[0-9]{1,6}(\.[0-9]{1,2})?$ ]] || { echo "Kuota harus angka (GB), 0 = tanpa batas."; return; }
      case $c in /vmess) n=1;; /vless) n=2;; *) n=3;; esac
      ( bot_env; xray_add <<<"$n"$'\n'"$u"$'\n'"$h"$'\n'"$x" ) 2>&1 | bot_rapikan;;
    /trial)
      jam=${h:-1}; case $jam in 1) j=1;; 3) j=2;; 24) j=3;; *) echo "Durasi trial: 1, 3, atau 24 (jam)."; return;; esac
      case $u in
        ssh) ( bot_env; ssh_trial <<<"$j" ) 2>&1 | bot_rapikan;;
        vmess|vless|trojan) case $u in vmess) n=1;; vless) n=2;; *) n=3;; esac
          ( bot_env; xray_trial <<<"$n"$'\n'"$j" ) 2>&1 | bot_rapikan;;
        *) echo "Contoh: /trial ssh  atau  /trial vmess 3";;
      esac;;
    /kunci|/buka|/hapus|/reset)
      local JENIS
      bot_jenis "$u" "$h" || return
      case $c in
        /kunci) bot_aksi "$u" "${JENIS}_lock";;
        /buka)  bot_aksi "$u" "${JENIS}_unlock";;
        /hapus) bot_aksi "$u" "${JENIS}_del" y;;
        /reset) bot_aksi "$u" "${JENIS}_reset" y "";;
      esac;;
    /limit)
      [[ $h =~ ^[0-9]{1,2}$ ]] || { echo "Contoh: /limit budi 2  (0 = tanpa batas)"; return; }
      db_has "$SSHDB" 1 "$u" || { echo "Akun SSH $u tidak ada."; return; }
      bot_aksi "$u" ssh_extra "$h";;
    /kuota)
      [[ $h =~ ^[0-9]{1,6}(\.[0-9]{1,2})?$ ]] || { echo "Contoh: /kuota budi 100  (GB, 0 = tanpa batas)"; return; }
      db_has "$XDB" 2 "$u" || { echo "Akun Xray $u tidak ada."; return; }
      bot_aksi "$u" xray_extra 1 "$h";;
    /cek)
      db_has "$SSHDB" 1 "$u" || db_has "$XDB" 2 "$u" || { echo "Akun $u tidak ada."; return; }
      case $h in ssh|xray|"") ;; *) echo "Jenis: ssh atau xray."; return;; esac
      ( bot_env
        if [[ $h != xray ]] && db_has "$SSHDB" 1 "$u"; then INFO_STATUS=$(db_get "$SSHDB" 1 "$u" 4) ssh_info "$u" "" "$(db_get "$SSHDB" 1 "$u" 2)" "$(db_get "$SSHDB" 1 "$u" 3)"; fi
        if [[ $h != ssh ]] && db_has "$XDB" 2 "$u"; then xray_show "$u"; fi ) 2>&1 | bot_rapikan;;
    /perpanjang)
      local s=0 v=0
      db_has "$SSHDB" 1 "$u" && s=1; db_has "$XDB" 2 "$u" && v=1
      (( s + v )) || { echo "Akun $u tidak ada."; return; }
      case $x in ssh) v=0;; xray) s=0;; "") ;; *) echo "Jenis: ssh atau xray."; return;; esac
      (( s + v )) || { echo "Akun $u tidak ada di $x."; return; }
      (( s + v == 1 )) || { echo "$u ada di SSH dan Xray. Pakai: /perpanjang $u $h ssh  (atau xray)"; return; }
      ( bot_env
        choose() { U=$u; }   # akun sudah ditentukan dari pesan
        if (( s )); then ssh_renew <<<"$h"; else xray_renew <<<"$h"; fi ) 2>&1 | bot_rapikan;;
  esac
}

bot_html() {   # kirim satu pesan; penanda diubah jadi HTML
  local t=$1
  t=${t//&/\&amp;}; t=${t//</\&lt;}; t=${t//>/\&gt;}
  t=${t//$'\001'/<b>}; t=${t//$'\002'/</b>}; t=${t//$'\003'/<code>}; t=${t//$'\004'/</code>}
  local r
  r=$(bot_api sendMessage 10 -d "chat_id=$TG_CHAT" -d parse_mode=HTML -d disable_web_page_preview=true --data-urlencode "text=$t")
  r=$(bot_id "$r"); [[ -z $r ]] || BOT_TERKIRIM+=("$r")
}

bot_kirim() {   # pesan panjang dipecah per baris (batas Telegram 4096 karakter)
  local baris buf=""
  while IFS= read -r baris; do
    if (( ${#buf} + ${#baris} > 3500 )); then bot_html "$buf"; buf=""; fi
    buf+="$baris"$'\n'
  done <<<"$1"
  [[ -z ${buf//[$'\n ']/} ]] || bot_html "$buf"
}

# ---------- bot: tombol & tanya-jawab (tombol hanya menyusun perintah untuk bot_cmd) ----------
BOT_ALUR=""; BOT_TUNGGU=""; BOT_WAKTU=0   # perintah yang sedang disusun, isian yang ditunggu, waktu terakhir
BOT_NAV="⬅️ Kembali=b|✖️ Batal=x"
BOT_GARIS="━━━━━━━━━━━━━━━━━━━━━━"   # melebarkan gelembung pesan beserta tombolnya
BOT_MSG=""; BOT_KODE=""                   # pesan bertombol yang baru diklik; kode konfirmasi

BOT_SAMPAH=()     # pertanyaan, menu, dan ketikan: dihapus begitu tidak dipakai
BOT_SEMENTARA=()  # hasil yang cukup dilihat sekali (daftar, status, pesan salah)
BOT_TERKIRIM=()   # id pesan hasil yang baru saja dikirim
BOT_MASUK=""      # id pesan ketikan yang sedang diproses

bot_id() { jq -r '.result.message_id // empty' 2>/dev/null <<<"$1"; }

bot_hapus() {   # bot_hapus <id...>
  local j
  (( $# )) || return 0
  j=$(IFS=,; echo "[$*]")
  bot_api deleteMessages 10 -o /dev/null -d "chat_id=$TG_CHAT" -d "message_ids=$j"
}

bot_buang_sementara() { bot_hapus "${BOT_SEMENTARA[@]}"; BOT_SEMENTARA=(); }

bot_penting() {   # bot_penting "<perintah>" "<hasil>"  -> hasil yang tetap tersimpan di chat
  case ${1%% *} in
    /ssh|/vmess|/vless|/trojan|/trial|/cek|/perpanjang|/kunci|/buka|/hapus|/reset|/limit|/kuota|/restart|/backup)
      [[ $2 == *"✅"* || $2 == *"AKUN "* ]];;
    *) return 1;;
  esac
}

bot_minta() {   # bot_minta "<perintah>"  -> jalankan hanya setelah tombol Ya
  local c u x
  local y
  read -r c u x y <<<"$1"
  BOT_ALUR=$1; BOT_TUNGGU=ya; BOT_KODE=$(date +%s)-$RANDOM
  local tanya
  case $c in
    /hapus)   tanya="⚠️ Hapus akun $u${x:+ ($(bot_nj "$x"))}? Akun hilang permanen dan tidak bisa dibatalkan.";;
    /kunci)   tanya="🔒 Kunci akun $u${x:+ ($(bot_nj "$x"))}? User tidak bisa login sampai dibuka lagi.";;
    /perpanjang) local lama; lama=$(bot_exp "$y" "$u")
      tanya="📅 Perpanjang akun $u ($(bot_nj "$y")) $x hari?"
      [[ -z $lama ]] || tanya+=$'\n'"$(bot_tgl "$lama") → $(bot_tgl "$(new_exp "$lama" "$x")")";;
    /reset)   tanya="🔑 Reset kredensial $u${x:+ ($(bot_nj "$x"))}? Password/link lama langsung mati, kirim yang baru ke pelanggan.";;
    /backup)  tanya="💾 Kirim backup terenkripsi ke chat ini sekarang?";;
    /restart) tanya="Restart $u? Koneksi user bisa terputus sebentar.";;
  esac
  bot_tombol "$tanya" "✅ Ya=y:$BOT_KODE|$BOT_NAV"
}

bot_ketik() {   # perintah yang diketik; yang berisiko dikonfirmasi dulu
  local -a a
  read -ra a <<<"${1,,}"
  local c=${a[0]%%@*} u=${a[1]:-} x=${a[2]:-} JENIS out
  case $c in
    /habis) bot_habis; return;;
    /backup) bot_minta /backup; return;;
    /hapus|/kunci|/reset)
      if [[ $u =~ ^[a-z][a-z0-9_-]{2,15}$ ]]; then
        out=$(bot_jenis "$u" "$x") || { bot_jalankan "$1"; return; }
        bot_minta "$c $u${x:+ $x}"; return
      fi;;
    /restart)
      [[ -n $u && " ${SERVICES[*]} semua " == *" $u "* ]] && { bot_minta "$c $u"; return; };;
  esac
  bot_jalankan "$1"
}

bot_daftar_perintah() {   # daftar di tombol "/" Telegram
  local j
  j=$(printf '%s\n' menu:"Menu tombol" akun:"Daftar akun" online:"User sedang login" trafik:"Trafik Xray" status:"Status server" \
        habis:"Akun akan habis" cek:"Info akun" perpanjang:"Perpanjang akun" kunci:"Kunci akun" buka:"Buka kunci" hapus:"Hapus akun" reset:"Reset password/UUID" \
        limit:"Batas login SSH" kuota:"Kuota Xray" restart:"Restart layanan" backup:"Kirim backup" help:"Bantuan" \
      | jq -Rsc 'split("\n") | map(select(length>0) | split(":") | {command: .[0], description: .[1]})')
  bot_api setMyCommands 10 -o /dev/null --data-urlencode "commands=$j" || true
}

bot_tombol() {   # bot_tombol <teks> "Label=data|Label=data" ["baris 2" ...]
  local t=$1 kb; shift
  kb=$(printf '%s\n' "$@" | jq -Rsc '{inline_keyboard: (split("\n") | map(select(length>0) | split("|") | map(split("=") | {text: .[0], callback_data: .[1]})))}')
  local r="" id="" x lama=()
  (( $# == 0 )) || t+=$'\n'"$BOT_GARIS"   # garis hanya perlu untuk melebarkan tombol
  local data=(-d "chat_id=$TG_CHAT" --data-urlencode "text=$t")
  (( $# == 0 )) || data+=(--data-urlencode "reply_markup=$kb")
  if [[ -n $BOT_MSG ]]; then   # ubah pesan yang diklik; bila sudah hilang, kirim baru
    r=$(bot_api editMessageText 10 -d "message_id=$BOT_MSG" "${data[@]}")
    if jq -e '.ok == false' >/dev/null 2>&1 <<<"$r"; then r=""; else id=$BOT_MSG; fi
    BOT_MSG=""
  fi
  if [[ -z $id ]]; then r=$(bot_api sendMessage 10 "${data[@]}"); id=$(bot_id "$r"); fi
  # hanya satu pesan bertombol di layar: pertanyaan lama & ketikan pengguna dihapus
  for x in "${BOT_SAMPAH[@]}"; do [[ $x == "$id" ]] || lama+=("$x"); done
  bot_hapus "${lama[@]}"
  BOT_SAMPAH=(); [[ -z $id ]] || BOT_SAMPAH=("$id")
}

bot_reset() { BOT_ALUR=""; BOT_TUNGGU=""; BOT_JENIS=""; }
BOT_JENIS=""      # ssh|xray untuk alur tombol yang sedang berjalan

bot_ringkas() {   # ringkasan di atas menu utama
  local on_s on_x=0 since habis sv mati=()
  on_s=$(ps -eo user:32=,args= 2>/dev/null | awk -v db="$SSHDB" '
    BEGIN{while((getline l < db)>0){split(l,a,"|"); u[a[1]]=1}}
    ($1 in u) && ($2 ~ /^sshd(-session)?:$/ || $2 ~ /dropbear/){o[$1]=1}
    END{n=0; for(k in o)n++; print n}')
  since=$(date -d "-${ACTIVE_WINDOW} min" '+%Y/%m/%d %H:%M:%S')
  [[ -f $XLOG ]] && on_x=$(tail -n 20000 "$XLOG" | awk -v s="$since" '(($1" "$2) >= s) && $(NF-1)=="email:" {o[$NF]=1} END{n=0; for(k in o)n++; print n}')
  local lewat
  read -r lewat habis < <(bot_habis_data | awk -F'|' -v t="$(today)" '$1<=t{l++; next}{h++} END{print l+0, h+0}')
  for sv in "${SERVICES[@]}"; do svc_up "$sv" || mati+=("$sv"); done
  echo "⚡ $(bot_toko)"
  echo "Panel Admin · ${DOMAIN:-Server}"
  echo
  if (( ${#mati[@]} )); then echo "🔴 ${#mati[@]} layanan mati: ${mati[*]}"; else echo "🟢 Semua layanan aktif"; fi
  echo
  echo "🔐 SSH: $(grep -c . "$SSHDB") akun · ${on_s:-0} online"
  echo "🚀 Xray: $(grep -c . "$XDB") akun · ${on_x:-0} online"
  local disk ram
  disk=$(bot_disk); ram=$(bot_ram)
  [[ ! $disk =~ ^[0-9]+$ ]] || (( disk <= 85 )) || echo "⚠️ Disk hampir penuh: ${disk}%"
  [[ ! $ram =~ ^[0-9]+$ ]] || (( ram <= 85 )) || echo "⚠️ RAM tinggi: ${ram}%"
  (( ! lewat )) || echo "⛔ $lewat akun sudah lewat"
  (( ! habis )) || echo "⏳ $habis akun habis dalam 7 hari"
  echo
  echo "🕒 $(bot_tgl now '+%d %b, %H.%M')"
}

bot_papan() {   # pasang keyboard menu di bawah layar (pesannya tidak dihapus agar keyboard bertahan)
  local f=$BASE/bot.papan r id lama=""
  [[ -f $f ]] && lama=$(<"$f")
  r=$(bot_api sendMessage 10 -d "chat_id=$TG_CHAT" --data-urlencode "text=⌨️ Menu ada di bawah layar." --data-urlencode 'reply_markup={"keyboard":[[{"text":"🔐 Buat SSH"},{"text":"🚀 Buat Xray"},{"text":"⏱ Trial"}],[{"text":"🔍 Cek akun"},{"text":"⏳ Akan habis"},{"text":"📋 Daftar"}],[{"text":"📊 Status"},{"text":"⚙️ Server"},{"text":"❓ Bantuan"}]],"resize_keyboard":true,"is_persistent":false}')
  id=$(bot_id "$r")
  [[ -z $lama ]] || bot_hapus "$lama"
  echo "$id" > "$f"
}

bot_tekan() {   # bot_tekan <teks>  -> teks tombol keyboard jadi data menu; gagal bila bukan tombol
  case $1 in
    "🔐 Buat SSH")   echo m:ssh;;
    "🚀 Buat Xray")  echo m:xray;;
    "⏱ Trial")       echo m:trial;;
    "🔍 Cek akun")   echo m:cek;;
    "📅 Perpanjang") echo m:renew;;
    "📊 Status")     echo m:status;;
    "📋 Daftar"|"👥 Info") echo m:info;;   # "Info" = keyboard lama
    "💾 Backup")     echo c:backup;;
    "🛠 Kelola")     echo m:kelola;;
    "⚙️ Server")     echo m:server;;
    "⏳ Akan habis") echo m:habis;;
    "❓ Bantuan")    echo m:help;;
    *) return 1;;
  esac
}

bot_menu() {   # ringkasan server; tombolnya ada di keyboard bawah
  bot_reset
  [[ -f $BASE/bot.papan ]] || bot_papan
  local akun=()
  [[ -z ${2:-} ]] || akun=("⬅️ Kembali ke akun=z:$2")
  bot_tombol "$(bot_ringkas)${1:+$'\n\n'$1}" ${akun[@]+"${akun[@]}"}
}
bot_ada() { if [[ $1 == ssh ]]; then db_has "$SSHDB" 1 "$2"; else db_has "$XDB" 2 "$2"; fi; }   # bot_ada <ssh|xray> <user>
bot_akun_terkait() {   # bot_akun_terkait <perintah...>  -> "jenis:user" yang baru saja diurus, bila jelas
  local c=${1:-} u=${2:-} j=""
  case $c in
    /ssh|/limit) j=ssh;;
    /vmess|/vless|/trojan|/kuota) j=xray;;
    /perpanjang) j=${4:-};;
    /kunci|/buka|/reset) j=${3:-};;
    *) return 0;;
  esac
  if [[ -z $j ]]; then
    if bot_ada ssh "$u" && ! bot_ada xray "$u"; then j=ssh
    elif bot_ada xray "$u" && ! bot_ada ssh "$u"; then j=xray; fi
  fi
  [[ -z $j ]] || ! bot_ada "$j" "$u" || echo "$j:$u"
}

bot_kembali() {   # mundur satu langkah, sesuai langkah yang sedang ditunggu
  local -a a
  read -ra a <<<"$BOT_ALUR"
  local c=${a[0]:-}
  case $BOT_TUNGGU in
    jam)   bot_klik m:trial;;
    pilihjenis) bot_menu;;
    user)  case $c in
             /cek|/perpanjang|/kunci|/buka|/hapus|/reset) bot_tanya_jenis "$c";;
             /limit|/kuota) bot_tanya_jenis /cek;;
             /vmess|/vless|/trojan) bot_klik m:xray;;
             *) bot_menu;;
           esac;;
    hari)  [[ $c != /perpanjang ]] || BOT_JENIS=${a[2]:-$BOT_JENIS}
           BOT_ALUR=$c; bot_tanya user;;
    kuota) if [[ $c == /kuota ]]; then BOT_JENIS=xray; BOT_ALUR=$c; bot_tanya user
           else BOT_ALUR="$c ${a[1]}"; bot_tanya hari; fi;;
    limit) BOT_ALUR=$c; BOT_JENIS=ssh; bot_tanya user;;
    ya)    case $c in
             /restart) bot_klik m:restart;;
             /kunci|/hapus|/reset) bot_aksi_menu "${a[1]}" "${a[2]:-$BOT_JENIS}";;
             *) bot_menu;;
           esac;;
    *)     bot_menu;;
  esac
}

bot_aksi_menu() {   # bot_aksi_menu <user> <ssh|xray>  -> tombol aksi di bawah detail akun
  local u=$1 j=$2 st kunci extra
  if [[ $j == ssh ]]; then st=$(db_get "$SSHDB" 1 "$u" 4); extra="👥 Batas login=e:limit:ssh:$u"
  else st=$(db_get "$XDB" 2 "$u" 5); extra="📊 Kuota=e:kuota:xray:$u"; fi
  if [[ $st == expired ]]; then kunci="✉️ Pengingat=r:$j:$u"
  elif [[ $st == active ]]; then kunci="🔒 Kunci=e:kunci:$j:$u"; else kunci="🔓 Buka=e:buka:$j:$u"; fi
  bot_reset
  local qr=()
  [[ $j != xray ]] || qr=("📷 QR TLS=e:qrtls:xray:$u|📷 QR non-TLS=e:qrntls:xray:$u")
  bot_tombol "Aksi untuk $u ($(bot_nj "$j")):" "📅 Perpanjang=e:renew:$j:$u|$kunci" "$extra|🗑 Hapus=e:hapus:$j:$u" ${qr[@]+"${qr[@]}"} "🔑 Reset=e:reset:$j:$u|⬅️ Kembali=l:$j"
}

bot_qr() {   # bot_qr <user> [80]  -> kirim QR link Xray sebagai foto; berkas sementara langsung dihapus
  local u=$1 port=${2:-} p s f link ket="TLS 443" r
  command -v qrencode >/dev/null || { bot_kirim "❌ qrencode belum terpasang. Jalankan di VPS: apt-get install -y qrencode"; return 1; }
  p=$(db_get "$XDB" 2 "$u" 1); s=$(db_get "$XDB" 2 "$u" 3)
  link=$(xray_link "$p" "$u" "$s" $port)
  [[ -z $port ]] || ket="non-TLS 80"
  [[ $(db_get "$XDB" 2 "$u" 5) == active ]] || ket+=" · akun tidak aktif"
  f=$(mktemp) || return 1
  if printf '%s' "$link" | qrencode -t PNG -s 8 -m 4 -o "$f"; then   # lewat stdin: link tidak tampil di daftar proses
    r=$(bot_api sendPhoto 30 -F "chat_id=$TG_CHAT" -F "photo=@$f;filename=qr.png;type=image/png" -F "caption=$(nama_proto "$p") $u · $ket")
    jq -e .ok >/dev/null 2>&1 <<<"$r" || bot_kirim "❌ QR gagal dikirim. Coba lagi."
  else bot_kirim "❌ QR gagal dibuat."; fi
  rm -f "$f"
}

bot_judul() {   # bot_judul <user|hari|kuota|limit>  -> baris judul di atas pertanyaan
  local -a a
  read -ra a <<<"$BOT_ALUR"
  local c=${a[0]:-} u=${a[1]:-} j=${a[2]:-$BOT_JENIS} exp n
  case $c in
    /ssh) case $1 in user) n=1;; *) n=2;; esac; echo "🔐 Buat SSH · langkah $n/2";;
    /vmess|/vless|/trojan) case $1 in user) n=1;; hari) n=2;; *) n=3;; esac
      echo "🚀 Buat $(nama_proto "${c#/}") · langkah $n/3";;
    /perpanjang) exp=$(bot_exp "$j" "$u")
      echo "📅 Perpanjang $u ($(bot_nj "$j"))"
      [[ -z $exp ]] || echo "Berlaku s/d $(bot_tgl "$exp") · $(bot_sisa_teks "$exp")";;
    /limit) echo "👥 Batas login $u";;
    /kuota) echo "📊 Kuota $u";;
  esac
}

bot_tanya() {   # bot_tanya <user|hari|kuota|limit>
  BOT_TUNGGU=$1
  local h; h=$(bot_judul "$1"); [[ -z $h ]] || h+=$'\n\n'
  case $1 in
    user)  case ${BOT_ALUR%% *} in
             /cek|/perpanjang|/kunci|/buka|/hapus|/reset|/limit|/kuota) bot_pilih 0;;
             *) bot_tombol "${h}Ketik username (3-16 karakter, diawali huruf):" "$BOT_NAV";;
           esac;;
    hari)  bot_tombol "${h}Berapa hari? Tekan atau ketik angkanya:" "7=d:7|30=d:30|60=d:60|90=d:90" "$BOT_NAV";;
    limit) bot_tombol "${h}Batas login? Tekan atau ketik angkanya:" "Tanpa batas=n:0|1=n:1|2=n:2|3=n:3" "$BOT_NAV";;
    kuota) bot_tombol "${h}Kuota (GB)? Tekan atau ketik angkanya:" "Tanpa batas=q:0|50=q:50|100=q:100|200=q:200" "$BOT_NAV";;
  esac
}

bot_tanya_jenis() {   # bot_tanya_jenis <perintah>
  bot_reset; BOT_ALUR=$1; BOT_TUNGGU=pilihjenis
  bot_tombol "Pilih jenis akun. Setelah akun dipilih, tersedia perpanjang, kunci, reset, hapus, dan lainnya." "🔐 SSH=k:ssh|🚀 Xray=k:xray" "$BOT_NAV"
}

bot_nama() {   # bot_nama <perintah>  -> akun yang cocok untuk perintah itu, tanpa nama ganda
  local f='1'
  case $1 in /kunci) f='$0=="active"';; /buka) f='$0!="active" && $0!="expired"';; esac
  { [[ $1 == /kuota || $BOT_JENIS == xray ]] || awk -F'|' '$1!=""{print $1 "|" $4}' "$SSHDB"
    [[ $1 == /limit || $BOT_JENIS == ssh ]] || awk -F'|' '$2!=""{print $2 "|" $5}' "$XDB"
  } | awk -F'|' "{n=\$1; \$0=\$2} $f && !d[n]++{print n}" | sort
}

bot_pilih() {   # bot_pilih <halaman>  -> tombol akun, 8 per halaman
  local -a nama baris=() nav=()
  local i h=$1 per=8 hal
  mapfile -t nama < <(bot_nama "${BOT_ALUR%% *}")
  if (( ! ${#nama[@]} )); then
    local kosong="Belum ada akun untuk tindakan ini. Buat dulu lewat 🔐 Buat SSH atau 🚀 Buat Xray."
    case ${BOT_ALUR%% *} in
      /kunci) kosong="Tidak ada akun aktif yang bisa dikunci.";;
      /buka)  kosong="Tidak ada akun yang sedang terkunci.";;
    esac
    bot_menu "$kosong"; return
  fi
  hal=$(( (${#nama[@]} + per - 1) / per ))
  (( h < hal )) || h=$(( hal - 1 ))
  for (( i = h * per; i < (h + 1) * per && i < ${#nama[@]}; i += 2 )); do
    baris+=("${nama[i]}=u:${nama[i]}")
    (( i + 1 >= ${#nama[@]} )) || baris[-1]+="|${nama[i+1]}=u:${nama[i+1]}"
  done
  (( h == 0 )) || nav+=("⬅️ Sebelumnya=g:$(( h - 1 ))")
  (( h + 1 >= hal )) || nav+=("Berikutnya ➡️=g:$(( h + 1 ))")
  (( ${#nav[@]} == 0 )) || baris+=("$(IFS='|'; echo "${nav[*]}")")
  bot_tombol "Pilih akun${BOT_JENIS:+ $(bot_nj "$BOT_JENIS")} atau ketik username ($(( h + 1 ))/$hal):" "${baris[@]}" "$BOT_NAV"
}

bot_jalankan() {   # bot_jalankan "<perintah>"  -> kirim hasil lalu tombol menu
  bot_reset
  local hasil cmd=${1,,} j
  local -a a bagian=()
  read -ra a <<<"$cmd"
  case ${a[0]:-} in   # tanpa jenis: SSH dan Xray jadi dua pesan
    /akun|/online) [[ -n ${a[1]:-} ]] || bagian=("$cmd ssh" "$cmd xray");;
    /cek) [[ -z ${a[2]:-} ]] && db_has "$SSHDB" 1 "${a[1]:-}" && db_has "$XDB" 2 "${a[1]:-}" && bagian=("$cmd ssh" "$cmd xray");;
  esac
  (( ${#bagian[@]} )) || bagian=("$1")
  bot_api sendChatAction 5 -o /dev/null -d "chat_id=$TG_CHAT" -d action=typing
  hasil=$(bot_cmd "${bagian[0]}" </dev/null)
  # pertanyaan & ketikan selesai dipakai; menu baru dikirim di bawah hasil
  bot_hapus "${BOT_SAMPAH[@]}"; BOT_SAMPAH=(); BOT_MSG=""
  BOT_TERKIRIM=()
  [[ $hasil != "Akun "*"tidak ada"* ]] || hasil+=$'\n'"Cek nama akun lewat 📋 Daftar."
  bot_kirim "$hasil"
  for j in "${bagian[@]:1}"; do bot_kirim "$(bot_cmd "$j" </dev/null)"; done
  bot_penting "$cmd" "$hasil" || BOT_SEMENTARA=("${BOT_TERKIRIM[@]}")
  if [[ ${a[0]:-} == /cek && ${#bagian[@]} == 1 && $hasil == *"AKUN "* ]]; then
    local jn=${a[2]:-}
    [[ -n $jn ]] || { if db_has "$SSHDB" 1 "${a[1]}"; then jn=ssh; else jn=xray; fi; }
    bot_aksi_menu "${a[1]}" "$jn"
  elif [[ ${a[0]:-} == /cek && ${#bagian[@]} == 2 ]]; then   # nama sama di SSH dan Xray: pilih yang mau diurus
    bot_tombol "Kelola ${a[1]} yang mana?" "🔐 Aksi SSH=z:ssh:${a[1]}|🚀 Aksi Xray=z:xray:${a[1]}" "⬅️ Kembali=x"
  else
    local terkait=""
    ! bot_penting "$cmd" "$hasil" || terkait=$(bot_akun_terkait "${a[@]}")
    bot_menu "" "$terkait"
  fi
}

bot_isi() {   # bot_isi <nilai>  -> isi langkah yang sedang ditunggu
  local v=${1,,} c=${BOT_ALUR%% *} ada=0
  case $BOT_TUNGGU in
    user)
      [[ $v =~ ^[a-z][a-z0-9_-]{2,15}$ ]] || { bot_tombol "Username tidak valid. Ketik lagi (3-16 karakter, diawali huruf):" "$BOT_NAV"; return; }
      { db_has "$SSHDB" 1 "$v" || db_has "$XDB" 2 "$v"; } && ada=1
      case $c in
        /ssh)    db_has "$SSHDB" 1 "$v" && { bot_tombol "User $v sudah ada. Ketik nama lain:" "$BOT_NAV"; return; };;
        /vmess|/vless|/trojan) db_has "$XDB" 2 "$v" && { bot_tombol "User $v sudah ada. Ketik nama lain:" "$BOT_NAV"; return; };;
        /limit)  db_has "$SSHDB" 1 "$v" || { bot_tombol "Akun SSH $v tidak ada. Ketik lagi:" "📋 Pilih dari daftar=g:0" "$BOT_NAV"; return; };;
        /kuota)  db_has "$XDB" 2 "$v" || { bot_tombol "Akun Xray $v tidak ada. Ketik lagi:" "📋 Pilih dari daftar=g:0" "$BOT_NAV"; return; };;
        *)       [[ $BOT_JENIS != ssh ]] || { db_has "$SSHDB" 1 "$v" || ada=0; }
                 [[ $BOT_JENIS != xray ]] || { db_has "$XDB" 2 "$v" || ada=0; }
                 (( ada )) || { bot_tombol "Akun $v tidak ada. Ketik lagi:" "📋 Pilih dari daftar=g:0" "$BOT_NAV"; return; };;
      esac
      BOT_ALUR+=" $v"
      case $c in
        /cek|/buka) bot_jalankan "$BOT_ALUR $BOT_JENIS";;
        /kunci|/hapus|/reset) bot_minta "$BOT_ALUR $BOT_JENIS";;
        /limit) bot_tanya limit;;
        /kuota) bot_tanya kuota;;
        /perpanjang) BOT_ALUR+=" $BOT_JENIS"; bot_tanya hari;;
        *) bot_tanya hari;;
      esac;;
    hari)
      [[ $v =~ ^[1-9][0-9]{0,3}$ ]] && (( v <= 3650 )) || { bot_tanya hari; return; }
      local jenis=""
      if [[ $c == /perpanjang ]]; then read -r _ _ jenis <<<"$BOT_ALUR"; [[ -z $jenis ]] || BOT_ALUR=${BOT_ALUR% *}; fi
      BOT_ALUR+=" $v${jenis:+ $jenis}"
      case $c in /vmess|/vless|/trojan) bot_tanya kuota;; *) bot_jalankan "$BOT_ALUR";; esac;;
    kuota)
      [[ $v =~ ^[0-9]{1,6}(\.[0-9]{1,2})?$ ]] || { bot_tanya kuota; return; }
      bot_jalankan "$BOT_ALUR $v";;
    limit)
      [[ $v =~ ^[0-9]{1,2}$ ]] || { bot_tombol "Ketik angka 0-99:" "$BOT_NAV"; return; }
      bot_jalankan "$BOT_ALUR $v";;
    *) bot_menu "Gunakan tombol di bawah:";;
  esac
}

bot_klik() {   # bot_klik <data tombol>
  local k=${1%%:*} v=${1#*:}
  (( $(date +%s) - BOT_WAKTU <= 300 )) || bot_reset   # tanya-jawab yang ditinggal 5 menit dibatalkan
  BOT_WAKTU=$(date +%s)
  bot_buang_sementara
  case $1 in
    x)        bot_menu;;
    b)        bot_kembali;;
    e:*)      # tombol aksi pada detail akun: e:<aksi>:<jenis>:<user>
      local act j u
      IFS=: read -r _ act j u <<<"$1"
      bot_reset
      { [[ $j == ssh ]] && db_has "$SSHDB" 1 "$u"; } || { [[ $j == xray ]] && db_has "$XDB" 2 "$u"; } || { bot_menu "Akun $u sudah tidak ada."; return; }
      BOT_JENIS=$j
      case $act in
        qrtls|qrntls) [[ $j == xray ]] || { bot_menu; return; }
          if [[ $act == qrtls ]]; then bot_qr "$u"; else bot_qr "$u" 80; fi
          BOT_MSG=""; bot_aksi_menu "$u" xray;;   # menu aksi dipindah ke bawah foto
        renew) BOT_ALUR="/perpanjang $u $j"; bot_tanya hari;;
        kunci|hapus|reset) bot_minta "/$act $u $j";;
        buka)  bot_jalankan "/buka $u $j";;
        limit) BOT_ALUR="/limit $u"; bot_tanya limit;;
        kuota) BOT_ALUR="/kuota $u"; bot_tanya kuota;;
        *)     bot_menu;;
      esac;;
    l:ssh|l:xray) bot_reset; BOT_ALUR=/cek; BOT_JENIS=$v; bot_tanya user;;
    z:ssh:*|z:xray:*)   # "Kembali ke akun" setelah tindakan selesai
      local j=${v%%:*} u=${v#*:}
      bot_reset
      if bot_ada "$j" "$u"; then bot_aksi_menu "$u" "$j"; else bot_menu "Akun $u sudah tidak ada."; fi;;
    u:*|g:*)
      [[ $BOT_TUNGGU == user ]] || { bot_menu "Tombol sudah kedaluwarsa. Pilih menu:"; return; }
      if [[ $k == u ]]; then bot_isi "$v"; else [[ $v =~ ^[0-9]{1,4}$ ]] && bot_pilih "$v"; fi;;
    w:ssh:*|w:xray:*|h:ssh:*|h:xray:*)   # tombol pada notifikasi
      local j=${v%%:*} u=${v#*:} db=$SSHDB kol=1
      BOT_MSG=""   # notifikasinya dibiarkan tersimpan
      [[ $j == ssh ]] || { db=$XDB; kol=2; }
      bot_reset
      db_has "$db" "$kol" "$u" || { bot_menu "Akun $u sudah tidak ada. Pilih menu:"; return; }
      if [[ $k == w ]]; then bot_minta "/perpanjang $u 30 $j"
      else BOT_ALUR="/perpanjang $u $j"; bot_tanya hari; fi;;
    o:*)      [[ $v =~ ^[0-9]{1,4}$ ]] && { bot_reset; bot_habis "$v"; };;
    r:ssh:*|r:xray:*)   # pesan pengingat untuk disalin ke pelanggan
      local j=${v%%:*} u=${v#*:}
      bot_reset
      bot_ada "$j" "$u" || { bot_menu "Akun $u sudah tidak ada."; return; }
      BOT_MSG=""; bot_kirim "$(bot_pengingat "$j" "$u")"
      bot_habis;;
    m:ssh)    BOT_ALUR=/ssh; bot_tanya user;;
    m:xray)   bot_reset; BOT_TUNGGU=proto; bot_tombol "🚀 Buat akun Xray. Pilih protokol:" "VMess=p:vmess|VLESS=p:vless|Trojan=p:trojan" "$BOT_NAV";;
    m:trial)  bot_reset; BOT_TUNGGU=tipe; bot_tombol "⏱ Akun percobaan, terhapus otomatis. Pilih jenisnya:" "SSH=t:ssh|VMess=t:vmess" "VLESS=t:vless|Trojan=t:trojan" "$BOT_NAV";;
    m:cek)    bot_tanya_jenis /cek;;
    m:renew)  bot_tanya_jenis /perpanjang;;
    m:status) bot_jalankan /status;;
    m:habis)  bot_habis;;
    m:help)   bot_jalankan /help;;
    p:vmess|p:vless|p:trojan)
      [[ $BOT_TUNGGU == proto ]] || { bot_menu "Tombol sudah kedaluwarsa. Pilih menu:"; return; }
      BOT_ALUR=/$v; bot_tanya user;;
    t:ssh|t:vmess|t:vless|t:trojan)
      [[ $BOT_TUNGGU == tipe ]] || { bot_menu "Tombol sudah kedaluwarsa. Pilih menu:"; return; }
      BOT_ALUR="/trial $v"; BOT_TUNGGU=jam; bot_tombol "Berapa lama?" "1 jam=j:1|3 jam=j:3|24 jam=j:24" "$BOT_NAV";;
    j:1|j:3|j:24)
      [[ $BOT_TUNGGU == jam ]] || { bot_menu "Tombol sudah kedaluwarsa. Pilih menu:"; return; }
      bot_jalankan "$BOT_ALUR $v";;
    k:ssh|k:xray)
      [[ $BOT_TUNGGU == pilihjenis ]] || { bot_menu "Tombol sudah kedaluwarsa. Pilih menu:"; return; }
      BOT_JENIS=$v; bot_tanya user;;
    m:info)   bot_reset; bot_tombol "📋 Lihat daftar akun, user yang sedang online, atau trafik Xray:" "🔐 Akun SSH=c:akun:ssh|🔐 SSH online=c:online:ssh" "🚀 Akun Xray=c:akun:xray|🚀 Xray online=c:online:xray" "📈 Trafik Xray=c:trafik" "⬅️ Kembali=x";;
    m:kelola) bot_reset; bot_tombol "🛠 Ubah akun yang sudah ada: kunci, buka, batasi, reset, atau hapus." "🔒 Kunci=a:kunci|🔓 Buka=a:buka" "👥 Batas login=a:limit|📊 Kuota=a:kuota" "🗑 Hapus=a:hapus|🔑 Reset=a:reset" "⬅️ Kembali=x";;
    m:server) bot_reset; bot_tombol "⚙️ Restart layanan atau kirim backup terenkripsi:" "🔄 Restart=m:restart|💾 Backup=c:backup" "⬅️ Kembali=x";;
    m:restart) bot_reset; bot_tombol "Restart layanan mana?" "xray=s:xray|nginx=s:nginx|dropbear=s:dropbear" "ssh=s:ssh|sshws=s:sshws|cron=s:cron" "fail2ban=s:fail2ban|Semua=s:semua" "⬅️ Kembali=m:server";;
    c:backup) bot_reset; bot_minta /backup;;
    c:akun:ssh|c:akun:xray|c:online:ssh|c:online:xray|c:trafik) bot_jalankan "/${v/:/ }";;
    a:kunci|a:buka|a:hapus|a:reset) bot_tanya_jenis "/$v";;
    a:limit)  bot_reset; BOT_ALUR=/limit; BOT_JENIS=ssh; bot_tanya user;;
    a:kuota)  bot_reset; BOT_ALUR=/kuota; BOT_JENIS=xray; bot_tanya user;;
    s:*)      bot_reset; bot_minta "/restart $v";;
    n:*)
      [[ $BOT_TUNGGU == limit ]] || { bot_menu "Tombol sudah kedaluwarsa. Pilih menu:"; return; }
      bot_isi "$v";;
    y:*)      # kode konfirmasi harus cocok: tombol Ya lama tidak boleh menjalankan permintaan baru
      [[ $BOT_TUNGGU == ya && $v == "$BOT_KODE" ]] || { bot_menu "Konfirmasi sudah kedaluwarsa. Pilih menu:"; return; }
      bot_jalankan "$BOT_ALUR";;
    d:*|q:*)
      if [[ ($k == d && $BOT_TUNGGU == hari) || ($k == q && $BOT_TUNGGU == kuota) ]]; then bot_isi "$v"
      else bot_menu "Tombol sudah kedaluwarsa. Pilih menu:"; fi;;
    *) bot_menu;;
  esac
}

bot_proses() {   # bot_proses <chat> <pengirim> <waktu> <teks>
  # hanya chat pribadi pemilik; pesan lebih dari 2 menit diabaikan agar tidak dijalankan terlambat
  [[ $1 == "$TG_CHAT" && $2 == "$TG_CHAT" ]] || { log "(bot) pesan ditolak dari id $2"; return 0; }
  (( $(date +%s) - $3 <= 120 )) || return 0
  [[ -n $4 ]] || return 0
  (( $(date +%s) - BOT_WAKTU <= 300 )) || bot_reset
  BOT_WAKTU=$(date +%s)
  bot_buang_sementara
  [[ -z $BOT_MASUK ]] || BOT_SAMPAH+=("$BOT_MASUK")
  BOT_MASUK=""
  local k
  if k=$(bot_tekan "$4"); then bot_reset; BOT_MSG=""; bot_klik "$k"; return; fi
  case ${4,,} in
    /start) bot_daftar_perintah; bot_papan; bot_menu;;
    /menu) bot_papan; bot_menu;;
    /*) bot_reset; bot_ketik "$4";;   # perintah ketik tetap bisa
    *) if [[ -n $BOT_TUNGGU ]]; then bot_isi "$4"; else bot_menu; fi;;
  esac
}

bot_run() {
  local r off="" f=$BASE/bot.offset id chat from waktu klik mid teks
  [[ -f $f ]] && off=$(<"$f")
  while :; do
    load_conf
    [[ ${BOT:-off} == on && -n $TG_TOKEN && $TG_CHAT =~ ^[0-9]+$ ]] || return 0
    if [[ -z $off ]]; then   # pertama kali: lewati pesan lama
      r=$(bot_api getUpdates 20 -d offset=-1) && jq -e .ok >/dev/null 2>&1 <<<"$r" || { sleep 5; continue; }
      off=$(jq -r '(.result[-1].update_id // -1) + 1' <<<"$r"); echo "$off" > "$f"; continue
    fi
    r=$(bot_api getUpdates 65 -d "offset=$off" -d timeout=50) && jq -e .ok >/dev/null 2>&1 <<<"$r" || { sleep 10; continue; }
    while IFS=$'\t' read -r id chat from waktu klik mid teks; do
      off=$(( id + 1 )); echo "$off" > "$f"   # dicatat dulu: perintah tidak pernah dijalankan dua kali
      if [[ $klik == - ]]; then BOT_MASUK=""; [[ $mid == 0 ]] || BOT_MASUK=$mid; bot_proses "$chat" "$from" "$waktu" "$teks"
      elif [[ $chat == "$TG_CHAT" && $from == "$TG_CHAT" ]]; then
        bot_api answerCallbackQuery 8 -o /dev/null -d "callback_query_id=$klik"
        BOT_MSG=""; [[ $mid == 0 ]] || BOT_MSG=$mid
        bot_klik "$teks"
        BOT_MSG=""
      else log "(bot) tombol ditolak dari id $from"; fi
    done < <(jq -r '.result[] | (.callback_query) as $k | (if $k then $k.message else .message end) as $m
                    | [.update_id, ($m.chat.id // 0), (($k.from // $m.from).id // 0), ($m.date // 0), ($k.id // "-"), ($m.message_id // 0),
                       (($k.data // $m.text // "") | gsub("[\t\r\n]+"; " "))] | @tsv' <<<"$r")
  done
}

bot_unit() {
  cat > "$BOT_UNIT" <<U
[Unit]
Description=Tunnel Manager - bot admin Telegram
After=network-online.target
Wants=network-online.target

[Service]
Environment=LANG=C.UTF-8
ExecStart=$BIN bot run
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
U
  bot_daftar_perintah
  systemctl daemon-reload; systemctl enable tunnel-bot; systemctl restart tunnel-bot
}

bot_set() {   # bot_set on|off
  if [[ $1 == on ]]; then
    [[ -n ${TG_TOKEN:-} ]] || { err "Atur Token & Chat ID dulu (menu Telegram > 1)."; return 1; }
    [[ $TG_CHAT =~ ^[0-9]+$ ]] || { err "Bot admin hanya untuk chat pribadi (Chat ID grup tidak boleh)."; return 1; }
    conf_set BOT on; BOT=on; rm -f "$BASE/bot.offset"
    bot_unit || { err "Bot gagal dijalankan (cek: journalctl -u tunnel-bot)."; return 1; }
    msg "Bot aktif. Kirim /menu ke bot Anda."
  else
    conf_set BOT off; BOT=off
    if [[ -f $BASE/bot.papan && -n ${TG_TOKEN:-} ]]; then   # cabut keyboard menu
      bot_api sendMessage 10 -o /dev/null -d "chat_id=$TG_CHAT" --data-urlencode "text=Bot admin dimatikan." --data-urlencode 'reply_markup={"remove_keyboard":true}'
    fi
    rm -f "$BASE/bot.papan"
    systemctl disable --now tunnel-bot >/dev/null 2>&1; rm -f "$BOT_UNIT" "$BASE/bot.offset"; systemctl daemon-reload
    msg "Bot dimatikan."
  fi
}

telegram_menu() {
  local c st
  while true; do
    clear
    if [[ -n ${TG_TOKEN:-} ]]; then st=on; else st=off; fi
    {
    opsi 1 "Set Token & Chat ID"
    opsi 2 "Send Test"
    opsi 3 "Disable"
    opsi 4 "Scheduled Report (${REPORT:-off})"
    opsi 5 "Admin Bot (${BOT:-off})"
    opsi 6 "Customer Contact (${KONTAK:-off})"
    sekat
    echo " Buat bot lewat @BotFather, cek chat ID"
    echo " di @userinfobot, lalu kirim satu pesan"
    echo " ke bot Anda agar bot boleh membalas."
    sekat
    kembali
    } | bingkai "TELEGRAM ($st)"
    read -rp "$PILIH" c || return
    case $c in
      [1-6]) clear
             case $c in 1) kepala "SET TOKEN & CHAT ID";; 2) kepala "SEND TEST";; 3) kepala "DISABLE TELEGRAM";; 5) kepala "ADMIN BOT";; 6) kepala "CUSTOMER CONTACT";; esac
             ( if [[ $c == 5 ]]; then
                 if [[ ${BOT:-off} == on ]]; then bot_set off; else bot_set on; fi
               else
                 [[ $c != 3 || ${BOT:-off} != on ]] || bot_set off
                 tg_setup "$c"
               fi ); load_conf; echo; pause;;
      0) return;;
      x|X) exit 0;;
    esac
  done
}

tg_setup() {   # tg_setup <nomor aksi>
  local c=$1 t id
  case $c in
    1) read -rp "Bot Token (Enter = batal): " t; [[ -n $t ]] || { batal; return; }; read -rp "Chat ID (Enter = batal): " id; [[ -n $id ]] || { batal; return; }
       [[ $t =~ ^[0-9]+:[A-Za-z0-9_-]{30,}$ ]] || { err "Format token tidak valid."; return; }
       [[ $id =~ ^-?[0-9]+$ ]] || { err "Chat ID harus angka."; return; }
       if ! printf 'url = "https://api.telegram.org/bot%s/getMe"\n' "$t" | curl -s -m 8 -K - | jq -e .ok >/dev/null 2>&1; then
         err "Token ditolak Telegram."; return
       fi
       conf_set TG_TOKEN "$t"; conf_set TG_CHAT "$id"; TG_TOKEN=$t; TG_CHAT=$id
       tg_send "[${DOMAIN:-$(hostname)}] Notifikasi Tunnel Manager aktif."
       msg "Tersimpan. Pesan tes dikirim.";;
    2) [[ -n ${TG_TOKEN:-} ]] || { warn "Belum diatur."; return; }
       tg_send "[${DOMAIN:-$(hostname)}] Tes notifikasi OK."; msg "Terkirim.";;
    4) report_setup;;
    6) read -rp "Kontak, mis. @namaanda (- = hapus, Enter = batal): " t; [[ -n $t ]] || { batal; return; }
       [[ $t != - ]] || t=""
       conf_set KONTAK "$t"; KONTAK=$t; msg "Tersimpan."
       [[ ${BOT:-off} != on ]] || systemctl try-restart tunnel-bot >/dev/null 2>&1;;
    3) conf_set TG_TOKEN ""; conf_set TG_CHAT ""; TG_TOKEN=""; TG_CHAT=""; msg "Dinonaktifkan.";;
  esac
}

# ---------------------------------------------------------------------
#  Helper umum
# ---------------------------------------------------------------------
db_has()  { awk -F'|' -v kc="$2" -v k="$3" '$kc==k{f=1} END{exit !f}' "$1"; }
db_get()  { awk -F'|' -v kc="$2" -v k="$3" -v c="$4" '$kc==k{print $c; exit}' "$1"; }
db_upd()  { local t; t=$(mktemp)
            awk -F'|' -v OFS='|' -v kc="$2" -v k="$3" -v c="$4" -v v="$5" '$kc==k{$c=v}{print}' "$1" > "$t" && cat "$t" > "$1"; rm -f "$t"; }
db_rm()   { local t; t=$(mktemp)
            awk -F'|' -v kc="$2" -v k="$3" '$kc!=k' "$1" > "$t" && cat "$t" > "$1"; rm -f "$t"; }

hb()    { awk -v b="${1:-0}" 'BEGIN{split("B KB MB GB TB",u," ");i=1;while(b>=1024&&i<5){b/=1024;i++}printf "%.2f %s",b,u[i]}'; }
gb2b()  { awk -v g="$1" 'BEGIN{printf "%.0f", g*1073741824}'; }
qtxt()  { local q=${1:-0} u=${2:-0}
          if (( q == 0 )); then echo "$(hb "$u") / unlimited"; else echo "$(hb "$u") / $(hb "$q")"; fi; }

# Kunci hanya diambil setelah semua pertanyaan dijawab, tepat sebelum data diubah.
# Aksi menu berjalan di subshell, jadi kunci lepas sendiri saat aksi selesai.
kunci() {
  exec 9>"$LOCK"
  flock -w 60 9 || { err "Proses lain sedang mengubah data, coba lagi."; exit 1; }
  load_conf
}
buka() { flock -u 9 2>/dev/null; return 0; }
kunci_akun() {   # kunci_akun <file> <kolom>  -> akun $U bisa saja sudah dihapus selagi menunggu ketikan
  kunci
  db_has "$1" "$2" "$U" || { err "Akun sudah tidak ada."; return 1; }
}

kv_set() {   # kv_set <file> <kunci> [isi...]  -> ganti baris kunci; tanpa isi = hapus
  local f=$1 k=$2; shift 2
  [[ -f $f ]] && db_rm "$f" 1 "$k"
  (( $# )) && { local IFS='|'; echo "$k|$*" >> "$f"; }
  return 0
}
kv_get() { [[ -f $1 ]] && db_get "$1" 1 "$2" 2; }

ask_user() {
  tanya "Username" U
  [[ -n $U ]] || { batal; return 1; }
  [[ $U =~ ^[a-z][a-z0-9_-]{2,15}$ ]] || { err "Username tidak valid (3-16 karakter, diawali huruf)."; return 1; }
}
ask_days() {
  tanya "Days" HARI
  [[ -n $HARI ]] || { batal; return 1; }
  [[ $HARI =~ ^[0-9]+$ && $HARI -ge 1 && $HARI -le 3650 ]] || { err "Jumlah hari tidak valid."; return 1; }
}
choose() {   # choose <file> <kolom-username> <fungsi-list>  -> $U; boleh ketik nomor atau username
  [[ -s $1 ]] || { warn "Belum ada akun."; return 1; }
  local -a nama
  # disalin sebelum daftar tampil, agar nomor tidak bergeser bila cron menghapus akun selagi menunggu ketikan
  mapfile -t nama < <(awk -F'|' -v c="$2" '$1!=""{print $c}' "$1")
  "$3"; echo
  read -rp " ${C}❯${N} No/Username (Enter = batal): " U
  [[ -n $U ]] || return 3
  # username selalu diawali huruf, jadi angka pasti berarti nomor urut
  if [[ $U =~ ^[0-9]{1,6}$ ]]; then
    (( 10#$U >= 1 && 10#$U <= ${#nama[@]} )) || { err "Nomor tidak ada di daftar."; return 1; }
    U=${nama[10#$U - 1]}
    echo " Akun dipilih: ${B}$U${N}"
  fi
  db_has "$1" "$2" "$U" || { err "Akun tidak ditemukan."; return 1; }
}
sisa_hari() {   # sisa_hari <tanggal-exp>  -> "03 Feb (40 days)" berwarna (merah: habis, kuning: <= 3 hari)
  local a b h t w=$G ket
  a=$(date -u -d "$(today)" +%s); b=$(date -u -d "$1" +%s 2>/dev/null) || { echo "-"; return; }
  h=$(( (b - a) / 86400 )); t=$(LC_ALL=C date -d "$1" '+%d %b')
  if (( h <= 0 )); then w=$R; ket=expired
  else (( h <= 3 )) && w=$Y; ket="$h days"; (( h == 1 )) && ket="1 day"; fi
  echo "$w$t ($ket)$N"
}
ringkas_akun() {   # ringkas_akun <file> <kolom-user> <kolom-exp> <kolom-status> <total>
  local l e w=43 a b c p1 p2 we="" wl=""
  (( $(ui_w) >= 58 )) && w=59
  l=$(awk -F'|' -v c="$4" 'NF && $c=="locked"{n++} END{print n+0}' "$1"); e=$(exp_count "$1" "$2" "$3")
  (( e )) && we=$Y; (( l )) && wl=$R
  a="Total: $5"; b="Expiring: $e"; c="Locked: $l"
  p1=$(( (w - ${#b}) / 2 - ${#a} )); (( p1 > 0 )) || p1=1
  p2=$(( w - ${#a} - p1 - ${#b} - ${#c} )); (( p2 > 0 )) || p2=1
  sekat
  printf ' %s%*s%s%s%s%*s%s%s%s\n' "$a" "$p1" "" "$we" "$b" "${we:+$N}" "$p2" "" "$wl" "$c" "${wl:+$N}"
}
ringkas_renew() {   # ringkas_renew <user> <hari> <exp-lama> <exp-baru>  -> kartu untuk pelanggan
  local satuan=Days; (( $2 == 1 )) && satuan=Day
  kepala "RENEW SUCCESS"
  rinci "Username" "$1"
  rinci "Added" "$2 $satuan"
  rinci "Old Expiry" "$(LC_ALL=C date -d "$3" '+%d %b, %Y')"
  rinci "New Expiry" "$(LC_ALL=C date -d "$4" '+%d %b, %Y')"
  kaki
}
status_warna() {   # status_warna <status>
  local c=$Y
  case $1 in active*) c=$G;; locked*) c=$R;; esac
  echo "$c● $1$N"
}
new_exp() {   # new_exp <exp_lama> <hari>
  local base; base=$(today)
  [[ $1 > $base ]] && base=$1
  date -d "$base +$2 days" +%F
}

# =====================================================================
#  SSH  (OpenSSH + Dropbear + SSH-WS)
# =====================================================================
ssh_port() {   # port OpenSSH (cadangan: 22 bila sshd -T gagal)
  local p; p=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')
  [[ $p =~ ^[0-9]+$ ]] && echo "$p" || echo 22
}
# Proses sesi Dropbear tetap milik root, jadi pemiliknya dibaca dari log: "auth succeeded for 'user'".
dropbear_log() { journalctl -b -q --no-pager -o short _SYSTEMD_UNIT=dropbear.service + SYSLOG_IDENTIFIER=dropbear 2>/dev/null; }
dropbear_map() {   # -> "pid user" per koneksi yang sudah login (koneksi baru pada PID yang sama menghapus data lama)
  dropbear_log | awk -v q="'" '
    { pid="" }
    match($0, /\[[0-9]+\] [A-Z][a-z][a-z] +[0-9]+ [0-9:]+ /) { pid=substr($0, RSTART+1); sub(/\].*/, "", pid) }
    pid=="" && match($0, /dropbear\[[0-9]+\]/) { pid=substr($0, RSTART+9, RLENGTH-10) }
    pid=="" { next }
    /Child connection from/ { delete u[pid] }
    index($0, "auth succeeded for " q) { n=$0; sub(".*auth succeeded for " q, "", n); sub(q ".*", "", n); u[pid]=n }
    END { for (p in u) print p, u[p] }'
}
dropbear_sessions() {   # PID sesi Dropbear milik user yang masih hidup
  local pid name
  while read -r pid name; do
    [[ $name == "$1" && $(ps -o comm= -p "$pid" 2>/dev/null) == dropbear ]] && echo "$pid"
  done <<<"${DB_MAP-$(dropbear_map)}"
}
ssh_kill() {
  local pid DB_MAP; DB_MAP=$(dropbear_map)
  for pid in $(dropbear_sessions "$1"); do kill -KILL "$pid" 2>/dev/null; done
  pkill -KILL -u "$1" 2>/dev/null; return 0
}
ssh_sessions() { { pgrep -u "$1" -f 'sshd(-session)?:|dropbear' 2>/dev/null; dropbear_sessions "$1"; } | sort -un; }

# ---- tampilan layar akun (tanpa melipat teks, agar link & payload utuh saat disalin) ----
garis_akun() { garis_g "${1:-─}" $(( $(ui_w) + 2 )); }
kepala() {   # kepala <judul>  -> layar baru berjudul di tengah
  local LC_ALL=C.UTF-8 t="[ $1 ]" h="" p
  [[ -n $N ]] && h=$'\e[38;5;34m'
  [[ -t 1 ]] && clear
  p=$(( ($(ui_w) + 2 - ${#t}) / 2 )); (( p > 0 )) || p=0
  garis_akun "═"; printf '%*s%s%s%s\n' "$p" "" "$h$B" "$t" "$N"; garis_akun "═"
}
kaki() {
  local k="SCRIPT BY ${BRAND:-TUNNEL MANAGER}" h="" p
  [[ -n $N ]] && h=$'\e[38;5;34m'
  p=$(( ($(ui_w) + 2 - ${#k}) / 2 )); (( p > 0 )) || p=0
  garis_akun "═"; printf '%*s%s%s%s\n' "$p" "" "$h$B" "$k" "$N"; garis_akun "═"
}
rinci() { local w=""; [[ -n $N ]] && w=$'\e[38;5;255m'; printf ' %s%-13s : %s%s\n' "$B$w" "$1" "$2" "$N"; }   # rinci <label> <isi>
tanya() { local q; printf -v q ' %-14s : ' "$1"; read -rp "$q" "$2"; }   # tanya <label> <variabel>
masa_akun() {   # masa_akun <user> <exp>  -> sisa hari & tanggal habis (merah)
  local n t
  n=$(( ($(date -d "$2" +%s) - $(date -d "$(today)" +%s) + 43200) / 86400 ))
  t=$(masa_berlaku "$1" "$2")
  [[ $t == "$2" ]] && t=$(LC_ALL=C date -d "$2" '+%d %b, %Y')
  printf ' %s%-13s : %s %s%s\n' "$R" "Remaining" "$n" "$( (( n == 1 )) && echo Day || echo Days )" "$N"
  printf ' %s%-13s : %s%s\n' "$R" "Valid Until" "$t" "$N"
}

masa_berlaku() {   # masa_berlaku <user> <exp>  -> akun trial memakai jam habis yang sebenarnya
  local t=""
  [[ -f $TRIALDB ]] && t=$(db_get "$TRIALDB" 1 "$1" 3)
  if [[ $t =~ ^[0-9]+$ ]]; then date -d "@$t" '+%F %H:%M (%Z)'; else echo "$2"; fi
}

ssh_info() {  # user pass exp limit
  local host=${DOMAIN:-$(curl -s4 ifconfig.me)}
  local lim=$4; [[ $lim == 0 ]] && lim="unlimited" || lim="$lim login"
  kepala "SSH ACCOUNT"
  rinci "Username" "$1"
  [[ -n $2 ]] && rinci "Password" "$2"
  rinci "Login Limit" "$lim"
  rinci "Domain" "$host"
  rinci "ISP" "$(nama_isp)"
  rinci "OpenSSH" "$(ssh_port)"
  local db="${DB_PORTS[*]}"; rinci "Dropbear" "${db// /, }"
  rinci "SSH WS" "80"
  rinci "SSL/TLS" "443"
  rinci "Path WS" "/ssh-ws"
  [[ -n ${INFO_STATUS:-} ]] && rinci "Status" "$INFO_STATUS"
  if [[ -n $2 ]]; then
    garis_akun
    rinci "Port 80" "$host:80@$1:$2"
    rinci "Port 443" "$host:443@$1:$2"
  fi
  garis_akun
  rinci "Payload WS" "GET / HTTP/1.1[crlf]Host: ${host}[crlf]Upgrade: websocket[crlf][crlf]"
  garis_akun
  masa_akun "$1" "$3"
  kaki
}

ssh_add() {
  kepala "CREATE SSH ACCOUNT"; echo " ${D}Kosongkan lalu Enter untuk batal.${N}"; echo
  ask_user || return; local u=$U
  if id "$u" &>/dev/null || db_has "$SSHDB" 1 "$u"; then err "User sudah ada."; return; fi
  local p lim exp
  tanya "Password" p   # kosong = acak
  [[ -z $p ]] && p=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 10)
  ask_days || return
  tanya "Limit [$DEFAULT_LIMIT]" lim
  lim=${lim:-$DEFAULT_LIMIT}; [[ $lim =~ ^[0-9]+$ ]] || lim=$DEFAULT_LIMIT
  exp=$(date -d "+$HARI days" +%F)
  kunci
  if id "$u" &>/dev/null || db_has "$SSHDB" 1 "$u"; then err "User sudah ada."; return; fi
  useradd -M -s /usr/sbin/nologin -e "$exp" "$u" || { err "useradd gagal."; return; }
  echo "$u:$p" | chpasswd
  echo "$u|$exp|$lim|active" >> "$SSHDB"
  evt "Akun SSH dibuat: $u (exp $exp, limit $lim)"
  msg "Akun SSH dibuat:"; ssh_info "$u" "$p" "$exp" "$lim"
}

_ssh_list() {
  local u exp lim st no=0 kn kanan=59 kata warna kiri batas
  if (( $(ui_w) >= 58 )); then kn=21; else kn=17; kanan=43; fi
  printf " %s%-*s%-8s%*s%s\n" "$C$B" $(( kn + 4 )) USERNAME LIMIT $(( kanan - kn - 13 )) STATUS "$N"
  sekat
  while IFS='|' read -r u exp lim st; do
    [[ -z $u ]] && continue
    no=$(( no + 1 ))
    case $st in
      active) kata=active; warna=$G; is_trial "$u" && { kata=trial; warna=$Y; };;
      locked) kata=locked; warna=$R;;
      *)      kata=$st; warna=$Y;;
    esac
    if [[ $lim == 0 ]]; then batas=unlimited; else batas="$lim login"; fi
    printf " %s%2d.%s %s%-*s%s%-9s%*s%s● %s%s\n" "$C$B" "$no" "$N" "$C$B" "$kn" "$u" "$N" "$batas" \
      $(( kanan - kn - 14 - ${#kata} - 2 )) "" "$warna" "$kata" "$N"
    if is_trial "$u"; then kiri="until $(date -d "@$(db_get "$TRIALDB" 1 "$u" 3)" +%H:%M)"; else kiri=$(sisa_hari "$exp"); fi
    echo "     $kiri"
  done < "$SSHDB"
  (( no )) || echo " Belum ada akun."
  (( no )) && ringkas_akun "$SSHDB" 1 2 4 "$no"
}
ssh_list() { _ssh_list "$@" | bingkai "${JUDUL:-SSH ACCOUNT LIST}"; }

_ssh_check() {
  local found=0 u exp lim st pids n ips pid pp ip filter p
  filter="( sport = :$(ssh_port)"
  for p in "${DB_PORTS[@]}"; do filter+=" or sport = :$p"; done
  filter+=" )"
  local k=36 warna; (( $(ui_w) >= 58 )) || k=24
  printf " %s%-*s%8s%s\n" "$C$B" "$k" USERNAME LOGIN "$N"
  sekat
  while IFS='|' read -r u exp lim st; do
    [[ -z $u ]] && continue
    pids=$(ssh_sessions "$u"); [[ -z $pids ]] && continue
    found=1; n=$(wc -w <<<"$pids"); ips=""
    for pid in $pids; do
      pp=$(ps -o ppid= -p "$pid" | tr -d ' ')
      ip=$(ss -tnpH state established "$filter" 2>/dev/null \
           | awk -v a="pid=$pid," -v b="pid=$pp," 'index($0,a)||index($0,b){print $4; exit}')
      ip=${ip%:*}
      [[ $ip == 127.0.0.1 ]] && ip="127.0.0.1(ws)"
      [[ -n $ip ]] && ips+="$ip"$'\n'
    done
    ips=$(printf '%s' "$ips" | sort -u | paste -sd,)
    warna=""; (( n > 3 )) && warna=$Y
    [[ $lim =~ ^[0-9]+$ ]] && (( 10#$lim > 0 && n > 10#$lim )) && warna=$R
    printf " %s%-*s%s%s%8s%s\n" "$C$B" "$k" "$u" "$N" "$warna" "$n/$lim" "$N"
    # IP hanya tampil bila lebih dari 3 sesi atau melewati batas
    [[ -n $warna && -n $ips ]] && ip_daftar "${ips//127.0.0.1(ws)/127.0.0.1 (ws)}"
  done < "$SSHDB"
  [[ $found -eq 0 ]] && echo " Tidak ada user SSH yang sedang login."
  return 0
}
ssh_check() { _ssh_check "$@" | bingkai "SSH ONLINE USERS"; }

ssh_del_core() { ssh_kill "$1"; userdel -f "$1" 2>/dev/null; db_rm "$SSHDB" 1 "$1"; trial_forget "$1"; }
ssh_del() {
  choose "$SSHDB" 1 ssh_list || return
  read -rp "Hapus '$U'? [y/N]: " a; [[ $a == [yY] ]] || return
  kunci_akun "$SSHDB" 1 || return
  ssh_del_core "$U"; evt "Akun SSH dihapus: $U"; msg "Akun $U dihapus."
}

ssh_lock() {
  choose "$SSHDB" 1 ssh_list || return
  kunci_akun "$SSHDB" 1 || return
  usermod -L "$U"; ssh_kill "$U"; db_upd "$SSHDB" 1 "$U" 4 locked
  evt "Akun SSH dikunci: $U"; msg "Akun $U dikunci & sesi aktif diputus."
}
ssh_unlock() {
  choose "$SSHDB" 1 ssh_list || return
  kunci_akun "$SSHDB" 1 || return
  [[ $(db_get "$SSHDB" 1 "$U" 2) > $(today) ]] || { err "Akun sudah kadaluarsa, gunakan menu Renew."; return; }
  usermod -U "$U"; db_upd "$SSHDB" 1 "$U" 4 active
  evt "Akun SSH dibuka: $U"; msg "Akun $U dibuka."
}

ssh_renew() {
  choose "$SSHDB" 1 ssh_list || return
  ask_days || return
  kunci_akun "$SSHDB" 1 || return
  local exp lama; lama=$(db_get "$SSHDB" 1 "$U" 2); exp=$(new_exp "$lama" "$HARI")
  chage -E "$exp" "$U"; usermod -U "$U"
  db_upd "$SSHDB" 1 "$U" 2 "$exp"; db_upd "$SSHDB" 1 "$U" 4 active
  trial_forget "$U"   # diperpanjang = menjadi akun biasa
  evt "Akun SSH diperpanjang: $U sampai $exp"; ringkas_renew "$U" "$HARI" "$lama" "$exp"
}

ssh_extra() {   # ubah batas login bersamaan
  choose "$SSHDB" 1 ssh_list || return
  local lim; read -rp "Batas login baru (0 = tanpa batas, Enter = batal): " lim; [[ -n $lim ]] || { batal; return; }
  [[ $lim =~ ^[0-9]+$ ]] || { err "Harus angka."; return; }
  kunci_akun "$SSHDB" 1 || return
  db_upd "$SSHDB" 1 "$U" 3 "$lim"; evt "Batas login SSH $U diubah: $lim"; msg "Selesai."
}

ssh_setpass() {   # ssh_setpass <user> <password>  (akun terkunci tetap terkunci)
  echo "$1:$2" | chpasswd
  [[ $(db_get "$SSHDB" 1 "$1" 4) == locked ]] && usermod -L "$1"
  return 0
}
ssh_reset() {   # ganti password + putus sesi yang sedang berjalan
  choose "$SSHDB" 1 ssh_list || return
  local a p
  warn "Sesi login akun $U yang sedang berjalan akan diputus."
  read -rp "Reset password '$U'? [y/N]: " a; [[ $a == [yY] ]] || return
  read -rp "New Password (kosong = acak): " p
  [[ -z $p ]] && p=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 10)
  kunci_akun "$SSHDB" 1 || return
  ssh_setpass "$U" "$p"; ssh_kill "$U"
  evt "Kredensial SSH direset: $U"
  msg "Password baru:"; ssh_info "$U" "$p" "$(db_get "$SSHDB" 1 "$U" 2)" "$(db_get "$SSHDB" 1 "$U" 3)"
}
ssh_trial() {
  kepala "SSH TRIAL ACCOUNT"
  trial_pick || return
  kunci
  local u p tend exp
  u=$(trial_name); p=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 10)
  tend=$(( $(date +%s) + TRIAL_SECS )); exp=$(trial_exp_date "$tend")
  useradd -M -s /usr/sbin/nologin -e "$exp" "$u" || { err "useradd gagal."; return; }
  echo "$u:$p" | chpasswd
  echo "$u|$exp|1|active" >> "$SSHDB"; echo "$u|ssh|$tend" >> "$TRIALDB"
  evt "Akun trial SSH dibuat: $u (s/d $(date -d "@$tend" '+%F %H:%M'), limit 1)"
  msg "Akun trial dibuat (otomatis dihapus pada $(date -d "@$tend" '+%F %H:%M')):"
  ssh_info "$u" "$p" "$exp" 1
}
ssh_view() {   # tampilkan ulang info akun (password tidak disimpan, bisa diganti)
  choose "$SSHDB" 1 ssh_list || return
  local a p
  INFO_STATUS=$(db_get "$SSHDB" 1 "$U" 4) ssh_info "$U" "" "$(db_get "$SSHDB" 1 "$U" 2)" "$(db_get "$SSHDB" 1 "$U" 3)"
  echo " (Password tidak disimpan di server sehingga tidak bisa ditampilkan.)"
  read -rp "Atur password baru? [y/N]: " a; [[ $a == [yY] ]] || return
  read -rp "New Password (kosong = acak): " p
  [[ -z $p ]] && p=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 10)
  kunci_akun "$SSHDB" 1 || return
  ssh_setpass "$U" "$p"
  evt "Password SSH diganti: $U"
  msg "Password baru:"; ssh_info "$U" "$p" "$(db_get "$SSHDB" 1 "$U" 2)" "$(db_get "$SSHDB" 1 "$U" 3)"
}

# =====================================================================
#  XRAY
# =====================================================================
xray_svc_user() {   # user:group layanan Xray (dibaca dari unit systemd; cadangan: xray, lalu nobody)
  local u g
  u=$(systemctl show -p User --value xray 2>/dev/null)
  g=$(systemctl show -p Group --value xray 2>/dev/null)
  [[ -n $u ]] || u=$(awk -F= '/^User=/{print $2; exit}' /etc/systemd/system/xray.service 2>/dev/null)
  if [[ -z $u ]]; then if id xray &>/dev/null; then u=xray; else u=nobody; fi; fi
  [[ -n $g ]] || g=$(id -gn "$u" 2>/dev/null)
  echo "$u:${g:-$u}"
}
# Izin log & config untuk user layanan Xray. Skrip instal resmi Xray menjalankan layanan sebagai
# user 'xray' (versi lama: 'nobody'); bila log/config tidak bisa diakses user itu, Xray gagal start.
xray_fix_perms() {
  local ug u g; ug=$(xray_svc_user); u=${ug%%:*}; g=${ug##*:}
  mkdir -p "$XLOGDIR"
  touch "$XLOGDIR/access.log" "$XLOGDIR/error.log"
  chown -R "$u:$g" "$XLOGDIR" 2>/dev/null; chmod 700 "$XLOGDIR"
  if [[ -f $XCFG ]]; then chgrp "$g" "$XCFG" 2>/dev/null; chmod 640 "$XCFG"; fi
  return 0
}
xray_restart_checked() {   # restart lalu pastikan benar-benar aktif; bila gagal: perbaiki izin, ulangi, lalu kembalikan config lama
  systemctl restart xray 2>/dev/null; sleep "$XRAY_WAIT"
  systemctl is-active --quiet xray 2>/dev/null && return 0
  xray_fix_perms; systemctl restart xray 2>/dev/null; sleep "$XRAY_WAIT"
  systemctl is-active --quiet xray 2>/dev/null && return 0
  err "Xray gagal berjalan dengan konfigurasi baru. Mengembalikan konfigurasi sebelumnya..."
  if [[ -f $XCFG.bak ]]; then cp -a "$XCFG.bak" "$XCFG"; xray_fix_perms; systemctl restart xray 2>/dev/null; fi
  journalctl -u xray -n 8 --no-pager 2>/dev/null | sed 's/^/    /' >&2
  return 1
}
xray_verify() {   # dipakai setelah install/upgrade/perbaikan
  if systemctl is-active --quiet xray 2>/dev/null; then msg "Xray berjalan."; return 0; fi
  err "Xray TIDAK berjalan. Log terakhir:"
  journalctl -u xray -n 15 --no-pager 2>/dev/null | sed 's/^/    /' >&2
  warn "Coba: tunnel  ->  Layanan  ->  Perbaiki Xray   (atau: tunnel fix)"
  return 1
}

xray_mutate() {   # argumen = argumen jq (filter di paling akhir)
  local tmp out
  tmp=$(mktemp --suffix=.json)   # Xray menentukan format dari ekstensi berkas: wajib .json
  if ! jq "$@" "$XCFG" > "$tmp"; then rm -f "$tmp"; err "jq gagal."; return 1; fi
  if ! out=$(xray run -test -config "$tmp" 2>&1); then
    rm -f "$tmp"; err "Konfigurasi baru tidak valid, perubahan dibatalkan."
    printf '%s\n' "$out" | grep -v '\[Warning\]' | tail -3 >&2
    return 1
  fi
  xray_collect                     # simpan pemakaian sebelum restart (counter ada di memori)
  cp -a "$XCFG" "$XCFG.bak"; install -m 640 "$tmp" "$XCFG"; rm -f "$tmp"
  xray_fix_perms
  xray_restart_checked
}

# Tambahkan fitur v2 (stats API, inbound SSH-WS, routing) ke config Xray.
# Idempotent: akun yang sudah ada tidak disentuh.
xray_patch_filter() {
cat <<'EOF'
.stats = {}
| .api = {tag:"api", services:["StatsService"]}
| .policy = ((.policy // {}) | .levels = {"0":{statsUserUplink:true, statsUserDownlink:true}})
| .inbounds = (
    ((.inbounds // []) | map(select(.tag != "api" and .tag != "ssh-ws")))
    + [ {tag:"api", listen:"127.0.0.1", port:$ap, protocol:"dokodemo-door",
         settings:{address:"127.0.0.1"}} ] )
| .inbounds |= map(if ((.streamSettings.network // "") == "ws")
                   then .streamSettings.sockopt.trustedXForwardedFor = ["X-Forwarded-For"] else . end)
| .routing.domainStrategy = (.routing.domainStrategy // "AsIs")
| .routing.rules = (
    [ {type:"field", inboundTag:["api"],    outboundTag:"api"} ]
    + ((.routing.rules // []) | map(select(.inboundTag == null))) )
EOF
}
xray_patch() {
  xray_mutate --argjson sp "$(ssh_port)" --argjson ap "$API_PORT" --argjson wp "$SSHWS_PORT" \
              "$(xray_patch_filter)"
}

is_trial()      { [[ -f $TRIALDB ]] && db_has "$TRIALDB" 1 "$1"; }
trial_forget()  { [[ -f $TRIALDB ]] && db_rm "$TRIALDB" 1 "$1"; return 0; }
trial_pick() {   # pilih durasi -> $TRIAL_SECS
  local c
  echo " (1) 1 hour   (2) 3 hours   (3) 1 day"
  tanya "Duration [1]" c
  case ${c:-1} in 1) TRIAL_SECS=3600;; 2) TRIAL_SECS=10800;; 3) TRIAL_SECS=86400;; *) err "Pilihan salah."; return 1;; esac
}
trial_name() {   # nama unik: trial1234
  local n
  while true; do
    n="trial$(shuf -i 1000-9999 -n1)"
    if ! db_has "$SSHDB" 1 "$n" && ! db_has "$XDB" 2 "$n" && ! id "$n" &>/dev/null; then echo "$n"; return; fi
  done
}
trial_exp_date() {   # tanggal kadaluarsa "kasar" = sehari setelah waktu trial berakhir (penghapusan tepat waktu oleh cron)
  local d; d=$(date -d "@$1" +%F); date -d "$d +1 day" +%F
}

usage_add() {   # usage_add <user> <byte>  -> trafik per akun per hari
  local k cur; k="$(today):$1"; touch "$USAGE"
  if db_has "$USAGE" 1 "$k"; then
    cur=$(db_get "$USAGE" 1 "$k" 2); db_upd "$USAGE" 1 "$k" 2 $(( ${cur:-0} + $2 ))
  else
    echo "$k|$2" >> "$USAGE"
  fi
}
usage_prune() {   # buang data lebih dari 14 hari
  [[ -f $USAGE ]] || return 0
  awk -F'[:|]' -v c="$(date -d '-14 days' +%F)" '$1>=c' "$USAGE" > "$USAGE.tmp" && cat "$USAGE.tmp" > "$USAGE"
  rm -f "$USAGE.tmp"
}

traffic_add() {   # tambahkan byte ke total hari ini
  local add=${1:-0} d cur
  (( add > 0 )) || return 0
  d=$(today); touch "$TRAFFIC"
  if db_has "$TRAFFIC" 1 "$d"; then
    cur=$(db_get "$TRAFFIC" 1 "$d" 2); db_upd "$TRAFFIC" 1 "$d" 2 $(( ${cur:-0} + add ))
  else
    echo "$d|$add" >> "$TRAFFIC"
    tail -n 14 "$TRAFFIC" > "$TRAFFIC.tmp" && cat "$TRAFFIC.tmp" > "$TRAFFIC"; rm -f "$TRAFFIC.tmp"
    usage_prune
  fi
}
traffic_get() {   # traffic_get <tanggal> -> byte
  local v; v=$(db_get "$TRAFFIC" 1 "$1" 2 2>/dev/null); echo "${v:-0}"
}

# Ambil statistik trafik per-user dari Xray lalu akumulasikan ke database.
xray_collect() {
  systemctl is-active --quiet xray 2>/dev/null || return 0
  local out name val u cur sum=0
  out=$(xray api statsquery -s "127.0.0.1:$API_PORT" -pattern "user>>>" -reset 2>/dev/null) || return 0
  [[ -n $out ]] || return 0
  while IFS=$'\t' read -r name val; do
    [[ $name == "user>>>"* ]] || continue
    [[ $val =~ ^[0-9]+$ ]] || continue
    sum=$(( sum + val ))
    u=${name#user>>>}; u=${u%%>>>*}
    db_has "$XDB" 2 "$u" || continue
    usage_add "$u" "$val"
    cur=$(db_get "$XDB" 2 "$u" 7); cur=${cur:-0}
    db_upd "$XDB" 2 "$u" 7 $(( cur + val ))
  done < <(jq -r '.stat[]? | [.name, ((.value // 0)|tostring)] | @tsv' <<<"$out" 2>/dev/null)
  traffic_add "$sum"
  return 0
}

xray_clients_json() {   # proto -> array JSON klien aktif dari database
  awk -F'|' -v p="$1" 'NF && $1==p && $5=="active"{print $2"|"$3}' "$XDB" 2>/dev/null \
  | jq -R -s -c --arg p "$1" '
      split("\n") | map(select(length>0) | split("|"))
      | map(if   $p=="vless" then {id:.[1], email:.[0]}
            elif $p=="vmess" then {id:.[1], alterId:0, email:.[0]}
            else {password:.[1], email:.[0]} end)'
}
# Tulis ulang daftar klien di config Xray sesuai database (akun aktif saja).
xray_sync() {
  local vl vm tr
  vl=$(xray_clients_json vless); vm=$(xray_clients_json vmess); tr=$(xray_clients_json trojan)
  xray_mutate --argjson vl "$vl" --argjson vm "$vm" --argjson tr "$tr" '
      (.inbounds[]|select(.tag=="vless-ws").settings.clients)  = $vl
    | (.inbounds[]|select(.tag=="vmess-ws").settings.clients)  = $vm
    | (.inbounds[]|select(.tag=="trojan-ws").settings.clients) = $tr' || return 1
  msg "Xray disinkronkan: $(awk -F'|' 'NF && $5=="active"{n++} END{print n+0}' "$XDB") akun aktif."
}

xray_client_add() {   # proto user secret
  local c
  case $1 in
    vless)  c=$(jq -nc --arg i "$3" --arg e "$2" '{id:$i,email:$e}');;
    vmess)  c=$(jq -nc --arg i "$3" --arg e "$2" '{id:$i,alterId:0,email:$e}');;
    trojan) c=$(jq -nc --arg i "$3" --arg e "$2" '{password:$i,email:$e}');;
  esac
  xray_mutate --arg t "$1-ws" --argjson c "$c" \
    '(.inbounds[]|select(.tag==$t).settings.clients) += [$c]'
}
xray_client_del() {   # proto user
  xray_mutate --arg t "$1-ws" --arg e "$2" \
    '(.inbounds[]|select(.tag==$t).settings.clients) |= map(select(.email!=$e))'
}

xray_link() {   # proto user secret
  local d=$DOMAIN j
  case $1 in
    vless)  if [[ ${4:-443} == 80 ]]; then echo "vless://$3@$d:80?encryption=none&security=none&type=ws&host=$d&path=%2Fvless#$2"
            else echo "vless://$3@$d:443?encryption=none&security=tls&sni=$d&type=ws&host=$d&path=%2Fvless#$2"; fi;;
    trojan) if [[ ${4:-443} == 80 ]]; then echo "trojan://$3@$d:80?security=none&type=ws&host=$d&path=%2Ftrojan#$2"
            else echo "trojan://$3@$d:443?security=tls&sni=$d&type=ws&host=$d&path=%2Ftrojan#$2"; fi;;
    vmess)  local port=${4:-443} tls=tls sni=$d; [[ $port == 80 ]] && { tls=""; sni=""; }
            j=$(jq -nc --arg port "$port" --arg tls "$tls" --arg sni "$sni" --arg ps "$2" --arg d "$d" --arg id "$3" \
              '{v:"2",ps:$ps,add:$d,port:$port,id:$id,aid:"0",scy:"auto",net:"ws",type:"none",host:$d,path:"/vmess",tls:$tls,sni:$sni}')
            echo "vmess://$(base64 -w0 <<<"$j")";;
  esac
}

xray_show() {   # user
  local p s exp q used
  p=$(db_get "$XDB" 2 "$1" 1); s=$(db_get "$XDB" 2 "$1" 3); exp=$(db_get "$XDB" 2 "$1" 4)
  q=$(db_get "$XDB" 2 "$1" 6); used=$(db_get "$XDB" 2 "$1" 7)
  kepala "${p^^} ACCOUNT"
  rinci "Username" "$1"
  rinci "Domain" "$DOMAIN"
  rinci "ISP" "$(nama_isp)"
  rinci "Quota" "$(qtxt "$q" "$used")"
  rinci "Port TLS" "443"
  rinci "Port non-TLS" "80"
  [[ $p == trojan ]] && rinci "Password" "$s" || rinci "UUID" "$s"
  [[ $p == vmess ]] && { rinci "AlterId" "0"; rinci "Security" "auto"; }
  rinci "Network" "ws"
  rinci "Path" "/$p"
  local st; st=$(db_get "$XDB" 2 "$1" 5); [[ $st == quota ]] && st="over quota"
  rinci "Status" "$st"
  garis_akun
  rinci "Link TLS" "$(xray_link "$p" "$1" "$s")"
  garis_akun
  rinci "Link non-TLS" "$(xray_link "$p" "$1" "$s" 80)"
  garis_akun
  masa_akun "$1" "$exp"
  kaki
}

pilih_proto() {   # pilih_proto <judul> <kata kerja>  -> $PROTO; kembali 3 bila batal
  local pc w="" o=""
  [[ -n $N ]] && { w=$'\e[1;38;5;255m'; o=$'\e[38;5;215m'; }
  [[ -t 1 ]] && clear
  garis_akun "═"; printf '%*s%s%s%s\n' $(( ($(ui_w) - ${#1} - 2) / 2 )) "" "$o$B" "[ $1 ]" "$N"; garis_akun "═"
  garis_akun
  printf ' %s(%s) %s%s\n' "$w" 1 "$2 VMess" "$N" "$w" 2 "$2 VLESS" "$N" "$w" 3 "$2 Trojan" "$N"
  garis_akun
  kembali
  garis_akun "═"
  read -rp " ${G}Select Type [1-3, 0, x] :${N} " pc || return 3
  case $pc in 1) PROTO=vmess;; 2) PROTO=vless;; 3) PROTO=trojan;; 0|"") return 3;; x|X) return 4;; *) err "Pilihan salah."; return 1;; esac
}
xray_add() {
  local p g q
  pilih_proto "CREATE XRAY ACCOUNT" "Create" || return
  p=$PROTO
  kepala "CREATE ${p^^} ACCOUNT"
  ask_user || return; local u=$U
  if db_has "$XDB" 2 "$u"; then err "User sudah ada."; return; fi
  ask_days || return
  tanya "Quota GB [0]" g; g=${g:-0}
  [[ $g =~ ^[0-9]+(\.[0-9]+)?$ ]] || { err "Kuota tidak valid."; return; }
  q=$(gb2b "$g")
  kunci
  if db_has "$XDB" 2 "$u"; then err "User sudah ada."; return; fi
  local s exp; s=$(cat /proc/sys/kernel/random/uuid); exp=$(date -d "+$HARI days" +%F)
  xray_client_add "$p" "$u" "$s" || return
  echo "$p|$u|$s|$exp|active|$q|0" >> "$XDB"
  evt "Akun Xray dibuat: $u ($p, exp $exp, kuota ${g}GB)"
  msg "Akun Xray dibuat:"; xray_show "$u"
}

_xray_list() {
  kunci; xray_collect; buka
  local p u s exp st q used no=0 kn kanan=59 kata warna kiri polos pakai
  if (( $(ui_w) >= 58 )); then kn=21; else kn=17; kanan=43; fi
  printf " %s%-*s%-8s%*s%s\n" "$C$B" $(( kn + 4 )) USERNAME PROTOCOL $(( kanan - kn - 13 )) STATUS "$N"
  sekat
  while IFS='|' read -r p u s exp st q used; do
    [[ -z $u ]] && continue
    no=$(( no + 1 ))
    case $st in
      active) kata=active; warna=$G; is_trial "$u" && { kata=trial; warna=$Y; };;
      locked) kata=locked; warna=$R;;
      quota)  kata="over quota"; warna=$Y;;
      expired) kata=expired; warna=$R;;
      *)      kata=$st; warna=$Y;;
    esac
    printf " %s%2d.%s %s%-*s%s%-8s%*s%s● %s%s\n" "$C$B" "$no" "$N" "$C$B" "$kn" "$u" "$N" "$(nama_proto "$p")" \
      $(( kanan - kn - 13 - ${#kata} - 2 )) "" "$warna" "$kata" "$N"
    if is_trial "$u"; then kiri="until $(date -d "@$(db_get "$TRIALDB" 1 "$u" 3)" +%H:%M)"; else kiri=$(sisa_hari "$exp"); fi
    polos=${kiri//$'\e['*([0-9;])m/}
    pakai=$(qtxt "$q" "$used")
    printf "     %s%*s%s\n" "$kiri" $(( kanan - 5 - ${#polos} )) "$pakai" ""
  done < "$XDB"
  (( no )) || echo " Belum ada akun."
  (( no )) && ringkas_akun "$XDB" 2 4 5 "$no"
}
xray_list() { _xray_list "$@" | bingkai "${JUDUL:-XRAY ACCOUNT LIST}"; }

# Cek login Xray: koneksi & IP asli klien dalam ACTIVE_WINDOW menit terakhir.
# IP asli tersedia karena Nginx meneruskan X-Forwarded-For dan Xray membacanya.
nama_proto() { case $1 in vmess) echo VMess;; vless) echo VLESS;; trojan) echo Trojan;; *) echo "$1";; esac; }
ip_daftar() {   # "a,b,c,..." -> maksimal 5 alamat, satu per baris
  local -a ip; local k
  IFS=',' read -ra ip <<<"$1"
  for k in "${ip[@]:0:5}"; do printf "     %s%s%s\n" "$Y" "$k" "$N"; done
  (( ${#ip[@]} > 5 )) && printf "     %s+%d more%s\n" "$D" $(( ${#ip[@]} - 5 )) "$N"
  return 0
}
_xray_check() {
  kunci; xray_collect; buka   # ambil pemakaian terbaru dari Xray
  local td sisa warna jip
  [[ -f $XLOG ]] || { warn "Log Xray tidak ditemukan."; return; }
  local since found=0 local_only=0 p u s exp st q used n last ips
  since=$(date -d "-${ACTIVE_WINDOW} min" '+%Y/%m/%d %H:%M:%S')
  # log cukup dibaca sekali untuk semua akun (tetap cepat walau akunnya banyak)
  local -A JML=() AKHIR=() DAFTAR=()
  local ku kn kl ki
  while read -r ku kn kl ki; do JML[$ku]=$kn; AKHIR[$ku]=$kl; DAFTAR[$ku]=$ki; done < <(awk -v s="$since" '
    (($1" "$2) >= s) && $(NF-1)=="email:" {
      u=$NF; n[u]++; last[u]=substr($2,1,8); ip=""
      for(i=3;i<=NF;i++) if($i=="from"){ip=$(i+1); break}
      sub(/^(tcp|udp):/,"",ip); sub(/:[0-9]+$/,"",ip); gsub(/[][]/,"",ip)
      if(ip!="" && !((u,ip) in seen)){seen[u,ip]=1; list[u]=list[u] (list[u]?",":"") ip}
    }
    END{for(u in n) print u, n[u], last[u], (list[u]==""?"-":list[u])}' "$XLOG")
  # posisi kolom: layar lebar (60) atau sempit (44)
  local k1 k2 g1 g2
  if (( $(ui_w) >= 58 )); then k1=25 k2=17 g1=13 g2=4; else k1=17 k2=9 g1=8 g2=2; fi
  printf " %s%-*s%-8s%*s%s\n" "$C$B" "$k1" USERNAME PROTOCOL $(( k2 + 8 )) "LAST SEEN" "$N"
  sekat
  while IFS='|' read -r p u s exp st q used; do
    [[ -z $u || $st != active ]] && continue
    n=${JML[$u]:-0}; last=${AKHIR[$u]:-}; ips=${DAFTAR[$u]:--}
    [[ ${n:-0} -gt 0 ]] || continue
    found=1
    printf " %s%-*s%s%-8s%*s\n" "$C$B" "$k1" "$u" "$N" "$(nama_proto "$p")" $(( k2 + 8 )) "$last"
    jip=0; [[ $ips == - ]] || { jip=${ips//[^,]/}; jip=$(( ${#jip} + 1 )); }
    td=$(db_get "$USAGE" 1 "$(today):$u" 2 2>/dev/null)
    q=$(db_get "$XDB" 2 "$u" 6); used=$(db_get "$XDB" 2 "$u" 7); q=${q:-0}; used=${used:-0}
    if (( q == 0 )); then warna=$G; sisa="unlimited"
    else
      # hijau: masih banyak, kuning: <= 25%, merah: <= 10%
      if (( (q - used) * 10 <= q )); then warna=$R; elif (( (q - used) * 4 <= q )); then warna=$Y; else warna=$G; fi
      sisa=$(hb $(( q > used ? q - used : 0 )))
    fi
    # jumlah IP: putih = normal, kuning = lebih dari 3, merah = melewati batas IP akun
    local wip="" batas; batas=$(kv_get "$IPDB" "$u")
    (( jip > 3 )) && wip=$Y
    [[ $batas =~ ^[0-9]+$ ]] && (( jip > 10#$batas )) && wip=$R
    local th=""; (( $(ui_w) >= 58 )) && th="Today    "   # layar sempit: tanpa label agar tidak terlipat
    printf " %sIP%s %s%3d%s%*s%s%s%s%s%10s%s%*s%sLeft%s %s%11s%s\n" \
      "$D" "$N" "$wip" "$jip" "$N" "$g1" "" "$D" "$th" "$N" "" "$(hb "${td:-0}")" "$N" "$g2" "" "$D" "$N" "$warna" "$sisa" "$N"
    [[ -n $wip ]] && ip_daftar "$ips"   # lebih dari 3 IP atau melewati batas
    [[ $ips == 127.0.0.1 ]] && local_only=1
  done < "$XDB"
  [[ $found -eq 0 ]] && printf ' %s\n' "Tidak ada akun Xray aktif dalam" "$ACTIVE_WINDOW menit terakhir."
  [[ $local_only -eq 1 ]] && warn "IP 127.0.0.1 = Xray belum memuat trustedXForwardedFor. Jalankan: bash tunnel.sh upgrade (koneksi baru akan menampilkan IP asli)."
  return 0
}
xray_check() { _xray_check "$@" | bingkai "XRAY ONLINE USERS"; }

xray_del_core() {
  local p st; p=$(db_get "$XDB" 2 "$1" 1); st=$(db_get "$XDB" 2 "$1" 5)
  if [[ $st == active ]]; then xray_client_del "$p" "$1" || return 1; fi
  db_rm "$XDB" 2 "$1"; trial_forget "$1"
  kv_set "$RESETDB" "$1"; kv_set "$IPDB" "$1"
}
xray_del() {
  choose "$XDB" 2 xray_list || return
  read -rp "Hapus '$U'? [y/N]: " a; [[ $a == [yY] ]] || return
  kunci_akun "$XDB" 2 || return
  xray_del_core "$U" || { err "Akun $U belum dihapus, coba lagi."; return 1; }
  evt "Akun Xray dihapus: $U"; msg "Akun $U dihapus."
}

xray_lock() {
  choose "$XDB" 2 xray_list || return
  kunci_akun "$XDB" 2 || return
  [[ $(db_get "$XDB" 2 "$U" 5) == active ]] || { warn "Akun sudah tidak aktif."; return; }
  xray_client_del "$(db_get "$XDB" 2 "$U" 1)" "$U" || return
  db_upd "$XDB" 2 "$U" 5 locked
  evt "Akun Xray dikunci: $U"; msg "Akun $U dikunci."
}
xray_unlock() {
  choose "$XDB" 2 xray_list || return
  kunci_akun "$XDB" 2 || return
  local st q used
  st=$(db_get "$XDB" 2 "$U" 5); q=$(db_get "$XDB" 2 "$U" 6); used=$(db_get "$XDB" 2 "$U" 7)
  [[ $st == locked || $st == quota ]] || { warn "Akun tidak dalam keadaan terkunci."; return; }
  [[ $(db_get "$XDB" 2 "$U" 4) > $(today) ]] || { err "Sudah kadaluarsa, gunakan menu Renew."; return; }
  if (( ${q:-0} > 0 && ${used:-0} >= ${q:-0} )); then err "Kuota habis, atur lewat menu Set Quota."; return; fi
  xray_client_add "$(db_get "$XDB" 2 "$U" 1)" "$U" "$(db_get "$XDB" 2 "$U" 3)" || return
  db_upd "$XDB" 2 "$U" 5 active
  evt "Akun Xray dibuka: $U"; msg "Akun $U dibuka."
}

xray_renew() {
  choose "$XDB" 2 xray_list || return
  ask_days || return
  kunci_akun "$XDB" 2 || return
  local p s st exp q used lama habis=0
  p=$(db_get "$XDB" 2 "$U" 1); s=$(db_get "$XDB" 2 "$U" 3); st=$(db_get "$XDB" 2 "$U" 5)
  q=$(db_get "$XDB" 2 "$U" 6); used=$(db_get "$XDB" 2 "$U" 7)
  lama=$(db_get "$XDB" 2 "$U" 4); exp=$(new_exp "$lama" "$HARI")
  db_upd "$XDB" 2 "$U" 4 "$exp"
  if (( ${q:-0} > 0 && ${used:-0} >= ${q:-0} )); then
    habis=1
    [[ $st != expired ]] || db_upd "$XDB" 2 "$U" 5 quota
  elif [[ $st != active ]]; then
    xray_client_add "$p" "$U" "$s" || return
    db_upd "$XDB" 2 "$U" 5 active
  fi
  trial_forget "$U"   # diperpanjang = menjadi akun biasa
  evt "Akun Xray diperpanjang: $U sampai $exp"; ringkas_renew "$U" "$HARI" "$lama" "$exp"
  if (( habis )); then warn "Masa aktif diperpanjang, tetapi kuota habis. Atur lewat menu Set Quota agar akun aktif."; fi
}

xray_extra() {   # atur kuota
  choose "$XDB" 2 xray_list || return
  local c g q used st p s
  q=$(db_get "$XDB" 2 "$U" 6); used=$(db_get "$XDB" 2 "$U" 7); st=$(db_get "$XDB" 2 "$U" 5)
  q=${q:-0}; used=${used:-0}
  local hr ip
  hr=$(kv_get "$RESETDB" "$U" || true); ip=$(kv_get "$IPDB" "$U" || true)
  {
  echo " Current Quota: $(qtxt "$q" "$used")"
  sekat
  opsi 1 "Set Quota"
  opsi 2 "Add Quota"
  opsi 3 "Reset Usage"
  opsi 4 "Monthly Auto Reset (day: ${hr:-off})"
  opsi 5 "IP Limit (now: ${ip:-off})"
  } | bingkai
  read -rp "$PILIH" c
  case $c in
    1) read -rp "Kuota baru GB (0 = tanpa batas, Enter = batal): " g; [[ -n $g ]] || { batal; return; };;
    2) read -rp "Tambah GB (Enter = batal): " g; [[ -n $g ]] || { batal; return; };;
    3) g=0;;
    4) quota_reset_ask; return;;
    5) ip_limit_ask; return;;
    *) return;;
  esac
  [[ $g =~ ^[0-9]+(\.[0-9]+)?$ ]] || { err "Tidak valid."; return; }
  kunci_akun "$XDB" 2 || return
  q=$(db_get "$XDB" 2 "$U" 6); used=$(db_get "$XDB" 2 "$U" 7); st=$(db_get "$XDB" 2 "$U" 5)
  q=${q:-0}; used=${used:-0}
  case $c in
    1) q=$(gb2b "$g");;
    2) q=$(( q + $(gb2b "$g") ));;
    3) used=0;;
  esac
  db_upd "$XDB" 2 "$U" 6 "$q"; db_upd "$XDB" 2 "$U" 7 "$used"
  if [[ $st == quota ]] && { (( q == 0 )) || (( used < q )); } && [[ $(db_get "$XDB" 2 "$U" 4) > $(today) ]]; then
    p=$(db_get "$XDB" 2 "$U" 1); s=$(db_get "$XDB" 2 "$U" 3)
    xray_client_add "$p" "$U" "$s" || return
    db_upd "$XDB" 2 "$U" 5 active
    msg "Akun $U diaktifkan kembali."
  fi
  evt "Kuota Xray $U diubah: $(qtxt "$q" "$used")"; msg "Selesai."
}

quota_reset_ask() {
  local d last=""
  read -rp "Tanggal reset tiap bulan (1-28, 0 = matikan, Enter = batal): " d; [[ -n $d ]] || { batal; return 1; }
  [[ $d =~ ^([0-9]|1[0-9]|2[0-8])$ ]] || { err "Tanggal tidak valid."; return 1; }
  kunci_akun "$XDB" 2 || return
  if (( d == 0 )); then kv_set "$RESETDB" "$U"; msg "Reset bulanan dimatikan."; return; fi
  # tanggal bulan ini sudah lewat/hari ini: reset pertama bulan depan
  (( 10#$(date +%d) >= d )) && last=$(date +%Y-%m)
  kv_set "$RESETDB" "$U" "$d" "$last"; msg "Pemakaian $U direset tiap tanggal $d."
}
ip_limit_ask() {
  local n
  read -rp "Maks. IP bersamaan (0 = tanpa batas, Enter = batal): " n; [[ -n $n ]] || { batal; return 1; }
  [[ $n =~ ^[0-9]{1,3}$ ]] || { err "Harus angka."; return 1; }
  kunci_akun "$XDB" 2 || return
  if (( 10#$n == 0 )); then kv_set "$IPDB" "$U"; msg "Batas IP dimatikan."; return; fi
  kv_set "$IPDB" "$U" "$n"; msg "Anda akan diberi tahu bila $U dipakai lebih dari $n IP."
}
quota_reset_run() {   # dipanggil cron
  [[ -s $RESETDB ]] || return 0
  local r u d last m today_d; m=$(date +%Y-%m); today_d=$(( 10#$(date +%d) ))
  local -a baris; mapfile -t baris < "$RESETDB"
  for r in "${baris[@]}"; do
    IFS='|' read -r u d last <<<"$r"
    [[ -n $u && $d =~ ^[0-9]+$ ]] || continue
    (( today_d >= d )) && [[ $last != "$m" ]] || continue
    db_has "$XDB" 2 "$u" || { kv_set "$RESETDB" "$u"; continue; }
    if [[ $(db_get "$XDB" 2 "$u" 5) == quota && $(db_get "$XDB" 2 "$u" 4) > $(today) ]]; then
      xray_client_add "$(db_get "$XDB" 2 "$u" 1)" "$u" "$(db_get "$XDB" 2 "$u" 3)" || continue
      db_upd "$XDB" 2 "$u" 5 active
    fi
    db_upd "$XDB" 2 "$u" 7 0; kv_set "$RESETDB" "$u" "$d" "$m"
    evt "Kuota bulanan $u direset."
  done
}
ip_count() {   # ip_count <user> -> jumlah IP berbeda dalam ACTIVE_WINDOW menit
  awk -v s="$(date -d "-${ACTIVE_WINDOW} min" '+%Y/%m/%d %H:%M:%S')" -v u="$1" '
    (($1" "$2) >= s) && $NF==u && $(NF-1)=="email:" {
      for(i=3;i<NF;i++) if($i=="from"){ip=$(i+1); sub(/^(tcp|udp):/,"",ip); sub(/:[0-9]+$/,"",ip)
        if(ip!="127.0.0.1" && !(ip in seen)){seen[ip]=1; n++}; break}
    } END{print n+0}' "$XLOG" 2>/dev/null
}
ip_limit_run() {   # hanya memberi tahu, tidak mengunci
  [[ -s $IPDB && -f $XLOG ]] || return 0
  local u max n
  while IFS='|' read -r u max; do
    [[ -n $u && $max =~ ^[0-9]+$ ]] || continue
    n=$(ip_count "$u"); (( ${n:-0} > 10#$max )) || continue
    log "batas IP $u: $n > $max"
    tg_once "ip:$u" 3600 "Akun Xray $u dipakai dari $n IP dalam $ACTIVE_WINDOW menit (batas $max)."
  done < "$IPDB"
}

# ---------------------------------------------------------------------
#  Laporan berkala
# ---------------------------------------------------------------------
report_text() {   # report_text <jumlah hari, berakhir kemarin>
  local days=$1 from to d total=0 top soon="" u b exp limit
  from=$(date -d "-$days days" +%F); to=$(date -d "-1 day" +%F)
  total=$(awk -F'|' -v a="$from" -v z="$to" '$1>=a && $1<=z{t+=$2} END{printf "%.0f", t}' "$TRAFFIC" 2>/dev/null)
  top=$(awk -F'[:|]' -v a="$from" -v z="$to" '$1>=a && $1<=z{w[$2]+=$3} END{for(k in w) printf "%.0f %s\n", w[k], k}' "$USAGE" 2>/dev/null | sort -rn | head -5)
  echo "Laporan $( (( days == 1 )) && echo "$to" || echo "$from s/d $to")"
  echo "Trafik Xray: $(hb "${total:-0}")"
  if [[ -n $top ]]; then
    echo "Akun terbesar:"
    while read -r b u; do echo "- $u: $(hb "$b")"; done <<<"$top"
  fi
  limit=$(date -d "+3 days" +%F)
  soon=$({ awk -F'|' -v l="$limit" '$2<=l{print "- SSH "$1" ("$2")"}' "$SSHDB" 2>/dev/null
           awk -F'|' -v l="$limit" '$4<=l{print "- Xray "$2" ("$4")"}' "$XDB" 2>/dev/null; })
  if [[ -n $soon ]]; then echo "Hampir kadaluarsa:"; echo "$soon"; fi
}
report_send() {
  [[ -n ${TG_TOKEN:-} && -n ${TG_CHAT:-} ]] || { warn "Telegram belum diatur."; return 1; }
  local days=1; [[ ${REPORT:-} == weekly ]] && days=7
  tg_send "[${DOMAIN:-$(hostname)}] $(report_text "$days")"
}
report_setup() {
  local c r
  {
  echo " Scheduled Report: ${REPORT:-off}"
  sekat
  opsi 1 "Daily (07:07)"
  opsi 2 "Weekly (Monday 07:07)"
  opsi 3 "Disable"
  opsi 4 "Send Now"
  } | bingkai "SCHEDULED REPORT"
  read -rp "$PILIH" c
  case $c in
    1) r=daily;; 2) r=weekly;; 3) r=off;;
    4) report_send && msg "Terkirim."; return;;
    *) return;;
  esac
  kunci; conf_set REPORT "$r"; REPORT=$r; write_cron; buka
  msg "Laporan: $r (jam server)."
  [[ -n ${TG_TOKEN:-} ]] || warn "Atur token Telegram dulu agar laporan terkirim."
}

# ---------------------------------------------------------------------
#  Log
# ---------------------------------------------------------------------
log_menu() {
  local c
  while true; do
    clear
    {
    opsi 1 "Xray error"     5 "SSH-WS Proxy"
    opsi 2 "Xray access"    6 "Fail2ban"
    opsi 3 "Nginx error"    7 "Script Log"
    opsi 4 "SSH & Dropbear"
    sekat
    kembali
    } | bingkai "LOGS (last 40 lines)"
    read -rp "$PILIH" c || return
    case $c in
      0) return;;
      x|X) exit 0;;
      [1-7]) clear
             local isi nama=("XRAY ERROR" "XRAY ACCESS" "NGINX ERROR" "SSH & DROPBEAR" "SSH-WS PROXY" "FAIL2BAN" "SCRIPT LOG")
             kepala "${nama[c-1]}"; isi=$(log_show "$c"); printf '%s\n' "${isi:- Belum ada log.}"; echo; pause;;
    esac
  done
}
log_show() {
  case $1 in
    1) tail -n 40 "$XLOGDIR/error.log";;
    2) tail -n 40 "$XLOG";;
    3) tail -n 40 "$NGINX_ERRLOG";;
    4) journalctl -u ssh -u dropbear -n 40 --no-pager;;
    5) journalctl -u sshws -n 40 --no-pager;;
    6) journalctl -u fail2ban -n 40 --no-pager;;
    7) tail -n 40 "$LOG";;
  esac 2>&1
}

xray_view() { choose "$XDB" 2 xray_list || return; xray_show "$U"; }

xray_reset() {   # UUID/password baru; link lama langsung mati
  choose "$XDB" 2 xray_list || return
  local p st n a
  p=$(db_get "$XDB" 2 "$U" 1); st=$(db_get "$XDB" 2 "$U" 5)
  warn "Link lama akun $U langsung berhenti berfungsi; link baru harus dibagikan ulang."
  read -rp "Reset UUID/password '$U'? [y/N]: " a; [[ $a == [yY] ]] || return
  kunci_akun "$XDB" 2 || return
  st=$(db_get "$XDB" 2 "$U" 5)
  n=$(cat /proc/sys/kernel/random/uuid)
  if [[ $st == active ]]; then
    xray_mutate --arg t "$p-ws" --arg e "$U" --arg n "$n" \
      '(.inbounds[]|select(.tag==$t).settings.clients[]|select(.email==$e)) |= (if has("id") then .id=$n else .password=$n end)' || return
  fi
  db_upd "$XDB" 2 "$U" 3 "$n"
  evt "Kredensial Xray direset: $U"
  msg "Kredensial baru:"; xray_show "$U"
}

xray_trial() {
  local p u s q tend exp
  pilih_proto "XRAY TRIAL ACCOUNT" "Trial" || return
  p=$PROTO
  trial_pick || return
  kunci
  u=$(trial_name); s=$(cat /proc/sys/kernel/random/uuid); q=$(gb2b "$TRIAL_QUOTA_GB")
  tend=$(( $(date +%s) + TRIAL_SECS )); exp=$(trial_exp_date "$tend")
  xray_client_add "$p" "$u" "$s" || return
  echo "$p|$u|$s|$exp|active|$q|0" >> "$XDB"; echo "$u|xray|$tend" >> "$TRIALDB"
  evt "Akun trial Xray dibuat: $u ($p, s/d $(date -d "@$tend" '+%F %H:%M'), kuota ${TRIAL_QUOTA_GB}GB)"
  msg "Akun trial dibuat (otomatis dihapus pada $(date -d "@$tend" '+%F %H:%M')):"; xray_show "$u"
}

# Trafik per akun: hari ini, 7 hari terakhir, total; plus riwayat 7 hari satu akun.
xray_top() {
  [[ -s $XDB ]] || { warn "Belum ada akun Xray."; return; }
  kunci; xray_collect; buka
  local -A W=()
  local cut7 t u b p s exp st q used td wk dua isi warna rows="" sum7=0 sumd=0 max=0 i d v pct
  cut7=$(date -d "-6 days" +%F); t=$(today)
  while read -r u b; do W[$u]=$b; done < <(awk -F'[:|]' -v c="$cut7" '$1>=c{w[$2]+=$3} END{for(k in w) print k, w[k]}' "$USAGE" 2>/dev/null)
  while IFS='|' read -r p u s exp st q used; do
    [[ -z $u ]] && continue
    td=$(db_get "$USAGE" 1 "$t:$u" 2 2>/dev/null); td=${td:-0}; wk=${W[$u]:-0}
    sum7=$(( sum7 + wk )); sumd=$(( sumd + td ))
    rows+="$wk $td ${used:-0} $u"$'\n'
  done < "$XDB"
  local no=0 kanan=59 lebar jml proto kiri kn
  local -a nama=()
  (( $(ui_w) >= 58 )) || kanan=43
  lebar=$(( kanan - 5 )); kn=$(( kanan - 13 ))   # isi mengisi penuh: tepi kiri dan kanan sama
  jml=$(printf '%s' "$rows" | grep -c .)
  while read -r wk td used u; do
    [[ -n $u ]] && nama+=("$u")
  done < <(printf '%s' "$rows" | sort -rn | head -15)
  {
  printf " %s%-*s%8s%s\n" "$C$B" $(( kanan - 9 )) USERNAME PROTOCOL "$N"
  sekat
  for u in "${nama[@]}"; do
    no=$(( no + 1 ))
    proto=$(db_get "$XDB" 2 "$u" 1); q=$(db_get "$XDB" 2 "$u" 6); used=$(db_get "$XDB" 2 "$u" 7)
    td=$(db_get "$USAGE" 1 "$t:$u" 2 2>/dev/null)
    printf " %s%2d.%s %s%-*s%s%8s\n" "$C$B" "$no" "$N" "$C$B" "$kn" "$u" "$N" "$(nama_proto "$proto")"
    warna=$G   # warna kuota: hijau aman, kuning >= 80%, merah habis
    if (( ${q:-0} > 0 )); then
      dua="quota $(hb "$q")"
      if (( ${used:-0} >= q )); then warna=$R; elif (( ${used:-0} * 100 >= q * 80 )); then warna=$Y; fi
    else dua="quota unlimited"; fi
    if (( ${used:-0} == 0 && ${td:-0} == 0 && ${W[$u]:-0} == 0 )); then   # belum dipakai: cukup satu baris
      kiri="belum ada pemakaian"
      printf "     %s%s%s%*s%s%s%s\n" "$D" "$kiri" "$N" $(( lebar - ${#kiri} - ${#dua} )) "" "$warna" "$dua" "$N"
    else
      kiri="today $(hb "${td:-0}")"; isi="7 days $(hb "${W[$u]:-0}")"
      printf "     %stoday%s %s%*s%s7 days%s %s\n" "$D" "$N" "${kiri#today }" $(( lebar - ${#kiri} - ${#isi} )) "" "$D" "$N" "${isi#7 days }"
      kiri="total $(hb "${used:-0}")"
      printf "     %stotal%s %s%*s%s%s%s\n" "$D" "$N" "${kiri#total }" $(( lebar - ${#kiri} - ${#dua} )) "" "$warna" "$dua" "$N"
    fi
  done
  sekat
  kiri="All today: $(hb "$sumd")"
  printf " %s%*s\n" "$kiri" $(( kanan - 1 - ${#kiri} )) "7 days: $(hb "$sum7")"
  (( jml <= no )) || echo " Tampil $no dari $jml akun (terbesar 7 hari)"
  echo " total = sejak kuota terakhir di-reset"
  } | bingkai "XRAY TRAFFIC"
  read -rp "Nomor/username untuk riwayat 7 hari (Enter = lewati): " u
  [[ -n $u ]] || return 0
  if [[ $u =~ ^[0-9]{1,2}$ ]] && (( 10#$u >= 1 && 10#$u <= ${#nama[@]} )); then u=${nama[10#$u - 1]}; fi
  db_has "$XDB" 2 "$u" || { err "Akun tidak ditemukan."; return; }
  for i in 6 5 4 3 2 1 0; do
    d=$(date -d "-$i days" +%F); v=$(db_get "$USAGE" 1 "$d:$u" 2 2>/dev/null); v=${v:-0}
    (( v > max )) && max=$v
  done
  {
  for i in 6 5 4 3 2 1 0; do
    d=$(date -d "-$i days" +%F); v=$(db_get "$USAGE" 1 "$d:$u" 2 2>/dev/null); v=${v:-0}
    pct=0; (( max > 0 )) && pct=$(( v * 100 / max ))
    printf " %s %s %s\n" "$(date -d "$d" +%d-%m)" "$(mkbar "$pct" 14)" "$(hb "$v")"
  done
  } | bingkai "HISTORY $u"
}

# =====================================================================
#  CRON: akun kadaluarsa, kuota habis, batas login SSH, pengingat
# =====================================================================
# ---------------------------------------------------------------------
#  Watchdog
# ---------------------------------------------------------------------
WATCH_SERVICES=(xray nginx dropbear ssh sshws)

watch_up() {   # ssh: di Ubuntu baru bisa berjalan lewat ssh.socket (ssh.service "inactive" itu normal)
  svc_up "$1" && return 0
  [[ $1 == ssh ]] && systemctl is-active --quiet ssh.socket 2>/dev/null
}
watch_enabled() {   # layanan yang sengaja di-disable tidak dihidupkan
  systemctl is-enabled --quiet "$1" 2>/dev/null \
    || { [[ $1 == ssh ]] && systemctl is-enabled --quiet sshd 2>/dev/null; }
}
watch_start() {
  case $1 in
    xray) xray_fix_perms; systemctl restart xray 2>/dev/null;;
    ssh)  sshd -t 2>/dev/null && { systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null; };;
    *)    systemctl restart "$1" 2>/dev/null;;
  esac
}
watchdog_check() {
  [[ ${WATCHDOG:-on} == off ]] && return 0
  local s
  for s in "${WATCH_SERVICES[@]}"; do
    watch_enabled "$s" || continue
    watch_up "$s" && continue
    watch_start "$s"; sleep "$XRAY_WAIT"
    if watch_up "$s"; then
      log "watchdog: $s mati, berhasil dihidupkan"
      tg_once "wd-up:$s" 1800 "Watchdog: $s sempat mati dan sudah dihidupkan kembali."
    else
      log "watchdog: $s mati, GAGAL dihidupkan"
      tg_once "wd-down:$s" 3600 "Watchdog: $s MATI dan gagal dihidupkan. Cek VPS (journalctl -u $s)."
    fi
  done
}
watchdog_job() {
  exec 9>"$LOCK"; flock -w 30 9 || exit 0   # jangan bentrok dengan menu / cron
  load_conf
  watchdog_check
}
watchdog_set() {
  WATCHDOG=$1; conf_set WATCHDOG "$1"; msg "Watchdog: $1"
}
watchdog_toggle() { if [[ ${WATCHDOG:-on} == off ]]; then watchdog_set on; else watchdog_set off; fi; }

write_cron() {
  local ab h
  ab=$(_conf_val "$CONF" AUTOBACKUP); h=$(_conf_val "$CONF" AUTOBACKUP_HOUR)
  [[ $h =~ ^([0-9]|1[0-9]|2[0-3])$ ]] || h=3
  {
    echo "*/5 * * * * root $BIN cron >/dev/null 2>&1"
    echo "* * * * * root $BIN watchdog >/dev/null 2>&1"
    if [[ $ab == on ]]; then echo "17 $h * * * root $BIN autobackup >/dev/null 2>&1"; fi
    case $(_conf_val "$CONF" REPORT) in
      daily)  echo "7 7 * * * root $BIN report >/dev/null 2>&1";;
      weekly) echo "7 7 * * 1 root $BIN report >/dev/null 2>&1";;
    esac
  } > "$CRON_FILE"
  chmod 644 "$CRON_FILE"
}

tgl_hapus() { date -d "$1 +${TENGGANG:-0} days" +%F; }   # tgl_hapus <exp>  -> kapan akun dihapus
lewat_tenggang() {   # lewat_tenggang <user> <exp>; akun trial tidak punya masa tenggang
  is_trial "$1" || [[ ! $(tgl_hapus "$2") > $(today) ]]
}
kabar_tenggang() {   # kabar_tenggang <ssh|xray> <user> <exp>
  local m
  m="Akun $(bot_nj "$1") $2 habis dan dinonaktifkan. Dihapus pada $(tgl_hapus "$3") bila tidak diperpanjang."
  log "$m"; tg_send "[${DOMAIN:-$(hostname)}] $m" "$(tg_aksi_renew "$1" "$2")"
}

cron_job() {
  exec 9>"$LOCK"; flock -w 60 9 || exit 0
  load_conf
  local t tm r u exp lim st p s n q used kind tend now
  t=$(today); tm=$(date -d "+1 day" +%F)
  local -a rows

  # akun trial: hapus tepat setelah waktunya habis (maks. 5 menit keterlambatan)
  if [[ -s $TRIALDB ]]; then
    now=$(date +%s); mapfile -t rows < "$TRIALDB"
    for r in "${rows[@]}"; do
      IFS='|' read -r u kind tend <<<"$r"; [[ -z $u ]] && continue
      [[ $tend =~ ^[0-9]+$ ]] && (( tend <= now )) || continue
      if [[ $kind == ssh ]] && db_has "$SSHDB" 1 "$u"; then ssh_del_core "$u"; evt "Akun trial SSH habis & dihapus: $u"
      elif [[ $kind == xray ]] && db_has "$XDB" 2 "$u"; then
        xray_del_core "$u" || continue   # gagal: catatan trial disimpan, dicoba lagi 5 menit kemudian
        evt "Akun trial Xray habis & dihapus: $u"
      fi
      trial_forget "$u"
    done
  fi

  mapfile -t rows < "$SSHDB"
  for r in "${rows[@]}"; do
    IFS='|' read -r u exp lim st <<<"$r"; [[ -z $u ]] && continue
    if [[ ! $exp > $t ]]; then
      if lewat_tenggang "$u" "$exp"; then ssh_del_core "$u"; evt "Akun SSH kadaluarsa & dihapus: $u (exp $exp)"
      elif [[ $st == active ]]; then
        usermod -L "$u"; ssh_kill "$u"; db_upd "$SSHDB" 1 "$u" 4 expired; kabar_tenggang ssh "$u" "$exp"
      fi
      continue
    fi
    [[ $exp == "$tm" ]] && tg_once "soon:ssh:$u" 82800 "Akun SSH $u kadaluarsa besok ($exp)." "$(tg_aksi_renew ssh "$u")"
    if [[ $st == active && $lim =~ ^[0-9]+$ && $lim -gt 0 ]]; then
      n=$(ssh_sessions "$u" | wc -l)
      if (( n > lim )); then
        ssh_kill "$u"; log "limit ssh $u ($n>$lim) sesi diputus"
        tg_once "limit:$u" 3600 "Akun SSH $u melebihi batas login ($n > $lim); sesi diputus."
      fi
    fi
  done

  xray_collect
  quota_reset_run
  ip_limit_run
  mapfile -t rows < "$XDB"
  for r in "${rows[@]}"; do
    IFS='|' read -r p u s exp st _ _ <<<"$r"; [[ -z $u ]] && continue
    q=$(db_get "$XDB" 2 "$u" 6); used=$(db_get "$XDB" 2 "$u" 7); q=${q:-0}; used=${used:-0}
    if [[ ! $exp > $t ]]; then
      if lewat_tenggang "$u" "$exp"; then xray_del_core "$u" && evt "Akun Xray kadaluarsa & dihapus: $u (exp $exp)"
      elif [[ $st == active ]] && xray_client_del "$p" "$u"; then   # gagal: dicoba lagi 5 menit kemudian
        db_upd "$XDB" 2 "$u" 5 expired; kabar_tenggang xray "$u" "$exp"
      fi
      continue
    fi
    [[ $st == active ]] || continue
    if (( q > 0 && used >= q )); then
      xray_client_del "$p" "$u" || continue
      db_upd "$XDB" 2 "$u" 5 quota
      evt "Kuota Xray habis, akun dinonaktifkan: $u ($(qtxt "$q" "$used"))"
    elif [[ $exp == "$tm" ]]; then
      tg_once "soon:xray:$u" 82800 "Akun Xray $u kadaluarsa besok ($exp)." "$(tg_aksi_renew xray "$u")"
    fi
  done
}

# =====================================================================
#  INSTALL / UPGRADE
# =====================================================================
# ---------------------------------------------------------------------
#  Proxy SSH WebSocket: balas "101", lalu teruskan SSH mentah (tanpa frame WebSocket),
#  sesuai cara kerja HTTP Custom, HTTP Injector, NapsternetV, dan sejenisnya.
# ---------------------------------------------------------------------
sshws_text() {
cat <<'EOF'
#!/usr/bin/env python3
# Proxy SSH WebSocket (Tunnel Manager). Pemakaian: tunnel-sshws PORT_DENGAR PORT_SSH
import asyncio, sys

REPLY = b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n"

async def pipe(reader, writer, wait_ssh=False):
    buf = b""
    try:
        while True:
            data = await reader.read(16384)
            if not data:
                break
            if wait_ssh:  # buang sisa payload sebelum banner "SSH-"
                buf += data
                i = buf.find(b"SSH-")
                if i < 0:
                    if len(buf) > 65536:
                        break
                    continue
                data, buf, wait_ssh = buf[i:], b"", False
            writer.write(data)
            await writer.drain()
    except (OSError, asyncio.IncompleteReadError):
        pass
    finally:
        writer.close()

async def handle(reader, writer):
    try:
        await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 15)
        r, w = await asyncio.open_connection("127.0.0.1", SSH_PORT)
    except (OSError, asyncio.TimeoutError, asyncio.IncompleteReadError, asyncio.LimitOverrunError):
        writer.close()
        return
    writer.write(REPLY)
    await asyncio.gather(pipe(reader, w, True), pipe(r, writer))

async def main():
    server = await asyncio.start_server(handle, "127.0.0.1", LISTEN_PORT)
    async with server:
        await server.serve_forever()

LISTEN_PORT, SSH_PORT = int(sys.argv[1]), int(sys.argv[2])
asyncio.run(main())
EOF
}
setup_sshws() {
  command -v python3 >/dev/null || apt-get install -y python3 || return 1
  sshws_text > "$SSHWS_BIN"; chmod 755 "$SSHWS_BIN"
  cat > "$SSHWS_UNIT" <<EOF
[Unit]
Description=Proxy SSH WebSocket (Tunnel Manager)
After=network.target

[Service]
ExecStart=$SSHWS_BIN $SSHWS_PORT $(ssh_port)
DynamicUser=yes
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload; systemctl enable sshws; systemctl restart sshws
  sleep "$XRAY_WAIT"; systemctl is-active --quiet sshws
}

sshws_proxy() {   # isi blok proxy ke sshws; koneksi baru dibatasi per IP asli (rem tebak password)
  cat <<EOF
        limit_req zone=sshws burst=20 nodelay;
        limit_req_status 429;
        proxy_pass http://127.0.0.1:$SSHWS_PORT;
        proxy_http_version 1.1;
        proxy_set_header Upgrade websocket;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_read_timeout 86400s;
        proxy_send_timeout 86400s;
EOF
}

xray_locations() {   # /vless /vmess /trojan -> inbound Xray lokal (dipakai port 80 & 443)
  local pp name port
  for pp in vless:10001 vmess:10002 trojan:10003; do
    name=${pp%%:*}; port=${pp##*:}
    cat <<EOF
    location /$name {
        if (\$http_upgrade != "websocket") { return 404; }
        proxy_pass http://127.0.0.1:$port;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$remote_addr;
        proxy_read_timeout 86400s;
        proxy_send_timeout 86400s;
    }

EOF
  done
}
nginx_locations() {
  xray_locations
  echo
  # SSH: path /ssh-ws maupun path lain yang meminta upgrade websocket
  cat <<EOF
    location /ssh-ws {
$(sshws_proxy)
    }

    location @sshws {
$(sshws_proxy)
    }

EOF
}

has_ipv6() {   # IPv6 aktif di kernel? (sebagian VPS mematikannya; 'listen [::]' lalu membuat Nginx gagal start)
  [[ -s /proc/net/if_inet6 ]] && [[ $(cat /proc/sys/net/ipv6/conf/all/disable_ipv6 2>/dev/null || echo 1) != 1 ]]
}

# Bila lewat Cloudflare, ambil IP asli pelanggan dari CF-Connecting-IP (hanya dipercaya dari jaringan Cloudflare).
# Daftar: https://www.cloudflare.com/ips
cf_realip() {
  local r
  for r in 173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 141.101.64.0/18 108.162.192.0/18 \
           190.93.240.0/20 188.114.96.0/20 197.234.240.0/22 198.41.128.0/17 162.158.0.0/15 104.16.0.0/13 \
           104.24.0.0/14 172.64.0.0/13 131.0.72.0/22 2400:cb00::/32 2606:4700::/32 2803:f800::/32 \
           2405:b500::/32 2405:8100::/32 2a06:98c0::/29 2c0f:f248::/32; do
    echo "    set_real_ip_from $r;"
  done
  echo "    real_ip_header CF-Connecting-IP;"
}
write_nginx() {   # write_nginx <80|full>
  local v6_80="" v6_443=""
  if has_ipv6; then v6_80="    listen [::]:80;"; v6_443="    listen [::]:443 ssl http2;"; fi
  cat > "$NGINX_CONF" <<EOF
server {
    listen 80;
$v6_80
    server_name $DOMAIN;
    location /.well-known/acme-challenge/ { root /var/www/certbot; }
EOF
  if [[ $1 == full ]]; then
    sed -i '1i limit_req_zone $binary_remote_addr zone=sshws:10m rate=20r/m;' "$NGINX_CONF"
    cat >> "$NGINX_CONF" <<EOF
$(cf_realip)
    error_page 418 = @sshws;
    # Xray WebSocket non-TLS (VLESS & Trojan tidak terenkripsi di port ini)
$(xray_locations)

    location / {
        if (\$http_upgrade ~* websocket) { return 418; }
        return 301 https://\$host\$request_uri;
    }

    location @sshws {
$(sshws_proxy)
    }
}
EOF
  else
    cat >> "$NGINX_CONF" <<EOF
    location / { return 301 https://\$host\$request_uri; }
}
EOF
    return 0
  fi
  cat >> "$NGINX_CONF" <<EOF

server {
    listen 443 ssl http2;
$v6_443
    server_name $DOMAIN;

    ssl_certificate     /etc/letsencrypt/live/$DOMAIN/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$DOMAIN/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;

$(cf_realip)

    error_page 418 = @sshws;
    location / {
        if (\$http_upgrade ~* websocket) { return 418; }
        return 404;
    }

$(nginx_locations)
}
EOF
}

write_dropbear_conf() {
  cat > "$DROPBEAR_DEFAULT" <<EOF
NO_START=0
DROPBEAR_PORT=${DB_PORTS[0]}
DROPBEAR_EXTRA_ARGS="-p ${DB_PORTS[1]}"
DROPBEAR_BANNER=""
EOF
}
setup_dropbear() {
  apt-get install -y dropbear || return 1
  write_dropbear_conf
  grep -qx '/usr/sbin/nologin' /etc/shells || echo '/usr/sbin/nologin' >> /etc/shells
  systemctl enable dropbear; systemctl restart dropbear
}

# Filter fail2ban khusus Dropbear. Dropbear baru tidak mencatat IP pada "Login attempt for nonexistent
# user" dan format "Exit before auth" berubah, sehingga filter bawaan fail2ban melewatkan banyak serangan.
fail2ban_filter_text() {
cat <<'EOF'
# Filter fail2ban untuk Dropbear (Tunnel Manager)
[INCLUDES]
before = common.conf

[Definition]
_daemon = dropbear
failregex = ^%(__prefix_line)s[Bb]ad (PAM )?password attempt for .+ from <HOST>(:\d+)?\s*$
            ^%(__prefix_line)s[Ll]ogin attempt for nonexistent user ('.*' )?from <HOST>:\d+\s*$
            ^%(__prefix_line)sExit before auth from <<HOST>:\d+>:
ignoreregex =
EOF
}
fail2ban_dropbear() {   # pasang/perbarui jail Dropbear (port mengikuti DB_PORTS)
  command -v fail2ban-client >/dev/null || return 0
  mkdir -p "$(dirname "$F2B_JAIL")" "$(dirname "$F2B_FILTER")"
  fail2ban_filter_text > "$F2B_FILTER"
  cat > "$F2B_JAIL" <<EOF
[tunnel-dropbear]
enabled      = true
filter       = tunnel-dropbear
port         = $(IFS=,; echo "${DB_PORTS[*]}")
backend      = systemd
journalmatch = SYSLOG_IDENTIFIER=dropbear
maxretry     = 8
findtime     = 10m
bantime      = 1h
EOF
  systemctl reload fail2ban 2>/dev/null || systemctl restart fail2ban 2>/dev/null || true
}

ufw_active() { command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; }

open_firewall() {
  if ufw_active; then
    ufw allow "$(ssh_port)"/tcp; ufw allow 80/tcp; ufw allow 443/tcp
    for p in "${DB_PORTS[@]}"; do ufw allow "$p"/tcp; done
  fi
}

finish_install() {
  install -m 755 "$(readlink -f "$0")" "$BIN"
  write_cron
  motd_apply
}

valid_domain() { [[ $1 =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]]; }
valid_email()  { [[ $1 =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; }

# install_args [DOMAIN [EMAIL]] [--domain D] [--email E] [--yes]
# Prioritas: argumen > variabel lingkungan TUNNEL_DOMAIN / TUNNEL_EMAIL > pertanyaan interaktif.
install_args() {
  ASSUME_YES=0; DOMAIN=${TUNNEL_DOMAIN:-}; EMAIL=${TUNNEL_EMAIL:-}
  local -a pos=()
  while [[ $# -gt 0 ]]; do
    case $1 in
      --domain) [[ $# -ge 2 ]] || { err "--domain membutuhkan nilai."; return 1; }; DOMAIN=$2; shift 2;;
      --email)  [[ $# -ge 2 ]] || { err "--email membutuhkan nilai."; return 1; };  EMAIL=$2;  shift 2;;
      -y|--yes) ASSUME_YES=1; shift;;
      -*)       err "Opsi tidak dikenal: $1"; return 1;;
      *)        pos+=("$1"); shift;;
    esac
  done
  (( ${#pos[@]} <= 2 )) || { err "Terlalu banyak argumen. Pemakaian: install [DOMAIN [EMAIL]] [--yes]"; return 1; }
  if (( ${#pos[@]} >= 1 )); then DOMAIN=${pos[0]}; fi
  if (( ${#pos[@]} >= 2 )); then EMAIL=${pos[1]}; fi
  DOMAIN=${DOMAIN,,}
  return 0
}

install_all() {
  need_root
  [[ -f /etc/debian_version ]] || { err "Hanya mendukung Debian/Ubuntu."; exit 1; }

  install_args "$@" || exit 1
  [[ -n $DOMAIN ]] || read -rp "Domain (A record harus mengarah ke IP VPS ini): " DOMAIN
  [[ -n $EMAIL ]]  || read -rp "Email (untuk Let's Encrypt): " EMAIL
  DOMAIN=${DOMAIN,,}
  valid_domain "$DOMAIN" || { err "Domain tidak valid: '$DOMAIN'"; exit 1; }
  valid_email "$EMAIL"   || { err "Email tidak valid: '$EMAIL'"; exit 1; }
  echo "Domain : $DOMAIN
Email  : $EMAIL" | sed 's/^/ /' | bingkai "TUNNEL MANAGER  v$VERSION" "Installation"

  local myip dip out
  myip=$(curl -s4 ifconfig.me || curl -s4 api.ipify.org)
  dip=$(getent ahostsv4 "$DOMAIN" | awk 'NR==1{print $1}')
  if [[ $myip != "$dip" ]]; then
    warn "DNS $DOMAIN -> '${dip:-tidak ada}' tapi IP VPS = '$myip'"
    if [[ ${ASSUME_YES:-0} != 1 ]]; then read -rp "Lanjut juga? [y/N]: " a; [[ $a == [yY] ]] || exit 1; fi
  fi

  langkah 1/5 "Memasang paket dasar"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y
  apt-get install -y curl jq nginx certbot cron fail2ban python3-systemd openssl ca-certificates util-linux logrotate

  mkdir -p "$BASE" /var/www/certbot; touch "$SSHDB" "$XDB" "$LOG"
  conf_set DOMAIN "$DOMAIN"; conf_set EMAIL "$EMAIL"

  langkah 2/5 "Memasang Xray-core"
  bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install \
    || { err "Instalasi Xray gagal."; exit 1; }
  xray_fix_perms      # log & config harus bisa diakses user layanan Xray (xray / nobody)
  cat > /etc/logrotate.d/xray <<'EOF'
/var/log/xray/*.log {
    daily
    rotate 7
    compress
    missingok
    notifempty
    copytruncate
}
EOF

  langkah 3/5 "Menyiapkan Nginx & sertifikat TLS"
  rm -f /etc/nginx/sites-enabled/default
  write_nginx 80
  nginx -t && systemctl enable --now nginx && systemctl reload nginx
  certbot certonly --webroot -w /var/www/certbot -d "$DOMAIN" -m "$EMAIL" \
          --agree-tos --no-eff-email --keep-until-expiring -n || { err "Gagal mengambil sertifikat TLS."; exit 1; }
  mkdir -p /etc/letsencrypt/renewal-hooks/deploy
  printf '#!/bin/sh\nsystemctl reload nginx\n' > /etc/letsencrypt/renewal-hooks/deploy/nginx.sh
  chmod +x /etc/letsencrypt/renewal-hooks/deploy/nginx.sh

  langkah 4/5 "Mengatur OpenSSH & Dropbear"
  mkdir -p "${SSHD_DROPIN%/*}"
  rm -f "${SSHD_DROPIN%/*}/99-tunnel.conf"   # nama lama: kalah oleh 50-cloud-init.conf
  cat > "$SSHD_DROPIN" <<'EOF'
PasswordAuthentication yes
AllowTcpForwarding yes
EOF
  grep -qx '/usr/sbin/nologin' /etc/shells || echo '/usr/sbin/nologin' >> /etc/shells
  sshd -t && { systemctl reload ssh 2>/dev/null || systemctl reload sshd; }
  sshd -T 2>/dev/null | grep -qx 'passwordauthentication yes' \
    || warn "OpenSSH masih menolak login password: periksa /etc/ssh/sshd_config*"
  systemctl enable --now fail2ban
  setup_dropbear && fail2ban_dropbear || warn "Dropbear gagal dipasang (dilewati)."

  write_nginx full
  nginx -t || { err "Konfigurasi Nginx error."; exit 1; }
  systemctl reload nginx

  langkah 5/5 "Menulis konfigurasi Xray"
  cat > "$XCFG" <<'EOF'
{
  "log": { "access": "/var/log/xray/access.log", "error": "/var/log/xray/error.log", "loglevel": "warning" },
  "inbounds": [
    { "tag": "vless-ws", "listen": "127.0.0.1", "port": 10001, "protocol": "vless",
      "settings": { "clients": [], "decryption": "none" },
      "streamSettings": { "network": "ws", "wsSettings": { "path": "/vless" },
                          "sockopt": { "trustedXForwardedFor": ["X-Forwarded-For"] } } },
    { "tag": "vmess-ws", "listen": "127.0.0.1", "port": 10002, "protocol": "vmess",
      "settings": { "clients": [] },
      "streamSettings": { "network": "ws", "wsSettings": { "path": "/vmess" },
                          "sockopt": { "trustedXForwardedFor": ["X-Forwarded-For"] } } },
    { "tag": "trojan-ws", "listen": "127.0.0.1", "port": 10003, "protocol": "trojan",
      "settings": { "clients": [] },
      "streamSettings": { "network": "ws", "wsSettings": { "path": "/trojan" },
                          "sockopt": { "trustedXForwardedFor": ["X-Forwarded-For"] } } }
  ],
  "outbounds": [
    { "protocol": "freedom", "tag": "direct" },
    { "protocol": "blackhole", "tag": "block" }
  ],
  "routing": {
    "domainStrategy": "AsIs",
    "rules": [ { "type": "field", "ip": ["geoip:private"], "outboundTag": "block" } ]
  }
}
EOF
  if ! out=$(xray run -test -config "$XCFG" 2>&1); then
    err "Konfigurasi Xray dasar tidak valid:"; printf '%s\n' "$out" | grep -v '\[Warning\]' | tail -5; exit 1
  fi
  xray_fix_perms; systemctl enable xray
  xray_restart_checked || warn "Xray belum berjalan dengan konfigurasi dasar; melanjutkan..."
  xray_patch || { err "Gagal menambahkan stats API / SSH-WS ke Xray."; exit 1; }
  pasang_vnstat
  pasang_qrencode
  torrent_set on || warn "Blokir torrent gagal diaktifkan (bisa dicoba lewat menu Settings)."
  setup_sshws || warn "Proxy SSH WebSocket gagal berjalan (cek: journalctl -u sshws)."
  if [[ -s $XDB ]]; then xray_sync || warn "Sinkronisasi akun Xray gagal; coba menu Settings > Sync Xray."; fi   # pemasangan ulang: akun lama dipulihkan
  systemctl enable xray

  open_firewall
  finish_install
  if xray_verify; then msg "Instalasi selesai. Jalankan perintah:  tunnel"
  else warn "Instalasi selesai, tetapi Xray belum berjalan (lihat pesan di atas)."; fi
}

upgrade_all() {
  need_root; load_conf
  [[ -n $DOMAIN && -f $XCFG ]] || { err "Instalasi v1 tidak ditemukan. Jalankan: bash $0 install"; exit 1; }
  # cadangan akun & pengaturan sebelum ada yang diubah; gagal = upgrade tidak dilanjutkan
  backup_make "" pre-upgrade || { err "Backup gagal. Upgrade dibatalkan, belum ada yang diubah."; exit 1; }
  msg "Cadangan sebelum upgrade: $BK_FILE"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y; apt-get install -y curl jq util-linux python3-systemd
  touch "$SSHDB" "$XDB" "$LOG"; chmod 600 "$CONF"

  msg "Memperbarui Nginx (SSH-WS + X-Forwarded-For)..."
  cp -a "$NGINX_CONF" "$NGINX_CONF.bak"
  write_nginx full
  if ! nginx -t; then cp -a "$NGINX_CONF.bak" "$NGINX_CONF"; err "Nginx error, konfigurasi dikembalikan."; exit 1; fi
  systemctl reload nginx

  msg "Memperbaiki izin log/config Xray..."
  xray_fix_perms
  msg "Memperbarui Xray (stats API + SSH-WS)..."
  xray_patch || { err "Gagal memperbarui Xray (konfigurasi lama dipertahankan)."; exit 1; }
  setup_sshws || warn "Proxy SSH WebSocket gagal berjalan (cek: journalctl -u sshws)."
  if [[ ${TORRENT:-on} != off ]]; then
    torrent_set on && msg "Blokir torrent Xray diaktifkan (matikan lewat menu Settings > Anti-Torrent)."
  fi

  pasang_vnstat
  pasang_qrencode
  msg "Memasang Dropbear..."
  setup_dropbear && fail2ban_dropbear || warn "Dropbear gagal dipasang (dilewati)."
  open_firewall
  finish_install
  xray_verify
  [[ ${BOT:-off} != on ]] || bot_unit || warn "Bot Telegram gagal dijalankan ulang."
  msg "Upgrade ke v$VERSION selesai. Akun lama tetap berfungsi (kuota = tanpa batas)."
}

# =====================================================================
#  MENU
# =====================================================================
svc_up() {   # svc_up <nama-layanan>
  systemctl is-active --quiet "$1" 2>/dev/null \
    || { [[ $1 == ssh ]] && systemctl is-active --quiet sshd 2>/dev/null; }
}

pubip() {   # IP publik, di-cache 24 jam
  local f=$BASE/.pubip
  if [[ ! -s $f ]] || [[ -n $(find "$f" -mmin +1440 2>/dev/null) ]]; then
    curl -s4 -m 3 ifconfig.me > "$f.tmp" 2>/dev/null && [[ -s $f.tmp ]] && mv "$f.tmp" "$f"
    rm -f "$f.tmp"
  fi
  cat "$f" 2>/dev/null || echo "-"
}

cert_days() {   # sisa hari sertifikat TLS
  local f=/etc/letsencrypt/live/$DOMAIN/fullchain.pem e
  [[ -n $DOMAIN && -f $f ]] || { echo "-"; return; }
  e=$(openssl x509 -enddate -noout -in "$f" 2>/dev/null | cut -d= -f2)
  [[ -n $e ]] && echo $(( ($(date -d "$e" +%s) - $(date +%s)) / 86400 )) || echo "-"
}

term_w() {   # lebar terminal
  local c; c=$(tput cols 2>/dev/null)
  [[ $c =~ ^[0-9]+$ ]] || c=${COLUMNS:-44}
  [[ $c =~ ^[0-9]+$ ]] || c=44
  echo "$c"
}
ui_w() { if (( $(term_w) >= 64 )); then echo 58; else echo 42; fi; }   # lebar isi: ringkas / lebar

center() {   # center <teks> <lebar>
  local t=$1 w=$2 l; l=$(( (w - ${#t}) / 2 ))
  printf "%*s%s%*s" "$l" "" "$t" $(( w - l - ${#t} )) ""
}
SEKAT=$'\x1e'   # baris penanda garis pemisah di dalam bingkai
sekat() { echo "$SEKAT${1:-}"; }   # sekat [LABEL] -> garis pemisah, boleh berjudul
PELANGI=(196 202 208 214 220 226 154 82 48 51 45 39 33 63 99 135 171 207)
KOLOM=32   # posisi pemisah bila satu bagian dibagi dua kolom
garis_g() {   # garis_g <karakter> <lebar>  -> garis bergradasi gelap-terang-gelap
  local LC_ALL=C.UTF-8 warna=(22 22 28 34 40 46 40 34 28 22 22) i n g="" seg=""
  if [[ -z $N ]]; then printf -v seg '%*s' "$2" ""; echo "${seg// /$1}"; return; fi
  for (( i=0; i<$2; i++ )); do
    n=$(( i * ${#warna[@]} / $2 )); g+=$'\e[38;5;'"${warna[n]}m$1"
  done
  echo "$g$N"
}
judul() {   # judul <teks> <lebar> <tengah 0|1> <warna>  -> [ TEKS ]
  local t="[ $1 ]" l=1
  (( $3 )) && l=$(( ($2 - ${#t}) / 2 ))
  printf '%*s%s%s%s\n' "$l" "" "$4$B" "$t" "$N"
}
bingkai() {   # isi dari stdin; bingkai [judul]  -> bagian dipisah garis bergradasi; RATA=kiri: judul bagian rata kiri
  local LC_ALL=C.UTF-8 W L line plain isi=0 tunda=0 label="" tengah=0 hijau="" jingga="" putih=""
  W=$(ui_w); L=$(( W + 2 ))
  [[ -n $N ]] && { hijau=$'\e[38;5;34m'; jingga=$'\e[38;5;215m'; putih=$'\e[1;38;5;255m'; }
  if [[ -n ${1:-} ]]; then
    [[ ${RATA:-} == kiri ]] || tengah=1
    garis_g "═" "$L"; judul "$1" "$L" 1 "$hijau"; garis_g "═" "$L"
  fi
  tunda=1
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line == "$SEKAT"* ]]; then label=${line#"$SEKAT"}; tunda=1; continue; fi
    if (( tunda )); then
      garis_g "─" "$L"
      if [[ -n $label ]]; then
        judul "$label" "$L" "$tengah" "$jingga"
        (( tengah )) && garis_g "─" "$L"
      fi
      tunda=0; label=""
    fi
    isi=1; plain=${line//$'\e['*([0-9;])m/}
    [[ -n $N ]] && line=$putih${line//"$N"/"$N$putih"}$N
    if (( ${#plain} <= L )); then printf '%s\n' "$line"
    else printf '%s\n' "$plain" | fold -s -w "$L"; fi
  done
  garis_g "═" "$L"
}
opsi() {   # opsi <tombol> <label> [tombol2 label2]  -> baris menu; nomor rata kanan, kolom kanan tetap
  local w=23; (( $(ui_w) >= 58 )) || w=${OPSI_W:-17}
  if [[ -n ${3:-} ]]; then printf '%4s %-*s%4s %s\n' "($1)" "$w" "$2" "($3)" "$4"
  else printf '%4s %s\n' "($1)" "$2"; fi
}
kembali() {   # tombol Back & Exit, sejajar dengan baris bawah menu utama
  local c="" p; [[ -n $N ]] && c=$R
  p=$(( $(ui_w) - 30 ))
  printf '%4s%s%*s%s%s%s\n' "" "[ (0) Back ]" "$p" "" "$c" "[ (x) Exit ]" "$N"
}
mkbar() {   # mkbar <persen> <lebar>  -> bar berwarna (hijau <70, kuning <90, merah >=90)
  local p=${1:-0} w=${2:-10} f i col out=""
  (( p < 0 )) && p=0; (( p > 100 )) && p=100
  f=$(( (p * w + 50) / 100 ))
  if (( p >= 90 )); then col=$R; elif (( p >= 70 )); then col=$Y; else col=$G; fi
  out+=$col; for ((i=0; i<f; i++)); do out+="━"; done
  out+=$D; for ((i=f; i<w; i++)); do out+="─"; done; out+=$N
  printf '%s' "$out"
}
exp_soon() {   # exp_soon <file> <kolom-user> <kolom-exp>  -> akun yang kadaluarsa <= 3 hari
  local now t3 u e dd out=""
  now=$(today); t3=$(date -d "+3 days" +%F)
  while IFS='|' read -r u e; do
    dd=$(( ( $(date -d "$e" +%s) - $(date -d "$now" +%s) ) / 86400 ))
    if (( dd <= 1 )); then out+="$u (besok), "; else out+="$u ($dd hari), "; fi
  done < <(awk -F'|' -v uc="$2" -v ec="$3" -v t="$now" -v d="$t3" 'NF && $ec>t && $ec<=d {print $uc"|"$ec}' "$1" 2>/dev/null)
  echo "${out%, }"
}

exp_count() {   # exp_count <file> <kolom-user> <kolom-exp>  -> jumlah akun (bukan trial) yang habis <= 3 hari
  awk -F'|' -v u="$2" -v c="$3" -v t="$(today)" -v d="$(date -d "+3 days" +%F)" -v tf="$TRIALDB" '
    BEGIN{while((getline l < tf)>0){split(l,a,"|"); trial[a[1]]=1}}
    NF && $c>t && $c<=d && !($u in trial){n++} END{print n+0}' "$1" 2>/dev/null
}
baris() { printf " %s%-6s :%s %s\n" "$D" "$1" "$N" "$2"; }   # baris "label  nilai" di dasbor
lama_aktif() {   # "up 1 week, 2 days, 3 hours" -> "1 minggu 2 hari"
  uptime -p 2>/dev/null | sed -E 's/^up //; s/weeks?/week/g; s/days?/day/g; s/hours?/hour/g; s/minutes?/min/g' \
    | awk -F', ' '{print $1 (NF>1 ? " " $2 : "")}'
}
backup_umur() {   # umur (hari) backup terbaru, buatan manual maupun otomatis; kosong bila belum ada
  local f
  f=$(ls -1t "$BACKUP_DIR"/tunnel-backup-* "$BACKUP_DIR"/auto-backup-* 2>/dev/null | head -n 1)
  [[ -n $f ]] && echo $(( ( $(date +%s) - $(stat -c %Y "$f") ) / 86400 ))
}

server_trafik() {   # "byte_hari_ini byte_bulan_ini" seluruh server dari vnStat; kosong bila belum ada data
  command -v vnstat >/dev/null || return 0
  local nic
  nic=$(ip route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}')
  # --oneline b: kolom 6 = total hari ini, kolom 11 = total bulan ini (byte)
  vnstat ${nic:+-i "$nic"} --oneline b 2>/dev/null | awk -F';' '$6 ~ /^[0-9]+$/ && $11 ~ /^[0-9]+$/ {print $6, $11; exit}'
}
nic_utama() { ip route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}'; }

nama_isp() {   # nama penyedia VPS dari ipinfo.io, di-cache 7 hari (gagal: dicoba lagi besok)
  local f=$BASE/.isp v umur=10080
  [[ $(cat "$f" 2>/dev/null) == - ]] && umur=1440
  if [[ ! -s $f ]] || [[ -n $(find "$f" -mmin +"$umur" 2>/dev/null) ]]; then
    v=$(curl -fs4 -m 3 https://ipinfo.io/org 2>/dev/null | head -n 1 | tr -cd 'A-Za-z0-9 .,&()_-')
    v=${v#AS+([0-9]) }
    echo "${v:--}" 2>/dev/null > "$f"
  fi
  cat "$f" 2>/dev/null || echo "-"
}

reboot_server() {
  local j
  echo "Semua koneksi pelanggan akan terputus selama server menyala ulang."
  read -rp "Ketik REBOOT untuk melanjutkan: " j || return 0
  [[ $j == REBOOT ]] || { echo "Dibatalkan."; return 0; }
  log "reboot diminta dari menu"
  systemctl reboot
}

pasang_qrencode() {   # untuk tombol QR di bot; gagal tidak menghentikan pemasangan
  apt-get install -y qrencode || warn "qrencode gagal dipasang; tombol QR di bot tidak bisa dipakai."
}
pasang_vnstat() {
  apt-get install -y vnstat && systemctl enable --now vnstat || warn "vnStat gagal dipasang: trafik server tidak ditampilkan."
}

dashboard() {
  local W BW os up cores load1 cpu ram_u ram_t ram_p disk_u disk_t disk_p ip cd cdc sv svc since w t first
  local s_tot s_act s_lock x_tot x_act x_lock x_quota on_ssh on_x
  local -a warns=()
  local a b c d
  W=$(ui_w); if (( W >= 58 )); then BW=20; else BW=10; fi

  os=$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-Linux}"); os=${os%% (*}; os=${os% LTS}
  up=$(lama_aktif)
  cores=$(nproc 2>/dev/null || echo 1)
  load1=$(cut -d' ' -f1 /proc/loadavg 2>/dev/null)
  cpu=$(awk -v l="${load1:-0}" -v c="${cores:-1}" 'BEGIN{p=int(l*100/c); if(p>100)p=100; print p}')
  read -r ram_u ram_t < <(free -m 2>/dev/null | awk '/^Mem:/{print $3,$2}')
  ram_p=$(( ${ram_t:-0} > 0 ? ${ram_u:-0} * 100 / ram_t : 0 ))
  read -r disk_u disk_t disk_p < <(df -P / 2>/dev/null | awk 'NR==2{gsub("%","",$5); print $3,$2,$5}')
  ip=$(pubip)
  cd=$(cert_days)
  if [[ $cd =~ ^-?[0-9]+$ ]]; then
    if   (( cd <= 14 )); then cdc="${R}${cd} days left${N}"
    elif (( cd <= 30 )); then cdc="${Y}${cd} days left${N}"
    else                      cdc="${G}${cd} days left${N}"; fi
  else cdc="-"; fi

  read -r s_tot s_act s_lock < <(awk -F'|' 'NF{t++; if($4=="active")a++; if($4=="locked")l++} END{print t+0,a+0,l+0}' "$SSHDB" 2>/dev/null)
  read -r x_tot x_act x_lock x_quota < <(awk -F'|' 'NF{t++; if($5=="active")a++; if($5=="locked")l++; if($5=="quota")q++} END{print t+0,a+0,l+0,q+0}' "$XDB" 2>/dev/null)
  on_ssh=$(ps -eo user:32=,args= 2>/dev/null | awk -v db="$SSHDB" '
    BEGIN{while((getline l < db)>0){split(l,a,"|"); u[a[1]]=1}}
    ($1 in u) && ($2 ~ /^sshd(-session)?:$/ || $2 ~ /dropbear/){o[$1]=1}
    END{n=0; for(k in o)n++; print n}')
  since=$(date -d "-${ACTIVE_WINDOW} min" '+%Y/%m/%d %H:%M:%S')
  on_x=$(tail -n 20000 "$XLOG" 2>/dev/null | awk -v s="$since" '
    (($1" "$2) >= s) && $(NF-1)=="email:" {o[$NF]=1}
    END{n=0; for(k in o)n++; print n}')

  # ---- tampilan ----
  local bk bt n=0 mati=0
  bk=$(backup_umur)
  if [[ -z $bk ]]; then bt="${Y}belum ada${N}"
  elif (( bk == 0 )); then bt="hari ini"
  else bt="$bk hari lalu"; fi
  # layanan diringkas; nama yang mati disebut di bagian WARNING
  for sv in ssh dropbear nginx xray sshws cron; do
    n=$(( n + 1 )); svc_up "$sv" || mati=$(( mati + 1 ))
  done
  if (( mati )); then svc="${R}●${N} $(( n - mati ))/$n aktif"; else svc="${G}●${N} semua aktif"; fi
  # ---- tampilan ----
  local hari="" bulan="" sisa="-" x i=0 st="GOOD" tq="" mr=""
  local -a warns=() kiri=() kanan=()
  [[ -n $N ]] && { tq=$'\e[38;5;80m'; mr=$R; }
  [[ $cd =~ ^-?[0-9]+$ ]] && sisa="${cd} Days"
  local tls_w=$tq; if [[ $cd =~ ^-?[0-9]+$ ]] && (( cd <= 14 )); then tls_w=$mr; fi
  if command -v vnstat >/dev/null; then read -r hari bulan < <(server_trafik); fi
  [[ -n $bulan ]] && { hari=$(hb "$hari"); bulan=$(hb "$bulan"); }
  local isp
  isp=$(nama_isp)
  isi() { printf ' %-8s : %s%s%s' "$1" "${3:-$tq}" "$2" "$N"; }
  local kol=29; (( $(ui_w) >= 58 )) || kol=23
  # kolom kanan: label tanpa spasi depan, mulai di kolom $kol
  kanan_isi() { local t; t=$(isi "$@"); echo "${t# }"; }
  kiri=("$(isi BACKUP "$(backup_teks "$bk")")" "$(isi RAM "${ram_t:-0} MB (${ram_p}%)")" "$(isi CPU "${cpu}% / ${cores} core")" "$(isi DISK "${disk_p:-0}%")"
        "$(isi IP "${ip:--}")" "$(isi TLS "$sisa" "$tls_w")")
  kanan=("$(kanan_isi OS "${os:-?}")" "$(kanan_isi UPTIME "${up:--}")" "$(kanan_isi ISP "${isp:0:20}")" "$(kanan_isi DOMAIN "${DOMAIN:--}")"
         "$(kanan_isi TODAY "${hari:--}")" "$(kanan_isi MONTH "${bulan:--}")")
  if [[ $cd =~ ^-?[0-9]+$ ]] && (( cd <= 14 )); then warns+=("Sertifikat TLS tinggal $cd hari"); fi
  (( ${disk_p:-0} >= 90 )) && warns+=("Disk hampir penuh (${disk_p}%)")
  if [[ ${AUTOBACKUP:-off} == on ]] && { [[ -z $bk ]] || (( bk >= 2 )); }; then warns+=("Backup otomatis macet (menu 4)")
  elif [[ -z $bk ]]; then warns+=("Belum ada backup (menu 4)")
  elif (( bk > 7 )); then warns+=("Backup terakhir $bk hari lalu"); fi
  svc_up fail2ban || warns+=("Layanan fail2ban mati")
  [[ ${WATCHDOG:-on} == off ]] && warns+=("Watchdog mati (menu 6)")
  [[ -f /var/run/reboot-required ]] && warns+=("Server perlu reboot")
  (( mati )) && st="$mati DOWN"

  {
    sekat "SYSTEM INFO"
    if (( W >= 58 )); then
      local LC_ALL=C.UTF-8 p
      for (( i=0; i<${#kiri[@]}; i++ )); do
        p=${kiri[i]//$'\e['*([0-9;])m/}
        local q=${kanan[i]:-}; q=${q//$'\e['*([0-9;])m/}
        if (( ${#p} < kol && kol + ${#q} <= W + 2 )); then printf '%s%*s%s\n' "${kiri[i]}" $(( kol - ${#p} )) "" "${kanan[i]}"
        else echo "${kiri[i]}"; echo " ${kanan[i]}"; fi
      done
    else printf '%s\n' "${kiri[@]}"; printf ' %s\n' "${kanan[@]}"; fi
    sekat "SERVICE STATUS - $st"
    i=0; x=""
    for sv in ssh nginx dropbear xray sshws cron; do
      if svc_up "$sv"; then p="${tq}ON $N"; else p="${R}OFF$N"; fi
      if (( ++i % 2 )); then x=" $(printf '%-8s' "${sv^^}") : $p$(printf '%*s' $(( kol - 15 )) "")"
      else echo "$x$(printf '%-8s' "${sv^^}") : $p"; x=""; fi
    done
    sekat "ACCOUNT LIST"
    for x in "SSH|${s_tot:-0}|XRAY|${x_tot:-0}" "ONLINE|${on_ssh:-0}|ONLINE|${on_x:-0}"; do
      IFS='|' read -r a b c d <<<"$x"
      printf ' %-8s : %s%-*s%s%-8s : %s%s%s\n' "$a" "$tq" $(( kol - 12 )) "$b" "$N" "$c" "$tq" "$d" "$N"
    done
    local e_ssh e_x kr="" kn=""
    e_ssh=$(exp_count "$SSHDB" 1 2); e_x=$(exp_count "$XDB" 2 4)
    if (( e_ssh + e_x )); then
      (( e_ssh )) && printf -v kr '%-8s : %s' EXPIRING "$e_ssh"
      (( e_x )) && printf -v kn '%-8s : %s' EXPIRING "$e_x"
      printf ' %s%-*s%s%s\n' "$R" $(( kol - 1 )) "$kr" "$kn" "$N"
    fi
    if (( ${#warns[@]} )); then
      sekat "WARNING"
      for x in "${warns[@]}"; do echo " $R● $x$N"; done
    fi
    if [[ ${1:-} == menu ]]; then
      sekat "MENU"; menu_block
      sekat; printf '%*s%s%*s%s\n' 4 "" "$R[ (7) Reboot Server ]$N" $(( W - 39 )) "" "$R[ (x) Exit ]$N"
    fi
  } | RATA=kiri bingkai "${BRAND:-TUNNEL MANAGER} - V$VERSION"
}

backup_teks() { if [[ -z $1 ]]; then echo "none"; elif (( $1 == 0 )); then echo "today"; elif (( $1 == 1 )); then echo "1 day ago"; else echo "$1 days ago"; fi; }

nama_valid() { local re='^[A-Za-z0-9 ._&-]{1,30}$'; [[ $1 =~ $re ]]; }
nama_set() {   # nama_set <nama>  ("" = kembali ke bawaan)
  if [[ -n $1 ]] && ! nama_valid "$1"; then err "Nama 1-30 karakter: huruf, angka, spasi, . _ & -"; return 1; fi
  conf_set BRAND "$1"; BRAND=$1; msg "Judul: ${BRAND:-TUNNEL MANAGER}"
}
nama_menu() {
  local n
  echo " Current Title: ${BRAND:-TUNNEL MANAGER}"
  read -rp "New Business Name (- = bawaan, Enter = batal): " n
  [[ -n $n ]] || { batal; return 1; }
  [[ $n == - ]] && n=""
  nama_set "$n"
}

motd_apply() {   # pasang/lepas dasbor otomatis saat login root, sesuai $MOTD (default on)
  if [[ ${MOTD:-on} == off ]]; then rm -f "$MOTD_FILE"; return 0; fi
  cat > "$MOTD_FILE" <<'EOF'
# Tunnel Manager: tampilkan dasbor saat login root (nonaktifkan: tunnel motd off)
if [ "$(id -u)" = "0" ] && [ -t 1 ] && [ -n "${PS1:-}" ] \
   && [ -x /usr/local/bin/tunnel ] && [ -z "${TUNNEL_MOTD_SHOWN:-}" ]; then
  export TUNNEL_MOTD_SHOWN=1
  /usr/local/bin/tunnel info 2>/dev/null
  echo " Ketik 'tunnel' untuk membuka menu."
  echo
fi
EOF
  chmod 644 "$MOTD_FILE"
}
motd_set() { MOTD=$1; conf_set MOTD "$MOTD"; motd_apply; msg "Dasbor saat login: $MOTD"; }
motd_toggle() { if [[ ${MOTD:-on} == off ]]; then motd_set on; else motd_set off; fi; }

menu_block() {   # ditempel di bawah dasbor, dalam bingkai yang sama
  local w=23 i; (( $(ui_w) >= 58 )) || w=17
  local k=("SSH Account" "Xray Account" "Telegram") n=("Backup & Restore" "Logs" "Settings")
  for i in 0 1 2; do printf ' (%d) %-*s (%d) %s\n' $(( i + 1 )) "$w" "${k[i]}" $(( i + 4 )) "${n[i]}"; done
}


_svc_status() {
  local s
  for s in ssh dropbear nginx xray sshws cron fail2ban; do
    if svc_up "$s"; then printf " ${G}●${N} %-10s ${G}active${N}\n" "${s^^}"; else printf " ${R}●${N} %-10s ${R}down${N}\n" "${s^^}"; fi
  done
  sekat "SERVER"
  echo " Version      : $VERSION"
  echo " Domain       : $DOMAIN"
  echo " SSH Port     : $(ssh_port)   Dropbear: ${DB_PORTS[*]}"
  echo " Certificate  : $(cert_days) days left"
  echo " SSH Accounts : $(grep -c . "$SSHDB")"
  echo " Xray Accounts: $(grep -c . "$XDB")"
  echo " Telegram     : $([[ -n ${TG_TOKEN:-} ]] && echo on || echo off)"
}
svc_status() { _svc_status "$@" | bingkai "SERVICE STATUS"; }

# =====================================================================
#  LAYANAN
# =====================================================================
svc_restart() {
  local s=$1
  [[ $s == xray ]] && xray_collect          # simpan pemakaian sebelum restart
  if [[ $s == ssh ]]; then
    sshd -t 2>/dev/null && { systemctl reload ssh 2>/dev/null || systemctl reload sshd; }
  else
    systemctl restart "$s"
  fi
}
svc_restart_all() {
  local s
  kunci
  for s in dropbear nginx xray fail2ban cron ssh; do
    if svc_restart "$s" 2>/dev/null; then msg "$s OK"; else warn "$s gagal / tidak terpasang"; fi
  done
  echo "(ssh hanya di-reload, sesi login yang sedang berjalan tidak terputus)"
}
svc_restart_one() {
  local i s
  for i in "${!SERVICES[@]}"; do opsi "$((i + 1))" "${SERVICES[$i]^^}"; done | bingkai
  read -rp "Pilih nomor (Enter = batal): " i; [[ -n $i ]] || { batal; return; }
  [[ $i =~ ^[0-9]+$ ]] && (( i >= 1 && i <= ${#SERVICES[@]} )) || { err "Pilihan salah."; return; }
  s=${SERVICES[$((i - 1))]}
  kunci
  if svc_restart "$s"; then msg "$s berhasil dimuat ulang."; else err "$s gagal."; fi
}
svc_cert() {
  local a
  [[ -n $DOMAIN ]] || { err "Domain belum diatur."; return; }
  echo "Sertifikat sekarang: $(cert_days) hari lagi (diperbarui otomatis oleh certbot saat < 30 hari)."
  certbot renew --cert-name "$DOMAIN" --deploy-hook "systemctl reload nginx" || warn "certbot melaporkan masalah."
  read -rp "Paksa perpanjang sekarang? (batas Let's Encrypt: 5x/minggu) [y/N]: " a
  if [[ $a == [yY] ]]; then
    certbot renew --cert-name "$DOMAIN" --force-renewal --deploy-hook "systemctl reload nginx" \
      && msg "Selesai. Sisa masa berlaku: $(cert_days) hari."
  fi
}
svc_domain() {
  local new old=$DOMAIN myip dip bak a c
  [[ -n $old ]] || { err "Domain lama tidak terbaca."; return; }
  read -rp "New Domain (Enter = batal): " new; [[ -n $new ]] || { batal; return; }
  [[ $new =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]] || { err "Format domain tidak valid."; return; }
  [[ $new == "$old" ]] && { warn "Sama dengan domain sekarang."; return; }
  myip=$(curl -s4 -m 5 ifconfig.me); dip=$(getent ahostsv4 "$new" | awk 'NR==1{print $1}')
  if [[ -z $dip || $dip != "$myip" ]]; then
    warn "DNS $new -> '${dip:-tidak ada}' tapi IP VPS = '${myip:--}'. Sertifikat akan gagal bila DNS belum benar."
    read -rp "Lanjut juga? [y/N]: " a; [[ $a == [yY] ]] || return
  fi
  echo "Link semua akun Xray akan berganti domain (UUID/password tetap sama)."
  read -rp "Ganti domain ke $new? [y/N]: " a; [[ $a == [yY] ]] || return
  kunci; DOMAIN=$old

  bak=$(mktemp); cp -a "$NGINX_CONF" "$bak"
  c=$(<"$NGINX_CONF"); printf '%s\n' "${c/server_name $old;/server_name $old $new;}" > "$NGINX_CONF"
  if ! nginx -t >/dev/null 2>&1 || ! systemctl reload nginx; then
    cp -a "$bak" "$NGINX_CONF"; rm -f "$bak"; err "Nginx menolak konfigurasi, dikembalikan."; return
  fi
  if ! certbot certonly --webroot -w /var/www/certbot -d "$new" -m "${EMAIL:-admin@$new}" \
         --agree-tos --no-eff-email -n; then
    cp -a "$bak" "$NGINX_CONF"; nginx -t >/dev/null 2>&1 && systemctl reload nginx
    rm -f "$bak"; err "Gagal mengambil sertifikat untuk $new. Konfigurasi lama dipertahankan."; return
  fi
  DOMAIN=$new; write_nginx full
  if ! nginx -t >/dev/null 2>&1; then
    DOMAIN=$old; cp -a "$bak" "$NGINX_CONF"; systemctl reload nginx
    rm -f "$bak"; err "Konfigurasi Nginx baru error, dikembalikan ke domain lama."; return
  fi
  systemctl reload nginx; conf_set DOMAIN "$new"; rm -f "$bak"
  evt "Domain diganti: $old -> $new"
  buka
  msg "Domain sekarang: $new. Bagikan ulang link akun Xray (menu Xray Account > Info)."
  read -rp "Hapus sertifikat domain lama ($old)? [y/N]: " a
  if [[ $a == [yY] ]]; then certbot delete --cert-name "$old" -n >/dev/null 2>&1; fi
}
torrent_state() {
  if jq -e '[.routing.rules[]? | select(.protocol != null) | select(.protocol | index("bittorrent"))] | length > 0' "$XCFG" >/dev/null 2>&1
  then echo on; else echo off; fi
}
torrent_filter_on() {
cat <<'EOF'
["vless-ws","vmess-ws","trojan-ws"] as $tags
| .inbounds |= map(if ((.tag // "") as $t | $tags | index($t)) then .sniffing = {enabled:true, destOverride:["http","tls"]} else . end)
| (.routing.rules // []) as $r
| .routing.rules = (
    ($r | map(select(.inboundTag != null)))
    + [{type:"field", protocol:["bittorrent"], outboundTag:"block"}]
    + ($r | map(select(.inboundTag == null and (((.protocol // []) | index("bittorrent")) | not)))) )
EOF
}
torrent_filter_off() {
cat <<'EOF'
.inbounds |= map(if ((.tag // "") | IN("vless-ws","vmess-ws","trojan-ws")) then del(.sniffing) else . end)
| .routing.rules = ((.routing.rules // []) | map(select((((.protocol // []) | index("bittorrent")) | not))))
EOF
}
torrent_set() {   # torrent_set on|off
  case $1 in
    on)  xray_mutate "$(torrent_filter_on)"  || return 1;;
    off) xray_mutate "$(torrent_filter_off)" || return 1;;
    *)   return 1;;
  esac
  conf_set TORRENT "$1"; TORRENT=$1
}
svc_torrent() {
  local st a; st=$(torrent_state)
  echo "Blokir torrent (BitTorrent) pada akun Xray: $st"
  echo "(Hanya berlaku untuk VLESS/VMess/Trojan; akun SSH tidak terpengaruh. Xray akan di-restart.)"
  if [[ $st == on ]]; then
    read -rp "Matikan blokir torrent? [y/N]: " a; [[ $a == [yY] ]] || return
    kunci; torrent_set off && evt "Blokir torrent Xray dimatikan" && msg "Blokir torrent: off"
  else
    read -rp "Aktifkan blokir torrent? [Y/n]: " a; [[ $a == [nN] ]] && return
    kunci; torrent_set on && evt "Blokir torrent Xray diaktifkan" && msg "Blokir torrent: on"
  fi
}
svc_sync() { kunci; xray_sync; }
svc_watchdog() { kunci; watchdog_toggle; }

port_in_use() {
  if command -v ss >/dev/null; then [[ -n $(ss -tlnH "( sport = :$1 )" 2>/dev/null) ]]
  else (exec 3<>/dev/tcp/127.0.0.1/"$1") 2>/dev/null; fi
}
dropbear_ports_check() {   # dropbear_ports_check <port1> <port2>
  local p reserved sp; sp=$(ssh_port)
  reserved=" 80 443 $sp $SSHWS_PORT 10001 10002 10003 $API_PORT "
  [[ $1 != "$2" ]] || { err "Kedua port tidak boleh sama."; return 1; }
  for p in "$1" "$2"; do
    [[ $p =~ ^[0-9]+$ ]] && (( p >= 1 && p <= 65535 )) || { err "Port '$p' tidak valid (1-65535)."; return 1; }
    if [[ $reserved == *" $p "* ]]; then err "Port $p dipakai layanan lain (SSH/Nginx/Xray)."; return 1; fi
    if [[ " ${DB_PORTS[*]} " != *" $p "* ]] && port_in_use "$p"; then err "Port $p sedang dipakai proses lain."; return 1; fi
  done
}
svc_dropbear() {
  local n1 n2 p; local -a old=("${DB_PORTS[@]}")
  echo "Port Dropbear sekarang: ${DB_PORTS[*]}"
  read -rp "Port 1 [${DB_PORTS[0]}]: " n1; n1=${n1:-${DB_PORTS[0]}}
  read -rp "Port 2 [${DB_PORTS[1]}]: " n2; n2=${n2:-${DB_PORTS[1]}}
  if [[ "$n1 $n2" == "${DB_PORTS[*]}" ]]; then warn "Tidak ada perubahan."; return; fi
  kunci; old=("${DB_PORTS[@]}")
  dropbear_ports_check "$n1" "$n2" || return
  DB_PORTS=("$n1" "$n2"); write_dropbear_conf
  systemctl restart dropbear 2>/dev/null; sleep "$XRAY_WAIT"
  if ! systemctl is-active --quiet dropbear 2>/dev/null; then
    err "Dropbear gagal berjalan dengan port baru; mengembalikan port lama (${old[*]})."
    DB_PORTS=("${old[@]}"); write_dropbear_conf; systemctl restart dropbear 2>/dev/null
    return 1
  fi
  conf_set DROPBEAR_PORTS "${DB_PORTS[*]}"
  if ufw_active; then
    for p in "${DB_PORTS[@]}"; do ufw allow "$p"/tcp >/dev/null; done
    for p in "${old[@]}"; do [[ " ${DB_PORTS[*]} " == *" $p "* ]] || ufw delete allow "$p"/tcp >/dev/null; done
  fi
  fail2ban_dropbear
  evt "Port Dropbear diubah: ${old[*]} -> ${DB_PORTS[*]}"
  msg "Port Dropbear sekarang: ${DB_PORTS[*]}. Akun tetap berlaku; beri tahu pengguna port barunya."
}
svc_fix() {   # periksa & perbaiki Xray yang mati
  local out
  kunci
  xray_fix_perms && msg "Izin log/config diperbaiki untuk user layanan: $(xray_svc_user)"
  if out=$(xray run -test -config "$XCFG" 2>&1); then msg "Konfigurasi Xray valid."
  else err "Konfigurasi Xray TIDAK valid:"; printf '%s\n' "$out" | grep -v '\[Warning\]' | tail -5; return 1; fi
  systemctl restart xray 2>/dev/null; sleep "$XRAY_WAIT"
  xray_verify
}

settings_menu() {
  local c act md OPSI_W=14
  while true; do
    clear
    if [[ ${MOTD:-on} == off ]]; then md=off; else md=on; fi
    {
    sekat "SERVICE"
    opsi 1 "Status"       4 "Sync Xray"
    opsi 2 "Restart All"  5 "Fix Xray"
    opsi 3 "Restart One"  6 "Watchdog (${WATCHDOG:-on})"
    sekat "CONFIGURATION"
    opsi 7 "Change Domain" 10 "Anti-Torrent ($(torrent_state))"
    opsi 8 "Renew TLS"     11 "Login Dash ($md)"
    opsi 9 "Dropbear Port" 12 "Business Name"
    sekat
    kembali
    } | bingkai "SETTINGS"
    read -rp "$PILIH" c || return
    act=""
    case $c in
      1) act=svc_status;;  2) act=svc_restart_all;; 3) act=svc_restart_one;;
      4) act=svc_sync;;    5) act=svc_fix;;         6|w|W) act=svc_watchdog;;
      7) act=svc_domain;;  8) act=svc_cert;;        9) act=svc_dropbear;;
      10) act=svc_torrent;; 11) act=motd_toggle;;   12) act=nama_menu;;
      0) return;; x|X) exit 0;;
    esac
    [[ -z $act ]] && continue
    clear
    case $act in
      svc_status) ;;
      svc_restart_all) kepala "RESTART ALL";; svc_restart_one) kepala "RESTART ONE";;
      svc_sync) kepala "SYNC XRAY";; svc_fix) kepala "FIX XRAY";; svc_watchdog) kepala "WATCHDOG";;
      svc_domain) kepala "CHANGE DOMAIN";; svc_cert) kepala "RENEW TLS";; svc_dropbear) kepala "DROPBEAR PORT";;
      svc_torrent) kepala "ANTI-TORRENT";; motd_toggle) kepala "LOGIN DASHBOARD";; nama_menu) kepala "BUSINESS NAME";;
    esac
    ( "$act" )
    load_conf
    echo; pause
  done
}

# =====================================================================
#  BACKUP & RESTORE
# =====================================================================
backup_make() {   # backup_make <passphrase|""> [prefix]  -> hasil: $BK_FILE
  local pw=${1:-} prefix=${2:-tunnel-backup} ts t out u
  ts=$(date +%Y%m%d-%H%M%S)
  mkdir -p "$BACKUP_DIR"; chmod 700 "$BACKUP_DIR"
  t=$(mktemp -d)
  [[ -f $CONF ]]    && cp "$CONF" "$t/tunnel.conf"
  [[ -f $SSHDB ]]   && cp "$SSHDB" "$t/ssh.db"
  [[ -f $XDB ]]     && cp "$XDB" "$t/xray.db"
  [[ -f $TRAFFIC ]] && cp "$TRAFFIC" "$t/traffic.db"
  [[ -f $TRIALDB ]] && cp "$TRIALDB" "$t/trial.db"
  [[ -f $USAGE ]]   && cp "$USAGE" "$t/usage.db"
  [[ -f $RESETDB ]] && cp "$RESETDB" "$t/reset.db"
  [[ -f $IPDB ]]    && cp "$IPDB" "$t/iplimit.db"
  : > "$t/ssh-shadow.txt"
  while IFS='|' read -r u _; do
    [[ -n $u ]] && getent shadow "$u" | awk -F: '{print $1":"$2}' >> "$t/ssh-shadow.txt"
  done < "$SSHDB"
  printf 'versi=%s\ndomain=%s\ntanggal=%s\nserver=%s\nakun_ssh=%s\nakun_xray=%s\n' \
    "$VERSION" "${DOMAIN:--}" "$(date '+%F %T')" "$(hostname)" \
    "$(grep -c . "$SSHDB" 2>/dev/null)" "$(grep -c . "$XDB" 2>/dev/null)" > "$t/backup-info.txt"
  out=$BACKUP_DIR/$prefix-$ts.tar.gz
  if ! tar -czf "$out" -C "$t" .; then rm -rf "$t"; return 1; fi
  rm -rf "$t"
  if [[ -n $pw ]]; then
    if printf '%s' "$pw" | openssl enc -aes-256-cbc -pbkdf2 -salt -in "$out" -out "$out.enc" -pass stdin 2>/dev/null; then
      rm -f "$out"; out=$out.enc
    else
      rm -f "$out" "$out.enc"; return 1
    fi
  fi
  chmod 600 "$out"; BK_FILE=$out
  if [[ $prefix == tunnel-backup ]]; then      # simpan 10 backup terbaru
    ls -1t "$BACKUP_DIR"/tunnel-backup-* 2>/dev/null | tail -n +11 | xargs -r rm -f
  elif [[ $prefix == auto-backup ]]; then
    ls -1t "$BACKUP_DIR"/auto-backup-* 2>/dev/null | tail -n +$((AUTOBACKUP_KEEP + 1)) | xargs -r rm -f
  elif [[ $prefix == pre-upgrade ]]; then     # simpan 5 cadangan upgrade terbaru
    ls -1t "$BACKUP_DIR"/pre-upgrade-* 2>/dev/null | tail -n +6 | xargs -r rm -f
  fi
  return 0
}

backup_create() {
  local p1 p2="" a sz
  echo "Backup berisi hash password SSH, UUID Xray, dan token Telegram."
  echo "Disarankan memakai passphrase (enkripsi AES-256). Kosongkan = tanpa enkripsi."
  read -rsp "Passphrase: " p1; echo
  if [[ -n $p1 ]]; then
    read -rsp "Ulangi passphrase: " p2; echo
    [[ $p1 == "$p2" ]] || { err "Passphrase tidak sama."; return; }
  fi
  kunci
  backup_make "$p1" tunnel-backup || { err "Backup gagal."; return; }
  buka
  sz=$(du -h "$BK_FILE" | cut -f1)
  msg "Backup dibuat: $BK_FILE ($sz)"
  echo " Unduh ke HP/PC:  scp root@${DOMAIN:-IP_VPS}:$BK_FILE ."
  [[ -z $p1 ]] && warn "Tanpa enkripsi. Simpan di tempat aman dan jangan dibagikan."
  if [[ -n ${TG_TOKEN:-} && -n $p1 ]]; then
    read -rp "Kirim ke Telegram? [y/N]: " a
    if [[ $a == [yY] ]]; then
      if tg_send_file "$BK_FILE" "Backup Tunnel Manager $(date +%F)"; then msg "Terkirim."; else err "Gagal mengirim."; fi
    fi
  elif [[ -n ${TG_TOKEN:-} ]]; then
    echo " (Kirim ke Telegram hanya tersedia untuk backup terenkripsi.)"
  fi
  evt "Backup dibuat: ${BK_FILE##*/}"
}

_backup_list() {
  [[ -d $BACKUP_DIR ]] && [[ -n $(ls -A "$BACKUP_DIR" 2>/dev/null) ]] || { echo "Belum ada backup."; return; }
  echo " Folder: $BACKUP_DIR"
  sekat
  local f i=0
  while IFS= read -r f; do i=$(( i + 1 )); baris_backup "$i" "$BACKUP_DIR/$f"; done < <(ls -1t "$BACKUP_DIR")
}
baris_backup() {   # baris_backup <nomor> <file>  -> jenis, waktu, ukuran; nama file di bawahnya
  local f=$2 n=${2##*/} jenis=Manual
  case $n in auto-backup-*) jenis=Auto;; pre-uninstall-*) jenis=Uninstall;; pre-upgrade-*) jenis=Upgrade;; pre-restore-*) jenis=Restore;; esac
  printf '%4s %-9s %s %6s\n' "($1)" "$jenis" "$(date -r "$f" '+%F %H:%M')" "$(du -h --apparent-size "$f" | cut -f1)"
  if (( ${#n} + 5 > $(ui_w) + 2 )) && [[ $n =~ ^(.+-)([0-9]{8}-.+)$ ]]; then
    printf '     %s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
  else printf '     %s\n' "$n"; fi
}
backup_list() { _backup_list "$@" | bingkai "${JUDUL:-BACKUP LIST}"; }

_conf_val() {   # _conf_val <file> <kunci>  -> nilai (hanya karakter aman, tanpa eksekusi)
  local v; v=$(awk -v k="$2" -F= '$1==k{print substr($0,index($0,"=")+1); exit}' "$1" 2>/dev/null)
  [[ $v =~ ^[A-Za-z0-9:_.@/-]*$ ]] && printf '%s' "$v"
}

_restore_apply() {   # _restore_apply <folder-hasil-ekstrak>
  local x=$1 u exp lim st hash r tg tgc mo old_dom n_ssh=0 n_x=0 skipped=0
  local -a rows=()
  if backup_make "" pre-restore; then msg "Cadangan kondisi sekarang: $BK_FILE"; fi

  # 1. hapus akun SSH tunnel lama yang tidak ada di backup
  while IFS='|' read -r u _; do
    [[ -z $u ]] && continue
    db_has "$x/ssh.db" 1 "$u" || ssh_del_core "$u"
  done < <(cat "$SSHDB")

  # 2. buat / perbarui akun SSH dari backup (password dipulihkan dari hash)
  while IFS='|' read -r u exp lim st; do
    [[ -z $u ]] && continue
    hash=$(awk -F: -v u="$u" '$1==u{print $2; exit}' "$x/ssh-shadow.txt" 2>/dev/null)
    if [[ -z $hash ]]; then warn "$u: hash password tidak ada di backup, dilewati."; skipped=$((skipped + 1)); continue; fi
    if id "$u" &>/dev/null; then
      if ! db_has "$SSHDB" 1 "$u"; then
        warn "$u: sudah ada di sistem dan bukan akun tunnel, dilewati."; skipped=$((skipped + 1)); continue
      fi
      chage -E "$exp" "$u"
    elif ! useradd -M -s /usr/sbin/nologin -e "$exp" "$u"; then
      warn "$u: gagal dibuat, dilewati."; skipped=$((skipped + 1)); continue
    fi
    usermod -p "$hash" "$u"
    rows+=("$u|$exp|$lim|$st"); n_ssh=$((n_ssh + 1))
  done < "$x/ssh.db"
  : > "$SSHDB"; for r in "${rows[@]}"; do echo "$r" >> "$SSHDB"; done

  # 3. Xray: database + daftar klien di config
  cat "$x/xray.db" > "$XDB"
  xray_sync || warn "Sinkronisasi Xray gagal; coba menu Settings > Sync Xray."
  n_x=$(grep -c . "$XDB")

  # 4. riwayat trafik & pengaturan (Telegram, dasbor login); domain TIDAK ditimpa
  [[ -f $x/traffic.db ]] && cat "$x/traffic.db" > "$TRAFFIC"
  [[ -f $x/trial.db ]]   && cat "$x/trial.db" > "$TRIALDB"
  [[ -f $x/usage.db ]]   && cat "$x/usage.db" > "$USAGE"
  rm -f "$RESETDB" "$IPDB"
  [[ -f $x/reset.db ]]   && cp "$x/reset.db" "$RESETDB"
  [[ -f $x/iplimit.db ]] && cp "$x/iplimit.db" "$IPDB"
  if [[ -f $x/tunnel.conf ]]; then
    tg=$(_conf_val "$x/tunnel.conf" TG_TOKEN); tgc=$(_conf_val "$x/tunnel.conf" TG_CHAT)
    mo=$(_conf_val "$x/tunnel.conf" MOTD);     old_dom=$(_conf_val "$x/tunnel.conf" DOMAIN)
    if [[ -n $tg && -n $tgc ]]; then conf_set TG_TOKEN "$tg"; conf_set TG_CHAT "$tgc"; TG_TOKEN=$tg; TG_CHAT=$tgc; fi
    if [[ $mo == on || $mo == off ]]; then conf_set MOTD "$mo"; MOTD=$mo; fi
    local nm; nm=$(sed -n 's/^BRAND=//p' "$x/tunnel.conf" | head -n 1); nm=${nm//\\/}
    if nama_valid "$nm"; then conf_set BRAND "$nm"; BRAND=$nm; fi
    motd_apply
  fi

  evt "Restore selesai: $n_ssh akun SSH, $n_x akun Xray (dilewati: $skipped)"
  msg "Restore selesai: $n_ssh akun SSH, $n_x akun Xray, $skipped dilewati."
  if [[ -n $old_dom && $old_dom != "$DOMAIN" ]]; then
    warn "Domain backup ($old_dom) berbeda dengan domain sekarang ($DOMAIN)."
    warn "UUID/password tetap sama, tetapi link Xray harus dibagikan ulang."
  fi
  return 0
}

backup_restore() {
  command -v xray >/dev/null && [[ -f $XCFG ]] || { err "Xray belum terpasang. Pasang dulu: bash tunnel.sh install, lalu restore."; return; }
  local -a files; local i f t tgz pw a
  mapfile -t files < <(ls -1t "$BACKUP_DIR"/*.tar.gz "$BACKUP_DIR"/*.tar.gz.enc 2>/dev/null)
  kepala "${JUDUL:-RESTORE BACKUP}"
  if (( ${#files[@]} > 0 )); then
    {
    echo " Folder: $BACKUP_DIR"
    sekat
    for i in "${!files[@]}"; do baris_backup "$((i + 1))" "${files[$i]}"; done
    } | bingkai
  fi
  echo "(Backup dari VPS lain: unggah dulu ke VPS ini, lalu isi path lengkapnya.)"
  read -rp "Nomor backup atau path file (Enter = batal): " i; [[ -n $i ]] || { batal; return; }
  if [[ $i =~ ^[0-9]+$ ]] && (( i >= 1 && i <= ${#files[@]} )); then f=${files[$((i - 1))]}; else f=$i; fi
  [[ -f $f ]] || { err "File tidak ditemukan."; return; }
  t=$(mktemp -d); mkdir "$t/x"; tgz=$f
  if [[ $f == *.enc ]]; then
    read -rsp "Passphrase: " pw; echo
    tgz=$t/b.tar.gz
    printf '%s' "$pw" | openssl enc -d -aes-256-cbc -pbkdf2 -in "$f" -out "$tgz" -pass stdin 2>/dev/null \
      || { err "Passphrase salah atau file rusak."; rm -rf "$t"; return; }
  fi
  if ! tar -xzf "$tgz" -C "$t/x" 2>/dev/null || [[ ! -f $t/x/ssh.db || ! -f $t/x/xray.db ]]; then
    err "Berkas backup tidak valid."; rm -rf "$t"; return
  fi
  echo "------------------------------------------"
  cat "$t/x/backup-info.txt" 2>/dev/null
  echo "------------------------------------------"
  warn "Restore MENGGANTI semua akun SSH/Xray yang ada sekarang."
  read -rp "Ketik YA untuk melanjutkan: " a
  if [[ $a == YA ]]; then kunci; _restore_apply "$t/x"; else warn "Dibatalkan."; fi
  rm -rf "$t"
}

autobackup_run() {
  local pw=""
  [[ -r $BACKUP_PASS ]] && IFS= read -r pw < "$BACKUP_PASS"
  if [[ -z $pw ]]; then evt "Backup otomatis GAGAL: passphrase belum diatur."; return 1; fi
  if ! backup_make "$pw" auto-backup; then evt "Backup otomatis GAGAL membuat berkas."; return 1; fi
  log "Backup otomatis: ${BK_FILE##*/}"
  [[ -n ${TG_TOKEN:-} && -n ${TG_CHAT:-} ]] || return 0
  if ! tg_send_file "$BK_FILE" "Backup otomatis ${DOMAIN:-$(hostname)} $(date +%F)"; then
    evt "Backup otomatis tersimpan di VPS, tetapi gagal dikirim ke Telegram."; return 1
  fi
}
autobackup_job() {
  exec 9>"$LOCK"; flock -w 300 9 || exit 1
  load_conf
  autobackup_run
}
autobackup_off() {
  conf_set AUTOBACKUP off; AUTOBACKUP=off; rm -f "$BACKUP_PASS"; write_cron
}
backup_auto() {
  local h p1 p2 a
  echo "Auto Backup: ${AUTOBACKUP:-off}"
  if [[ ${AUTOBACKUP:-off} == on ]]; then
    read -rp "Matikan? [y/N]: " a
    if [[ $a == [yY] ]]; then kunci; autobackup_off; msg "Backup otomatis dimatikan."; return; fi
    read -rp "Ubah jam/passphrase? [y/N]: " a; [[ $a == [yY] ]] || return
  fi
  read -rp "Jam backup harian, waktu server (0-23) [3]: " h; h=${h:-3}
  [[ $h =~ ^([0-9]|1[0-9]|2[0-3])$ ]] || { err "Jam tidak valid."; return 1; }
  echo "Passphrase disimpan di VPS (hanya bisa dibaca root). Catat juga di luar VPS:"
  echo "tanpa passphrase, backup tidak bisa dibuka."
  read -rsp "Passphrase (min. 8 karakter): " p1; echo
  (( ${#p1} >= 8 )) || { err "Passphrase terlalu pendek."; return 1; }
  read -rsp "Ulangi passphrase: " p2; echo
  [[ $p1 == "$p2" ]] || { err "Passphrase tidak sama."; return 1; }
  kunci
  ( umask 077; printf '%s\n' "$p1" > "$BACKUP_PASS" ); chmod 600 "$BACKUP_PASS"
  conf_set AUTOBACKUP on; conf_set AUTOBACKUP_HOUR "$h"; AUTOBACKUP=on; write_cron
  buka
  msg "Aktif: tiap hari sekitar pukul $h:17, simpan $AUTOBACKUP_KEEP berkas terbaru."
  [[ -n ${TG_TOKEN:-} ]] || warn "Telegram belum diatur: backup hanya tersimpan di VPS ini."
  read -rp "Coba backup sekarang? [Y/n]: " a
  if [[ $a != [nN] ]]; then kunci; autobackup_run && msg "Berhasil: ${BK_FILE##*/}"; fi
}

# =====================================================================
#  UNINSTALL
# =====================================================================
uninstall_all() {
  local yes=0 cert="" a p1="" p2="" u p
  case ${1:-} in
    "") ;;
    -y|--yes) yes=1;;
    *) err "Opsi tidak dikenal: $1"; return 1;;
  esac
  echo "Yang akan dilepas:"
  echo " - SEMUA akun SSH tunnel dan akun Xray"
  echo " - cron, dasbor login, konfigurasi Nginx/SSH/fail2ban buatan script, aturan ufw 80/443/Dropbear"
  echo " - layanan Xray & Dropbear dihentikan; folder $BASE dan perintah tunnel dihapus"
  echo "Yang dipertahankan: paket terpasang, Nginx, OpenSSH, fail2ban, dan folder $BACKUP_DIR."
  if (( ! yes )); then
    read -rp "Ketik HAPUS untuk melanjutkan: " a || return 1
    [[ $a == HAPUS ]] || { warn "Dibatalkan."; return 1; }
    read -rp "Simpan backup dulu? [Y/n]: " a
  else a=y; fi
  if [[ $a != [nN] ]]; then
    if (( ! yes )); then
      read -rsp "Passphrase backup (kosong = tanpa enkripsi): " p1; echo
      if [[ -n $p1 ]]; then
        read -rsp "Ulangi passphrase: " p2; echo
        [[ $p1 == "$p2" ]] || { err "Passphrase tidak sama. Uninstall dibatalkan."; return 1; }
      fi
    fi
  fi
  if (( ! yes )) && [[ -n ${DOMAIN:-} ]]; then read -rp "Hapus juga sertifikat TLS $DOMAIN? [y/N]: " cert; fi
  kunci
  if [[ $a != [nN] ]]; then
    backup_make "$p1" pre-uninstall || { err "Backup gagal. Uninstall dibatalkan."; return 1; }
    msg "Backup: $BK_FILE"
  fi

  rm -f "$CRON_FILE" "$MOTD_FILE"
  while IFS='|' read -r u _; do
    [[ -n $u ]] && ssh_del_core "$u"
  done < <(cat "$SSHDB" 2>/dev/null)

  systemctl disable --now tunnel-bot >/dev/null 2>&1; rm -f "$BOT_UNIT"
  systemctl disable --now sshws 2>/dev/null
  rm -f "$SSHWS_UNIT" "$SSHWS_BIN"; systemctl daemon-reload 2>/dev/null
  systemctl disable --now xray dropbear 2>/dev/null || warn "Xray/Dropbear gagal dihentikan, cek manual."
  rm -f "$XCFG" "$XCFG.bak" "$XRAY_LOGROTATE" "$DROPBEAR_DEFAULT"

  rm -f "$NGINX_CONF" "$NGINX_CONF.bak" "$CERT_HOOK"
  [[ -f $NGINX_DEFAULT && ! -e $NGINX_DEFAULT_LINK ]] && ln -s "$NGINX_DEFAULT" "$NGINX_DEFAULT_LINK"
  if nginx -t >/dev/null 2>&1; then systemctl reload nginx 2>/dev/null; else warn "Cek konfigurasi Nginx: nginx -t"; fi

  rm -f "$F2B_JAIL" "$F2B_FILTER"
  systemctl reload fail2ban 2>/dev/null

  # Menghapus drop-in SSH bisa mematikan login password; jangan sampai admin terkunci.
  if [[ -s $ROOT_KEYS ]]; then
    rm -f "$SSHD_DROPIN"
    sshd -t 2>/dev/null && { systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null; }
  elif [[ -f $SSHD_DROPIN ]]; then
    warn "$SSHD_DROPIN dipertahankan: root belum punya SSH key, menghapusnya bisa mengunci Anda."
  fi

  if ufw_active; then
    for p in 80 443 "${DB_PORTS[@]}"; do ufw delete allow "$p"/tcp >/dev/null; done
  fi

  [[ $cert == [yY] ]] && certbot delete --cert-name "$DOMAIN" -n >/dev/null 2>&1

  tg_send "[${DOMAIN:-$(hostname)}] Tunnel Manager di-uninstall."
  rm -rf "$BASE"; rm -f "$LOG" "$BIN"
  msg "Uninstall selesai. Backup (bila dibuat) ada di $BACKUP_DIR."
}

backup_menu() {
  local c act
  while true; do
    clear
    {
    echo " Last Backup: $(backup_teks "$(backup_umur)")"
    sekat
    opsi 1 "Create Backup"
    opsi 2 "List Backups"
    opsi 3 "Restore"
    opsi 4 "Auto Backup (${AUTOBACKUP:-off})"
    sekat
    kembali
    } | bingkai "BACKUP & RESTORE"
    read -rp "$PILIH" c || return
    act=""
    case $c in 1) act=create;; 2) act=list;; 3) act=restore;; 4) act=auto;; 0) return;; x|X) exit 0;; esac
    [[ -z $act ]] && continue
    clear
    local j=""
    case $act in create) kepala "CREATE BACKUP";; auto) kepala "AUTO BACKUP";; restore) j="RESTORE BACKUP";; esac
    ( JUDUL=$j; "backup_$act" )
    load_conf
    echo; pause
  done
}

submenu() {   # prefix judul label-menu-8 [label-menu-c]
  local p=$1 t=$2 l8=$3 lc=${4:-} c act
  while true; do
    clear
    {
    sekat "ACCOUNT"
    opsi 1 "Create Account"      5 "Delete Account"
    opsi 2 "List Account"    6 "Info Account"
    opsi 3 "Online Users" 7 "Trial Account"
    local k=8   # nomor awal bagian keamanan; di Xray, 8 dipakai Trafik akun
    if [[ -n $lc ]]; then k=9; opsi 4 "Renew Account" 8 "$lc"; else opsi 4 "Renew Account"; fi
    sekat "SECURITY & SETTINGS"
    opsi $k        "Lock Account" $(( k + 2 )) "$l8"
    opsi $(( k + 1 )) "Unlock Account" $(( k + 3 )) "Reset Credential"
    sekat
    kembali
    } | bingkai "$t"
    read -rp "$PILIH" c || return; c=${c,,}
    act=""
    if [[ -n $lc ]]; then
      case $c in 8|c) c=top;; 9) c=8;; 10) c=9;; 11) c=10;; 12) c=11;; esac
    fi
    case $c in
      1) act=add;; 2) act=list;; 3) act=check;; 4) act=renew;;
      5) act=del;; 6) act=view;; 7|b) act=trial;; 8) act=lock;; 9) act=unlock;;
      10) act=extra;; 11|a) act=reset;; top) act=top;; 0) return;; x|X) exit 0;;
    esac
    [[ -z $act ]] && continue
    local j=""   # judul halaman untuk aksi yang diawali daftar akun
    case $act in
      renew) j="RENEW ACCOUNT";; del) j="DELETE ACCOUNT";; view) j="INFO ACCOUNT";;
      lock) j="LOCK ACCOUNT";; unlock) j="UNLOCK ACCOUNT";; reset) j="RESET CREDENTIAL";;
      extra) j=${l8^^};;
    esac
    clear   # tiap pilihan tampil di halaman sendiri
    local rc=0; ( JUDUL=$j; "${p}_$act" ) || rc=$?
    (( rc == 4 )) && exit 0   # x di layar pilih protokol
    (( rc == 3 )) || { echo; pause; }
  done
}

main_menu() {
  local c
  while true; do
    clear
    dashboard menu
    echo
    read -rp "$PILIH" c || exit 0
    case $c in
      1) submenu ssh  "SSH ACCOUNT"  "Login Limit" "";;
      2) submenu xray "XRAY ACCOUNT" "Set Quota" "Traffic";;
      3) telegram_menu;;
      4) backup_menu;;
      5) log_menu;;
      6) settings_menu;;
      7) reboot_server; echo; pause;;
      0|x|X) exit 0;;
    esac
  done
}

main() {
  case "${1:-menu}" in
    install) shift; install_all "$@";;
    upgrade) upgrade_all;;
    cron)    need_root; cron_job;;
    tenggang) need_root; load_conf
             if [[ ${2:-} =~ ^([0-9]|[12][0-9]|30)$ ]]; then conf_set TENGGANG "$2"; echo "Masa tenggang: $2 hari"
             else echo "Masa tenggang sekarang: $TENGGANG hari. Ubah: $0 tenggang 0-30"; fi;;
    watchdog) need_root
             case "${2:-}" in
               "") watchdog_job;;
               on|off) load_conf; watchdog_set "$2";;
               *) echo "Pemakaian: $0 watchdog [on|off]"; exit 1;;
             esac;;
    autobackup) need_root; autobackup_job;;
    report)  need_root; load_conf; report_send;;
    bot)     need_root; load_conf
             case "${2:-}" in
               run) bot_run;;
               on|off) bot_set "$2";;
               *) echo "Pemakaian: $0 bot {on|off}"; exit 1;;
             esac;;
    uninstall) need_root; load_conf
             [[ -f $CONF ]] || { err "Tunnel Manager belum terpasang."; exit 1; }
             uninstall_all "${2:-}";;
    info)    need_root; load_conf; dashboard;;
    nama)    need_root; load_conf; nama_set "${2:-}";;
    fix)     need_root; load_conf; svc_fix;;
    motd)    need_root; load_conf
             case "${2:-}" in
               on|off) motd_set "$2";;
               *) echo "Pemakaian: $0 motd {on|off}"; exit 1;;
             esac;;
    menu)    need_root; load_conf
             [[ -f $CONF ]] || { err "Belum terpasang. Jalankan: bash $0 install"; exit 1; }
             main_menu;;
    *)       echo "Pemakaian: $0 {install [DOMAIN [EMAIL]] [--yes]|upgrade|menu|info|nama [NAMA]|fix|motd|cron|watchdog|autobackup|report|bot|uninstall}"; exit 1;;
  esac
}

[[ ${BASH_SOURCE[0]} == "$0" ]] && main "$@"
