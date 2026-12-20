#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =====================================================================
#  TUNNEL MANAGER v2  -  manajemen akun SSH & Xray
#  OS     : Debian 11/12, Ubuntu 20.04/22.04/24.04
#
#  Layanan:
#    - OpenSSH (port sshd) + Dropbear (109, 143)
#    - SSH over WebSocket  : wss://DOMAIN:443/ssh-ws
#    - Xray VLESS/VMess/Trojan over WebSocket+TLS (443, via Nginx)
#
#  Pakai:
#    bash tunnel.sh install   pasang semua layanan (sekali saja)
#    bash tunnel.sh upgrade   naikkan instalasi v1 ke v2 (akun tetap aman)
#    tunnel                   buka menu
#    tunnel info              tampilkan dasbor ringkasan saja
#    tunnel cron              dipanggil otomatis tiap 5 menit
# =====================================================================
set -u

VERSION=2.2
BASE=/etc/tunnel
CONF=$BASE/tunnel.conf
SSHDB=$BASE/ssh.db          # user|exp|limit|status
XDB=$BASE/xray.db           # proto|user|secret|exp|status|quota_bytes|used_bytes
XCFG=/usr/local/etc/xray/config.json
XLOG=/var/log/xray/access.log
NGINX_CONF=/etc/nginx/conf.d/tunnel.conf
BIN=/usr/local/bin/tunnel
LOG=/var/log/tunnel.log
DEFAULT_LIMIT=2             # batas login SSH bersamaan (0 = tanpa batas)
ACTIVE_WINDOW=5             # menit, jendela "aktif" untuk cek login Xray
API_PORT=10085              # Xray stats API (hanya 127.0.0.1)
SSHWS_PORT=10004            # inbound SSH-WS (hanya 127.0.0.1)
DB_PORTS=(109 143)          # port Dropbear

R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; C=$'\e[36m'; N=$'\e[0m'

msg()  { echo -e "${G}[+]${N} $*"; }
warn() { echo -e "${Y}[!]${N} $*"; }
err()  { echo -e "${R}[x]${N} $*" >&2; }
log()  { echo "$(date '+%F %T') $*" >> "$LOG"; }
pause(){ read -rp "Tekan Enter untuk kembali..." _; }
today(){ date +%F; }
need_root() { [[ $EUID -eq 0 ]] || { err "Jalankan sebagai root."; exit 1; }; }

load_conf() {
  DOMAIN=""; EMAIL=""; TG_TOKEN=""; TG_CHAT=""
  # shellcheck disable=SC1090
  [[ -f $CONF ]] && source "$CONF"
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
    | curl -s -m 8 -o /dev/null -K - -d "chat_id=$TG_CHAT" --data-urlencode "text=$1" || true
}
tg_once() {    # tg_once <kunci> <detik> <pesan>   -> kirim maksimal sekali per TTL
  local f=$BASE/.tgonce now last; now=$(date +%s); touch "$f"
  last=$(awk -v k="$1" '$1==k{print $2}' "$f")
  if [[ -n $last ]] && (( now - last < $2 )); then return 0; fi
  { grep -v "^$1 " "$f"; echo "$1 $now"; } > "$f.tmp"; cat "$f.tmp" > "$f"; rm -f "$f.tmp"
  tg_send "[${DOMAIN:-$(hostname)}] $3"
}
evt() { log "$*"; tg_send "[${DOMAIN:-$(hostname)}] $*"; }   # catat + kirim ke Telegram

tg_setup() {
  local c t id
  echo "Status: $([[ -n ${TG_TOKEN:-} ]] && echo aktif || echo nonaktif)"
  echo " 1) Atur token bot & chat ID"
  echo " 2) Kirim pesan tes"
  echo " 3) Nonaktifkan notifikasi"
  echo " (Buat bot via @BotFather; chat ID bisa dilihat lewat @userinfobot."
  echo "  Kirim satu pesan ke bot Anda dulu agar bot boleh membalas.)"
  read -rp "Pilih: " c
  case $c in
    1) read -rp "Token bot: " t; read -rp "Chat ID: " id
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
          if (( q == 0 )); then echo "$(hb "$u") / tanpa batas"; else echo "$(hb "$u") / $(hb "$q")"; fi; }

ask_user() {
  read -rp "Username (3-16 karakter: a-z 0-9 _ -): " U
  [[ $U =~ ^[a-z][a-z0-9_-]{2,15}$ ]] || { err "Username tidak valid."; return 1; }
}
ask_days() {
  read -rp "Masa aktif (hari): " D
  [[ $D =~ ^[0-9]+$ && $D -ge 1 && $D -le 3650 ]] || { err "Jumlah hari tidak valid."; return 1; }
}
choose() {   # choose <file> <kolom-username> <fungsi-list>
  [[ -s $1 ]] || { warn "Belum ada akun."; return 1; }
  "$3"; echo
  read -rp "Nomor / username: " U || return 1
  if [[ $U =~ ^[0-9]+$ ]]; then
    U=$(awk -F'|' -v kc="$2" -v n="$U" 'NF{i++; if(i==n){print $kc; exit}}' "$1")
    [[ -n $U ]] || { err "Nomor tidak ada."; return 1; }
  fi
  db_has "$1" "$2" "$U" || { err "Akun tidak ditemukan."; return 1; }
}
new_exp() {   # new_exp <exp_lama> <hari>
  local base; base=$(today)
  [[ $1 > $base ]] && base=$1
  date -d "$base +$2 days" +%F
}

# =====================================================================
#  SSH  (OpenSSH + Dropbear + SSH-WS)
# =====================================================================
ssh_port()     { sshd -T 2>/dev/null | awk '/^port /{print $2; exit}'; }
ssh_kill()     { pkill -KILL -u "$1" 2>/dev/null; return 0; }
ssh_sessions() { pgrep -u "$1" -f 'sshd(-session)?:|dropbear' 2>/dev/null; }

ssh_info() {  # user pass exp limit
  local host=${DOMAIN:-$(curl -s4 ifconfig.me)}
  echo "------------------------------------------"
  echo " Host         : $host"
  echo " Port OpenSSH : $(ssh_port)"
  echo " Port Dropbear: ${DB_PORTS[*]}"
  echo " SSH WS (TLS) : $host:443  path /ssh-ws"
  echo " Username     : $1"
  [[ -n $2 ]] && echo " Password     : $2"
  echo " Kadaluarsa   : $3"
  echo " Maks login   : $4"
  echo "------------------------------------------"
}

