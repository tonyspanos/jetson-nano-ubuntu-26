#!/usr/bin/env bash
# Try one of this board's device tree variants (SPI, CAN, camera, PWM, all...)
# for one boot.
#
# Usage: bash arm-u26-dtb.sh            list the variants on this card
#        sudo bash arm-u26-dtb.sh NAME  arm one boot of variant NAME
#
# The converter installs the board's variants beside the device tree u26
# boots, in /boot/jp5, and their SHA-256 from the kernel build in
# /boot/jp5/variants.sha256 (patches/jp5/README.md, "The device tree", says
# what each changes). This finds NAME's file there, checks it against that
# SHA-256, and hands it, with the Image u26 boots, to arm-u26-kernel.sh next
# to this script. That arms one boot: the boot after it is the current device
# tree again, also after a crash or power cut. If that boot works,
# `sudo bash arm-u26-kernel.sh --keep` makes the variant u26's device tree;
# `sudo bash arm-u26-kernel.sh --disarm` cancels before the boot.
#
# Writes nothing itself; arm-u26-kernel.sh's header says what it writes.
#
# Status: written for the 24.04 port on 2026-11-28 and not yet run on a Nano.
set -euo pipefail

LIST=/boot/jp5/variants.sha256
CONF=/boot/extlinux/extlinux.conf
PREFIX='tegra210-p3448-0000-p3449-0000-[a-z0-9]+-r35-'

die() { printf 'U26_DTB=FAIL: %s\n' "$*" >&2; exit 1; }
[[ -r $LIST ]] || die "no $LIST (the converter that made this card installed no variants)"
if [[ $# -eq 0 ]]; then
    printf 'Device tree variants on this card (sudo bash %s NAME):\n' "$0"
    sed -E "s/^[0-9a-f]{64}  $PREFIX//; s/\\.dtb\$//; s/^/  /" "$LIST"
    exit 0
fi
[[ $# -eq 1 && $1 =~ ^[a-z0-9][a-z0-9-]*$ ]] || { printf 'Usage: sudo bash %s [NAME]\n' "$0" >&2; exit 2; }
[[ $(id -u) -eq 0 ]] || die 'run this with sudo'
here=$(dirname -- "$(realpath -e -- "$0")")
[[ -f $here/arm-u26-kernel.sh ]] || die "no arm-u26-kernel.sh next to $0"

line=$(grep -E "^[0-9a-f]{64}  $PREFIX$1\\.dtb\$" "$LIST" || true)
[[ -n $line && $(wc -l <<< "$line") -eq 1 ]] || die "no variant '$1' in $LIST (run without a name to list them)"
sha=${line%%  *}
dtb=/boot/jp5/${line#*  }
[[ -f $dtb ]] || die "$dtb is missing"
[[ $(sha256sum "$dtb" | cut -d' ' -f1) == "$sha" ]] || die "$dtb does not match its SHA-256 in $LIST"

# The Image u26 boots stays: only the device tree is tried.
linux=$(awk '/^LABEL / { p = ($2 == "u26") } p && $1 == "LINUX" { print $2; exit }' "$CONF")
[[ -n $linux && -f $linux ]] || die "no u26 entry with a LINUX line in $CONF"
printf 'arming one boot of %s (SHA-256 %s) with %s\n' "${dtb##*/}" "$sha" "$linux"
exec bash "$here/arm-u26-kernel.sh" "$linux" "$(sha256sum "$linux" | cut -d' ' -f1)" "$dtb" "$sha"
