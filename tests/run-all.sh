#!/bin/bash
# Run all bootbridge tests. They need no root and touch no disk: every system command
# (cryptsetup, mount, systemctl, ...) is replaced by a stub in a temporary folder.
# test-profile.sh runs the real Unison on temporary folders and is skipped if unison is missing.
cd "$(dirname "$(readlink -f "$0")")" || exit 1
failed=0
for t in test-sync.sh test-check.sh test-install.sh test-profile.sh; do
  if [ "$t" = test-profile.sh ] && ! command -v unison >/dev/null; then
    echo "== $t: skipped (unison not installed)"; continue
  fi
  echo "== $t"
  out=$(bash "$t" 2>/dev/null)
  echo "$out" | grep -E '^(FAIL|     )' 
  echo "$out" | tail -1
  echo "$out" | tail -1 | grep -q ', 0 FAIL$' || failed=1
done
[ $failed = 0 ] && echo "All tests passed." || { echo "Some tests FAILED."; exit 1; }
