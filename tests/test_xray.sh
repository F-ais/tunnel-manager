#!/usr/bin/env bash
# Uji: patch config Xray, sinkron klien, blokir torrent, reset kredensial
source "$(dirname "$0")/helpers.sh"; setup
echo "● Xray: patch, sinkron, torrent, reset"

xray_patch >/dev/null 2>&1
assert_eq "patch menambah inbound api & ssh-ws" "$(jq -r '[.inbounds[].tag]|join(",")' "$XCFG")" "vless-ws,vmess-ws,trojan-ws,api,ssh-ws"
xray_patch >/dev/null 2>&1
assert_eq "patch idempotent (inbound tidak berlipat)" "$(jq '.inbounds|length' "$XCFG")" 5
assert_eq "urutan routing: api, ssh-ws, blok private" "$(jq -r '[.routing.rules[]|(.inboundTag[0]? // .ip[0]?)]|join(",")' "$XCFG")" "api,ssh-ws,geoip:private"
assert_eq "semua inbound WS memercayai X-Forwarded-For (IP asli klien)" "$(jq '[.inbounds[]|select(.streamSettings.sockopt.trustedXForwardedFor==["X-Forwarded-For"])]|length' "$XCFG")" 1
assert_eq "ssh_port memakai cadangan 22" "$(ssh_port)" 22
assert_eq "SSH-WS diarahkan ke port sshd" "$(jq '.inbounds[]|select(.tag=="ssh-ws").settings.port' "$XCFG")" 22

# ---- sinkron klien dari database ----
cat > "$XDB" <<L
vless|siti|11111111-1111-1111-1111-111111111111|$FAR|active|0|0
vmess|dewi|22222222-2222-2222-2222-222222222222|$FAR|quota|1|1
vmess|joni|33333333-3333-3333-3333-333333333333|$FAR|active|0|0
trojan|rudi|rahasia|$FAR|active|0|0
vless|kunci|44444444-4444-4444-4444-444444444444|$FAR|locked|0|0
L
xray_sync >/dev/null 2>&1
assert_eq "sync: vless hanya akun aktif"    "$(xclients vless-ws)"  "siti"
assert_eq "sync: vmess melewati status quota" "$(xclients vmess-ws)" "joni"
assert_eq "sync: trojan"                    "$(xclients trojan-ws)" "rudi"
assert_eq "sync: trojan memakai field password" "$(jq -r '.inbounds[]|select(.tag=="trojan-ws").settings.clients[0].password' "$XCFG")" "rahasia"
assert_eq "sync: vmess alterId 0" "$(jq '.inbounds[]|select(.tag=="vmess-ws").settings.clients[0].alterId' "$XCFG")" 0

# ---- blokir torrent ----
assert_eq "torrent awal: off" "$(torrent_state)" off
torrent_set on >/dev/null 2>&1; torrent_set on >/dev/null 2>&1
assert_eq "torrent: on" "$(torrent_state)" on
assert_eq "torrent: tersimpan di conf" "$(grep '^TORRENT=' "$CONF")" "TORRENT=on"
assert_eq "torrent: hanya satu rule (idempotent)" "$(jq '[.routing.rules[]|select(.protocol!=null)]|length' "$XCFG")" 1
assert_eq "torrent: urutan api, ssh-ws, bittorrent, private" "$(jq -r '[.routing.rules[]|(.inboundTag[0]? // .protocol[0]? // .ip[0]?)]|join(",")' "$XCFG")" "api,ssh-ws,bittorrent,geoip:private"
assert_eq "torrent: sniffing aktif di 3 inbound akun" "$(jq '[.inbounds[]|select(.sniffing.enabled==true)]|length' "$XCFG")" 3
xray_patch >/dev/null 2>&1
assert_eq "torrent: bertahan setelah patch ulang" "$(torrent_state)" on
assert_eq "klien tidak hilang setelah patch" "$(xclients vless-ws)" "siti"
torrent_set off >/dev/null 2>&1
assert_eq "torrent off: state" "$(torrent_state)" off
assert_eq "torrent off: sniffing dihapus" "$(jq '[.inbounds[]|select(.sniffing!=null)]|length' "$XCFG")" 0
assert_eq "torrent off: blok private tetap ada" "$(jq '[.routing.rules[]|select(.ip!=null)]|length' "$XCFG")" 1
printf '\n' | svc_torrent >/dev/null 2>&1
assert_eq "svc_torrent (Enter = aktifkan)" "$(torrent_state)" on

