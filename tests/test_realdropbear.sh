#!/usr/bin/env bash
# Uji filter & jail fail2ban terhadap log Dropbear ASLI. Otomatis dilewati bila dropbear, fail2ban atau
# paramiko (python) tidak terpasang. Perlu root untuk menguji "Bad password attempt" (membuat user sementara).
#   sudo apt install dropbear-bin fail2ban python3-systemd ; pip install paramiko
source "$(dirname "$0")/helpers.sh"; setup
echo "● Dropbear & fail2ban dengan log asli"
for c in dropbear dropbearkey fail2ban-regex python3; do
  command -v "$c" >/dev/null || { echo "  - '$c' tidak ada. Dilewati."; exit 0; }
done
python3 -c 'import paramiko' 2>/dev/null || { echo "  - modul python 'paramiko' tidak ada. Dilewati."; exit 0; }
unset -f id useradd userdel chpasswd getent exec    # perintah asli (helpers memakai versi tiruan)
PORT=22022
if (exec 3<>/dev/tcp/127.0.0.1/$PORT) 2>/dev/null; then echo "  - port $PORT sedang dipakai. Dilewati."; exit 0; fi

dropbearkey -t ed25519 -f "$T/hostkey" >/dev/null 2>&1
TUSER=""; DPID=""
if [[ $EUID -eq 0 ]]; then TUSER=tnltest$RANDOM; useradd -M -s /bin/bash "$TUSER" && echo "$TUSER:Benar-Benar1" | chpasswd; fi
trap '[[ -n $DPID ]] && kill $DPID 2>/dev/null; [[ -n $TUSER ]] && userdel "$TUSER" 2>/dev/null; rm -rf "$T"' EXIT
dropbear -F -E -p "127.0.0.1:$PORT" -r "$T/hostkey" >"$T/db.log" 2>&1 & DPID=$!
sleep 1
python3 - "$PORT" "$TUSER" <<'PY'
import paramiko, socket, sys
port=int(sys.argv[1]); user=sys.argv[2]
def attempt(u, pw, n=1):
    s=socket.create_connection(("127.0.0.1",port),timeout=8)
    t=paramiko.Transport(s); t.start_client(timeout=8)
    for _ in range(n):
        try: t.auth_password(u, pw)
        except paramiko.AuthenticationException: pass
        except Exception: break
    try: t.close()
    except Exception: pass
if user: attempt(user, "salah123", 3)
attempt("tidak_ada_xyz", "apa-saja"); attempt("tidak_ada_xyz", "apa-saja")
PY
sleep 1; kill $DPID 2>/dev/null; DPID=""

# format syslog yang dibaca fail2ban; ISI PESAN Dropbear tidak diubah
sed -E 's/^\[([0-9]+)\] ([A-Z][a-z]{2} [ 0-9]{1,2} [0-9:]{8}) (.*)$/\2 vps dropbear[\1]: \3/' "$T/db.log" | grep -v "Not backgrounding" > "$T/syslog.log"
assert_true "log Dropbear asli: ada baris 'Exit before auth from <IP:port>'" 'grep -q "Exit before auth from <127.0.0.1:" "$T/syslog.log"'
if [[ -n $TUSER ]]; then assert_true "log Dropbear asli: ada 'Bad password attempt ... from IP'" 'grep -q "Bad password attempt for .* from 127.0.0.1:" "$T/syslog.log"'; fi
assert_eq "catatan format: 'nonexistent user' TANPA IP pada Dropbear ini (alasan filter khusus)" "$(grep -c 'nonexistent user from' "$T/syslog.log")" 0

# salinan konfigurasi fail2ban agar 'before = common.conf' dapat ditemukan; filter & jail ditulis ke sana
if [[ ! -d /etc/fail2ban ]]; then echo "  - /etc/fail2ban tidak ada. Sisa uji dilewati."; finish; exit $?; fi
cp -a /etc/fail2ban "$T/f2bcfg"
F2B_JAIL=$T/f2bcfg/jail.d/tunnel-dropbear.local; F2B_FILTER=$T/f2bcfg/filter.d/tunnel-dropbear.conf
fail2ban_dropbear
expected=$(grep -cE "Bad password attempt for .* from [0-9.]+|Exit before auth from <[0-9.]+:" "$T/syslog.log")
ours=$(fail2ban-regex "$T/syslog.log" "$F2B_FILTER" 2>&1 | sed -n 's/.*Lines: .* \([0-9]*\) matched.*/\1/p')
assert_eq "filter kita menangkap semua kegagalan bermuatan IP" "$ours" "$expected"
if [[ -f /etc/fail2ban/filter.d/dropbear.conf ]]; then
  stock=$(fail2ban-regex "$T/syslog.log" "$T/f2bcfg/filter.d/dropbear.conf" 2>&1 | sed -n 's/.*Lines: .* \([0-9]*\) matched.*/\1/p')
  assert_true "filter kita menangkap lebih banyak daripada filter bawaan ($ours > $stock)" '(( ours > stock ))'
fi
# jail + filter hasil script diterima fail2ban asli
out=$(command fail2ban-client -c "$T/f2bcfg" -t 2>&1)
assert_contains "fail2ban asli menerima jail + filter buatan script" "$out" "configuration test is successful"
finish
