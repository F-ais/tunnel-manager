#!/usr/bin/env bash
# Uji: watchdog, backup otomatis, uninstall
source "$(dirname "$0")/helpers.sh"; setup
SSHWS_BIN=$T/sshws.py; SSHWS_UNIT=$T/sshws.service; BIN=$T/tunnel; : > "$BIN"; CRON_FILE=$T/cron; BACKUP_PASS=$BASE/backup.pass; LOCK=$T/lock
SSHD_DROPIN=$T/99.conf; XRAY_LOGROTATE=$T/rot; CERT_HOOK=$T/hook; ROOT_KEYS=$T/keys
NGINX_DEFAULT=$T/default; NGINX_DEFAULT_LINK=$T/default.link
SENT=$T/sent; : > "$SENT"; tg_send() { echo "$1" >> "$SENT"; }

echo "● Watchdog"
# DOWN berisi layanan mati; restart menghidupkannya kecuali ada di STUCK
systemctl() {
  echo "systemctl $*" >> "$CALLS"
  case $1 in
    is-active)  [[ " $DOWN " != *" ${*: -1} "* ]];;
    is-enabled) [[ " $DISABLED " != *" ${*: -1} "* ]];;
    restart)    [[ " $STUCK " == *" $2 "* ]] || DOWN=${DOWN//$2/};;
  esac
}
DOWN="xray"; STUCK=""; DISABLED=""; watchdog_check
assert_contains "layanan mati di-restart" "$(cat "$CALLS")" "systemctl restart xray"
assert_contains "alert pemulihan" "$(cat "$SENT")" "xray sempat mati"
DOWN="nginx"; STUCK="nginx"; : > "$SENT"; watchdog_check; watchdog_check
assert_eq "alert gagal hanya sekali per jam" "$(grep -c 'nginx MATI' "$SENT")" 1
DOWN="dropbear"; STUCK=""; DISABLED="dropbear"; : > "$CALLS"; watchdog_check
assert_not_contains "layanan disabled dibiarkan" "$(cat "$CALLS")" "restart dropbear"
DOWN="ssh sshd"; DISABLED=""; : > "$CALLS"; watchdog_check
assert_not_contains "ssh.socket aktif dianggap hidup" "$(cat "$CALLS")" "restart ssh"
DOWN="xray"; WATCHDOG=off; : > "$CALLS"; watchdog_check
assert_eq "watchdog off tidak melakukan apa pun" "$(cat "$CALLS")" ""
DOWN=""; WATCHDOG=""

echo "● Backup otomatis"
autobackup_run >/dev/null 2>&1; assert_eq "tanpa passphrase gagal" "$?" 1
backup_auto >/dev/null 2>&1 <<< $'4\npassword123\npassword123\nn'
assert_contains "jadwal masuk cron" "$(cat "$CRON_FILE")" "17 4 * * * root $BIN autobackup"
assert_contains "watchdog masuk cron" "$(cat "$CRON_FILE")" "$BIN watchdog"
assert_eq "izin passphrase 600" "$(stat -c %a "$BACKUP_PASS")" 600
for i in $(seq 1 9); do f=$BACKUP_DIR/auto-backup-202001$i; : > "$f"; touch -d "2020-01-0$i" "$f"; done
autobackup_run >/dev/null 2>&1
assert_eq "rotasi 7 backup otomatis" "$(ls "$BACKUP_DIR"/auto-backup-* | wc -l)" 7
assert_true "berkas terenkripsi" 'ls "$BACKUP_DIR"/auto-backup-*.enc >/dev/null'
f=$(ls -1t "$BACKUP_DIR"/auto-backup-*.enc | head -1)
list=$(printf password123 | openssl enc -d -aes-256-cbc -pbkdf2 -in "$f" -pass stdin | tar -tz)
assert_not_contains "passphrase tidak ikut di-backup" "$list" "backup.pass"
autobackup_off
assert_not_contains "off: jadwal dihapus" "$(cat "$CRON_FILE")" "autobackup"
assert_true "off: passphrase dihapus" '[[ ! -e $BACKUP_PASS ]]'

echo "● Uninstall"
echo "andi|$FAR|2|active" > "$SSHDB"; printf 'andi\nadmin\n' > "$SYSUSERS"; conf_set DOMAIN vpn.contoh.com
for f in "$NGINX_CONF" "$SSHD_DROPIN" "$F2B_JAIL" "$CRON_FILE"; do echo x > "$f"; done
uninstall_all >/dev/null 2>&1 <<< "tidak"
assert_true "batal: data utuh" '[[ -f $SSHDB && -f $CRON_FILE ]]'
: > "$CALLS"; uninstall_all --yes >/dev/null 2>&1
assert_contains "user tunnel dihapus" "$(cat "$CALLS")" "userdel -f andi"
assert_not_contains "user sistem aman" "$(cat "$CALLS")" "userdel -f admin"
assert_true "berkas dilepas" '[[ ! -e $BASE && ! -e $NGINX_CONF && ! -e $F2B_JAIL && ! -e $CRON_FILE && ! -e $BIN ]]'
assert_true "tanpa SSH key: drop-in dipertahankan" '[[ -f $SSHD_DROPIN ]]'
assert_true "backup pre-uninstall ada" 'ls "$BACKUP_DIR"/pre-uninstall-* >/dev/null'
assert_contains "ufw 443 ditutup" "$(cat "$CALLS")" "ufw delete allow 443/tcp"
assert_not_contains "ufw port SSH tidak disentuh" "$(cat "$CALLS")" "delete allow 22/tcp"
finish
