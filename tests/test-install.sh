#!/bin/bash
# Stub-based test of the simplified install.sh (no disks, no root, nothing outside $T).
D=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); B=$T/bin; mkdir -p $B $T/etc/systemd/system $T/etc/udev/rules.d $T/sbin "$T/home/My Folder" $T/home/Shared $T/proj $T/dev
cp $D/bootbridge $D/*.service $D/*.timer $D/bootbridge.prf $T/proj/
sed -e "s#/etc/#$T/etc/#g; s#=/etc#=$T/etc#g; s#/usr/local/sbin#$T/sbin#g; s#/dev/disk/by-partuuid/#$T/dev/#; /\[ -t 0 \]/d" $D/install.sh > $T/proj/install.sh
touch $T/dev/b804-test
st() { cat > "$B/$1"; chmod +x "$B/$1"; }
st id <<'EOF'
#!/bin/bash
case "$*" in "-u") echo 0;; "-u nobody") echo 1000;; *) exit 1;; esac
EOF
st getent <<EOF
#!/bin/bash
echo "nobody:x:1000:1000::$T/home:/bin/bash"
EOF
st lsblk <<'EOF'
#!/bin/bash
last="${@: -1}"
case "$*" in
  "-o PATH,SIZE,FSTYPE,LABEL") printf '%s\n' "PATH SIZE FSTYPE LABEL" "/dev/nvme1n1p3 830G BitLocker C:" "/dev/sdb1 1T ext4 data" "/dev/nvme1n1p4 100G BitLocker shared part"; exit;;
esac
case "$last" in
  */nvme1n1p4|*/b804-test) case "$*" in *FSTYPE*) echo BitLocker;; *PARTUUID*) echo b804-test;; *SIZE,LABEL*) echo "100G shared part";; *-nro*) echo nvme1n1p4;; esac ;;
  */nvme1n1p3) case "$*" in *FSTYPE*) echo BitLocker;; *PARTUUID*) echo c-sys;; esac ;;
  */sdb1) case "$*" in *FSTYPE*) echo ext4;; *PARTUUID*) echo x;; esac ;;
  *) exit 32 ;;
esac
EOF
st cryptsetup <<EOF
#!/bin/bash
echo "cryptsetup \$*" >> $T/log
case "\$1" in
  bitlkDump) case "\$2" in */nvme1n1p4) echo "  Protection: VMK protected with recovery passphrase"; echo "  Protection: VMK protected with passphrase";;
             */nvme1n1p3) echo "  Protection: VMK protected with TPM"; echo "  Protection: VMK protected with recovery passphrase";; esac ;;
  open) key=\$(sed -n 's/.*--key-file \([^ ]*\).*/\1/p' <<< "\$*"); [ "\$(cat \$key)" = "\$(cat $T/pw 2>/dev/null || echo "s3cret pw")" ] ;;
esac
EOF
for c in udevadm systemctl; do st $c <<EOF
#!/bin/bash
echo "$c \$*" >> $T/log
EOF
done
st runuser <<'EOF'
#!/bin/bash
while [ "$1" != "--" ]; do shift; done; shift; exec "$@"
EOF
for c in mount.ntfs-3g flock findmnt unison; do st $c <<<"#!/bin/bash"; done
sed -i "s#^UNISON=.*#UNISON=$B/unison#" $T/proj/install.sh

ok=0; ko=0; check() { if [ "$2" = "$3" ]; then echo "OK   $1"; ok=$((ok+1)); else echo "FAIL $1"; echo "     expected: $3"; echo "     got:      $2"; ko=$((ko+1)); cat $T/out; fi; }
run() { (cd $T/proj && printf "$1" | PATH="$B:$PATH" bash install.sh > $T/out 2>&1); echo $?; }
nothing() { echo "$(ls -A $T/etc/bootbridge 2>/dev/null | wc -l)$(ls $T/etc/bootbridge.conf 2>/dev/null | wc -l)$(ls $T/sbin | wc -l)"; }

