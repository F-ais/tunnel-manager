#!/usr/bin/env bash
# Sesi Dropbear (proses milik root) harus terhitung per akun dari log.
source "$(dirname "$0")/helpers.sh"; setup
echo "● Sesi Dropbear dari log"
unset -f ssh_sessions; source <(sed -n '/^ssh_sessions() {/p' "$(dirname "$0")/../tunnel.sh")
dropbear_log() { cat <<'LOG'
Dec 25 07:45:49 vps dropbear[11]: Child connection from 1.2.3.4:5000
Dec 25 07:45:49 vps dropbear[11]: Password auth succeeded for 'budi' from 1.2.3.4:5000
Dec 25 07:45:49 vps dropbear[900]: [12] Dec 25 07:45:49 Password auth succeeded for 'budi' from 1.2.3.4:5001
Dec 25 07:45:50 vps dropbear[13]: Password auth succeeded for 'budi' from 1.2.3.4:5002
Dec 25 07:46:00 vps dropbear[13]: Child connection from 9.9.9.9:1
Dec 25 07:46:01 vps dropbear[14]: Password auth succeeded for 'sari' from 1.2.3.4:5003
LOG
}
ps() { echo dropbear; }; pgrep() { return 1; }
assert_eq "dua sesi budi (format syslog & stderr), PID terpakai ulang tidak dihitung" "$(ssh_sessions budi | paste -sd,)" "11,12"
assert_eq "sesi sari" "$(ssh_sessions sari)" "14"
ps() { echo bash; }
assert_eq "PID yang bukan dropbear diabaikan" "$(ssh_sessions budi)" ""
finish
