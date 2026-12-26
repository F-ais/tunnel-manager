#!/usr/bin/env bash
# Helper uji Tunnel Manager: mock perintah sistem + fungsi assert.
# Di-source oleh setiap test_*.sh (jangan dijalankan langsung).
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck disable=SC1091
export TENGGANG_BAWAAN=0   # uji lama menguji hapus langsung saat habis
source "$ROOT/tunnel.sh"
for c in jq openssl tar awk; do
  command -v "$c" >/dev/null || { echo "Butuh '$c' untuk menjalankan uji."; exit 2; }
done
export LC_ALL=C.UTF-8 2>/dev/null || true

PASS=0; FAIL=0
strip() { sed 's/\x1b\[[0-9;]*m//g'; }
ok()  { PASS=$((PASS + 1)); printf '  \e[32m✔\e[0m %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  \e[31m✘\e[0m %s\n' "$1"; [[ -n ${2:-} ]] && printf '      %s\n' "$2"; return 0; }
assert_eq()           { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1" "diharapkan: '$3' | didapat: '$2'"; fi; }
assert_contains()     { if [[ "$2" == *"$3"* ]]; then ok "$1"; else bad "$1" "tidak memuat '$3' dalam: ${2:0:300}"; fi; }
assert_not_contains() { if [[ "$2" != *"$3"* ]]; then ok "$1"; else bad "$1" "justru memuat '$3'"; fi; }
assert_true()         { if eval "$2"; then ok "$1"; else bad "$1" "kondisi gagal: $2"; fi; }
assert_terminates() {   # assert_terminates <deskripsi> <perintah...>  (stdin = EOF; harus berhenti sendiri)
  local d=$1 pid i; shift
  ( "$@" ) </dev/null >/dev/null 2>&1 & pid=$!
  for i in $(seq 1 50); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid" 2>/dev/null; bad "$d" "tidak berhenti saat input tertutup"
  else wait "$pid" 2>/dev/null; ok "$d"; fi
}
finish() { echo; echo "  hasil: $PASS lulus, $FAIL gagal"; [[ $FAIL -eq 0 ]]; }

# ---------- mock perintah sistem ----------
systemctl() {
  echo "systemctl $*" >> "$CALLS"
  case ${1:-} in
    show)      case ${3:-} in User) echo "${SVC_USER:-}";; Group) echo "${SVC_GROUP:-}";; esac;;
    is-active) [[ ${XRAY_FAIL:-0} == 1 ]] && return 1                                  # XRAY_FAIL=1: semua layanan gagal aktif
               [[ ${DROPBEAR_FAIL:-0} == 1 && ${*: -1} == dropbear ]] && return 1;;     # DROPBEAR_FAIL=1: hanya Dropbear gagal
  esac
  return 0
}
ufw()       { echo "ufw $*" >> "$CALLS"; if [[ ${1:-} == status ]]; then echo "Status: ${UFW_STATE:-active}"; fi; return 0; }
fail2ban-client() { echo "fail2ban-client $*" >> "$CALLS"; return 0; }
journalctl() { echo "journal: simulasi log Xray"; }
chown()     { echo "chown $*" >> "$CALLS"; }
chgrp()     { echo "chgrp $*" >> "$CALLS"; }
clear()     { :; }
# Meniru Xray asli: berkas konfigurasi WAJIB berekstensi .json dan berisi JSON valid
# (Xray 26.x menolak berkas lain: "Failed to get format of ..."). Ini menangkap bug berkas sementara tanpa ekstensi.
xray() {
  case ${1:-} in
    api) echo "$XOUT";;
    run) local f=""
         while [[ $# -gt 0 ]]; do if [[ $1 == -config ]]; then f=${2:-}; break; fi; shift; done
         if ! [[ $f == *.json ]] || ! jq -e . "$f" >/dev/null 2>&1; then
           echo "Failed to start: main: failed to load config files: [$f] > core: Failed to get format of $f" >&2; return 1
         fi;;
  esac
  return 0
}
sshd()      { [[ ${1:-} == -T ]] && return 1; return 0; }   # 'sshd -T' gagal -> port cadangan 22; 'sshd -t' lolos
id()        { grep -qx "$1" "$SYSUSERS"; }
getent()    { case $1 in
                shadow)   grep -qx "$2" "$SYSUSERS" && echo "$2:\$6\$s\$H_$2:19000:0:99999:7:::";;
                ahostsv4) echo "203.0.113.10 STREAM $2";;
              esac; }
