#!/usr/bin/env python3
"""Patch openwrt-install-amlogic (downloaded by remake) for safe eMMC install.

Anchor-checked: every anchor must occur exactly once, otherwise exit 1
so the image build fails instead of silently shipping an unpatched script.
"""
import sys

PRE_DD = r'''
    # [emmc-fix] Stop services and automount, unmount eMMC before any dd.
    echo "[emmc-fix] stopping dockerd/quickstart, disabling automount/hotplug..."
    for _svc in dockerd dockerman quickstart; do
        [[ -x "/etc/init.d/${_svc}" ]] && "/etc/init.d/${_svc}" stop >/dev/null 2>&1
    done
    sleep 2
    killall -TERM dockerd containerd containerd-shim-runc-v2 2>/dev/null
    uci -q set fstab.@global[0].auto_mount='0'
    uci -q set fstab.@global[0].anon_mount='0'
    uci -q commit fstab
    for _h in /etc/hotplug.d/block/*; do
        [[ -e "${_h}" ]] && chmod -x "${_h}"
    done
    swapoff -a 2>/dev/null
    for _try in 1 2 3; do
        _mnts="$(awk -v d="/dev/${EMMC_NAME}" -v p="/mnt/${EMMC_NAME}p" '$1 ~ "^"d"p[0-9]+$" || index($2, p) == 1 || index($2, "/opt/") == 1 {print length($2), $2}' /proc/mounts | sort -rn | awk '{print $2}')"
        [[ -z "${_mnts}" ]] && break
        for _m in ${_mnts}; do
            umount "${_m}" 2>/dev/null || umount -f "${_m}" 2>/dev/null
        done
        sleep 1
    done
    _left="$(awk -v d="/dev/${EMMC_NAME}" -v p="/mnt/${EMMC_NAME}p" '$1 ~ "^"d"p[0-9]+$" || index($2, p) == 1 {print $1, $2}' /proc/mounts)"
    if [[ -n "${_left}" ]]; then
        echo "[emmc-fix] eMMC still mounted:"
        echo "${_left}"
        error_msg "eMMC still mounted, abort before dd."
    fi
    sync
'''

MKFS_CHECK = r'''
        # [emmc-fix] Flush and read back boot signatures after mkfs.fat.
        sync
        command -v blockdev >/dev/null 2>&1 && blockdev --flushbufs /dev/${EMMC_NAME}p1 2>/dev/null
        command -v blockdev >/dev/null 2>&1 && blockdev --flushbufs /dev/${EMMC_NAME} 2>/dev/null
        sync
        echo 3 >/proc/sys/vm/drop_caches 2>/dev/null
        _sig_p1="$(dd if=/dev/${EMMC_NAME}p1 bs=1 skip=510 count=2 2>/dev/null | hexdump -v -e '1/1 "%02x"')"
        _sig_mbr="$(dd if=/dev/${EMMC_NAME} bs=1 skip=510 count=2 2>/dev/null | hexdump -v -e '1/1 "%02x"')"
        echo "[emmc-fix] boot signature p1=${_sig_p1} mbr=${_sig_mbr}"
        [[ "${_sig_p1}" == "55aa" && "${_sig_mbr}" == "55aa" ]] || error_msg "Boot signature readback failed (p1=${_sig_p1} mbr=${_sig_mbr}), abort."
'''

P1_FSCK = r'''
            # [emmc-fix] Flush and fsck the boot partition after unmount.
            sync
            command -v blockdev >/dev/null 2>&1 && blockdev --flushbufs /dev/${EMMC_NAME}p1 2>/dev/null
            command -v blockdev >/dev/null 2>&1 && blockdev --flushbufs /dev/${EMMC_NAME} 2>/dev/null
            sync
            _fsck=""
            for _c in fsck.fat fsck.vfat dosfsck; do
                command -v "${_c}" >/dev/null 2>&1 && { _fsck="${_c}"; break; }
            done
            [[ -n "${_fsck}" ]] || error_msg "fsck.fat not found, abort."
            "${_fsck}" -n /dev/${EMMC_NAME}p1 || error_msg "fsck check failed on boot partition, abort."
'''

