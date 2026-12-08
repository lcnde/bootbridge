#!/bin/bash
# Stub-based test of "bootbridge --check" (no disks, no root). The diff between the folders is real.
HERE=$(cd "$(dirname "$0")" && pwd); S=${1:-$HERE/../bootbridge}; T=$(mktemp -d); B=$T/bin; mkdir -p "$B" "$T/mapper" "$T/mnt" "$T/local" "$T/home/.unison"
sed -e "s#^CONF=.*#CONF=$T/conf#" -e "s#^LOCK=.*#LOCK=$T/lock#" -e "s#/etc/udev/rules.d/99-bootbridge.rules#$T/udev.rules#" \
    -e "s#/dev/mapper/#$T/mapper/#g" -e "s#local bus=.*#local bus=$T/nobus#" "$S" > "$T/script"
printf '%s\n' 'ignore = Name ~$*' 'ignore = Name Thumbs.db' > $T/home/.unison/bootbridge.prf
cat > $T/conf <<EOF
BB_DEVICE=$T/dev
BB_KEYFILE=$T/key
BB_USER=nobody
BB_LOCAL=$T/local
BB_REMOTE_DIR=Shared
BB_MOUNTPOINT=$T/mnt
BB_UNISON=$B/unison
EOF
touch $T/dev $T/key
st() { cat > "$B/$1"; chmod +x "$B/$1"; }
st id <<<'#!/bin/bash
echo 0'
st stat <<'EOF'
#!/bin/bash
case "$*" in *%a*) echo "0 600";; *) echo 0;; esac
EOF
st getent <<EOF
#!/bin/bash
echo "nobody:x:0:0::$T/home:/bin/bash"
EOF
st lsblk <<<'#!/bin/bash
echo b804-test'
st cryptsetup <<EOF
#!/bin/bash
echo "cryptsetup \$*" >> $T/log
case "\$1" in open) [ -e $T/f_open ] && exit 1; touch $T/mapper/bootbridge ;; close) rm -f $T/mapper/bootbridge ;; esac
EOF
st mount <<EOF
#!/bin/bash
echo "mount \$*" >> $T/log; touch $T/mounted
EOF
st umount <<EOF
#!/bin/bash
echo "umount" >> $T/log; rm -f $T/mounted
EOF
st mountpoint <<EOF
#!/bin/bash
[ -e $T/mounted ]
EOF
st systemctl <<EOF
#!/bin/bash
echo "systemctl \$*" >> $T/log
case "\$*" in
  is-enabled*) [ -e $T/f_disabled ] && echo disabled || echo enabled ;;
  "is-active -q"*) [ ! -e $T/f_inactive ] ;;
  *ExecMainExitTimestamp*) echo "Tue 2026-12-08 20:48:29 CET" ;;
  *Result*) [ -e $T/f_bootfail ] && echo exit-code || echo success ;;
esac
EOF
st journalctl <<EOF
#!/bin/bash
if [ -e $T/f_shutfail ]; then echo "bootbridge: Mount refused"; echo "bootbridge-shutdown.service: Failed with result 'exit-code'."
else echo "bootbridge-shutdown.service: Deactivated successfully."; fi
EOF
for c in unison runuser notify-send; do st $c <<EOF
#!/bin/bash
echo "$c \$*" >> $T/log
EOF
done

reset() { rm -f $T/log $T/f_* $T/mounted $T/mapper/*; rm -rf $T/mnt/Shared $T/local; mkdir -p $T/mnt/Shared/d $T/local/d
  echo a > $T/local/a.txt; echo b > $T/local/d/b.txt; cp -p $T/local/a.txt $T/mnt/Shared/; cp -p $T/local/d/b.txt $T/mnt/Shared/d/
  touch $T/local/.bootbridge-root $T/mnt/Shared/.bootbridge-root
  echo 'ENV{ID_PART_ENTRY_UUID}=="b804-test", ENV{UDISKS_IGNORE}="1"' > $T/udev.rules; }
run() { PATH="$B:$PATH" bash "$T/script" --check > $T/out 2>&1; echo $?; }
ok=0; ko=0
check() { if [ "$2" = "$3" ]; then echo "OK   $1"; ok=$((ok+1)); else echo "FAIL $1"; echo "     expected: $3"; echo "     got:      $2"; sed 's/^/     | /' $T/out; ko=$((ko+1)); fi; }
nfail() { grep -c '^FAIL' $T/out; }
state() { echo "mapper:$(ls $T/mapper | wc -l) mounted:$([ -e $T/mounted ] && echo 1 || echo 0)"; }
writes() { grep -c -e '^unison' -e 'systemctl enable' -e 'systemctl start' -e '^runuser' $T/log; }

reset; rc=$(run); check "C1 all good: rc 0, no FAIL, says identical" "$rc/$(nfail)/$(grep -c 'copies are identical' $T/out)/$(grep -c 'All checks passed' $T/out)" "0/0/1/1"
check "C1 read-only unlock and mount" "$(grep -c 'cryptsetup open --readonly' $T/log)/$(grep -c 'mount -t ntfs-3g -o ro,' $T/log)" "1/1"
check "C1 nothing written: no unison, no enable, no runuser" "$(writes)" 0
check "C1 unmounted and locked at the end" "$(state)" "mapper:0 mounted:0"
check "C1 markers untouched (no touch)" "$(stat -c %s $T/local/.bootbridge-root)" 0

reset; echo changed > $T/mnt/Shared/d/b.txt; rc=$(run); check "C2 one file differs: rc 1, 1 difference listed" "$rc/$(grep -c '1 difference' $T/out)/$(grep -c 'b.txt' $T/out)" "1/1/1"
check "C2 cleanup" "$(state)" "mapper:0 mounted:0"

reset; touch "$T/local/~\$lock.docx" $T/mnt/Shared/Thumbs.db; rc=$(run); check "C3 ignored files on one side only: still identical" "$rc/$(nfail)" "0/0"

reset; echo only > $T/local/new.txt; rc=$(run); check "C3b file only on Linux: reported" "$rc/$(grep -c 'Only in' $T/out)" "1/1"

reset; touch $T/f_disabled; rc=$(run); check "C4 automatic syncs off: 2 FAIL" "$rc/$(nfail)" "1/2"
reset; touch $T/f_inactive; rc=$(run); check "C4b shutdown service not active: FAIL" "$rc/$(nfail)/$(grep -c 'no sync at the next shutdown' $T/out)" "1/1/1"
reset; touch $T/f_bootfail; rc=$(run); check "C5 last boot sync failed: FAIL" "$rc/$(nfail)/$(grep -c 'last sync at boot.*problem' $T/out)" "1/1/1"
reset; touch $T/f_shutfail; rc=$(run); check "C6 last shutdown sync failed: FAIL" "$rc/$(nfail)/$(grep -c 'shutdown reported a problem' $T/out)" "1/1/1"
reset; : > $T/udev.rules; rc=$(run); check "C6b udev rule missing: FAIL" "$rc/$(nfail)" "1/1"
reset; touch $T/f_open; rc=$(run); check "C7 unlock fails: rc 1, FAIL, nothing left open" "$rc/$(grep -c 'could not unlock' $T/out)/$(state)" "1/1/mapper:0 mounted:0"
reset; rm $T/mnt/Shared/.bootbridge-root; rc=$(run); check "C8 marker missing on the partition: FAIL" "$rc/$(grep -c 'marker file missing' $T/out)" "1/1"
echo "--- $ok OK, $ko FAIL"; rm -rf "$T"
