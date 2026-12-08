#!/bin/bash
# Stub-based test of bootbridge (no disks, no root).
HERE=$(cd "$(dirname "$0")" && pwd); S=${1:-$HERE/../bootbridge}; T=$(mktemp -d); B=$T/bin; mkdir -p "$B" "$T/mapper" "$T/mnt" "$T/local" "$T/home"
sed -e "s#^CONF=.*#CONF=$T/conf#" -e "s#^LOCK=.*#LOCK=$T/lock#" \
    -e "s#/dev/mapper/#$T/mapper/#g" -e "s#local bus=.*#local bus=$T/bus#" -e 's#\[ -S "\$bus" \]#[ -e "$bus" ]#' "$S" > "$T/script"
touch "$T/bus"; mkdir -p $T/home/.unison; touch $T/home/.unison/bootbridge.prf
writeconf() { cat > $T/conf <<EOF
BB_DEVICE=$T/dev
BB_KEYFILE=$T/key
BB_USER=nobody
BB_LOCAL=$T/local
BB_REMOTE_DIR=Shared
BB_MOUNTPOINT=$T/mnt
BB_UNISON=$B/unison
EOF
chmod 644 $T/conf; }
st() { cat > "$B/$1"; chmod +x "$B/$1"; }
st id <<<'#!/bin/bash
echo 0'
st stat <<<'#!/bin/bash
echo 0'
st getent <<EOF
#!/bin/bash
echo "nobody:x:0:0::$T/home:/bin/bash"
EOF
st cryptsetup <<EOF
#!/bin/bash
echo "cryptsetup \$1" >> $T/log
case "\$1" in open) [ -e $T/f_open ] && exit 1; touch $T/mapper/bootbridge ;; close) rm -f $T/mapper/bootbridge ;; esac
EOF
st mount <<EOF
#!/bin/bash
echo "mount" >> $T/log; [ -e $T/f_mount ] && exit 32; touch $T/mounted
if [ -e $T/f_ro ]; then echo "ro,nosuid" > $T/opts; else echo "rw,nosuid,default_permissions" > $T/opts; fi
EOF
st umount <<EOF
#!/bin/bash
echo "umount" >> $T/log; [ -e $T/f_busy ] && exit 32; rm -f $T/mounted
EOF
st mountpoint <<EOF
#!/bin/bash
[ -e $T/mounted ]
EOF
st findmnt <<EOF
#!/bin/bash
cat $T/opts
EOF
st runuser <<'EOF'
#!/bin/bash
while [ "$1" != "--" ]; do shift; done; shift; exec "$@"
EOF
st unison <<EOF
#!/bin/bash
echo "unison" >> $T/log; echo "\$*" > $T/uargs; [ -e $T/f_lento ] && sleep 3; exit \$(cat $T/u_rc 2>/dev/null || echo 0)
EOF
st notify-send <<EOF
#!/bin/bash
echo "NOTIFY" >> $T/log
EOF
st systemctl <<EOF
#!/bin/bash
echo "systemctl \$*" >> $T/log
EOF

