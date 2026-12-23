#!/usr/bin/env bash
# Uji: argumen install non-interaktif (domain, email, --yes) dan validasinya
source "$(dirname "$0")/helpers.sh"; setup
echo "● Install non-interaktif: argumen & validasi"
unset TUNNEL_DOMAIN TUNNEL_EMAIL

install_args vpn.contoh.com admin@contoh.com
assert_eq "posisi: domain" "$DOMAIN" "vpn.contoh.com"
assert_eq "posisi: email"  "$EMAIL"  "admin@contoh.com"
assert_eq "tanpa --yes: ASSUME_YES=0" "$ASSUME_YES" 0

install_args VPN.Contoh.COM admin@contoh.com --yes
assert_eq "domain huruf besar diubah ke huruf kecil" "$DOMAIN" "vpn.contoh.com"
assert_eq "--yes: ASSUME_YES=1" "$ASSUME_YES" 1
install_args vpn.contoh.com admin@contoh.com
assert_eq "ASSUME_YES di-reset pada pemanggilan berikutnya" "$ASSUME_YES" 0

install_args --domain a.contoh.com --email b@contoh.com -y
assert_eq "opsi --domain" "$DOMAIN" "a.contoh.com"
assert_eq "opsi --email"  "$EMAIL"  "b@contoh.com"
assert_eq "opsi -y" "$ASSUME_YES" 1

install_args solo.contoh.com
assert_eq "hanya domain: email kosong (akan ditanyakan)" "$EMAIL" ""
install_args
assert_true "tanpa argumen: domain & email kosong (mode interaktif)" '[[ -z $DOMAIN && -z $EMAIL ]]'

TUNNEL_DOMAIN=env.contoh.com TUNNEL_EMAIL=env@contoh.com install_args
assert_eq "variabel lingkungan: domain" "$DOMAIN" "env.contoh.com"
assert_eq "variabel lingkungan: email"  "$EMAIL"  "env@contoh.com"
TUNNEL_DOMAIN=env.contoh.com TUNNEL_EMAIL=env@contoh.com install_args arg.contoh.com
assert_eq "argumen mengalahkan variabel lingkungan" "$DOMAIN" "arg.contoh.com"
assert_eq "email dari lingkungan tetap dipakai" "$EMAIL" "env@contoh.com"

assert_true "--domain tanpa nilai ditolak"  '! install_args --domain >/dev/null 2>&1'
assert_true "--email tanpa nilai ditolak"   '! install_args x.contoh.com --email >/dev/null 2>&1'
assert_true "opsi tidak dikenal ditolak"    '! install_args --aneh >/dev/null 2>&1'
assert_true "argumen berlebih ditolak"      '! install_args a.com b@c.com extra >/dev/null 2>&1'

for d in vpn.contoh.com a.co.id sub.domain.my.id trial.4abc.my.id 4abc.example.org x-y.example.com; do
  assert_true "domain valid: $d" 'valid_domain "$d"'
done
for d in contoh "-bad.com" "bad-.com" "has space.com" "a..com" "under_score.com" "tld.c" "" "http://x.com" "x.com/path"; do
  assert_true "domain tidak valid: '$d'" '! valid_domain "$d"'
done
for e in a@b.co user.name+tag@mail.contoh.com x_y@contoh.co.id; do
  assert_true "email valid: $e" 'valid_email "$e"'
done
for e in "" "tanpa-at.com" "a@b" "a b@c.com" "@c.com" "a@.com"; do
  assert_true "email tidak valid: '$e'" '! valid_email "$e"'
done
finish
