#!/bin/bash
# install.sh - install or upgrade bootbridge.
# Usage, from the project folder:  sudo ./install.sh
# First install: asks for the user, the partition, the folders and the BitLocker password.
# Upgrade (/etc/bootbridge.conf already exists): keeps the configuration, reinstalls the files.
# SPDX-License-Identifier: MIT
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

CONF=/etc/bootbridge.conf
KEY=/etc/bootbridge/key
die() { echo "install.sh: $1" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "run it with sudo: sudo $0"
for c in cryptsetup mount.ntfs-3g flock runuser lsblk findmnt udevadm systemctl; do
  command -v "$c" >/dev/null || die "missing command: $c (mount.ntfs-3g is in the ntfs-3g package)."
done
UNISON=$(command -v unison || echo /home/linuxbrew/.linuxbrew/bin/unison)
[ -x "$UNISON" ] || die "unison not found: install it (package manager or 'brew install unison')."

if [ -f "$CONF" ]; then
  echo "Keeping the existing configuration $CONF."
else
  [ -t 0 ] || die "run it in a terminal: it asks some questions."

  read -r -p "Linux user that owns the folder [${SUDO_USER:-}]: " U
  U=${U:-${SUDO_USER:-}}
  id -u "$U" >/dev/null 2>&1 && [ "$(id -u "$U")" != 0 ] || die "'$U' is not a valid non-root user."
  H=$(getent passwd "$U" | cut -d: -f6)

  echo; lsblk -o PATH,SIZE,FSTYPE,LABEL | grep -w -e PATH -e BitLocker; echo
  read -r -p "Partition dedicated to bootbridge (for example /dev/nvme1n1p4): " P
  [ "$(lsblk -ndo FSTYPE "$P" 2>/dev/null)" = BitLocker ] || die "$P is not a BitLocker partition."
  PARTUUID=$(lsblk -ndo PARTUUID "$P")
  [ -n "$PARTUUID" ] || die "$P has no PARTUUID (GPT disks only)."
  # The Windows system drive (C:) has no password protector, only TPM and recovery key: refuse it.
  DUMP=$(cryptsetup bitlkDump "$P") || die "cannot read the BitLocker header of $P."
  grep -q "protected with passphrase" <<< "$DUMP" \
    || die "$P has no BitLocker password: it is probably the Windows system drive. Choose the partition you protected with a password."

  read -r -p "Local folder to sync: " L
  L=${L/#\~/$H}
  [ -d "$L" ] || die "'$L' is not a folder."
  L=$(readlink -f "$L")
  read -r -p "Folder name on the partition [$(basename "$L")]: " R
  R=${R:-$(basename "$L")}
  case "/$R/" in */../*|*/./*|//*) die "the folder name must be a relative path, without '..'." ;; esac

  echo
  echo "  Partition:          $P  $(lsblk -ndo SIZE,LABEL "$P")"
  echo "  Local folder:       $L"
  echo "  Folder on partition: $R"
  read -r -p "Correct? [y/N] " OK
  [ "$OK" = y ] || [ "$OK" = Y ] || die "nothing done."

  # IFS= keeps spaces at the start or end of the password
  IFS= read -rs -p "BitLocker password of $P (not shown): " P1; echo
  IFS= read -rs -p "Repeat it: " P2; echo
  [ -n "$P1" ] && [ "$P1" = "$P2" ] || die "the passwords are empty or differ: nothing saved."
  install -d -m 700 /etc/bootbridge
  (umask 077; printf '%s' "$P1" > "$KEY.new")   # no trailing newline: it would be part of the password
  unset P1 P2
  # Test the password without unlocking or mounting anything.
  cryptsetup open --test-passphrase --type bitlk --key-file "$KEY.new" "$P" \
    || { rm -f "$KEY.new"; die "wrong password: nothing saved."; }
  mv -f "$KEY.new" "$KEY"

  {
    echo "# bootbridge configuration, written by install.sh. See bootbridge.conf.example."
    printf 'BB_DEVICE=%q\nBB_KEYFILE=%q\nBB_USER=%q\nBB_LOCAL=%q\nBB_REMOTE_DIR=%q\nBB_UNISON=%q\n' \
      "/dev/disk/by-partuuid/$PARTUUID" "$KEY" "$U" "$L" "$R" "$UNISON"
  } > "$CONF.new"
  chmod 644 "$CONF.new"
  mv -f "$CONF.new" "$CONF"
  echo "Password and configuration saved."
fi

# shellcheck source=/dev/null
. "$CONF"
H=$(getent passwd "$BB_USER" | cut -d: -f6)
DEV=$(readlink -f "$BB_DEVICE")
PARTUUID=$(lsblk -ndo PARTUUID "$DEV")
[ -n "$PARTUUID" ] || die "partition $BB_DEVICE not found."

install -m 755 bootbridge /usr/local/sbin/bootbridge
install -m 644 bootbridge.service bootbridge.timer bootbridge-shutdown.service /etc/systemd/system/
# Hide the partition (locked and unlocked) from the file manager, so it is never mounted twice.
printf '%s\n' "# Written by bootbridge install.sh" \
  "ENV{ID_PART_ENTRY_UUID}==\"$PARTUUID\", ENV{UDISKS_IGNORE}=\"1\"" \
  'ENV{DM_NAME}=="bootbridge", ENV{UDISKS_IGNORE}="1"' > /etc/udev/rules.d/99-bootbridge.rules
# Unison profile (a different existing one is kept as a dated copy)
PRF=$H/.unison/bootbridge.prf
runuser -u "$BB_USER" -- mkdir -p "$H/.unison"
if [ -f "$PRF" ] && ! cmp -s bootbridge.prf "$PRF"; then cp -p "$PRF" "$PRF.$(date +%Y%m%d-%H%M%S)"; fi
runuser -u "$BB_USER" -- cp bootbridge.prf "$PRF"

udevadm control --reload
udevadm trigger --action=change "$DEV" || true
systemctl daemon-reload
echo "Installed."

[ -z "$(lsblk -nro NAME "$DEV" | sed 1d)" ] \
  || echo "Note: the partition is unlocked right now (file manager?): unmount and lock it before syncing."
if [ -e "$BB_LOCAL/.bootbridge-root" ]; then
  echo "Already initialized: automatic syncs go on as before."
else
  echo "Next step, the first sync:  sudo bootbridge --init"
fi
echo "In Windows, Fast Startup and hibernation must stay off (admin PowerShell: powercfg /h off)."
