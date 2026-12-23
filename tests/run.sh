#!/usr/bin/env bash
# Jalankan semua uji:  bash tests/run.sh
# Butuh: bash 4+, jq, openssl, tar. Disarankan root (atau /var/lock dapat ditulis).
# Semua perintah sistem (useradd, systemctl, certbot, dst.) di-mock; uji tidak mengubah sistem Anda.
cd "$(dirname "$0")" || exit 1
failed=0

echo "== Sintaks =="
if bash -n ../tunnel.sh; then echo "  ✔ bash -n tunnel.sh"; else echo "  ✘ bash -n tunnel.sh"; failed=$((failed + 1)); fi
if command -v shellcheck >/dev/null; then
  if shellcheck -S warning ../tunnel.sh; then echo "  ✔ shellcheck"; else echo "  ✘ shellcheck"; failed=$((failed + 1)); fi
else
  echo "  - shellcheck tidak terpasang (dilewati)"
fi

for f in test_*.sh; do
  echo; echo "== $f =="
  if ! timeout 180 bash "$f"; then failed=$((failed + 1)); fi
done

echo
if (( failed == 0 )); then echo "✔ SEMUA UJI LULUS"; else echo "✘ $failed bagian gagal"; fi
exit $(( failed > 0 ))