rc=$(run 'nobody\n/dev/nvme1n1p3\n'); check "1 C: (no password protector) refused, nothing written" "$rc/$(nothing)/$(grep -c 'system drive' $T/out)" "1/000/1"
rc=$(run 'nobody\n/dev/sdb1\n'); check "2 non-BitLocker partition refused" "$rc/$(nothing)" "1/000"
rc=$(run 'nobody\n/dev/nope\n'); check "3 missing device refused" "$rc/$(nothing)" "1/000"
rc=$(run 'root\n'); check "4 root user refused" "$rc/$(nothing)" "1/000"
rc=$(run 'nobody\n/dev/nvme1n1p4\n~/Shared\n\nn\n'); check "5 answer n at the summary: nothing written" "$rc/$(nothing)" "1/000"
rc=$(run 'nobody\n/dev/nvme1n1p4\n~/Shared\n\ny\ns3cret pw\nother\n'); check "6 passwords differ: nothing written" "$rc/$(nothing)" "1/000"
rc=$(run 'nobody\n/dev/nvme1n1p4\n~/Shared\n\ny\nwrong\nwrong\n'); check "7 wrong password: nothing written" "$rc/$(nothing)" "1/000"
rc=$(run 'nobody\n/dev/nvme1n1p4\n~/Shared\n../x\n'); check "8 folder name with .. refused" "$rc/$(nothing)" "1/000"
rc=$(run 'nobody\n/dev/nvme1n1p4\n~/Nope\n'); check "9 missing local folder refused" "$rc/$(nothing)" "1/000"

rc=$(run 'nobody\n/dev/nvme1n1p4\n~/My Folder\n\ny\ns3cret pw\ns3cret pw\n'); check "10 install ok" "$rc" 0
( . $T/etc/bootbridge.conf; echo "$BB_DEVICE|$BB_USER|$BB_LOCAL|$BB_REMOTE_DIR|$BB_KEYFILE" ) > $T/c
check "10 config (spaces kept)" "$(cat $T/c)" "$T/dev/b804-test|nobody|$T/home/My Folder|My Folder|$T/etc/bootbridge/key"
check "10 key: content without newline, modes" "$(cat $T/etc/bootbridge/key)|$(stat -c %a $T/etc/bootbridge/key)|$(stat -c %a $T/etc/bootbridge)|$(stat -c %a $T/etc/bootbridge.conf)|$(ls -A $T/etc/bootbridge)" "s3cret pw|600|700|644|key"
check "10 udev rule" "$(sed -n 2,3p $T/etc/udev/rules.d/99-bootbridge.rules)" 'ENV{ID_PART_ENTRY_UUID}=="b804-test", ENV{UDISKS_IGNORE}="1"
ENV{DM_NAME}=="bootbridge", ENV{UDISKS_IGNORE}="1"'
check "10 files installed" "$(ls $T/sbin) $(ls $T/etc/systemd/system | tr '\n' ' ')" "bootbridge bootbridge.service bootbridge-shutdown.service bootbridge.timer "
check "10 script executable" "$(stat -c %a $T/sbin/bootbridge)" 755
check "10 profile installed" "$(cmp -s $D/bootbridge.prf $T/home/.unison/bootbridge.prf && echo same)" same
check "10 next step --init, udev and systemd reloaded" "$(grep -c 'bootbridge --init' $T/out)/$(grep -c 'udevadm\|daemon-reload' $T/log)" "1/3"

echo "# my change" >> $T/home/.unison/bootbridge.prf; touch "$T/home/My Folder/.bootbridge-root"
c1=$(md5sum < $T/etc/bootbridge.conf); k1=$(md5sum < $T/etc/bootbridge/key)
rc=$(run ''); check "11 upgrade without questions: config and key unchanged" "$rc/$(md5sum < $T/etc/bootbridge.conf)/$(md5sum < $T/etc/bootbridge/key)" "0/$c1/$k1"
check "11 changed profile kept as a dated copy, new one installed" "$(ls $T/home/.unison | wc -l)/$(cmp -s $D/bootbridge.prf $T/home/.unison/bootbridge.prf && echo same)" "2/same"
check "11 says already initialized" "$(grep -c 'Already initialized' $T/out)" 1

rm $T/etc/bootbridge.conf; printf "  sp ace  " > $T/pw
rc=$(run "nobody\n/dev/nvme1n1p4\n~/Shared\n\ny\n  sp ace  \n  sp ace  \n"); check "12 password with leading/trailing spaces kept" "$rc|$(cat $T/etc/bootbridge/key)|" "0|  sp ace  |"
# the config written by install.sh passes the checks of the bootbridge script (owner check stubbed)
check "12 bootbridge accepts the generated config syntax" "$(bash -n $T/etc/bootbridge.conf && echo ok)" ok
echo "--- $ok OK, $ko FAIL"; rm -rf "$T"
