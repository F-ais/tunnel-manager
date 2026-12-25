#!/usr/bin/env bash
# Uji: akun trial, cron (kadaluarsa, kuota, batas login), reset SSH, atur kuota
source "$(dirname "$0")/helpers.sh"; setup
echo "● Akun: trial, cron, kuota, reset"
cron() { cron_job 2>/dev/null; }

# ---- trial SSH (3 jam) ----
printf '2\n' | ssh_trial >/dev/null 2>&1
SU=$(cut -d'|' -f1 "$TRIALDB" | head -1)
assert_true "trial SSH: nama trialNNNN" '[[ $SU =~ ^trial[0-9]{4}$ ]]'
assert_true "trial SSH: tercatat di ssh.db dan trial.db" 'db_has "$SSHDB" 1 "$SU" && db_has "$TRIALDB" 1 "$SU"'
assert_eq   "trial SSH: batas login 1" "$(db_get "$SSHDB" 1 "$SU" 3)" 1
diff=$(( $(db_get "$TRIALDB" 1 "$SU" 3) - $(date +%s) ))
assert_true "trial SSH: durasi 3 jam" '(( diff > 10780 && diff <= 10800 ))'
assert_contains "trial SSH: user sistem dibuat" "$(cat "$CALLS")" "useradd -M -s /usr/sbin/nologin"

# ---- trial Xray (vmess, 1 hari) ----
printf '1\n3\n' | xray_trial >/dev/null 2>&1
XU=$(grep '|xray|' "$TRIALDB" | cut -d'|' -f1)
assert_eq "trial Xray: protokol vmess" "$(db_get "$XDB" 2 "$XU" 1)" vmess
assert_eq "trial Xray: kuota 1 GB" "$(db_get "$XDB" 2 "$XU" 6)" 1073741824
assert_eq "trial Xray: masuk config" "$(xclients vmess-ws)" "$XU"
assert_contains "daftar akun menandai trial dengan *" "$(xray_list | strip)" "active*"

for k in 0 ""; do
  n=$(grep -c . "$XDB"); echo "$k" | xray_add >/dev/null 2>&1; rc=$?
  assert_eq "pilih protokol '$k' = kembali" "$rc $(grep -c . "$XDB")" "3 $n"
done
echo x | xray_add >/dev/null 2>&1; assert_eq "pilih protokol x = exit (kode 4)" "$?" 4
# ---- cron: trial belum habis tidak disentuh ----
cron
assert_true "cron: trial belum habis tetap ada" 'db_has "$SSHDB" 1 "$SU" && db_has "$XDB" 2 "$XU"'
# ---- cron: trial habis dihapus ----
sed -i "s/|[0-9]\{10\}\$/|$(( $(date +%s) - 10 ))/" "$TRIALDB"
cron
assert_true "cron: trial SSH habis dihapus" '! db_has "$SSHDB" 1 "$SU"'
assert_true "cron: trial Xray habis dihapus" '! db_has "$XDB" 2 "$XU"'
assert_eq   "cron: klien trial hilang dari config" "$(xclients vmess-ws)" ""
assert_eq   "cron: trial.db kosong" "$(grep -c . "$TRIALDB")" 0
assert_contains "cron: tercatat di log" "$(cat "$LOG")" "trial SSH habis"

# ---- trial diperpanjang -> akun biasa ----
printf '2\n' | ssh_trial >/dev/null 2>&1
T2=$(cut -d'|' -f1 "$TRIALDB" | head -1)
printf '%s\n30\n' "$T2" | ssh_renew >/dev/null 2>&1
assert_true "renew: status trial dilepas" '! is_trial "$T2"'
sed -i "s/|[0-9]\{10\}\$/|1/" "$TRIALDB" 2>/dev/null; cron
assert_true "renew: akun tetap ada setelah cron" 'db_has "$SSHDB" 1 "$T2"'

# ---- cron: akun biasa kadaluarsa ----
: > "$SSHDB"; : > "$XDB"; : > "$TRIALDB"; fresh_xray_config; xray_patch >/dev/null 2>&1
printf 'lawas|2020-01-01|2|active\nbaru|%s|2|active\n' "$FAR" > "$SSHDB"
printf 'vless|tua|U-TUA|2020-01-01|active|0|0\nvless|muda|U-MUDA|%s|active|0|0\n' "$FAR" > "$XDB"
xray_sync >/dev/null 2>&1; cron
assert_true "cron: SSH kadaluarsa dihapus, yang baru tetap" '! db_has "$SSHDB" 1 lawas && db_has "$SSHDB" 1 baru'
assert_true "cron: Xray kadaluarsa dihapus, yang muda tetap" '! db_has "$XDB" 2 tua && db_has "$XDB" 2 muda'
assert_eq   "cron: klien kadaluarsa hilang dari config" "$(xclients vless-ws)" "muda"

# ---- cron: batas login SSH ----
printf 'andi|%s|1|active\n' "$FAR" > "$SSHDB"; printf '101\n102\n' > "$T/sess_andi"; : > "$CALLS"
cron
assert_contains "cron: sesi diputus saat melebihi batas" "$(cat "$CALLS")" "pkill -KILL -u andi"
: > "$CALLS"; printf '101\n' > "$T/sess_andi"; cron
assert_not_contains "cron: satu sesi (sesuai batas) tidak diputus" "$(cat "$CALLS")" "pkill"

# ---- cron: kuota habis ----
: > "$XDB"; fresh_xray_config; xray_patch >/dev/null 2>&1
printf 'vless|boros|U-B|%s|active|1000|1000\nvless|hemat|U-H|%s|active|1000|10\n' "$FAR" "$FAR" > "$XDB"
xray_sync >/dev/null 2>&1; cron
assert_eq "cron: kuota habis -> status quota" "$(db_get "$XDB" 2 boros 5)" quota
assert_eq "cron: akun hemat tetap aktif" "$(db_get "$XDB" 2 hemat 5)" active
assert_eq "cron: klien kuota-habis dicabut dari config" "$(xclients vless-ws)" "hemat"
# ---- atur kuota: tambah kuota mengaktifkan kembali ----
printf 'boros\n2\n5\n' | xray_extra >/dev/null 2>&1
assert_eq "tambah kuota: status aktif lagi" "$(db_get "$XDB" 2 boros 5)" active
assert_eq "tambah kuota: kuota = 1000 + 5 GB" "$(db_get "$XDB" 2 boros 6)" "$(( 1000 + 5368709120 ))"
assert_eq "tambah kuota: klien kembali di config" "$(xclients vless-ws)" "hemat,boros"
printf 'boros\n3\n' | xray_extra >/dev/null 2>&1
assert_eq "reset pemakaian -> 0" "$(db_get "$XDB" 2 boros 7)" 0

# ---- reset password SSH ----
printf 'budi|%s|1|locked\n' "$FAR" > "$SSHDB"; echo budi >> "$SYSUSERS"; : > "$CALLS"
printf 'budi\ny\nBaruABC123\n' | ssh_reset >/dev/null 2>&1
assert_contains "ssh_reset: password diganti" "$(cat "$CALLS")" "budi:BaruABC123"
assert_contains "ssh_reset: akun terkunci tetap terkunci" "$(cat "$CALLS")" "usermod -L budi"
assert_contains "ssh_reset: sesi lama diputus" "$(cat "$CALLS")" "pkill -KILL -u budi"
finish
