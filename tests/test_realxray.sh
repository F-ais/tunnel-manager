#!/usr/bin/env bash
# Uji integrasi dengan Xray ASLI. Otomatis dilewati bila binary Xray tidak tersedia.
#   - konfigurasi hasil script divalidasi oleh Xray sungguhan (bukan mock)
#   - server+klien lokal: lalu lintas VLESS+WS, statistik kuota, IP asli (X-Forwarded-For), jalur SSH-WS
# Menjalankan:  XRAY_BIN=/path/ke/xray bash tests/test_realxray.sh   (atau taruh xray di PATH)
source "$(dirname "$0")/helpers.sh"; setup
echo "● Integrasi dengan Xray asli"
XBIN=${XRAY_BIN:-$(type -P xray)}
if [[ -z $XBIN || ! -x $XBIN ]] || ! "$XBIN" version >/dev/null 2>&1; then
  echo "  - binary Xray tidak ditemukan (isi XRAY_BIN=/path/xray). Dilewati."; exit 0
fi
for dd in "${XRAY_LOCATION_ASSET:-}" "$(dirname "$XBIN")" /usr/local/share/xray /usr/share/xray; do
  if [[ -n $dd && -f $dd/geoip.dat ]]; then export XRAY_LOCATION_ASSET=$dd; break; fi
done
[[ -n ${XRAY_LOCATION_ASSET:-} ]] || { echo "  - geoip.dat tidak ditemukan. Dilewati."; exit 0; }
unset -f xray curl exec; xray() { "$XBIN" "$@"; }   # curl/exec asli (helpers memakai versi tiruan)
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy
echo "  Xray: $(xray version | head -1)"
PIDS=""; trap 'kill $PIDS 2>/dev/null; rm -rf "$T"' EXIT

# ---- 1) konfigurasi dasar persis seperti di install_all ----
awk '/cat > "\$XCFG" <<'"'"'EOF'"'"'/{f=1;next} f&&/^EOF$/{exit} f' "$ROOT/tunnel.sh" \
  | jq --arg a "$T/real_access.log" --arg e "$T/real_error.log" '.log.access=$a | .log.error=$e' > "$XCFG"
XLOG=$T/real_access.log; : > "$XLOG"
assert_contains "konfigurasi dasar install_all diterima Xray asli" "$(xray run -test -config "$XCFG" 2>&1)" "Configuration OK"

# ---- 2) operasi konfigurasi script melewati validator asli ----
assert_true "xray_patch diterima Xray asli"        'xray_patch >/dev/null 2>&1'
assert_true "torrent_set on diterima Xray asli"    'torrent_set on >/dev/null 2>&1'
UUID=11111111-2222-3333-4444-555555555555
assert_true "xray_client_add vless diterima"       'xray_client_add vless siti "$UUID" >/dev/null 2>&1'
assert_true "xray_client_add vmess diterima"       'xray_client_add vmess dewi "$(cat /proc/sys/kernel/random/uuid)" >/dev/null 2>&1'
assert_true "xray_client_add trojan diterima"      'xray_client_add trojan rudi "$(cat /proc/sys/kernel/random/uuid)" >/dev/null 2>&1'
printf "vless|siti|%s|%s|active|0|0\nvmess|dewi|U2|%s|active|0|0\ntrojan|rudi|U3|%s|active|0|0\n" "$UUID" "$FAR" "$FAR" "$FAR" > "$XDB"
assert_true "xray_sync diterima Xray asli"         'xray_sync >/dev/null 2>&1'
assert_true "xray_reset diterima Xray asli"        'printf "dewi\ny\n" | xray_reset >/dev/null 2>&1'
assert_true "torrent off lalu on diterima"         'torrent_set off >/dev/null 2>&1 && torrent_set on >/dev/null 2>&1'
assert_eq   "sockopt trustedXForwardedFor di 4 inbound WS" "$(jq '[.inbounds[]|select(.streamSettings.sockopt.trustedXForwardedFor==["X-Forwarded-For"])]|length' "$XCFG")" 4
assert_contains "konfigurasi akhir valid" "$(xray run -test -config "$XCFG" 2>&1)" "Configuration OK"

# ---- 3) server + klien lokal ----
for pt in 10001 10002 10003 10004 10085 11080 18080 18081; do
  if (exec 3<>/dev/tcp/127.0.0.1/$pt) 2>/dev/null; then echo "  - port $pt sedang dipakai; uji lalu lintas dilewati."; finish; exit $?; fi
