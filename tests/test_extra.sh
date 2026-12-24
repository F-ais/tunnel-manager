#!/usr/bin/env bash
# Uji: reset bulanan, batas IP, laporan, log, limit SSH-WS
source "$(dirname "$0")/helpers.sh"; setup
SENT=$T/sent; : > "$SENT"; tg_send() { echo "$1" >> "$SENT"; }
U1=11111111-1111-1111-1111-111111111111
echo "vless|siti|$U1|$FAR|quota|100|150" > "$XDB"
echo "● Reset bulanan"
echo "siti|1|2000-01" > "$RESETDB"; quota_reset_run >/dev/null 2>&1
assert_eq "pemakaian kembali 0" "$(db_get "$XDB" 2 siti 7)" 0
assert_eq "akun aktif lagi" "$(db_get "$XDB" 2 siti 5)" active
assert_eq "klien kembali di config" "$(xclients vless-ws)" siti
db_upd "$XDB" 2 siti 7 50; quota_reset_run >/dev/null 2>&1
assert_eq "hanya sekali per bulan" "$(db_get "$XDB" 2 siti 7)" 50
U=siti; quota_reset_ask >/dev/null <<< 1
assert_eq "atur tanggal: reset pertama bulan depan" "$(cat "$RESETDB")" "siti|1|$(date +%Y-%m)"
echo "● Batas IP"
ip_limit_ask >/dev/null <<< 1
now=$(date '+%Y/%m/%d %H:%M:%S')
for ip in 198.51.100.1 198.51.100.2 198.51.100.1; do echo "$now from $ip:0 accepted tcp:x:443 [vless-ws >> direct] email: siti"; done > "$XLOG"
assert_eq "hitung IP unik" "$(ip_count siti)" 2
ip_limit_run; ip_limit_run
assert_eq "notifikasi sekali per jam" "$(grep -c 'dipakai dari 2 IP' "$SENT")" 1
assert_eq "akun tidak dikunci" "$(db_get "$XDB" 2 siti 5)" active
xray_del_core siti >/dev/null 2>&1
assert_eq "hapus akun membersihkan pengaturan" "$(cat "$RESETDB" "$IPDB")" ""
echo "● Laporan"
y=$(date -d '-1 day' +%F); soon=$(date -d '+1 day' +%F)
echo "$y|2048" > "$TRAFFIC"; printf '%s:budi|1024\n%s:ani|1048576\n' "$y" "$y" > "$USAGE"; echo "andi|$soon|2|active" > "$SSHDB"
r=$(report_text 1)
assert_contains "total trafik" "$r" "2.00 KB"
assert_contains "akun terbesar di urutan pertama" "$(grep -A1 'terbesar' <<<"$r" | tail -1)" "ani"
assert_contains "hampir kadaluarsa" "$r" "SSH andi"
CRON_FILE=$T/cron; BIN=$T/tunnel; conf_set REPORT weekly; write_cron
assert_contains "cron mingguan" "$(cat "$CRON_FILE")" "7 7 * * 1 root $BIN report"
echo "● Log & Nginx"
echo "halo-log" > "$LOG"; assert_contains "log script tampil" "$(log_show 7)" "halo-log"
has_ipv6() { return 1; }; write_nginx full
assert_contains "zona limit" "$(head -1 "$NGINX_CONF")" 'limit_req_zone $binary_remote_addr zone=sshws'
assert_not_contains "Xray tidak dibatasi" "$(sed -n '/location \/vless/,/}/p' "$NGINX_CONF")" limit_req
finish
