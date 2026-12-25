#!/usr/bin/env bash
# Uji: restart layanan, ganti domain (sukses, gagal -> rollback, validasi)
source "$(dirname "$0")/helpers.sh"; setup
echo "● Layanan: restart, ganti domain"

svc_restart_all >/dev/null 2>&1
c=$(cat "$CALLS")
for s in dropbear nginx xray fail2ban cron; do assert_contains "restart semua: $s" "$c" "systemctl restart $s"; done
assert_contains "restart semua: ssh hanya reload (sesi aman)" "$c" "systemctl reload"
assert_not_contains "restart semua: ssh tidak di-restart" "$c" "systemctl restart ssh"
: > "$CALLS"; printf '99\n' | svc_restart_one >/dev/null 2>&1
assert_eq "restart satu: nomor salah ditolak" "$(cat "$CALLS")" ""

# ---- ganti domain ----
conf_set DOMAIN lama.contoh.com; DOMAIN=lama.contoh.com; write_nginx full
printf 'baru.contoh.com\ny\nn\n' | svc_domain >/dev/null 2>&1
assert_eq "domain: tersimpan di conf" "$(grep '^DOMAIN=' "$CONF")" "DOMAIN=baru.contoh.com"
assert_contains "domain: nginx memakai server_name baru" "$(cat "$NGINX_CONF")" "server_name baru.contoh.com;"
assert_contains "domain: sertifikat baru dipakai" "$(cat "$NGINX_CONF")" "live/baru.contoh.com/fullchain.pem"
assert_contains "domain: certbot dipanggil untuk domain baru" "$(cat "$CALLS")" "-d baru.contoh.com"

# gagal ambil sertifikat -> rollback
DOMAIN=lama.contoh.com; conf_set DOMAIN lama.contoh.com; write_nginx full; cp "$NGINX_CONF" "$T/sebelum.conf"
CERT_RC=1; out=$(printf 'gagal.contoh.com\ny\n' | svc_domain 2>&1 | strip); CERT_RC=0
assert_contains "domain gagal: pesan kesalahan" "$out" "Gagal mengambil sertifikat"
assert_true "domain gagal: nginx.conf dikembalikan persis" 'diff -q "$T/sebelum.conf" "$NGINX_CONF" >/dev/null'
assert_eq "domain gagal: conf tidak berubah" "$(grep '^DOMAIN=' "$CONF")" "DOMAIN=lama.contoh.com"

out=$(printf 'bukan_domain\n' | svc_domain 2>&1 | strip)
assert_contains "domain: format tidak valid ditolak" "$out" "tidak valid"
out=$(printf 'lama.contoh.com\n' | svc_domain 2>&1 | strip)
assert_contains "domain: sama dengan sekarang ditolak" "$out" "Sama dengan"

# ---- Nginx: baris IPv6 hanya bila kernel mendukung (VPS tanpa IPv6 gagal start jika ada 'listen [::]') ----
DOMAIN=lama.contoh.com
has_ipv6() { return 1; }; write_nginx full
assert_not_contains "tanpa IPv6: tidak ada 'listen [::]'" "$(cat "$NGINX_CONF")" "[::]"
assert_contains "tanpa IPv6: tetap listen 80 & 443" "$(cat "$NGINX_CONF")" "listen 443 ssl http2;"
has_ipv6() { return 0; }; write_nginx full
assert_contains "dengan IPv6: listen [::]:80" "$(cat "$NGINX_CONF")" "listen [::]:80;"
assert_contains "dengan IPv6: listen [::]:443" "$(cat "$NGINX_CONF")" "listen [::]:443 ssl http2;"
assert_contains "lokasi WS: X-Forwarded-For dari \$remote_addr (anti-spoof)" "$(cat "$NGINX_CONF")" 'proxy_set_header X-Forwarded-For $remote_addr;'
for path in vless vmess trojan ssh-ws; do assert_contains "lokasi /$path ada" "$(cat "$NGINX_CONF")" "location /$path {"; done
blok80=$(awk '/listen 443/{exit} {print}' "$NGINX_CONF")
for p in vless vmess trojan; do assert_contains "port 80: /$p tersedia" "$blok80" "location /$p {"; done

# ---- Dropbear: validasi port ----
USED_PORTS=" 8080 "; port_in_use() { [[ $USED_PORTS == *" $1 "* ]]; }
chk() { dropbear_ports_check "$1" "$2" >/dev/null 2>&1; }
assert_true  "port valid & bebas diterima"              'chk 2222 2223'
assert_true  "port Dropbear saat ini boleh dipakai ulang" 'chk 109 2223'
assert_true  "port sama ditolak"                        '! chk 2222 2222'
assert_true  "port bukan angka ditolak"                 '! chk abc 2223'
assert_true  "port 0 ditolak"                           '! chk 0 2223'
assert_true  "port > 65535 ditolak"                     '! chk 70000 2223'
assert_true  "port 443 (Nginx) ditolak"                 '! chk 443 2223'
assert_true  "port 80 ditolak"                          '! chk 2222 80'
assert_true  "port SSH (22) ditolak"                    '! chk 22 2223'
assert_true  "port internal Xray ditolak"               '! chk 10001 2223'
assert_true  "port yang sedang dipakai proses lain ditolak" '! chk 8080 2223'