useradd()   { echo "useradd $*" >> "$CALLS"; echo "${*: -1}" >> "$SYSUSERS"; }
userdel()   { echo "userdel $*" >> "$CALLS"; sed -i "/^${*: -1}\$/d" "$SYSUSERS"; }
usermod()   { echo "usermod $*" >> "$CALLS"; }
chage()     { echo "chage $*" >> "$CALLS"; }
chpasswd()  { cat >> "$CALLS"; }
pkill()     { echo "pkill $*" >> "$CALLS"; }
nginx()     { return 0; }
certbot()   { echo "certbot $*" >> "$CALLS"; return "${CERT_RC:-0}"; }
curl()      { echo 203.0.113.10; }
load_conf() { :; }
flock()     { return 0; }
exec()      { :; }
ssh_sessions() { [[ -f $T/sess_$1 ]] && cat "$T/sess_$1"; return 0; }   # simulasi sesi: tulis PID per baris

# ---------- lingkungan uji terisolasi ----------
setup() {
  T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
  BASE=$T/etc; mkdir -p "$BASE" "$T/bk"
  SSHDB=$BASE/ssh.db; XDB=$BASE/xray.db; TRAFFIC=$BASE/traffic.db; CONF=$BASE/tunnel.conf
  TRIALDB=$BASE/trial.db; USAGE=$BASE/usage.db; XCFG=$T/xray.json
  DROPBEAR_DEFAULT=$T/dropbear.default; mkdir -p "$T/f2b"; F2B_JAIL=$T/f2b/jail.local; F2B_FILTER=$T/f2b/filter.conf
  DB_PORTS=(109 143); DROPBEAR_PORTS=""; unset DROPBEAR_FAIL UFW_STATE
  XLOGDIR=$T/xlog; mkdir -p "$XLOGDIR"; XLOG=$XLOGDIR/access.log; XRAY_WAIT=0; unset XRAY_FAIL SVC_USER SVC_GROUP
  LOCK=$T/lock; RESETDB=$BASE/reset.db; IPDB=$BASE/iplimit.db; BACKUP_DIR=$T/bk; MOTD_FILE=$T/motd.sh; NGINX_CONF=$T/nginx.conf; LOG=$T/tunnel.log
  CALLS=$T/calls; SYSUSERS=$T/sysusers; XOUT='{}'
  local f; for f in "$SSHDB" "$XDB" "$CALLS" "$SYSUSERS" "$LOG" "$XLOG"; do : > "$f"; done
  DOMAIN=vpn.contoh.com; EMAIL=a@b.c; TG_TOKEN=""; TG_CHAT=""; MOTD=on; TORRENT=""
  FAR=$(date -d "+40 days" +%F)
  echo 203.0.113.10 > "$BASE/.pubip"
  fresh_xray_config
}
fresh_xray_config() {   # config Xray "v1" tanpa fitur baru
  cat > "$XCFG" <<'J'
{"log":{},"inbounds":[
 {"tag":"vless-ws","port":10001,"protocol":"vless","settings":{"clients":[],"decryption":"none"}},
 {"tag":"vmess-ws","port":10002,"protocol":"vmess","settings":{"clients":[]}},
 {"tag":"trojan-ws","port":10003,"protocol":"trojan","settings":{"clients":[]}}],
 "outbounds":[{"protocol":"freedom","tag":"direct"},{"protocol":"blackhole","tag":"block"}],
 "routing":{"domainStrategy":"AsIs","rules":[{"type":"field","ip":["geoip:private"],"outboundTag":"block"}]}}
J
}
xclients() { jq -r --arg t "$1" '.inbounds[]|select(.tag==$t).settings.clients|map(.email)|join(",")' "$XCFG"; }