ssh_add() {
  ask_user || return; local u=$U
  if id "$u" &>/dev/null || db_has "$SSHDB" 1 "$u"; then err "User sudah ada."; return; fi
  local p lim exp
  read -rp "Password (kosong = acak): " p
  [[ -z $p ]] && p=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 10)
  ask_days || return
  read -rp "Batas login bersamaan [$DEFAULT_LIMIT]: " lim
  lim=${lim:-$DEFAULT_LIMIT}; [[ $lim =~ ^[0-9]+$ ]] || lim=$DEFAULT_LIMIT
  exp=$(date -d "+$D days" +%F)
  useradd -M -s /usr/sbin/nologin -G "${TUNNEL_GROUP:-tunnel}" -e "$exp" "$u" || { err "useradd gagal."; return; }
  echo "$u:$p" | chpasswd
  echo "$u|$exp|$lim|active" >> "$SSHDB"
  evt "Akun SSH dibuat: $u (exp $exp, limit $lim)"
  msg "Akun SSH dibuat:"; ssh_info "$u" "$p" "$exp" "$lim"
}

ssh_list() {
  printf "${C}%-3s %-16s %-10s %-3s %-6s${N}\n" NO USERNAME KADALUARSA LIM STATUS
  local u exp lim st n=0
  while IFS='|' read -r u exp lim st; do
    [[ -z $u ]] && continue
    n=$((n + 1))
    printf "%-3s %-16s %-10s %-3s %-6s\n" "$n" "$u" "$exp" "$lim" "$st"
  done < "$SSHDB"
}

ssh_check() {
  local found=0 u exp lim st pids n ips pid pp ip filter p
  filter="( sport = :$(ssh_port)"
  for p in "${DB_PORTS[@]}"; do filter+=" or sport = :$p"; done
  filter+=" )"
  printf "${C}%-16s %-9s %s${N}\n" USERNAME SESI/LIMIT IP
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
    printf "%-16s %-9s %s\n" "$u" "$n/$lim" "${ips:--}"
  done < "$SSHDB"
  [[ $found -eq 0 ]] && echo "Tidak ada user SSH yang sedang login."
  return 0
}

ssh_del_core() { ssh_kill "$1"; userdel -f "$1" 2>/dev/null; db_rm "$SSHDB" 1 "$1"; }
ssh_del() {
  choose "$SSHDB" 1 ssh_list || return
  read -rp "Hapus '$U'? [y/N]: " a; [[ $a == [yY] ]] || return
  ssh_del_core "$U"; evt "Akun SSH dihapus: $U"; msg "Akun $U dihapus."
}

ssh_lock() {
  choose "$SSHDB" 1 ssh_list || return
  usermod -L "$U"; ssh_kill "$U"; db_upd "$SSHDB" 1 "$U" 4 locked
  evt "Akun SSH dikunci: $U"; msg "Akun $U dikunci & sesi aktif diputus."
}
ssh_unlock() {
  choose "$SSHDB" 1 ssh_list || return
  [[ $(db_get "$SSHDB" 1 "$U" 2) > $(today) ]] || { err "Akun sudah kadaluarsa, gunakan menu perpanjang."; return; }
  usermod -U "$U"; db_upd "$SSHDB" 1 "$U" 4 active
  evt "Akun SSH dibuka: $U"; msg "Akun $U dibuka."
}

ssh_renew() {
  choose "$SSHDB" 1 ssh_list || return
  ask_days || return
  local exp; exp=$(new_exp "$(db_get "$SSHDB" 1 "$U" 2)" "$D")
  chage -E "$exp" "$U"; usermod -U "$U"
  db_upd "$SSHDB" 1 "$U" 2 "$exp"; db_upd "$SSHDB" 1 "$U" 4 active
  evt "Akun SSH diperpanjang: $U sampai $exp"; msg "Akun $U diperpanjang sampai $exp."
}

ssh_extra() {   # ubah batas login bersamaan
  choose "$SSHDB" 1 ssh_list || return
  local lim; read -rp "Batas login baru (0 = tanpa batas): " lim
  [[ $lim =~ ^[0-9]+$ ]] || { err "Harus angka."; return; }
  db_upd "$SSHDB" 1 "$U" 3 "$lim"; evt "Batas login SSH $U diubah: $lim"; msg "Selesai."
}

# =====================================================================
#  XRAY
# =====================================================================
xray_mutate() {   # argumen = argumen jq (filter di paling akhir)
  local tmp out; tmp=$(mktemp --suffix=.json)   # Xray menentukan format dari ekstensi
  if ! jq "$@" "$XCFG" > "$tmp"; then rm -f "$tmp"; err "jq gagal."; return 1; fi
  if ! out=$(xray run -test -config "$tmp" 2>&1); then
    rm -f "$tmp"; err "Konfigurasi baru tidak valid, perubahan dibatalkan."
    grep -v 'Warning' <<<"$out" | tail -n 3 >&2
    return 1
  fi
  xray_collect                     # simpan pemakaian sebelum restart (counter ada di memori)
  cp -a "$XCFG" "$XCFG.bak"; install -m 644 "$tmp" "$XCFG"; rm -f "$tmp"
  systemctl restart xray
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
         settings:{address:"127.0.0.1"}},
        {tag:"ssh-ws", listen:"127.0.0.1", port:$wp, protocol:"dokodemo-door",
         settings:{address:"127.0.0.1", port:$sp, network:"tcp"},
         streamSettings:{network:"ws", wsSettings:{path:"/ssh-ws"}}} ] )