# ---- Dropbear: ganti port ----
: > "$CALLS"; DB_PORTS=(109 143)
svc_dropbear < <(printf '2222\n2223\n') >/dev/null 2>&1   # di shell yang sama (bukan pipe) agar DB_PORTS terlihat
assert_eq "ganti port: DB_PORTS baru" "${DB_PORTS[*]}" "2222 2223"
assert_contains "ganti port: /etc/default/dropbear" "$(cat "$DROPBEAR_DEFAULT")" 'DROPBEAR_PORT=2222'
assert_contains "ganti port: port kedua lewat -p" "$(cat "$DROPBEAR_DEFAULT")" 'DROPBEAR_EXTRA_ARGS="-p 2223"'
assert_contains "ganti port: tersimpan di conf" "$(grep '^DROPBEAR_PORTS=' "$CONF")" "2222"
assert_contains "ganti port: Dropbear di-restart" "$(cat "$CALLS")" "systemctl restart dropbear"
assert_contains "ganti port: ufw membuka port baru" "$(cat "$CALLS")" "ufw allow 2222/tcp"
assert_contains "ganti port: ufw menutup port lama" "$(cat "$CALLS")" "ufw delete allow 109/tcp"
assert_contains "ganti port: jail fail2ban ikut berubah" "$(cat "$F2B_JAIL")" "port         = 2222,2223"
assert_contains "ganti port: tercatat di log" "$(cat "$LOG")" "Port Dropbear diubah: 109 143 -> 2222 2223"
# load_db_ports membaca kembali dari conf (simulasi menu dibuka lagi)
DB_PORTS=(109 143); DROPBEAR_PORTS="2222 2223"; load_db_ports
assert_eq "load_db_ports: membaca pilihan tersimpan" "${DB_PORTS[*]}" "2222 2223"
DB_PORTS=(109 143); DROPBEAR_PORTS="abc"; load_db_ports;     assert_eq "load_db_ports: nilai rusak diabaikan" "${DB_PORTS[*]}" "109 143"
DROPBEAR_PORTS="1 2 3"; load_db_ports;                       assert_eq "load_db_ports: jumlah salah diabaikan" "${DB_PORTS[*]}" "109 143"

# ---- Dropbear gagal start dengan port baru -> pulihkan ----
DB_PORTS=(2222 2223); write_dropbear_conf; before=$(cat "$DROPBEAR_DEFAULT"); conf_set DROPBEAR_PORTS "2222 2223"
DROPBEAR_FAIL=1; svc_dropbear < <(printf '3000\n3001\n') >"$T/out.txt" 2>&1; unset DROPBEAR_FAIL; out=$(strip < "$T/out.txt")
assert_contains "gagal start: pesan pemulihan" "$out" "mengembalikan port lama"
assert_eq "gagal start: DB_PORTS kembali" "${DB_PORTS[*]}" "2222 2223"
assert_eq "gagal start: berkas konfigurasi kembali" "$(cat "$DROPBEAR_DEFAULT")" "$before"
assert_contains "gagal start: conf tidak berubah" "$(grep '^DROPBEAR_PORTS=' "$CONF")" "2222"
: > "$CALLS"; out=$(printf '\n\n' | svc_dropbear 2>&1 | strip)
assert_contains "Enter-Enter: tidak ada perubahan" "$out" "Tidak ada perubahan"
assert_not_contains "tidak ada perubahan: tanpa restart" "$(cat "$CALLS")" "restart dropbear"

# ---- ufw: 'inactive' tidak boleh dianggap aktif ----
UFW_STATE=inactive; assert_true "ufw inactive tidak dianggap aktif" '! ufw_active'
UFW_STATE=active;   assert_true "ufw active terdeteksi" 'ufw_active'

# ---- fail2ban: jail & filter ----
DB_PORTS=(109 143); fail2ban_dropbear
for kv in "enabled      = true" "filter       = tunnel-dropbear" "port         = 109,143" "backend      = systemd" "journalmatch = SYSLOG_IDENTIFIER=dropbear" "maxretry     = 8"; do
  assert_contains "jail: $kv" "$(cat "$F2B_JAIL")" "$kv"
done
assert_contains "filter: menangkap 'Bad password attempt'" "$(cat "$F2B_FILTER")" "[Bb]ad (PAM )?password attempt"
assert_contains "filter: menangkap 'Exit before auth' (tanpa IP di baris nonexistent user)" "$(cat "$F2B_FILTER")" "Exit before auth from <<HOST>"
assert_contains "fail2ban dimuat ulang" "$(cat "$CALLS")" "reload fail2ban"
finish