reset() { rm -f $T/log $T/f_* $T/u_rc $T/mounted $T/opts $T/mapper/* $T/uargs; rm -rf $T/mnt/Shared; rm -f $T/local/.bootbridge-root; writeconf; }
run() { PATH="$B:$PATH" bash "$T/script" "$@" </dev/null >/dev/null 2>&1; echo $?; }
seq_() { tr '\n' ' ' < $T/log 2>/dev/null | sed 's/ $//'; }
ok=0; ko=0
check() { if [ "$2" = "$3" ]; then echo "OK   $1"; ok=$((ok+1)); else echo "FAIL $1"; echo "     expected: $3"; echo "     got:      $2"; ko=$((ko+1)); fi; }
state() { echo "mapper:$(ls $T/mapper | wc -l) mounted:$([ -e $T/mounted ] && echo 1 || echo 0)"; }

reset; rc=$(run); check "A normal: rc" "$rc" 0
check "A sequence" "$(seq_)" "cryptsetup open mount unison umount cryptsetup close"
check "A final state" "$(state)" "mapper:0 mounted:0"
check "A unison args" "$(cat $T/uargs)" "bootbridge -root $T/local -root $T/mnt/Shared -backupdir $T/home/.local/share/bootbridge/backup -logfile $T/home/.local/state/bootbridge/unison.log -batch -ui text -silent"

reset; touch $T/f_open; rc=$(run); check "B unlock fails: rc" "$rc" 1
check "B nothing mounted, no unison" "$(seq_ | grep -c unison)/$(state)" "0/mapper:0 mounted:0"

reset; touch $T/f_mount; rc=$(run); check "C mount refused: rc" "$rc" 1
check "C sequence (locks again, no unison)" "$(seq_)" "cryptsetup open mount NOTIFY cryptsetup close"

reset; touch $T/f_ro; rc=$(run); check "D read-only: rc" "$rc" 1
check "D sequence (unmount, lock, no unison)" "$(seq_)" "cryptsetup open mount NOTIFY umount cryptsetup close"

reset; echo 1 > $T/u_rc; rc=$(run); check "E conflicts: rc 1" "$rc" 1
check "E notify + cleanup" "$(seq_ | grep -c NOTIFY)/$(state)" "1/mapper:0 mounted:0"

reset; echo 3 > $T/u_rc; rc=$(run); check "E2 fatal unison: rc 3, notify" "$rc/$(seq_ | grep -c NOTIFY)" "3/1"

reset; touch $T/mapper/bootbridge $T/mounted; echo rw > $T/opts; rc=$(run)
check "F leftovers of an interrupted run: cleans up and syncs (rc)" "$rc" 0
check "F sequence" "$(seq_)" "umount cryptsetup close cryptsetup open mount unison umount cryptsetup close"

reset; rc=$(run --init); check "G init: rc" "$rc" 0
check "G markers created" "$([ -e $T/mnt/Shared/.bootbridge-root ] && [ -e $T/local/.bootbridge-root ] && echo yes)" "yes"
check "G timers enabled after sync" "$(seq_)" "cryptsetup open mount unison systemctl enable --now bootbridge.timer bootbridge-shutdown.service umount cryptsetup close"

reset; mkdir $T/mnt/Shared; echo keep > $T/mnt/Shared/f; echo 3 > $T/u_rc; rc=$(run --init)
check "H init, existing folder, unison fatal: rc 3, no enable, file kept" "$rc/$(seq_ | grep -c 'systemctl')/$(cat $T/mnt/Shared/f)" "3/0/keep"

reset; touch $T/f_busy; rc=$(run); check "I cannot unmount: rc stays 0" "$rc" 0
check "I does not lock a mounted disk" "$(seq_ | grep -c 'cryptsetup close')/$(seq_ | grep -c NOTIFY)" "0/1"

reset; touch $T/f_lento; (PATH="$B:$PATH" bash "$T/script" </dev/null >/dev/null 2>&1) & P=$!; sleep 1
PATH="$B:$PATH" timeout 10 bash "$T/script" </dev/null >/dev/null 2>&1; wait $P
check "J two runs at once do not overlap" "$(seq_)" "cryptsetup open mount unison umount cryptsetup close cryptsetup open mount unison umount cryptsetup close"

reset; touch $T/f_lento; PATH="$B:$PATH" bash "$T/script" </dev/null >/dev/null 2>&1 & P=$!; sleep 1; kill -TERM $P; wait $P; sleep 3
check "K SIGTERM during unison: unmounts and locks anyway" "$(state)" "mapper:0 mounted:0"

reset; sed -i '/BB_LOCAL/d' $T/conf; rc=$(run); check "L missing variable: rc 1, nothing done" "$rc/$(seq_)" "1/"
reset; sed -i 's#^BB_REMOTE_DIR=.*#BB_REMOTE_DIR=../x#' $T/conf; rc=$(run); check "M remote dir with ..: refused" "$rc/$(seq_)" "1/"
reset; sed -i 's#^BB_REMOTE_DIR=.*#BB_REMOTE_DIR=/x#' $T/conf; rc=$(run); check "M2 absolute remote dir: refused" "$rc/$(seq_)" "1/"
reset; chmod 666 $T/conf; rc=$(run); check "N config writable by others: refused" "$rc/$(seq_)" "1/"
reset; sed -i "s#^BB_LOCAL=.*#BB_LOCAL=$T/nope#" $T/conf; rc=$(run); check "O local folder missing: refused" "$rc/$(seq_)" "1/"
reset; rc=$(run --bogus); check "P unknown option" "$rc/$(seq_)" "1/"
rc=$(PATH="$B:$PATH" bash "$T/script" --help | head -1); check "Q help" "$rc" "bootbridge - keep a folder in sync between Linux and a BitLocker-encrypted NTFS partition"
reset; touch $T/local/.bootbridge-root; rc=$(run --init); check "R init when already initialized: refused, nothing done" "$rc/$(seq_)" "1/"
reset; rm $T/home/.unison/bootbridge.prf; rc=$(run --init); check "S profile missing: refused before mounting, timers not enabled" "$rc/$(seq_)" "1/"; touch $T/home/.unison/bootbridge.prf
reset; rc=$(run --resolve); check "T resolve without a terminal: refused, nothing done" "$rc/$(seq_)" "1/"
if command -v script >/dev/null; then   # "script" (util-linux) provides the terminal --resolve needs
  reset; script -qec "PATH='$B:$PATH' bash '$T/script' --resolve" /dev/null >/dev/null 2>&1
  check "U resolve in a terminal: same mount and cleanup as a sync" "$(seq_)" "cryptsetup open mount unison umount cryptsetup close"
  check "U resolve runs Unison interactively (no -batch)" "$(grep -c -- '-batch' $T/uargs)/$(grep -c -- '-ui text' $T/uargs)" "0/1"
else
  echo "SKIP U resolve in a terminal (the 'script' command is not installed)"
fi
echo "--- $ok OK, $ko FAIL"; rm -rf "$T"
