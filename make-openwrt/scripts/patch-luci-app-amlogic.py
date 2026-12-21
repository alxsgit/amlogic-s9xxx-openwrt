#!/usr/bin/env python3
"""Patch luci-app-amlogic page-install defaults in the final rootfs.

Run by remake extract_openwrt() on ${tag_rootfs} AFTER all copies, same
place as patch-openwrt-install-amlogic.py. The LuCI JS + rpcd ucode come
from the compiled rootfs tarball (diy-part2 clones ophub/luci-app-amlogic
unpinned), so patching only diy/common-files cannot guarantee the image
copy. Anchor-checked: every anchor must occur exactly once in its file,
otherwise exit 1 so packaging fails instead of shipping unsafe defaults.

Fixes (page install must equal the proven terminal parameters
`openwrt-install-amlogic no 410 auto_dtb btrfs`):
  1. Model: backend returns MODEL_ID from /etc/flippy-openwrt-release
     (remake writes MODEL_ID='410' for s922x-oes-plus); install page
     preselects it; clicking Install with placeholder 0 is intercepted
     in JS, and m_start_install substitutes MODEL_ID for 0/empty and
     refuses to invoke the install script with soc_id 0. (Script treats
     0 as interactive manual entry: read prompts on closed stdin.)
  2. write_bootloader: unset UCI must mean 'no', not 'yes'.
  3. shared_fstype: unset UCI / config page default must be 'btrfs',
     not 'ext4'.
"""
import os
import sys

# (relative path in rootfs, [(anchor, replacement), ...])
PATCHES = [
    ("usr/share/rpcd/ucode/luci.amlogic", [
        # 2. auto_write_bootloader(): empty -> 'no'
        ("return (v == '' || int(v) != 0) ? 'yes' : 'no';",
         "return (v != '' && int(v) != 0) ? 'yes' : 'no'; // [emmc-fix] unset = no"),
        # 3. auto_shared_fstype(): empty -> 'btrfs'
        ("return v != '' ? v : 'ext4';",
         "return v != '' ? v : 'btrfs'; // [emmc-fix] unset = btrfs"),
        # 1a. model_database: also return this board's MODEL_ID
        ("\treturn { entries };",
         "\treturn { entries, current_id: flippy_var('MODEL_ID') }; // [emmc-fix]"),
        # 1b. start_install: 0/empty -> MODEL_ID; still 0/invalid -> refuse
        ("\tconst i = parse_install_sel(req.args?.amlogic_install_sel);\n",
         "\tconst i = parse_install_sel(req.args?.amlogic_install_sel);\n"
         "\t// [emmc-fix] Placeholder 0 means interactive entry in the install\n"
         "\t// script; never pass it from the page. Use this board's MODEL_ID.\n"
         "\tif (i.soc_id == '' || i.soc_id == '0')\n"
         "\t\ti.soc_id = flippy_var('MODEL_ID');\n"
         "\tif (!match(i.soc_id, /^[0-9]+$/) || i.soc_id == '0')\n"
         "\t\treturn { error: 'no device model selected' };\n"),
    ]),
    ("www/luci-static/resources/view/amlogic/install.js", [
        # 1c. receive current_id alongside entries
        ("expect: { entries: [] }",
         "expect: { entries: [], current_id: '' } /* [emmc-fix] */"),
        ("render: function (entries) {",
         "render: function (data) { /* [emmc-fix] */\n"
         "\t\tconst entries = (data && data.entries) || [];\n"
         "\t\tconst currentId = (data && data.current_id) || '';"),
        # 1d. preselect this board's model after building the dropdown
        ("\t\tsel.appendChild(E('option', { value: '99' }, _('Enter the dtb file name')));\n",
         "\t\tsel.appendChild(E('option', { value: '99' }, _('Enter the dtb file name')));\n"
         "\t\t// [emmc-fix] Default to this board's model (e.g. 410).\n"
         "\t\tif (currentId && entries.some(function (e) { return String(e.id) === String(currentId); }))\n"
         "\t\t\tsel.value = String(currentId);\n"),
        # 1e. intercept placeholder 0 before confirm/install
        ("\t\t\t\tconst text = sel.options[sel.selectedIndex].text;\n",
         "\t\t\t\t// [emmc-fix] 0 is a placeholder, not a model.\n"
         "\t\t\t\tif (sel.value === '0') { alert(_('Please select the device model.')); return; }\n"
         "\t\t\t\tconst text = sel.options[sel.selectedIndex].text;\n"),
    ]),
    ("www/luci-static/resources/view/amlogic/config.js", [
        # 3b. config page default shared fstype
        ("'[Default ext4] Set the file system type",
         "'[Default btrfs] Set the file system type"),
        ("\t\tfst.default = 'ext4';",
         "\t\tfst.default = 'btrfs'; // [emmc-fix]"),
    ]),
]


def patch_file(rootfs, rel, replacements):
    path = os.path.join(rootfs, rel)
    if not os.path.isfile(path):
        print(f"[emmc-fix] missing file: {path}", file=sys.stderr)
        return 1
    with open(path, encoding="utf-8") as f:
        text = f.read()
    if "[emmc-fix]" in text:
        print(f"[emmc-fix] already patched: {path}")
        return 0
    for anchor, replacement in replacements:
        count = text.count(anchor)
        if count != 1:
            print(f"[emmc-fix] anchor found {count} times (want 1) "
                  f"in {rel}: {anchor!r}", file=sys.stderr)
            return 1
        text = text.replace(anchor, replacement, 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    print(f"[emmc-fix] patched: {path}")
    return 0


def main():
    if len(sys.argv) != 2:
        print("usage: patch-luci-app-amlogic.py <rootfs-dir>", file=sys.stderr)
        return 2
    rootfs = sys.argv[1]
    for rel, replacements in PATCHES:
        if patch_file(rootfs, rel, replacements) != 0:
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