MODEL_GUARD = r'''
# [emmc-fix] Model 0 is the page placeholder / interactive manual entry.
# From the page stdin is closed, so the read prompts below would get empty
# values. Substitute this board's MODEL_ID (remake writes it to
# /etc/flippy-openwrt-release, e.g. 410 for s922x-oes-plus) or abort
# before touching eMMC.
if [[ "${boxtype}" == "0" || -z "${boxtype}" ]]; then
    boxtype="$(grep -E '^MODEL_ID=' "${op_release}" 2>/dev/null | head -n 1 | awk -F= '{print $2}' | tr -d "'\" ")"
    [[ -n "${boxtype}" && "${boxtype}" != "0" ]] || error_msg "No device model selected (MODEL_ID missing), abort."
    echo "[emmc-fix] model 0 replaced with MODEL_ID=${boxtype}"
fi

'''

# Boot files are extracted onto the FAT32 p1, which cannot hold Unix
# ownership: without --no-same-owner every file errors with a chown
# failure during "copy boot". Rootfs copy (btrfs) keeps ownership.
TAR_BOOT_OLD = "(cd /boot && tar cf - .) | tar xf -\n"
TAR_BOOT_NEW = "(cd /boot && tar cf - .) | tar --no-same-owner xf -\n"

REPLACEMENTS = [
    (TAR_BOOT_OLD, TAR_BOOT_NEW),
    ('if [[ "${boxtype}" -eq "99" ]]; then\n',
     MODEL_GUARD + 'if [[ "${boxtype}" -eq "99" ]]; then\n'),
    ("# backup old bootloader\n",
     PRE_DD + "# backup old bootloader\n"),
    ("mkfs.fat -n EMMC_BOOT -F 32 /dev/${EMMC_NAME}p1\n",
     "mkfs.fat -n EMMC_BOOT -F 32 /dev/${EMMC_NAME}p1\n" + MKFS_CHECK),
    ("        umount -f /mnt/${EMMC_NAME}p1\n        break\n",
     "        umount -f /mnt/${EMMC_NAME}p1 || error_msg \"Failed to unmount boot partition, abort.\"\n" + P1_FSCK + "        break\n"),
    ("LABEL=EMMC_BOOT /boot vfat defaults 0 2\n",
     "LABEL=EMMC_BOOT /boot vfat defaults 0 2\nLABEL=EMMC_SHARED /mnt/${EMMC_NAME}p4 auto defaults 0 2\n"),
    ("option anon_mount '1'\n", "option anon_mount '0'\n"),
    ("option auto_mount '1'\n", "option auto_mount '0'\n"),
    ("option fstype 'vfat'\n",
     "option fstype 'vfat'\n\nconfig    mount\n        option target '/mnt/${EMMC_NAME}p4'\n        option label 'EMMC_SHARED'\n        option enabled '1'\n        option enabled_fsck '0'\n"),
]


def main():
    if len(sys.argv) != 2:
        print("usage: patch-openwrt-install-amlogic.py <file>", file=sys.stderr)
        return 2
    path = sys.argv[1]
    with open(path, encoding="utf-8") as f:
        text = f.read()
    if "[emmc-fix]" in text:
        # A script patched by an older patcher may still lack the tar
        # flag; apply/verify it instead of skipping outright.
        if TAR_BOOT_NEW in text:
            print(f"[emmc-fix] already patched: {path}")
            return 0
        if text.count(TAR_BOOT_OLD) != 1:
            print("[emmc-fix] boot tar anchor missing in patched script",
                  file=sys.stderr)
            return 1
        text = text.replace(TAR_BOOT_OLD, TAR_BOOT_NEW, 1)
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        print(f"[emmc-fix] added --no-same-owner to patched script: {path}")
        return 0
    for anchor, replacement in REPLACEMENTS:
        count = text.count(anchor)
        if count != 1:
            print(f"[emmc-fix] anchor found {count} times (want 1): {anchor!r}",
                  file=sys.stderr)
            return 1
        text = text.replace(anchor, replacement, 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    print(f"[emmc-fix] patched: {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