# ---- reset kredensial Xray ----
old=$(db_get "$XDB" 2 siti 3)
printf 'siti\ny\n' | xray_reset >/dev/null 2>&1
new=$(db_get "$XDB" 2 siti 3)
assert_true "reset vless: UUID di db berubah" '[[ $new != "$old" && -n $new ]]'
assert_eq "reset vless: config memakai UUID baru" "$(jq -r '.inbounds[]|select(.tag=="vless-ws").settings.clients[0].id' "$XCFG")" "$new"
printf 'rudi\ny\n' | xray_reset >/dev/null 2>&1
assert_eq "reset trojan: field password berubah" "$(jq -r '.inbounds[]|select(.tag=="trojan-ws").settings.clients[0].password' "$XCFG")" "$(db_get "$XDB" 2 rudi 3)"
printf 'kunci\ny\n' | xray_reset >/dev/null 2>&1
assert_true "reset akun terkunci: db berubah" '[[ $(db_get "$XDB" 2 kunci 3) != 44444444-4444-4444-4444-444444444444 ]]'
assert_not_contains "reset akun terkunci: tidak masuk config" "$(xclients vless-ws)" kunci
printf 'siti\nn\n' | xray_reset >/dev/null 2>&1
assert_eq "reset dibatalkan: tidak berubah" "$(db_get "$XDB" 2 siti 3)" "$new"

# ---- izin & pengecekan layanan Xray ----
: > "$CALLS"; SVC_USER=xray; SVC_GROUP=xray
assert_eq "user layanan dibaca dari systemd (xray)" "$(xray_svc_user)" "xray:xray"
xray_fix_perms
assert_contains "izin log diberikan ke user layanan xray" "$(cat "$CALLS")" "chown -R xray:xray $XLOGDIR"
assert_contains "izin config: grup layanan xray" "$(cat "$CALLS")" "chgrp xray $XCFG"
assert_eq "folder log mode 700" "$(stat -c %a "$XLOGDIR")" 700
assert_eq "config mode 640" "$(stat -c %a "$XCFG")" 640
SVC_USER=""; SVC_GROUP=""
assert_eq "cadangan: nobody bila unit tidak terbaca" "$(xray_svc_user)" "nobody:nobody"

# ---- perubahan config memakai berkas .json (tiruan Xray menolak selainnya) ----
before=$(md5sum < "$XCFG")
out=$(xray_client_add vless cek 99999999-9999-9999-9999-999999999999 2>&1)
assert_true "mutate sukses lewat validator berekstensi .json" '[[ $(xclients vless-ws) == *cek* ]]'
assert_true "mutate menyimpan cadangan config.bak" '[[ -f $XCFG.bak ]]'
assert_eq "config baru mode 640" "$(stat -c %a "$XCFG")" 640
# ---- Xray gagal start setelah perubahan -> config dikembalikan ----
good=$(md5sum < "$XCFG"); XRAY_FAIL=1
out=$(xray_client_add vmess gagal 88888888-8888-8888-8888-888888888888 2>&1); rc=$?
unset XRAY_FAIL
assert_true "gagal start: perintah mengembalikan status gagal" '(( rc != 0 ))'
assert_contains "gagal start: pesan pengembalian config" "$out" "Mengembalikan konfigurasi"
assert_eq "gagal start: config kembali persis" "$(md5sum < "$XCFG")" "$good"
# ---- config tidak valid ditolak dan tidak diterapkan ----
good=$(md5sum < "$XCFG")
out=$(xray_mutate 'empty' 2>&1); rc=$?
assert_true "konfigurasi kosong/tidak valid ditolak" '(( rc != 0 ))'
assert_contains "penolakan menampilkan alasan dari Xray" "$out" "tidak valid"

assert_eq "config tidak berubah setelah penolakan" "$(md5sum < "$XCFG")" "$good"

# ---- perintah perbaikan ----
: > "$CALLS"; out=$(svc_fix 2>&1 | strip)
assert_contains "perbaiki: konfigurasi diperiksa" "$out" "Konfigurasi Xray valid"
assert_contains "perbaiki: Xray di-restart" "$(cat "$CALLS")" "systemctl restart xray"
assert_contains "perbaiki: melaporkan Xray berjalan" "$out" "Xray berjalan"
XRAY_FAIL=1; out=$(svc_fix 2>&1 | strip); unset XRAY_FAIL
assert_contains "perbaiki: melaporkan Xray mati + log + saran" "$out" "TIDAK berjalan"
assert_contains "perbaiki: menampilkan log systemd" "$out" "simulasi log Xray"
finish