| .routing.domainStrategy = (.routing.domainStrategy // "AsIs")
| .routing.rules = (
    [ {type:"field", inboundTag:["api"],    outboundTag:"api"},
      {type:"field", inboundTag:["ssh-ws"], outboundTag:"direct"} ]
    + ((.routing.rules // []) | map(select(.inboundTag == null))) )
EOF
}
xray_patch() {
  xray_mutate --argjson sp "$(ssh_port)" --argjson ap "$API_PORT" --argjson wp "$SSHWS_PORT" \
              "$(xray_patch_filter)"
}

# Ambil statistik trafik per-user dari Xray lalu akumulasikan ke database.
xray_collect() {
  systemctl is-active --quiet xray 2>/dev/null || return 0
  local out name val u cur
  out=$(xray api statsquery -s "127.0.0.1:$API_PORT" -pattern "user>>>" -reset 2>/dev/null) || return 0
  [[ -n $out ]] || return 0
  while IFS=$'\t' read -r name val; do
    [[ $name == "user>>>"* ]] || continue
    [[ $val =~ ^[0-9]+$ ]] || continue
    u=${name#user>>>}; u=${u%%>>>*}
    db_has "$XDB" 2 "$u" || continue
    cur=$(db_get "$XDB" 2 "$u" 7); cur=${cur:-0}
    db_upd "$XDB" 2 "$u" 7 $(( cur + val ))
  done < <(jq -r '.stat[]? | [.name, ((.value // 0)|tostring)] | @tsv' <<<"$out" 2>/dev/null)
  return 0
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
    vless)  echo "vless://$3@$d:443?encryption=none&security=tls&sni=$d&type=ws&host=$d&path=%2Fvless#$2";;
    trojan) echo "trojan://$3@$d:443?security=tls&sni=$d&type=ws&host=$d&path=%2Ftrojan#$2";;
    vmess)  j=$(jq -nc --arg ps "$2" --arg d "$d" --arg id "$3" \
              '{v:"2",ps:$ps,add:$d,port:"443",id:$id,aid:"0",scy:"auto",net:"ws",type:"none",host:$d,path:"/vmess",tls:"tls",sni:$d}')
            echo "vmess://$(base64 -w0 <<<"$j")";;
  esac
}

xray_show() {   # user
  local p s exp q used
  p=$(db_get "$XDB" 2 "$1" 1); s=$(db_get "$XDB" 2 "$1" 3); exp=$(db_get "$XDB" 2 "$1" 4)
  q=$(db_get "$XDB" 2 "$1" 6); used=$(db_get "$XDB" 2 "$1" 7)
  echo "------------------------------------------"
  echo " Protokol   : $p (WebSocket + TLS)"
  echo " Domain     : $DOMAIN"
  echo " Port       : 443"
  echo " Path       : /$p"
  echo " User       : $1"
  [[ $p == trojan ]] && echo " Password   : $s" || echo " UUID       : $s"
  echo " Kadaluarsa : $exp"
  echo " Kuota      : $(qtxt "$q" "$used")"
  echo "------------------------------------------"
  echo " Link:"; xray_link "$p" "$1" "$s"
  echo "------------------------------------------"
}

xray_add() {
  echo " 1) VLESS   2) VMess   3) Trojan"
  local pc p g q; read -rp "Protokol: " pc
  case $pc in 1) p=vless;; 2) p=vmess;; 3) p=trojan;; *) err "Pilihan salah."; return;; esac
  ask_user || return; local u=$U
  if db_has "$XDB" 2 "$u"; then err "User sudah ada."; return; fi
  ask_days || return
  read -rp "Kuota trafik GB (0 = tanpa batas) [0]: " g; g=${g:-0}
  [[ $g =~ ^[0-9]+(\.[0-9]+)?$ ]] || { err "Kuota tidak valid."; return; }
  q=$(gb2b "$g")
  local s exp; s=$(cat /proc/sys/kernel/random/uuid); exp=$(date -d "+$D days" +%F)
  xray_client_add "$p" "$u" "$s" || return
  echo "$p|$u|$s|$exp|active|$q|0" >> "$XDB"
  evt "Akun Xray dibuat: $u ($p, exp $exp, kuota ${g}GB)"
  msg "Akun Xray dibuat:"; xray_show "$u"
}

xray_list() {
  xray_collect
  printf "${C}%-3s %-16s %-6s %-6s${N}\n" NO USERNAME PROTO STATUS
  local p u s exp st q used n=0
  while IFS='|' read -r p u s exp st q used; do
    [[ -z $u ]] && continue
    n=$((n + 1))
    printf "%-3s %-16s %-6s %-6s\n" "$n" "$u" "$p" "$st"
    printf "    exp %s  %s\n" "$exp" "$(qtxt "$q" "$used")"
  done < "$XDB"
}

# Cek login Xray: koneksi & IP asli klien dalam ACTIVE_WINDOW menit terakhir.
# IP asli tersedia karena Nginx meneruskan X-Forwarded-For dan Xray membacanya.
xray_check() {
  [[ -f $XLOG ]] || { warn "Log Xray tidak ditemukan."; return; }
  local since found=0 local_only=0 p u s exp st q used n last ips
  since=$(date -d "-${ACTIVE_WINDOW} min" '+%Y/%m/%d %H:%M:%S')
  printf "${C}%-8s %-16s %-7s %-9s %s${N}\n" PROTO USERNAME KONEKSI AKTIF "IP KLIEN"
  while IFS='|' read -r p u s exp st q used; do
    [[ -z $u || $st != active ]] && continue
    read -r n last ips < <(awk -v s="$since" -v u="$u" '
      (($1" "$2) >= s) && $NF==u && $(NF-1)=="email:" {
        n++; l=$2; ip=""
        for(i=3;i<=NF;i++) if($i=="from"){ip=$(i+1); break}
        sub(/^(tcp|udp):/,"",ip); sub(/:[0-9]+$/,"",ip); gsub(/[][]/,"",ip)
        if(ip!="" && !(ip in seen)){seen[ip]=1; list=list (list?",":"") ip}
      }
      END{print n+0, (l==""?"-":l), (list==""?"-":list)}' "$XLOG")
    [[ ${n:-0} -gt 0 ]] || continue
    found=1; printf "%-8s %-16s %-7s %-9s %s\n" "$p" "$u" "$n" "$last" "$ips"
    [[ $ips == 127.0.0.1 ]] && local_only=1
  done < "$XDB"
  [[ $found -eq 0 ]] && echo "Tidak ada akun Xray aktif dalam $ACTIVE_WINDOW menit terakhir."
  [[ $local_only -eq 1 ]] && warn "IP 127.0.0.1 = versi Xray Anda tidak membaca X-Forwarded-For; perbarui Xray-core."
  return 0
}

xray_del_core() {
  local p st; p=$(db_get "$XDB" 2 "$1" 1); st=$(db_get "$XDB" 2 "$1" 5)
  [[ $st == active ]] && xray_client_del "$p" "$1"
  db_rm "$XDB" 2 "$1"
}
xray_del() {
  choose "$XDB" 2 xray_list || return
  read -rp "Hapus '$U'? [y/N]: " a; [[ $a == [yY] ]] || return
  xray_del_core "$U"; evt "Akun Xray dihapus: $U"; msg "Akun $U dihapus."
}

xray_lock() {
  choose "$XDB" 2 xray_list || return
  [[ $(db_get "$XDB" 2 "$U" 5) == active ]] || { warn "Akun sudah tidak aktif."; return; }
  xray_client_del "$(db_get "$XDB" 2 "$U" 1)" "$U" || return
  db_upd "$XDB" 2 "$U" 5 locked
  evt "Akun Xray dikunci: $U"; msg "Akun $U dikunci."
}
xray_unlock() {
  choose "$XDB" 2 xray_list || return
  local st q used
  st=$(db_get "$XDB" 2 "$U" 5); q=$(db_get "$XDB" 2 "$U" 6); used=$(db_get "$XDB" 2 "$U" 7)
  [[ $st == locked || $st == quota ]] || { warn "Akun tidak dalam keadaan terkunci."; return; }
  [[ $(db_get "$XDB" 2 "$U" 4) > $(today) ]] || { err "Sudah kadaluarsa, gunakan menu perpanjang."; return; }
  if (( ${q:-0} > 0 && ${used:-0} >= ${q:-0} )); then err "Kuota habis, atur kuota di menu 8."; return; fi
  xray_client_add "$(db_get "$XDB" 2 "$U" 1)" "$U" "$(db_get "$XDB" 2 "$U" 3)" || return
  db_upd "$XDB" 2 "$U" 5 active
  evt "Akun Xray dibuka: $U"; msg "Akun $U dibuka."
}

xray_renew() {
  choose "$XDB" 2 xray_list || return
  ask_days || return
  local p s st exp q used
  p=$(db_get "$XDB" 2 "$U" 1); s=$(db_get "$XDB" 2 "$U" 3); st=$(db_get "$XDB" 2 "$U" 5)
  q=$(db_get "$XDB" 2 "$U" 6); used=$(db_get "$XDB" 2 "$U" 7)
  exp=$(new_exp "$(db_get "$XDB" 2 "$U" 4)" "$D")
  db_upd "$XDB" 2 "$U" 4 "$exp"
  if (( ${q:-0} > 0 && ${used:-0} >= ${q:-0} )); then
    warn "Masa aktif diperpanjang, tetapi kuota habis. Atur kuota di menu 8 agar akun aktif."
  elif [[ $st != active ]]; then
    xray_client_add "$p" "$U" "$s" || return
    db_upd "$XDB" 2 "$U" 5 active
  fi
  evt "Akun Xray diperpanjang: $U sampai $exp"; msg "Akun $U diperpanjang sampai $exp."
}

xray_extra() {   # atur kuota
  choose "$XDB" 2 xray_list || return
  local c g q used st p s
  q=$(db_get "$XDB" 2 "$U" 6); used=$(db_get "$XDB" 2 "$U" 7); st=$(db_get "$XDB" 2 "$U" 5)
  q=${q:-0}; used=${used:-0}
  echo "Kuota saat ini: $(qtxt "$q" "$used")"
  echo " 1) Atur kuota baru   2) Tambah kuota   3) Reset pemakaian"
  read -rp "Pilih: " c
  case $c in
    1) read -rp "Kuota baru GB (0 = tanpa batas): " g
       [[ $g =~ ^[0-9]+(\.[0-9]+)?$ ]] || { err "Tidak valid."; return; }
       q=$(gb2b "$g");;
    2) read -rp "Tambah GB: " g
       [[ $g =~ ^[0-9]+(\.[0-9]+)?$ ]] || { err "Tidak valid."; return; }
       q=$(( q + $(gb2b "$g") ));;
    3) used=0;;
    *) return;;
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

