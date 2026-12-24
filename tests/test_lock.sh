#!/usr/bin/env bash
# Uji: kunci tidak ditahan selama menu menunggu ketikan (memakai flock asli)
source "$(dirname "$0")/helpers.sh"; setup
unset -f flock exec
echo "● Kunci"
echo "andi|$FAR|2|active" > "$SSHDB"; echo andi > "$SYSUSERS"
echo "vless|siti|11111111-1111-1111-1111-111111111111|$FAR|active|0|0" > "$XDB"
mkfifo "$T/in"
tahan() {   # tahan <fungsi> <jawaban awal...>: berhenti di pertanyaan berikutnya, lalu cek kunci bebas
  local f=$1 pid; shift
  ( "$f" ) < "$T/in" >/dev/null 2>&1 & pid=$!
  exec 7>"$T/in"; (( $# )) && printf '%s\n' "$@" >&7; sleep 0.4
  if kill -0 "$pid" 2>/dev/null && flock -n "$LOCK" true; then ok "$f: kunci bebas saat menunggu"; else bad "$f: kunci ditahan / tidak menunggu"; fi
  exec 7>&-; kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
}
tahan ssh_add;      tahan ssh_add budi;   tahan ssh_del andi;    tahan ssh_renew andi
tahan ssh_reset andi y;                   tahan xray_add 1;      tahan xray_extra siti 1
tahan xray_reset siti;                    tahan svc_dropbear;    tahan backup_create
# kunci dipegang proses lain: pertanyaan tetap muncul, penyimpanan menunggu
flock "$LOCK" sleep 2 & sleep 0.3; s=$(date +%s%N)
printf 'andi\n5\n' | ( ssh_extra ) >/dev/null 2>&1
assert_eq "data tersimpan setelah kunci bebas" "$(db_get "$SSHDB" 1 andi 3)" 5
assert_true "penyimpanan menunggu kunci" '(( $(date +%s%N) - s > 1000000000 ))'
# akun dihapus proses lain selagi menunggu ketikan
( ssh_extra ) < "$T/in" > "$T/out" 2>&1 & pid=$!
exec 7>"$T/in"; echo andi >&7; sleep 0.4; : > "$SSHDB"; echo 3 >&7; exec 7>&-; wait $pid
assert_contains "akun hilang terdeteksi" "$(cat "$T/out")" "sudah tidak ada"
finish
