# bootbridge

Keep a folder in sync between Linux and Windows on a dual-boot PC, using a **BitLocker-encrypted
NTFS partition** that Windows uses directly and Linux syncs to at boot and at shutdown.

> **Status:** young project, tested on one machine (see Requirements). It handles your files: use it
> on a folder you also keep a backup of, and run `sudo bootbridge --check` after the first syncs.

- **Windows** works directly on the folder in its BitLocker partition (unlocked automatically by Windows).
- **Linux** works on its own copy, on its own (ideally encrypted) file system.
- **bootbridge** unlocks the partition, mounts it, lets [Unison](https://github.com/bcpierce00/unison)
  sync the two copies, then unmounts and locks it again. The partition is mounted only for the
  seconds of each sync, never while you work.
- It runs **2 minutes after boot** and **at shutdown**, or by hand with `sudo bootbridge`.

Linux never works on the NTFS partition directly, so a crash on Linux can't leave it half-written
for Windows. Each sync is the only time it is touched.

## Requirements

- Linux with systemd, `cryptsetup` 2.3 or later (BitLocker support), `ntfs-3g`, `util-linux`
  (`flock`, `runuser`, `lsblk`, `findmnt`) and `unison` 2.52 or later (from your distribution or
  `brew install unison`). `notify-send` is optional: it shows problems on the desktop.
- A **dedicated** NTFS partition encrypted with BitLocker, with a password (see below). Do not use
  the Windows system drive.
- In Windows, **Fast Startup and hibernation off**: `powercfg /h off` in an administrator
  PowerShell. Otherwise Windows leaves NTFS "in use" when it shuts down. bootbridge then refuses
  to write and tells you why.

Tested on Fedora Kinoite (Aurora) with cryptsetup 2.8, ntfs-3g 2026.2 and Unison 2.54.
Works on image-based systems: it only writes to `/etc` and `/usr/local`.

## Setup

### 1. In Windows: create the partition

1. Disk Management: shrink a volume, create a new NTFS partition in the free space (for example
   100 GB) and give it a drive letter.
2. Right click it in Explorer → *Turn on BitLocker* → *Use a password to unlock the drive*.
   Save the recovery key somewhere safe, **not** inside the synced folder.
3. *Manage BitLocker* → *Turn on auto-unlock*, so Windows opens it without asking.
4. `powercfg /h off` (administrator PowerShell). Check: `powercfg /a` must say that hibernation is
   not available.
5. Shut Windows down normally.

### 2. In Linux: install

```bash
git clone https://github.com/lcnde/bootbridge && cd bootbridge
```
```bash
sudo ./install.sh
```

The installer asks:
- the Linux user that owns the folder;
- the BitLocker partition to use. It lists the BitLocker partitions; type the path, for example
  `/dev/nvme1n1p4`. A partition without a BitLocker password, such as the Windows system drive, is refused;
- the local folder (it must exist) and the folder name on the partition. It shows a summary to confirm;
- the BitLocker password. It is tested before being saved, readable by root only, in `/etc/bootbridge/key`.

Nothing is written until all the answers are valid and the password works.

If your file manager has unlocked the partition, unmount and lock it first. From now on bootbridge
hides it from the file manager, so it can't be mounted twice.

### 3. First sync

```bash
sudo bootbridge --init
```

This creates the folder on the partition and an empty marker file `.bootbridge-root` on both sides,
then syncs:
- files that exist on one side only are copied to the other;
- files that differ are left alone on both sides and reported as conflicts;
- nothing is deleted.

If it succeeds, it enables the automatic syncs.

## Daily use

Nothing to do. If something goes wrong, you get a desktop notification and an entry in the journal:

```bash
journalctl -u bootbridge -u bootbridge-shutdown -n 30
```

- Sync now: `sudo bootbridge`.
- Unison's log: `~/.local/state/bootbridge/unison.log`.
- **Recover an overwritten or deleted file**: every file Unison overwrites or deletes, on either side,
  is first saved in `~/.local/share/bootbridge/backup/`. It keeps up to 10 versions per file.

### Sanity check

```bash
sudo bootbridge --check
```

Read-only: it writes nothing. It checks the installation (key file, services enabled, sync at
shutdown armed, partition hidden from the file manager), whether the last sync at boot and the last
sync at shutdown succeeded, then unlocks and mounts the partition **read-only** and compares the two
copies byte by byte, skipping the files Unison ignores. It waits if a sync is running.
It ends with "All checks passed" (exit code 0) or lists what failed and what to do.

Files changed after the last sync differ until the next one: for a clean comparison run
`sudo bootbridge` first.

### Conflicts

If the same file changed on both Linux and Windows between two syncs, Unison leaves both versions
alone and you get a notification. To choose which version wins:

```bash
sudo bootbridge --resolve
```

It mounts the partition exactly like a sync (with the same lock, so it never overlaps an automatic
sync) and runs Unison interactively. For each changed file: `>` copies left (Linux) to right
(partition), `<` copies right to left, `/` skips it; at the end Unison asks to confirm. The version
that is replaced is saved in the backup directory first.

## Safety

| Risk | What protects you |
|---|---|
| Windows not shut down cleanly | `ntfs-3g -o norecover` refuses to mount; nothing is written |
| Windows hibernated / Fast Startup | ntfs-3g mounts read-only; bootbridge unmounts and does not sync |
| Partition not mounted, folder missing | marker file `.bootbridge-root` on both sides; Unison stops if it is missing |
| Same file changed on both sides | Unison skips it and leaves both versions; notification |
| Files overwritten or deleted, also on purpose | old version saved in the backup directory first |
| Crash or power loss during a sync | Unison updates each file atomically: a file is either the old or the new version; the next run cleans up and starts again |
| Two syncs at once | `flock`: the second waits for the first |
| Partition also mounted by the file manager | udev rule that hides it from udisks |
| File names Windows does not accept | `windows_names`: those files fail (notification), the others sync |
| A file changed with the same size and time | Unison compares contents at every sync (`fastcheck = false`), not just time and size |

**Limits**
- A deletion on one side, even of many files, propagates to the other side. Unison stops only if
  *every* file of one side is gone. Deleted files stay in the backup directory.
- ntfs-3g does not use the NTFS journal. A power loss *during* a sync (a few seconds) can leave
  the partition marked dirty: bootbridge then refuses to mount it until Windows has checked it
  (`chkdsk X: /f`).
- bootbridge is not a backup. Keep a real backup of the folder.
- Each sync reads both copies in full. With a large folder, syncs take longer, but reading does not
  wear out an SSD.
- Changes you make on Linux after the shutdown sync, or before a crash, reach Windows at the next
  Linux boot.

## Configuration

`/etc/bootbridge.conf` is written by `install.sh`. See [bootbridge.conf.example](bootbridge.conf.example).
It must be owned by root and not writable by others, because bootbridge runs it as root.
The Unison settings are in `~/.unison/bootbridge.prf` (from [bootbridge.prf](bootbridge.prf)).

| File | Installed to |
|---|---|
| `bootbridge` | `/usr/local/sbin/` |
| `bootbridge.service`, `bootbridge.timer`, `bootbridge-shutdown.service` | `/etc/systemd/system/` |
| `bootbridge.prf` | `~/.unison/` |
| udev rule (generated) | `/etc/udev/rules.d/99-bootbridge.rules` |
| configuration, key | `/etc/bootbridge.conf`, `/etc/bootbridge/key` |

**Upgrade**: `git pull && sudo ./install.sh`. The configuration is kept.

## Tests

```bash
tests/run-all.sh
```

No root needed and no disk is touched: every system command (`cryptsetup`, `mount`, `systemctl`, ...)
is replaced by a stub in a temporary folder, and the sync, check, resolve and install flows are
checked step by step, including failures (wrong password, unclean NTFS, read-only mount, conflicts,
interrupted runs, two syncs at once). `test-profile.sh` runs the real Unison with `bootbridge.prf`
on temporary folders (skipped if Unison is not installed). The scripts pass `shellcheck`.

## Uninstall

```bash
sudo ./uninstall.sh
```

It runs one last sync, then removes the services, the script, the udev rule, the configuration and
the saved key. Your folders, the Unison profile, the backups and the log are left in place.

## License

[MIT](LICENSE)