# =====================================================================
#  CRON: akun kadaluarsa, kuota habis, batas login SSH, pengingat
# =====================================================================
cron_job() {
  exec 9>/var/lock/tunnel.lock; flock -n 9 || exit 0
  load_conf
  local t tm r u exp lim st p s n q used
  t=$(today); tm=$(date -d "+1 day" +%F)
  local -a rows

  mapfile -t rows < "$SSHDB"
  for r in "${rows[@]}"; do
    IFS='|' read -r u exp lim st <<<"$r"; [[ -z $u ]] && continue
    if [[ ! $exp > $t ]]; then
      ssh_del_core "$u"; evt "Akun SSH kadaluarsa & dihapus: $u (exp $exp)"; continue
    fi
    [[ $exp == "$tm" ]] && tg_once "soon:ssh:$u" 82800 "Akun SSH $u kadaluarsa besok ($exp)."
    if [[ $st == active && $lim =~ ^[0-9]+$ && $lim -gt 0 ]]; then
      n=$(ssh_sessions "$u" | wc -l)
      if (( n > lim )); then
        ssh_kill "$u"; log "limit ssh $u ($n>$lim) sesi diputus"
        tg_once "limit:$u" 3600 "Akun SSH $u melebihi batas login ($n > $lim); sesi diputus."
      fi
    fi
  done

  xray_collect
  mapfile -t rows < "$XDB"
  for r in "${rows[@]}"; do
    IFS='|' read -r p u s exp st _ _ <<<"$r"; [[ -z $u ]] && continue
    q=$(db_get "$XDB" 2 "$u" 6); used=$(db_get "$XDB" 2 "$u" 7); q=${q:-0}; used=${used:-0}
    if [[ ! $exp > $t ]]; then
      xray_del_core "$u"; evt "Akun Xray kadaluarsa & dihapus: $u (exp $exp)"; continue
    fi
    [[ $st == active ]] || continue
    if (( q > 0 && used >= q )); then
      xray_client_del "$p" "$u" && db_upd "$XDB" 2 "$u" 5 quota
      evt "Kuota Xray habis, akun dinonaktifkan: $u ($(qtxt "$q" "$used"))"
    elif [[ $exp == "$tm" ]]; then
      tg_once "soon:xray:$u" 82800 "Akun Xray $u kadaluarsa besok ($exp)."
    fi
  done
}

# =====================================================================
#  INSTALL / UPGRADE
# =====================================================================
nginx_locations() {
  local pp name port
  for pp in vless:10001 vmess:10002 trojan:10003 "ssh-ws:$SSHWS_PORT"; do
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

write_nginx() {   # write_nginx <80|full>
  cat > "$NGINX_CONF" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;
    location /.well-known/acme-challenge/ { root /var/www/certbot; }
    location / { return 301 https://\$host\$request_uri; }
}
EOF
  [[ $1 == full ]] || return 0
  cat >> "$NGINX_CONF" <<EOF

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name $DOMAIN;

    ssl_certificate     /etc/letsencrypt/live/$DOMAIN/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$DOMAIN/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;

    location / { return 404; }

$(nginx_locations)
}
EOF
}

setup_dropbear() {
  apt-get install -y dropbear || return 1
  cat > /etc/default/dropbear <<EOF
NO_START=0
DROPBEAR_PORT=${DB_PORTS[0]}
DROPBEAR_EXTRA_ARGS="-p ${DB_PORTS[1]} -w"
DROPBEAR_BANNER=""
EOF
  grep -qx '/usr/sbin/nologin' /etc/shells || echo '/usr/sbin/nologin' >> /etc/shells
  systemctl enable dropbear; systemctl restart dropbear
  mkdir -p /etc/fail2ban/jail.d
  cat > /etc/fail2ban/jail.d/tunnel-dropbear.local <<EOF
[dropbear]
enabled = true
port    = ${DB_PORTS[0]},${DB_PORTS[1]}
EOF
  systemctl restart fail2ban 2>/dev/null || true
}

