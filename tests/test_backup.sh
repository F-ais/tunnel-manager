#!/usr/bin/env bash
# Uji: backup (enkripsi), restore lengkap, validasi, rotasi
source "$(dirname "$0")/helpers.sh"; setup
echo "● Backup & restore"

# ---- "VPS lama" ----
printf "andi|%s|2|active\nbudi|%s|1|locked\nsari|%s|2|active\nadmin|%s|1|active\n" "$FAR" "$FAR" "$FAR" "$FAR" > "$SSHDB"
printf "andi\nbudi\nsari\nadmin\n" > "$SYSUSERS"
printf "vless|siti|11111111-1111-1111-1111-111111111111|%s|active|0|0\ntrojan|rudi|rahasia|%s|active|0|0\n" "$FAR" "$FAR" > "$XDB"
xray_sync >/dev/null 2>&1
echo "$(today)|123456" > "$TRAFFIC"; echo "tr1|ssh|9999999999" > "$TRIALDB"; echo "$(today):siti|12345" > "$USAGE"
conf_set DOMAIN lama.contoh.com; conf_set TG_TOKEN "123456:ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijk"; conf_set TG_CHAT 999; conf_set MOTD off

backup_make "rahasia"; ENC=$BK_FILE
assert_true "backup terenkripsi: berekstensi .enc" '[[ $ENC == *.tar.gz.enc ]]'
assert_eq   "backup: izin file 600" "$(stat -c %a "$ENC")" 600
assert_eq   "backup: izin folder 700" "$(stat -c %a "$BACKUP_DIR")" 700
list=$(printf 'rahasia' | openssl enc -d -aes-256-cbc -pbkdf2 -in "$ENC" -pass stdin | tar -tz | sort | tr '\n' ' ')
for f in ssh.db xray.db traffic.db trial.db usage.db tunnel.conf ssh-shadow.txt backup-info.txt; do
  assert_contains "isi backup memuat $f" "$list" "$f"
done
backup_make "" pre-x; assert_true "backup tanpa enkripsi: .tar.gz" '[[ $BK_FILE == *.tar.gz ]]'; rm -f "$BACKUP_DIR"/pre-x*

# ---- "VPS baru" ----
printf "lama|%s|2|active\n" "$FAR" > "$SSHDB"; printf "lama\nadmin\n" > "$SYSUSERS"   # admin = user sistem biasa
printf "vless|zzz|99999999-9999-9999-9999-999999999999|%s|active|0|0\n" "$FAR" > "$XDB"
: > "$TRAFFIC"; : > "$TRIALDB"; rm -f "$USAGE"; : > "$CALLS"; fresh_xray_config; xray_patch >/dev/null 2>&1
conf_set DOMAIN baru.contoh.com; conf_set TG_TOKEN ""; conf_set TG_CHAT ""; DOMAIN=baru.contoh.com

out=$(printf '1\nsalah\n' | backup_restore 2>&1 | strip)
assert_contains "restore: passphrase salah ditolak" "$out" "Passphrase salah"
assert_true "restore: passphrase salah tidak mengubah data" 'db_has "$SSHDB" 1 lama'
out=$(printf '1\nrahasia\ntidak\n' | backup_restore 2>&1 | strip)
assert_contains "restore: dibatalkan bila bukan YA" "$out" "Dibatalkan"
assert_true "restore: dibatalkan tidak mengubah data" 'db_has "$SSHDB" 1 lama'
echo "sampah" > "$T/x.tar.gz"
out=$(printf '%s\n' "$T/x.tar.gz" | backup_restore 2>&1 | strip)
assert_contains "restore: berkas tidak valid ditolak" "$out" "tidak valid"

printf '1\nrahasia\nYA\n' | backup_restore >/dev/null 2>&1
assert_eq "restore: akun SSH dipulihkan (admin dilewati)" "$(cut -d'|' -f1 "$SSHDB" | sort | tr '\n' ' ')" "andi budi sari "
assert_contains "restore: akun tunnel lama dihapus" "$(cat "$CALLS")" "userdel -f lama"
assert_contains "restore: user baru dibuat tanpa shell" "$(cat "$CALLS")" "useradd -M -s /usr/sbin/nologin"
assert_contains "restore: password dipulihkan dari hash" "$(cat "$CALLS")" 'H_andi andi'
assert_not_contains "restore: user sistem 'admin' tidak disentuh" "$(cat "$CALLS")" "usermod -p \$6\$s\$H_admin"
assert_eq "restore: status locked terbawa" "$(db_get "$SSHDB" 1 budi 4)" locked
assert_eq "restore: akun Xray dari backup (zzz hilang)" "$(cut -d'|' -f2 "$XDB" | sort | tr '\n' ' ')" "rudi siti "
assert_eq "restore: klien vless di config" "$(xclients vless-ws)" "siti"
assert_eq "restore: klien trojan di config" "$(xclients trojan-ws)" "rudi"
assert_eq "restore: riwayat trafik" "$(grep -c . "$TRAFFIC")" 1
assert_eq "restore: trial.db" "$(cat "$TRIALDB")" "tr1|ssh|9999999999"
assert_eq "restore: usage.db" "$(cat "$USAGE")" "$(today):siti|12345"
assert_eq "restore: DOMAIN VPS baru TIDAK ditimpa" "$(grep '^DOMAIN=' "$CONF")" "DOMAIN=baru.contoh.com"
assert_eq "restore: chat ID Telegram dipulihkan" "$(grep '^TG_CHAT=' "$CONF")" "TG_CHAT=999"
assert_eq "restore: pengaturan MOTD dipulihkan" "$(grep '^MOTD=' "$CONF")" "MOTD=off"
assert_true "restore: cadangan pre-restore dibuat" 'ls "$BACKUP_DIR"/pre-restore-* >/dev/null 2>&1'

# ---- keamanan: isi konfigurasi tidak boleh dieksekusi ----
printf 'TG_TOKEN=$(touch %s/PWNED)\n' "$T" > "$T/evil.conf"
assert_eq "conf berbahaya ditolak (nilai kosong)" "$(_conf_val "$T/evil.conf" TG_TOKEN)" ""
assert_true "conf berbahaya tidak dieksekusi" '[[ ! -e $T/PWNED ]]'

# ---- rotasi: simpan 10 backup terbaru ----
rm -f "$BACKUP_DIR"/tunnel-backup-*
for i in $(seq 1 12); do f=$(printf '%s/tunnel-backup-202001%02d-000000.tar.gz' "$BACKUP_DIR" "$i"); : > "$f"; touch -d "2020-01-$(printf '%02d' "$i")" "$f"; done
backup_make ""
assert_eq "rotasi: maksimal 10 backup" "$(ls "$BACKUP_DIR"/tunnel-backup-* | wc -l)" 10
finish