done
command -v python3 >/dev/null && command -v curl >/dev/null || { echo "  - butuh python3 & curl; uji lalu lintas dilewati."; finish; exit $?; }
mkdir -p "$T/www"; head -c 3000000 /dev/zero > "$T/www/big.bin"
# Khusus uji: izinkan tujuan loopback pada freedom (Xray memblokirnya secara bawaan) & arahkan SSH-WS ke server echo
jq --argjson ep 18081 '(.inbounds[]|select(.tag=="ssh-ws").settings.port)=$ep
   | (.outbounds[]|select(.tag=="direct")).settings={finalRules:[{action:"allow"}]}
   | .routing.rules |= map(select(.ip==null))' "$XCFG" > "$T/server.json"
cat > "$T/client.json" <<J
{"log":{"loglevel":"warning"},"inbounds":[{"listen":"127.0.0.1","port":11080,"protocol":"socks","settings":{"udp":false}}],
 "outbounds":[{"protocol":"vless","settings":{"vnext":[{"address":"127.0.0.1","port":10001,"users":[{"id":"$UUID","encryption":"none"}]}]},
 "streamSettings":{"network":"ws","wsSettings":{"path":"/vless","headers":{"X-Forwarded-For":"203.0.113.77"}}}}]}
J
"$XBIN" run -config "$T/server.json" >"$T/server.out" 2>&1 & PIDS+=" $!"   # langsung ke binary agar $! = PID Xray
(cd "$T/www" && exec python3 -m http.server 18080 --bind 127.0.0.1 >/dev/null 2>&1) & PIDS+=" $!"
python3 -c '
import socketserver
class H(socketserver.BaseRequestHandler):
    def handle(self):
        while True:
            d=self.request.recv(4096)
            if not d: break
            self.request.sendall(d)
socketserver.ThreadingTCPServer.allow_reuse_address=True
socketserver.ThreadingTCPServer(("127.0.0.1",18081),H).serve_forever()' & PIDS+=" $!"
sleep 2
"$XBIN" run -config "$T/client.json" >"$T/client.out" 2>&1 & PIDS+=" $!"
sleep 2

res=$(curl -s -m 20 -x socks5h://127.0.0.1:11080 -o /dev/null -w '%{http_code} %{size_download}' http://127.0.0.1:18080/big.bin)
assert_eq "VLESS+WS: unduhan 3 MB lewat Xray berhasil" "$res" "200 3000000"
ws=$(python3 - <<'PY'
import socket, os, base64
s=socket.create_connection(("127.0.0.1",10004),timeout=5)
key=base64.b64encode(os.urandom(16)).decode()
s.sendall(("GET /ssh-ws HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\nX-Forwarded-For: 198.51.100.9\r\n\r\n"%key).encode())
h=s.recv(4096).split(b"\r\n")[0].decode()
msg=b"SSH-2.0-OpenSSH_test\r\n"; m=os.urandom(4)
s.sendall(bytes([0x82,0x80|len(msg)])+m+bytes(b^m[i%4] for i,b in enumerate(msg)))
d=s.recv(4096); n=d[1]&0x7f
print(h, "ECHO_OK" if d[2:2+n]==msg else "ECHO_BEDA")
PY
)
assert_contains "SSH-WS: handshake WebSocket 101" "$ws" "101"
assert_contains "SSH-WS: data diteruskan ke tujuan (jalur sshd)" "$ws" "ECHO_OK"
sleep 1
raw=$(xray api statsquery -s "127.0.0.1:$API_PORT" -pattern "user>>>")
assert_contains "statistik user siti ada di Xray asli" "$raw" "user>>>siti>>>traffic>>>downlink"
expected=$(jq '[.stat[]?|(.value // 0)|tonumber]|add' <<<"$raw")
assert_contains "access.log memuat IP asli klien (X-Forwarded-For)" "$(cat "$XLOG")" "from 203.0.113.77"
assert_contains "access.log: SSH-WS juga memuat IP asli" "$(cat "$XLOG")" "from 198.51.100.9"
xray_collect
assert_eq "xray_collect: pemakaian = uplink + downlink statistik asli" "$(db_get "$XDB" 2 siti 7)" "$expected"
assert_true "pemakaian siti lebih dari 3 MB" '(( $(db_get "$XDB" 2 siti 7) > 3000000 ))'
assert_contains "xray_check: IP klien asli tampil" "$(xray_check 2>&1 | strip)" "203.0.113.77"
finish