secure_data() {   # batasi izin berkas data (berisi UUID/password)
  chmod 700 "$BASE"
  chmod 600 "$SSHDB" "$XDB" 2>/dev/null
  [[ -f $CONF ]] && chmod 600 "$CONF"
  return 0
}

TUNNEL_GROUP=tunnel   # hanya anggota grup ini yang boleh login SSH dengan password

setup_sshd_group() {
  getent group "$TUNNEL_GROUP" >/dev/null || groupadd "$TUNNEL_GROUP"
  mkdir -p /etc/ssh/sshd_config.d
  cat > /etc/ssh/sshd_config.d/99-tunnel.conf <<EOF
# Password login HANYA untuk akun tunnel; pengaturan global sshd tidak diubah.
Match Group $TUNNEL_GROUP
    PasswordAuthentication yes
    AllowTcpForwarding yes
EOF
  grep -qx '/usr/sbin/nologin' /etc/shells || echo '/usr/sbin/nologin' >> /etc/shells
  if sshd -t; then
    systemctl reload ssh 2>/dev/null || systemctl reload sshd
  else
    err "Konfigurasi sshd tidak valid, 99-tunnel.conf dihapus."
    rm -f /etc/ssh/sshd_config.d/99-tunnel.conf; return 1
  fi
  # akun v1 yang sudah ada ikut dimasukkan ke grup
  local u
  while IFS='|' read -r u _; do
    [[ -n $u ]] && id "$u" &>/dev/null && usermod -aG "$TUNNEL_GROUP" "$u"
  done < "$SSHDB"
  return 0
}

open_firewall() {
  if command -v ufw >/dev/null && ufw status | grep -q active; then
    ufw allow "$(ssh_port)"/tcp; ufw allow 80/tcp; ufw allow 443/tcp
    for p in "${DB_PORTS[@]}"; do ufw allow "$p"/tcp; done
  fi
}

finish_install() {
  install -m 755 "$(readlink -f "$0")" "$BIN"
  echo "*/5 * * * * root $BIN cron >/dev/null 2>&1" > /etc/cron.d/tunnel
  chmod 644 /etc/cron.d/tunnel
}

