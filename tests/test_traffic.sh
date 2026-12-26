#!/usr/bin/env bash
# Uji: akumulasi trafik, total harian, trafik per akun, pemangkasan data lama
source "$(dirname "$0")/helpers.sh"; setup
echo "● Trafik: collect, harian, per akun, tampilan"

assert_eq "hb: 1 GiB"       "$(hb 1073741824)" "1.00 GB"
assert_eq "hb: 0"           "$(hb 0)" "0.00 B"
assert_eq "gb2b: 1.5 GB"    "$(gb2b 1.5)" 1610612736
assert_eq "qtxt: tanpa batas" "$(qtxt 0 1073741824)" "1.00 GB / unlimited"
assert_eq "qtxt: ada kuota" "$(qtxt 2147483648 1073741824)" "1.00 GB / 2.00 GB"

printf "vless|siti|U1|%s|active|0|0\ntrojan|rudi|U2|%s|active|0|0\nvmess|dewi|U3|%s|active|0|0\n" "$FAR" "$FAR" "$FAR" > "$XDB"
# riwayat enam hari + satu data usang (20 hari) yang harus terpangkas
for i in 5 4 3 2 1; do
  echo "$(date -d "-$i days" +%F):siti|$((i * 300000000))" >> "$USAGE"
  echo "$(date -d "-$i days" +%F):rudi|$((i * 50000000))"  >> "$USAGE"
done
echo "$(date -d '-20 days' +%F):siti|999" >> "$USAGE"

XOUT='{"stat":[{"name":"user>>>siti>>>traffic>>>uplink","value":"1073741824"},{"name":"user>>>siti>>>traffic>>>downlink","value":"2147483648"},{"name":"user>>>rudi>>>traffic>>>downlink","value":"104857600"},{"name":"user>>>ghost>>>traffic>>>uplink","value":"5"},{"name":"inbound>>>x>>>traffic>>>uplink","value":"7"}]}'
xray_collect; xray_collect
T0=$(today)
assert_eq "collect: pemakaian siti (2 run x 3 GiB)" "$(db_get "$XDB" 2 siti 7)" 6442450944
assert_eq "collect: pemakaian rudi" "$(db_get "$XDB" 2 rudi 7)" 209715200
assert_eq "collect: akun tanpa trafik tidak berubah" "$(db_get "$XDB" 2 dewi 7)" 0
assert_eq "usage harian per akun siti" "$(db_get "$USAGE" 1 "$T0:siti" 2)" 6442450944
assert_true "usage: akun hantu (sudah dihapus) tidak dicatat" '! db_has "$USAGE" 1 "$T0:ghost"'
assert_eq "total harian = semua stat user (2 run)" "$(traffic_get "$T0")" "$(( (1073741824 + 2147483648 + 104857600 + 5) * 2 ))"
assert_eq "data 20 hari lalu terpangkas" "$(grep -c "$(date -d '-20 days' +%F)" "$USAGE")" 0
assert_eq "trafik kemarin default 0" "$(traffic_get "$(date -d yesterday +%F)")" 0

# riwayat total dibatasi 14 baris
: > "$TRAFFIC"; for i in $(seq 20 -1 1); do echo "$(date -d "-$i days" +%F)|$i" >> "$TRAFFIC"; done
traffic_add 1000
assert_eq "traffic.db dipangkas 14 baris" "$(grep -c . "$TRAFFIC")" 14

# ---- tampilan trafik per akun ----
out=$(printf 'siti\n' | xray_top 2>&1 | strip | sed 's/^ //')
assert_contains "top: header kolom" "$out" "USERNAME"
first=$(grep -E "^ ?[0-9]+\. (siti|rudi|dewi) " <<<"$out" | head -1 | awk '{print $2}')
last=$(grep -E "^ ?[0-9]+\. (siti|rudi|dewi) " <<<"$out" | tail -1 | awk '{print $2}')
assert_eq "top: terurut, terbesar di atas" "$first" siti
assert_eq "top: terkecil di bawah" "$last" dewi
assert_eq "top: riwayat 7 hari tampil (7 baris bar)" "$(grep -cE '^[0-9]{2}-[0-9]{2} (━|─)' <<<"$out")" 7
out=$(printf 'tidak_ada\n' | xray_top 2>&1 | strip)
assert_contains "top: akun tak dikenal ditolak" "$out" "tidak ditemukan"
finish