install_all() {
  need_root
  [[ -f /etc/debian_version ]] || { err "Hanya mendukung Debian/Ubuntu."; exit 1; }

  read -rp "Domain (A record harus mengarah ke IP VPS ini): " DOMAIN
  read -rp "Email (untuk Let's Encrypt): " EMAIL
  [[ -n $DOMAIN && -n $EMAIL ]] || { err "Domain dan email wajib diisi."; exit 1; }

  local myip dip
  myip=$(curl -s4 ifconfig.me || curl -s4 api.ipify.org)
  dip=$(getent ahostsv4 "$DOMAIN" | awk 'NR==1{print $1}')
  if [[ $myip != "$dip" ]]; then
    warn "DNS $DOMAIN -> '${dip:-tidak ada}' tapi IP VPS = '$myip'"
    read -rp "Lanjut juga? [y/N]: " a; [[ $a == [yY] ]] || exit 1
  fi

  msg "Memasang paket dasar..."
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y
  apt-get install -y curl jq nginx certbot cron fail2ban openssl ca-certificates util-linux logrotate

  mkdir -p "$BASE" /var/www/certbot; touch "$SSHDB" "$XDB" "$LOG"
  conf_set DOMAIN "$DOMAIN"; conf_set EMAIL "$EMAIL"
  secure_data

  msg "Memasang Xray-core..."
  bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install \
    || { err "Instalasi Xray gagal."; exit 1; }
  mkdir -p /var/log/xray; touch /var/log/xray/access.log /var/log/xray/error.log
  chown -R nobody: /var/log/xray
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

  msg "Menyiapkan Nginx & sertifikat TLS..."
  rm -f /etc/nginx/sites-enabled/default
  write_nginx 80
  nginx -t && systemctl enable --now nginx && systemctl reload nginx
  certbot certonly --webroot -w /var/www/certbot -d "$DOMAIN" -m "$EMAIL" \
          --agree-tos --no-eff-email -n || { err "Gagal mengambil sertifikat TLS."; exit 1; }
  mkdir -p /etc/letsencrypt/renewal-hooks/deploy
  printf '#!/bin/sh\nsystemctl reload nginx\n' > /etc/letsencrypt/renewal-hooks/deploy/nginx.sh
  chmod +x /etc/letsencrypt/renewal-hooks/deploy/nginx.sh

  msg "Mengatur OpenSSH & Dropbear..."
  setup_sshd_group || { err "Gagal mengatur OpenSSH."; exit 1; }
  systemctl enable --now fail2ban
  setup_dropbear || warn "Dropbear gagal dipasang (dilewati)."

  write_nginx full
  nginx -t || { err "Konfigurasi Nginx error."; exit 1; }
  systemctl reload nginx

  msg "Menulis konfigurasi Xray..."
  cat > "$XCFG" <<'EOF'
{
  "log": { "access": "/var/log/xray/access.log", "error": "/var/log/xray/error.log", "loglevel": "warning" },
  "inbounds": [
    { "tag": "vless-ws", "listen": "127.0.0.1", "port": 10001, "protocol": "vless",
      "settings": { "clients": [], "decryption": "none" },
      "streamSettings": { "network": "ws", "wsSettings": { "path": "/vless" } } },
    { "tag": "vmess-ws", "listen": "127.0.0.1", "port": 10002, "protocol": "vmess",
      "settings": { "clients": [] },
      "streamSettings": { "network": "ws", "wsSettings": { "path": "/vmess" } } },
    { "tag": "trojan-ws", "listen": "127.0.0.1", "port": 10003, "protocol": "trojan",
      "settings": { "clients": [] },
      "streamSettings": { "network": "ws", "wsSettings": { "path": "/trojan" } } }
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
  xray run -test -config "$XCFG" || { err "Konfigurasi Xray dasar tidak valid."; exit 1; }
  xray_patch || { err "Gagal menambahkan stats API / SSH-WS ke Xray."; exit 1; }
  systemctl enable xray

  open_firewall
  finish_install
  msg "Instalasi selesai. Jalankan perintah:  tunnel"
}

upgrade_all() {
  need_root; load_conf
  [[ -n $DOMAIN && -f $XCFG ]] || { err "Instalasi v1 tidak ditemukan. Jalankan: bash $0 install"; exit 1; }
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y; apt-get install -y curl jq util-linux
  touch "$SSHDB" "$XDB" "$LOG"; secure_data

  msg "Memperbarui Nginx (SSH-WS + X-Forwarded-For)..."
  cp -a "$NGINX_CONF" "$NGINX_CONF.bak"
  write_nginx full
  if ! nginx -t; then cp -a "$NGINX_CONF.bak" "$NGINX_CONF"; err "Nginx error, konfigurasi dikembalikan."; exit 1; fi
  systemctl reload nginx

  msg "Memperbarui Xray (stats API + SSH-WS)..."
  xray_patch || { err "Gagal memperbarui Xray (konfigurasi lama dipertahankan)."; exit 1; }

  msg "Membatasi login password SSH ke grup $TUNNEL_GROUP..."
  setup_sshd_group || warn "Pengaturan sshd dilewati."
  msg "Memasang Dropbear..."
  setup_dropbear || warn "Dropbear gagal dipasang (dilewati)."
  open_firewall
  finish_install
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
rule() { printf '%s' "$C"; printf '─%.0s' $(seq 1 "$1"); printf '%s\n' "$N"; }
banner() {   # banner <lebar> <judul> [subjudul]
  local b; b=$(printf '═%.0s' $(seq 1 "$1"))
  echo -e "${C}╔${b}╗${N}"
  echo -e "${C}║${Y}$(center "$2" "$1")${C}║${N}"
  [[ -n ${3:-} ]] && echo -e "${C}║${N}$(center "$3" "$1")${C}║${N}"
  echo -e "${C}╚${b}╝${N}"
}
mkbar() {   # mkbar <persen> <lebar>  -> bar berwarna (hijau <70, kuning <90, merah >=90)
  local p=${1:-0} w=${2:-10} f i col out=""
  (( p < 0 )) && p=0; (( p > 100 )) && p=100
  f=$(( (p * w + 50) / 100 ))
  if (( p >= 90 )); then col=$R; elif (( p >= 70 )); then col=$Y; else col=$G; fi
  out+=$col; for ((i=0; i<f; i++)); do out+="█"; done
  out+=$'\e[90m'; for ((i=f; i<w; i++)); do out+="░"; done; out+=$N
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

dashboard() {
  local W BW os up cores load1 cpu ram_u ram_t ram_p disk_u disk_t disk_p ip cd cdc sv svc since w t first
  local s_tot s_act s_lock x_tot x_act x_lock x_quota on_ssh on_x
  local -a warns=()
  W=$(ui_w); if (( W >= 58 )); then BW=20; else BW=10; fi

  os=$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-Linux}")
  up=$(uptime -p 2>/dev/null | sed 's/^up //')
  cores=$(nproc 2>/dev/null || echo 1)
  load1=$(cut -d' ' -f1 /proc/loadavg 2>/dev/null)
  cpu=$(awk -v l="${load1:-0}" -v c="${cores:-1}" 'BEGIN{p=int(l*100/c); if(p>100)p=100; print p}')
  read -r ram_u ram_t < <(free -m 2>/dev/null | awk '/^Mem:/{print $3,$2}')
  ram_p=$(( ${ram_t:-0} > 0 ? ${ram_u:-0} * 100 / ram_t : 0 ))
  read -r disk_u disk_t disk_p < <(df -P / 2>/dev/null | awk 'NR==2{gsub("%","",$5); print $3,$2,$5}')
  ip=$(pubip)
  cd=$(cert_days)
  if [[ $cd =~ ^-?[0-9]+$ ]]; then
    if   (( cd <= 14 )); then cdc="${R}${cd} hari lagi${N}"
    elif (( cd <= 30 )); then cdc="${Y}${cd} hari lagi${N}"
    else                      cdc="${G}${cd} hari lagi${N}"; fi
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
  banner "$W" "TUNNEL MANAGER  v$VERSION" "${DOMAIN:--} | ${ip:--}"
  echo " ${os:-?} • ${up:--}"
  printf " %-5s %s %3d%%  load %s (%s core)\n" "CPU"  "$(mkbar "$cpu" "$BW")" "$cpu" "${load1:--}" "$cores"
  printf " %-5s %s %3d%%  %s\n" "RAM"  "$(mkbar "$ram_p" "$BW")" "$ram_p" \
         "$(awk -v a="${ram_u:-0}" -v b="${ram_t:-0}" 'BEGIN{printf "%.1f/%.1f GB", a/1024, b/1024}')"
  printf " %-5s %s %3d%%  %s\n" "DISK" "$(mkbar "${disk_p:-0}" "$BW")" "${disk_p:-0}" \
         "$(awk -v a="${disk_u:-0}" -v b="${disk_t:-0}" 'BEGIN{printf "%.1f/%.1f GB", a/1048576, b/1048576}')"
  echo -e " TLS   $cdc"
  rule "$W"
  svc=""
  for sv in ssh dropbear nginx xray cron; do
    if svc_up "$sv"; then svc+="${G}●${N} $sv  "; else svc+="${R}●${N} $sv  "; fi
  done
  echo -e " $svc"
  rule "$W"
  printf " ${C}%-5s%6s%6s%6s%6s%8s${N}\n" "" TOTAL AKTIF KUNCI HABIS ONLINE
  printf " %-5s%6s%6s%6s%6s%8s\n" SSH  "${s_tot:-0}" "${s_act:-0}" "${s_lock:-0}" "-"             "${on_ssh:-0}"
  printf " %-5s%6s%6s%6s%6s%8s\n" XRAY "${x_tot:-0}" "${x_act:-0}" "${x_lock:-0}" "${x_quota:-0}" "${on_x:-0}"
  rule "$W"

  # ---- peringatan (hanya tampil jika ada) ----
  if [[ $cd =~ ^-?[0-9]+$ ]] && (( cd <= 14 )); then
    if (( cd < 0 )); then warns+=("Sertifikat TLS sudah kadaluarsa!"); else warns+=("Sertifikat TLS tinggal $cd hari"); fi
  fi
  for sv in ssh dropbear nginx xray cron; do svc_up "$sv" || warns+=("Layanan $sv mati"); done
  t=$(exp_soon "$SSHDB" 1 2); [[ -n $t ]] && warns+=("SSH hampir kadaluarsa: $t")
  t=$(exp_soon "$XDB" 2 4);   [[ -n $t ]] && warns+=("Xray hampir kadaluarsa: $t")
  t=$(awk -F'|' '$5=="active" && $6+0>0 {p=int($7*100/$6); if(p>=90) printf "%s (%d%%), ", $2, p}' "$XDB" 2>/dev/null)
  [[ -n $t ]] && warns+=("Xray kuota hampir habis: ${t%, }")
  t=$(awk -F'|' '$5=="quota"{printf "%s, ", $2}' "$XDB" 2>/dev/null)
  [[ -n $t ]] && warns+=("Xray kuota habis: ${t%, }")
  if (( ${#warns[@]} > 0 )); then
    echo -e " ${Y}⚠ PERHATIAN${N}"
    for w in "${warns[@]}"; do
      first=1
      while IFS= read -r t; do
        if (( first )); then echo -e " ${R}•${N} $t"; first=0; else echo "   $t"; fi
      done < <(fold -s -w $((W - 3)) <<<"$w")
    done
    rule "$W"
  fi
}

menu_block() {
  local tg="Telegram"; [[ -n ${TG_TOKEN:-} ]] && tg+=" (aktif)"
  printf " ${C}[1]${N} %-16s${C}[3]${N} %s\n" "Akun SSH"  "Status layanan"
  printf " ${C}[2]${N} %-16s${C}[4]${N} %s\n" "Akun Xray" "$tg"
  printf " ${C}[5]${N} %-16s${C}[6]${N} %s\n" "Restart layanan" "Backup/Restore"
  printf " ${C}[7]${N} %s\n" "Perbaiki izin Xray"
  printf " ${C}[0]${N} Keluar\n"
}

svc_status() {
  local s
  for s in ssh dropbear nginx xray cron fail2ban; do
    if svc_up "$s"; then printf " %-10s ${G}aktif${N}\n" "$s"; else printf " %-10s ${R}mati${N}\n" "$s"; fi
  done
  echo " Versi      : $VERSION"
  echo " Domain     : $DOMAIN"
  echo " Port SSH   : $(ssh_port)   Dropbear: ${DB_PORTS[*]}"
  echo " Sertifikat : $(cert_days) hari lagi"
  echo " Akun SSH   : $(grep -c . "$SSHDB")   Akun Xray: $(grep -c . "$XDB")"
  echo " Telegram   : $([[ -n ${TG_TOKEN:-} ]] && echo aktif || echo nonaktif)"
}

# Jalankan fungsi dengan kunci yang sama dengan cron. TMOUT membuat prompt
# yang dibiarkan menggantung kedaluwarsa (3 menit) agar kunci tidak tertahan.
locked() { ( TMOUT=180; flock 9; "$@" ) 9>/var/lock/tunnel.lock; }

# ---------------------------------------------------------------------
#  Restart layanan
# ---------------------------------------------------------------------
# ---------------------------------------------------------------------
#  Perbaiki izin Xray (config & log harus bisa dibaca user "nobody")
# ---------------------------------------------------------------------
xray_fix_perms() {
  mkdir -p /var/log/xray
  touch /var/log/xray/access.log /var/log/xray/error.log
  chown -R nobody:nogroup /var/log/xray
  chmod 755 /var/log/xray; chmod 644 /var/log/xray/*.log
  chmod 755 "$(dirname "$XCFG")"; chmod 644 "$XCFG"
  local out
  if ! out=$(runuser -u nobody -- /usr/local/bin/xray run -test -config "$XCFG" 2>&1); then
    err "Config masih bermasalah:"; grep -v 'Warning' <<<"$out" | tail -n 3
    return 1
  fi
  systemctl restart xray
  if svc_up xray; then msg "Izin diperbaiki, xray: aktif"; else err "xray belum aktif. Cek: journalctl -u xray -n 20"; fi
  log "Izin Xray diperbaiki"
}

svc_restart_one() {   # xray | nginx | ssh | dropbear
  case $1 in
    xray)     xray_collect; systemctl restart xray;;
    nginx)    nginx -t >/dev/null 2>&1 || { err "Konfigurasi Nginx error, restart dibatalkan."; return 1; }
              systemctl restart nginx;;
    ssh)      sshd -t || { err "Konfigurasi sshd error, reload dibatalkan."; return 1; }
              systemctl reload ssh 2>/dev/null || systemctl reload sshd;;
    dropbear) systemctl restart dropbear;;
  esac
  if svc_up "$1"; then msg "$1: aktif"; else err "$1: tidak aktif. Cek: journalctl -u $1 -n 30"; fi
  log "Layanan $1 di-restart"
}

svc_restart() {
  local c s
  echo " 1) Xray        2) Nginx"
  echo " 3) SSH (reload, sesi tetap)"
  echo " 4) Dropbear    5) Semua"
  read -rp "Pilih: " c || return
  case $c in
    1) svc_restart_one xray;;
    2) svc_restart_one nginx;;
    3) svc_restart_one ssh;;
    4) svc_restart_one dropbear;;
    5) for s in xray nginx ssh dropbear; do svc_restart_one "$s"; done;;
    *) return;;
  esac
  if [[ $c == 1 || $c == 4 || $c == 5 ]]; then
    warn "Koneksi Xray/Dropbear yang berjalan terputus sebentar."
  fi
  return 0
}

# ---------------------------------------------------------------------
#  Backup & restore
#  Isi backup: tunnel.conf, ssh.db, xray.db, dan hash password akun SSH.
#  Klien Xray dibangun ulang dari xray.db, jadi config.json tidak disalin
#  (aman dipulihkan ke VPS baru yang sudah di-install).
# ---------------------------------------------------------------------
backup_make() {   # backup_make <awalan-nama>  -> cetak path file
  local ts dir out u h
  ts=$(date +%Y%m%d-%H%M%S); dir=$(mktemp -d); out=/root/$1-$ts.tgz
  mkdir -p "$dir/tunnel"
  cp -a "$CONF" "$SSHDB" "$XDB" "$dir/tunnel/" 2>/dev/null
  : > "$dir/ssh-shadow.txt"
  while IFS='|' read -r u _; do
    [[ -z $u ]] && continue
    h=$(getent shadow "$u" | cut -d: -f2)
    [[ -n $h ]] && printf '%s:%s\n' "$u" "$h" >> "$dir/ssh-shadow.txt"
  done < "$SSHDB"
  ( umask 077; tar -czf "$out" -C "$dir" . ) && chmod 600 "$out"
  rm -rf "$dir"; echo "$out"
}

xray_rebuild_clients() {   # isi ulang klien tiap inbound dari xray.db (akun aktif saja)
  local arr
  arr=$(jq -Rn '[inputs | split("|") | select(length >= 5 and .[4] == "active") | {p:.[0], u:.[1], s:.[2]}]' "$XDB") || return 1
  xray_mutate --argjson a "$arr" '
    .inbounds |= map(
      if   .tag == "vless-ws"  then .settings.clients = [ $a[] | select(.p == "vless")  | {id:.s, email:.u} ]
      elif .tag == "vmess-ws"  then .settings.clients = [ $a[] | select(.p == "vmess")  | {id:.s, alterId:0, email:.u} ]
      elif .tag == "trojan-ws" then .settings.clients = [ $a[] | select(.p == "trojan") | {password:.s, email:.u} ]
      else . end)'
}

restore_backup() {
  local -a files rows; local i pick f tmp u exp lim st h r
  mapfile -t files < <(ls -1t /root/tunnel-backup-*.tgz 2>/dev/null | head -10)
  if (( ${#files[@]} > 0 )); then
    for i in "${!files[@]}"; do echo " $((i + 1))) ${files[$i]##*/}"; done
  else
    echo " (belum ada backup di /root)"
  fi
  read -rp "Nomor atau path file backup: " pick || return
  f=""
  if [[ $pick =~ ^[0-9]+$ ]]; then (( pick >= 1 )) && f=${files[pick-1]:-}; else f=$pick; fi
  [[ -f $f ]] || { err "File backup tidak ditemukan."; return; }

  if tar -tzf "$f" 2>/dev/null | grep -qE '(^/|(^|/)\.\.(/|$))'; then err "Isi backup tidak aman."; return; fi
  tmp=$(mktemp -d)
  if ! tar -xzf "$f" -C "$tmp" --no-same-owner 2>/dev/null \
     || [[ ! -f $tmp/tunnel/ssh.db || ! -f $tmp/tunnel/xray.db || ! -f $tmp/ssh-shadow.txt ]]; then
    rm -rf "$tmp"; err "Berkas backup rusak atau bukan backup Tunnel Manager."; return
  fi
  if ! awk -F'|' 'NF && NF < 4 {b=1} END{exit b}' "$tmp/tunnel/ssh.db" \
     || ! awk -F'|' 'NF && NF < 5 {b=1} END{exit b}' "$tmp/tunnel/xray.db"; then
    rm -rf "$tmp"; err "Format database di backup tidak valid."; return
  fi

  warn "Restore MENGGANTI semua akun SSH & Xray saat ini dengan isi backup."
  read -rp "Lanjut? [y/N]: " r; [[ $r == [yY] ]] || { rm -rf "$tmp"; return; }

  msg "Backup kondisi saat ini: $(backup_make tunnel-prerestore)"
  xray_collect                                   # buang counter yang masih di memori

  mapfile -t rows < "$SSHDB"                     # hapus akun SSH yang tidak ada di backup
  for r in "${rows[@]}"; do
    IFS='|' read -r u _ <<<"$r"; [[ -z $u ]] && continue
    db_has "$tmp/tunnel/ssh.db" 1 "$u" || ssh_del_core "$u"
  done

  install -m 600 "$tmp/tunnel/ssh.db" "$SSHDB"
  install -m 600 "$tmp/tunnel/xray.db" "$XDB"

  while IFS='|' read -r u exp lim st; do         # buat ulang akun SSH + password lama
    [[ -z $u ]] && continue
    h=$(awk -F: -v u="$u" '$1==u{print substr($0, length(u) + 2); exit}' "$tmp/ssh-shadow.txt")
    if id "$u" &>/dev/null; then
      usermod -aG "$TUNNEL_GROUP" "$u"; chage -E "$exp" "$u"
    else
      useradd -M -s /usr/sbin/nologin -G "$TUNNEL_GROUP" -e "$exp" "$u" || { warn "Gagal membuat $u"; continue; }
    fi
    [[ -n $h ]] && echo "$u:$h" | chpasswd -e
    if [[ $st == locked ]]; then
      [[ $h == '!'* ]] || usermod -L "$u"
    else
      usermod -U "$u" 2>/dev/null
    fi
  done < "$SSHDB"

  xray_rebuild_clients || warn "Klien Xray gagal dibangun ulang; periksa config dan jalankan restore lagi."
  rm -rf "$tmp"
  evt "Restore backup: ${f##*/}"
  msg "Restore selesai."
}

backup_menu() {
  local c out
  echo " 1) Buat backup   2) Restore dari backup"
  read -rp "Pilih: " c || return
  case $c in
    1) out=$(backup_make tunnel-backup)
       msg "Backup tersimpan: $out"
       warn "Berisi password & UUID akun. Simpan aman, jangan dibagikan.";;
    2) restore_backup;;
  esac
  return 0
}

submenu() {   # prefix judul label-menu-8
  local p=$1 t=$2 l8=$3 c act
  while true; do
    clear
    banner "$(ui_w)" "$t"
    printf " ${C}[1]${N} %-17s${C}[5]${N} %s\n" "Buat akun"      "Kunci akun"
    printf " ${C}[2]${N} %-17s${C}[6]${N} %s\n" "Daftar akun"    "Buka kunci"
    printf " ${C}[3]${N} %-17s${C}[7]${N} %s\n" "Cek user login" "Hapus akun"
    printf " ${C}[4]${N} %-17s${C}[8]${N} %s\n" "Perpanjang"     "$l8"
    printf " ${C}[0]${N} Kembali\n\n"
    read -rp " Pilih: " c || exit 0
    act=""
    case $c in
      1) act=add;; 2) act=list;; 3) act=check;; 4) act=renew;;
      5) act=lock;; 6) act=unlock;; 7) act=del;; 8) act=extra;; 0) return;;
    esac
    [[ -z $act ]] && continue
    locked "${p}_$act"
    echo; pause
  done
}

main_menu() {
  local c
  while true; do
    clear
    dashboard
    menu_block
    echo
    read -rp " Pilih: " c || exit 0
    case $c in
      1) submenu ssh  "AKUN SSH"  "Batas login";;
      2) submenu xray "AKUN XRAY" "Atur kuota";;
      3) svc_status; echo; pause;;
      4) tg_setup; echo; pause;;
      5) locked svc_restart; echo; pause;;
      6) locked backup_menu; echo; pause;;
      7) locked xray_fix_perms; echo; pause;;
      0) exit 0;;
    esac
  done
}

main() {
  case "${1:-menu}" in
    install) install_all;;
    upgrade) upgrade_all;;
    cron)    need_root; cron_job;;
    fix)     need_root; load_conf; xray_fix_perms;;
    info)    need_root; load_conf; dashboard;;
    menu)    need_root; load_conf
             [[ -f $CONF ]] || { err "Belum terpasang. Jalankan: bash $0 install"; exit 1; }
             main_menu;;
    *)       echo "Pemakaian: $0 {install|upgrade|menu|info|cron|fix}"; exit 1;;
  esac
}

[[ ${BASH_SOURCE[0]} == "$0" ]] && main "$@"
