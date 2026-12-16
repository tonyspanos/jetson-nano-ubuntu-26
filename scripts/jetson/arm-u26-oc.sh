#!/usr/bin/env bash
# Overclock the Nano's CPU to 1555.5 MHz and its GPU to 998.4 MHz under the
# 5.10 kernel, with a device tree that is tried for one boot before it is kept.
#
# Usage: sudo bash arm-u26-oc.sh                  make the device tree, arm one boot of it
#        sudo bash arm-u26-oc.sh --check [SECONDS] in that boot: the new clocks under load
#        sudo bash arm-u26-oc.sh --stock          make u26 boot the stock device tree again
#
# Ported from nano-super (docs/OVERCLOCK.md, which has the review behind each
# choice), an overclock for JetPack 4's 4.9 kernel. The Nano's device tree caps
# its CPU and GPU below what NVIDIA's own voltage tables for its chip allow,
# with two properties that the 5.10 kernel reads as 4.9 does:
#   /clock@70110000  nvidia,dfll-max-freq-khz  1479000 -> 1555500 (CPU)
#   /dvfs            nvidia,gpu-max-freq-khz    921600 ->  998400 (GPU)
# The kernel takes each clock's voltage from those tables, which are the same
# in both kernels: for the Nano's chip (SKU 0x8F, CPU speedo 9, GPU speedo 2)
# they end at 1555.5 MHz (table voltage 1162 mV) and 998.4 MHz (at most
# 1150 mV). This script sets no voltage. Unlike nano-super it raises the caps
# to those two values instead of deleting them, so a chip the kernel matches to
# another table still stops there, and it leaves R32's cpufreq freq-table
# alone: 5.10 takes the CPU's steps from the voltage table, which has 1555.5 MHz.
#
# The default mode changes those two numbers, and nothing else, in a copy of the
# device tree the u26 entry boots (it checks every other property is
# unchanged), then hands the copy to arm-u26-kernel.sh, which must be next to
# this script, for one boot. That boot puts extlinux.conf back before systemd
# starts, so the boot after it is stock again, also after a crash or power cut.
# --check, in the overclocked boot: the device tree and the clocks offered, then
# the CPU and GPU pinned at the new tops for SECONDS (default 300) with every
# core compressing and decompressing data that must come back unchanged, the
# CUDA probe (tests/cuda/cuda11_probe.py) checking every result, the DFLL's
# measured CPU rate, temperatures (the load stops at 85 C) and new kernel
# errors. It then puts the clock limits back. If it passes,
# `sudo bash arm-u26-kernel.sh --keep` makes the overclock u26's device tree,
# with u26-prev booting the stock one; --stock makes u26 stock again.
#
# Writes /boot (through arm-u26-kernel.sh: the new device tree and
# extlinux.conf; --stock: extlinux.conf), /var/lib/nano-u26-oc and the record
# ~/u26-oc/<stamp> in the owner's home; arm-u26-kernel.sh adds its init and
# records. Never the boot partitions or the QSPI.
#
# Status: written for the 24.04 port on 2026-11-28 and not yet run on a Nano.
# nano-super's README reports its benchmark under JetPack 4; nothing here is
# measured under 5.10, and arm-u26-kernel.sh has not run on a converted card.
set -uo pipefail

KERNEL=5.10.216-tegra
CPU_KHZ=1555500
GPU_KHZ=998400
STOCK_CPU_KHZ=1479000
STOCK_GPU_KHZ=921600
TEMP_LIMIT_C=85  # --check stops below the chip's own throttling (97 C in the device tree)
CONF=/boot/extlinux/extlinux.conf
STATE=/var/lib/nano-u26-oc
SYS=/sys
DEBUGFS=/sys/kernel/debug

die() { printf 'U26_OC=FAIL: %s\n' "$*" >&2; exit 1; }
usage() { printf 'Usage: sudo bash %s [--check [SECONDS] | --stock]\n' "$0" >&2; exit 2; }
mode=arm
seconds=300
if [[ ${1:-} == --check ]]; then
    mode=check
    if [[ $# -eq 2 ]]; then
        [[ $2 =~ ^[0-9]+$ ]] && (( $2 >= 60 && $2 <= 3600 )) || usage
        seconds=$2
    elif [[ $# -ne 1 ]]; then
        usage
    fi
elif [[ ${1:-} == --stock ]]; then
    mode=stock
    [[ $# -eq 1 ]] || usage
elif [[ $# -ne 0 ]]; then
    usage
fi
[[ $(id -u) -eq 0 ]] || die 'run this with sudo'
. /etc/os-release
[[ ${VERSION_ID:-} == 24.04 ]] || die "needs Ubuntu 24.04 (this is ${PRETTY_NAME:-unknown})"
[[ $(uname -r) == "$KERNEL" ]] || die "needs the $KERNEL kernel (this is $(uname -r))"
for tool in python3 sha256sum od gzip base64 nproc runuser; do
    command -v "$tool" > /dev/null || die "no $tool"
done
owner=${SUDO_USER:-}
[[ -n $owner && $owner != root ]] || die 'run with sudo from your own account'
home=$(getent passwd "$owner" | cut -d: -f6)
[[ -n $home && -d $home ]] || die "no home for $owner"
here=$(dirname -- "$(realpath -e -- "$0")")
sha() { sha256sum "$1" | cut -d' ' -f1; }

record=$home/u26-oc/$(date -u +%Y%m%dT%H%M%SZ)-$mode
install -d -o "$owner" -g "$owner" "$home/u26-oc" "$record" || die "cannot make $record"
exec > >(tee "$record/summary.txt") 2>&1
work=$(mktemp -d)
restore=''
cleanup() {
    [[ -n $restore ]] && $restore
    rm -rf "$work"
    chown -R "$owner:$owner" "$record"
}
trap cleanup EXIT

# Device tree blobs and extlinux.conf, in Python: the two caps' values, the
# copy with them raised, and the u26 entry's files.
read -r -d '' PY << 'EOF'
import re, struct, sys

TARGETS = [('/clock@70110000', 'nvidia,dfll-max-freq-khz'), ('/dvfs', 'nvidia,gpu-max-freq-khz')]
COMPATIBLES = (b'nvidia,p3449-0000-b00+p3448-0000-b00', b'nvidia,p3449-0000-a02+p3448-0000-a02')
PATH = r'/boot/[A-Za-z0-9._/-]+'


def fail(message):
    print(message)
    sys.exit(1)


def properties(data):
    """(node, name, offset, value) of every property, from the structure block."""
    if len(data) < 40:
        fail('not a device tree blob')
    (magic, total, off_struct, off_strings, _, version, _, _,
     size_strings, size_struct) = struct.unpack_from('>10I', data)
    if magic != 0xd00dfeed or total != len(data) or version < 17:
        fail('not a device tree blob of its own size (version 17)')
    strings = data[off_strings:off_strings + size_strings]
    pos, end, path, found = off_struct, off_struct + size_struct, [], []
    while pos < end:
        token, = struct.unpack_from('>I', data, pos)
        pos += 4
        if token == 1:  # FDT_BEGIN_NODE
            nul = data.index(b'\0', pos)
            path.append(data[pos:nul].decode())
            pos = (nul + 4) & ~3
        elif token == 2:  # FDT_END_NODE
            if not path:
                fail('unbalanced nodes')
            path.pop()
        elif token == 3:  # FDT_PROP
            length, nameoff = struct.unpack_from('>II', data, pos)
            pos += 8
            name = strings[nameoff:strings.index(b'\0', nameoff)].decode()
            found.append(('/' + '/'.join(path[1:]), name, pos, bytes(data[pos:pos + length])))
            pos = (pos + length + 3) & ~3
        elif token == 4:  # FDT_NOP
            continue
        elif token == 9:  # FDT_END
            if path:
                fail('unbalanced nodes')
            return found
        else:
            fail('unknown token %d at byte %d' % (token, pos - 4))
    fail('no end token')


def caps(data):
    found = properties(data)
    root = [v for p, n, _, v in found if p == '/' and n == 'compatible']
    if len(root) != 1 or not any(c in root[0].split(b'\0') for c in COMPATIBLES):
        fail('not a Nano B01 or A02 device tree')
    values = []
    for path, name in TARGETS:
        hits = [(o, v) for p, n, o, v in found if p == path and n == name]
        if len(hits) != 1 or len(hits[0][1]) != 4:
            fail('no single 4-byte %s in %s' % (name, path))
        values.append((hits[0][0], struct.unpack('>I', hits[0][1])[0]))
    return found, values


def blocks(text):
    starts = [m.start() for m in re.finditer(r'(?m)^LABEL ', text)]
    return [text[a:b] for a, b in zip([0] + starts, starts + [len(text)])]


def entry(text, label):
    found = [i for i, b in enumerate(blocks(text)) if b.startswith('LABEL %s\n' % label)]
    if len(found) != 1:
        fail('no single %s entry' % label)
    e = {}
    for line in blocks(text)[found[0]].split('\n')[1:]:
        key, _, value = line.strip().partition(' ')
        if key in ('LINUX', 'FDT', 'INITRD', 'APPEND'):
            if key in e:
                fail('two %s lines' % key)
            e[key] = value.strip()
    if set(e) != {'LINUX', 'FDT', 'INITRD', 'APPEND'}:
        fail('the %s entry lacks a line' % label)
    for key in ('LINUX', 'FDT', 'INITRD'):
        if not re.fullmatch(PATH, e[key]) or '..' in e[key]:
            fail('the %s entry names %s' % (label, e[key]))
    return found[0], e


cmd, args = sys.argv[1], sys.argv[2:]
if cmd == 'caps':  # DTB: prints the CPU and GPU caps in kHz
    _, values = caps(open(args[0], 'rb').read())
    print(' '.join(str(v) for _, v in values))
elif cmd == 'make':  # SRC DST FROM_CPU FROM_GPU TO_CPU TO_GPU
    data = open(args[0], 'rb').read()
    want_from, want_to = [int(x) for x in args[2:4]], [int(x) for x in args[4:6]]
    before, values = caps(data)
    if [v for _, v in values] != want_from:
        fail('its caps are %s kHz, not %s' % ([v for _, v in values], want_from))
    new = bytearray(data)
    for (offset, _), value in zip(values, want_to):
        struct.pack_into('>I', new, offset, value)
    new = bytes(new)
    after, new_values = caps(new)
    changed = [(a[0], a[1]) for a, b in zip(before, after) if a != b]
    same_layout = [a[:3] for a in before] == [b[:3] for b in after]
    diff = sum(x != y for x, y in zip(data, new))
    if not same_layout or sorted(changed) != sorted(TARGETS) or len(new) != len(data) or not 0 < diff <= 8:
        fail('the copy differs in more than the two caps')
    if [v for _, v in new_values] != want_to:
        fail('the copy does not read back the new caps')
    with open(args[1], 'wb') as f:
        f.write(new)
    for (path, name), old, value in zip(TARGETS, want_from, want_to):
        print('%s %s: %d -> %d kHz' % (path, name, old, value))
    print('changed %d bytes of %d; the other %d properties unchanged'
          % (diff, len(new), len(before) - len(TARGETS)))
elif cmd == 'entry':  # CONF LABEL: prints its LINUX= and FDT= lines
    _, e = entry(open(args[0]).read(), args[1])
    print('LINUX=%s\nFDT=%s' % (e['LINUX'], e['FDT']))
elif cmd == 'setfdt':  # CONF DST FDT: CONF with u26's FDT line set to FDT
    text = open(args[0]).read()
    if not re.fullmatch(PATH, args[2]) or '..' in args[2]:
        fail('odd device tree path %s' % args[2])
    index, _ = entry(text, 'u26')
    parts = blocks(text)
    parts[index] = re.sub(r'(?m)^(\s*FDT ).*$', lambda m: m.group(1) + args[2], parts[index], count=1)
    with open(args[1], 'w') as f:
        f.write(''.join(parts))
else:
    fail('unknown command %s' % cmd)
EOF
tool() { python3 -I -c "$PY" "$@"; }
field() { sed -n "s/^$1=//p" <<< "$2"; }
# A 32-bit cap from the running device tree, in kHz.
live() { od -An -tu4 --endian=big "/proc/device-tree/$1" 2> /dev/null | tr -d ' \n'; }
top() { printf '%s\n' "$@" | sort -n | tail -n 1; }

policy=$SYS/devices/system/cpu/cpufreq/policy0
gpu=$SYS/class/devfreq/57000000.gpu
read -ra cpu_freqs <<< "$(cat "$policy/scaling_available_frequencies" 2> /dev/null)"
read -ra gpu_freqs <<< "$(cat "$gpu/available_frequencies" 2> /dev/null)"
printf 'CPU driver=%s available=%s\n' "$(cat "$policy/scaling_driver" 2> /dev/null)" "${cpu_freqs[*]:--}"
printf 'GPU available=%s\n' "${gpu_freqs[*]:--}"
printf 'RUNNING_CAPS cpu=%s gpu=%s kHz\n' "$(live clock@70110000/nvidia,dfll-max-freq-khz)" \
    "$(live dvfs/nvidia,gpu-max-freq-khz)"

# --- Back to the stock device tree.
if [[ $mode == stock ]]; then
    grep -q '^LABEL u26-next$' "$CONF" && die 'a boot is armed: run sudo bash arm-u26-kernel.sh --disarm instead'
    current=$(tool entry "$CONF" u26) || die "$CONF: $current"
    fdt=$(field FDT "$current")
    caps=$(tool caps "$fdt") || die "$fdt: $caps"
    if [[ $caps == "$STOCK_CPU_KHZ $STOCK_GPU_KHZ" ]]; then
        printf 'U26_OC=STOCK already: u26 boots %s\n' "$fdt"
        exit 0
    fi
    # The device tree u26 booted when the overclock was armed, else u26-prev's.
    stock=''
    candidates=("$(cat "$STATE/stock.path" 2> /dev/null)" "$(field FDT "$(tool entry "$CONF" u26-prev 2> /dev/null)")")
    for candidate in "${candidates[@]}"; do
        [[ -n $candidate && -f $candidate ]] || continue
        [[ $(tool caps "$candidate") == "$STOCK_CPU_KHZ $STOCK_GPU_KHZ" ]] || continue
        if [[ $candidate == "$(cat "$STATE/stock.path" 2> /dev/null)" ]]; then
            [[ $(sha "$candidate") == "$(cat "$STATE/stock.sha256")" ]] || die "$candidate changed since the arming"
        fi
        stock=$candidate
        break
    done
    [[ -n $stock ]] || die "no stock device tree found (the one recorded in $STATE, or u26-prev's)"
    cp "$CONF" "$record/extlinux.conf.before"
    out=$(tool setfdt "$CONF" "$work/extlinux.conf" "$stock") || die "$out"
    [[ $(field FDT "$(tool entry "$work/extlinux.conf" u26)") == "$stock" ]] || die 'the new extlinux.conf does not name it'
    cp "$work/extlinux.conf" "$CONF.u26-oc" && sync && mv -f "$CONF.u26-oc" "$CONF" && sync
    [[ $(sha "$CONF") == "$(sha "$work/extlinux.conf")" ]] || die 'extlinux.conf did not take'
    printf 'U26_OC=STOCK: u26 boots %s from the next boot (was %s; old extlinux.conf in %s)\n' \
        "$stock" "$fdt" "$record"
    exit 0
fi

# --- Arming: the overclocked copy of u26's device tree, for one boot.
if [[ $mode == arm ]]; then
    [[ -f $here/arm-u26-kernel.sh && -f $here/nano-u26-kernel-once ]] \
        || die "needs arm-u26-kernel.sh and nano-u26-kernel-once next to $0"
    grep -q '^LABEL u26-next$' "$CONF" && die 'a boot is armed already (sudo bash arm-u26-kernel.sh --disarm)'
    current=$(tool entry "$CONF" u26) || die "$CONF: $current"
    linux=$(field LINUX "$current")
    fdt=$(field FDT "$current")
    caps=$(tool caps "$fdt") || die "$fdt: $caps"
    [[ $caps == "$STOCK_CPU_KHZ $STOCK_GPU_KHZ" ]] \
        || die "u26's device tree $fdt has caps $caps kHz, not the stock $STOCK_CPU_KHZ $STOCK_GPU_KHZ"
    [[ $(live clock@70110000/nvidia,dfll-max-freq-khz) == "$STOCK_CPU_KHZ" &&
       $(live dvfs/nvidia,gpu-max-freq-khz) == "$STOCK_GPU_KHZ" ]] || die 'this boot is not on the stock caps'
    # The kernel matched the tables this was written for: the CPU on cpufreq-dt
    # with NVIDIA's EUCM2 steps (1326 then 1479 MHz), the GPU at 921.6 MHz.
    [[ $(cat "$policy/scaling_driver" 2> /dev/null) == cpufreq-dt ]] || die 'the CPU is not on cpufreq-dt'
    steps=$(printf '%s\n' "${cpu_freqs[@]}" | sort -n | tail -n 2 | tr '\n' ' ')
    [[ $steps == '1326000 1479000 ' ]] || die "the CPU's top steps are ${steps:-none}, not 1326000 1479000"
    [[ $(top "${gpu_freqs[@]}") == $((STOCK_GPU_KHZ * 1000)) ]] || die "the GPU's top is not $((STOCK_GPU_KHZ * 1000)) Hz"
    oc=$record/$(basename -- "$fdt" .dtb)-oc.dtb
    tool make "$fdt" "$oc" "$STOCK_CPU_KHZ" "$STOCK_GPU_KHZ" "$CPU_KHZ" "$GPU_KHZ" || die 'no overclock device tree made'
    chmod 0644 "$oc"
    install -d -m 0755 "$STATE"
    printf '%s\n' "$fdt" > "$STATE/stock.path"
    sha "$fdt" > "$STATE/stock.sha256"
    sha "$oc" > "$STATE/oc.sha256"
    bash "$here/arm-u26-kernel.sh" "$linux" "$(sha "$linux")" "$oc" "$(sha "$oc")" || die 'arm-u26-kernel.sh did not arm it'
    printf 'U26_OC=ARMED: the next boot uses the overclock device tree once, the one after it the stock one.\n'
    printf 'In that boot: sudo bash %s --check\n' "$0"
    printf 'If it passes:  sudo bash %s/arm-u26-kernel.sh --keep\n' "$here"
    exit 0
fi

# --- Checking, in the overclocked boot.
result=PASS
check() { printf '%s=%s\n' "$1" "$2"; [[ $2 == PASS* || $2 == UNTESTED* ]] || result=FAIL; }
[[ $(live clock@70110000/nvidia,dfll-max-freq-khz) == "$CPU_KHZ" &&
   $(live dvfs/nvidia,gpu-max-freq-khz) == "$GPU_KHZ" ]] || die 'this boot is not on the overclock device tree'
check OC_DEVICE_TREE PASS
grep -q 'init=/usr/local/sbin/nano-u26-kernel-once' /proc/cmdline \
    && printf 'BOOT=the one armed boot (the next boot is stock)\n' || printf 'BOOT=the default entry\n'
nvpmodel -q 2> /dev/null | tail -n 2 | sed 's/^/nvpmodel: /'
cpu_top=$(top "${cpu_freqs[@]}")
gpu_top=$(top "${gpu_freqs[@]}")
[[ $cpu_top == "$CPU_KHZ" ]] && check CPU_TOP "PASS $cpu_top kHz" || check CPU_TOP "FAIL $cpu_top kHz, not $CPU_KHZ"
[[ $gpu_top == $((GPU_KHZ * 1000)) ]] && check GPU_TOP "PASS $gpu_top Hz" || check GPU_TOP "FAIL $gpu_top Hz, not $((GPU_KHZ * 1000))"
[[ $result == PASS ]] || die 'the kernel does not offer the clocks this was written for'
# The CPU steps' voltages, as the kernel computed them (not counted).
for opp in "$DEBUGFS"/opp/cpu0/opp:*; do
    [[ -r $opp/supply-0/u_volt_target ]] && printf 'CPU_OPP %s uV=%s\n' "${opp##*opp:}" "$(cat "$opp/supply-0/u_volt_target")"
done | sort -t' ' -k2 -n | tail -n 3
zone() {
    local z t
    for z in "$SYS"/class/thermal/thermal_zone*; do
        t=$(cat "$z/type" 2> /dev/null)
        [[ ${t,,} == "$1" ]] && { printf '%s' "$z"; return 0; }
    done
    return 1
}
cpu_zone=$(zone cpu-therm) && gpu_zone=$(zone gpu-therm) || die 'no CPU-therm and GPU-therm thermal zones to watch'
temp_c() { echo $(( $(cat "$1/temp") / 1000 )); }
(( $(temp_c "$cpu_zone") < TEMP_LIMIT_C - 15 && $(temp_c "$gpu_zone") < TEMP_LIMIT_C - 15 )) \
    || die "too warm to start (CPU $(temp_c "$cpu_zone") C, GPU $(temp_c "$gpu_zone") C)"
probe=$(realpath -e -- "$here/../../tests/cuda/cuda11_probe.py" 2> /dev/null) \
    || die 'no tests/cuda/cuda11_probe.py (run this from a copy of the repository)'
runuser -u "$owner" -- test -r "$probe" || die "$owner cannot read $probe"

# Pin both tops, keeping the limits to put back afterwards.
saved=("$(cat "$policy/scaling_min_freq")" "$(cat "$policy/scaling_max_freq")" "$(cat "$gpu/min_freq")" "$(cat "$gpu/max_freq")")
put_back() {
    echo "${saved[0]}" > "$policy/scaling_min_freq"; echo "${saved[1]}" > "$policy/scaling_max_freq"
    echo "${saved[2]}" > "$gpu/min_freq"; echo "${saved[3]}" > "$gpu/max_freq"
    printf 'clock limits put back: CPU %s-%s kHz, GPU %s-%s Hz\n' "${saved[@]}"
}
restore=put_back
pin() {  # CPU_KHZ GPU_HZ, as max, min, max so it works up or down
    echo "$1" > "$policy/scaling_max_freq"; echo "$1" > "$policy/scaling_min_freq"; echo "$1" > "$policy/scaling_max_freq"
    echo "$2" > "$gpu/max_freq"; echo "$2" > "$gpu/min_freq"; echo "$2" > "$gpu/max_freq"
}
pin "$CPU_KHZ" $((GPU_KHZ * 1000))
sleep 2
[[ $(cat "$policy/scaling_cur_freq") == "$CPU_KHZ" && $(cat "$gpu/cur_freq") == $((GPU_KHZ * 1000)) ]] \
    && check PINNED PASS || check PINNED "FAIL CPU $(cat "$policy/scaling_cur_freq") kHz, GPU $(cat "$gpu/cur_freq") Hz"

# The load: every core round-trips data through gzip and must get it back;
# the CUDA probe, as the owner, checks every output of its launches.
head -c 2097152 /dev/urandom > "$work/raw"
{ cat "$work/raw"; base64 "$work/raw"; od -An -tx1 "$work/raw"; } > "$work/data"
want=$(sha256sum < "$work/data" | cut -d' ' -f1)
stop=$work/stop
worker() {  # N
    local rounds=0 bad=0 got
    while [[ ! -e $stop ]]; do
        got=$(gzip -6 -c < "$work/data" | gzip -dc | sha256sum | cut -d' ' -f1)
        rounds=$((rounds + 1))
        [[ $got == "$want" ]] || bad=$((bad + 1))
    done
    printf '%s %s\n' "$rounds" "$bad" > "$work/worker-$1"
}
cuda_loop() {
    local runs=0 bad=0
    while [[ ! -e $stop ]]; do
        if runuser -u "$owner" -- env -u DISPLAY -u WAYLAND_DISPLAY -u LD_LIBRARY_PATH HOME="$home" \
                CUDA_CACHE_DISABLE=1 timeout -k 10 120 python3 -I "$probe" --driver libcuda.so.1 \
                --runtime libcudart.so.11.0 --expect-driver 11040 > "$work/cuda.log" 2>&1 \
                && grep -qx 'PROBE=PASS' "$work/cuda.log"; then
            runs=$((runs + 1))
        else
            bad=$((bad + 1))
            (( bad <= 3 )) && cp "$work/cuda.log" "$record/cuda-fail-$bad.log"
        fi
    done
    printf '%s %s\n' "$runs" "$bad" > "$work/cuda"
}
dmesg --level=emerg,alert,crit,err > "$work/errors-before.txt" 2>&1
cores=$(nproc)
pids=()
for i in $(seq "$cores"); do worker "$i" & pids+=($!); done
cuda_loop & pids+=($!)
ts=''
if command -v tegrastats > /dev/null; then
    tegrastats --interval 2000 > "$record/tegrastats.txt" 2>&1 &
    ts=$!
fi
printf 'load: %s cores and the CUDA probe for %s s at CPU %s kHz, GPU %s Hz\n' "$cores" "$seconds" "$CPU_KHZ" $((GPU_KHZ * 1000))
hot='' max_cpu=0 max_gpu=0 samples=0 cpu_off=0 gpu_off=0 measured=()
end=$((SECONDS + seconds))
while (( SECONDS < end )); do
    sleep 2
    c=$(temp_c "$cpu_zone"); g=$(temp_c "$gpu_zone")
    cpu_now=$(cat "$policy/scaling_cur_freq"); gpu_now=$(cat "$gpu/cur_freq")
    rate=$(cat "$DEBUGFS/tegra_dfll_fcpu/rate" 2> /dev/null || echo -)
    mv=$(cat "$DEBUGFS/tegra_dfll_fcpu/output_mv" 2> /dev/null || echo -)
    printf '%s s cpu=%s kHz measured=%s Hz output=%s mV gpu=%s Hz cpu=%s C gpu=%s C\n' \
        $((seconds - end + SECONDS)) "$cpu_now" "$rate" "$mv" "$gpu_now" "$c" "$g" >> "$record/samples.txt"
    samples=$((samples + 1))
    (( c > max_cpu )) && max_cpu=$c
    (( g > max_gpu )) && max_gpu=$g
    [[ $cpu_now == "$CPU_KHZ" ]] || cpu_off=$((cpu_off + 1))
    [[ $gpu_now == $((GPU_KHZ * 1000)) ]] || gpu_off=$((gpu_off + 1))
    [[ $rate =~ ^[0-9]+$ ]] && measured+=("$rate")
    if (( c >= TEMP_LIMIT_C || g >= TEMP_LIMIT_C )); then
        hot="CPU $c C, GPU $g C after $((seconds - end + SECONDS)) s"
        break
    fi
done
touch "$stop"
wait "${pids[@]}"
[[ -n $ts ]] && kill "$ts" 2> /dev/null
put_back
restore=''
dmesg --level=emerg,alert,crit,err > "$work/errors-after.txt" 2>&1

[[ -z $hot ]] && check TEMPERATURE "PASS max CPU $max_cpu C, GPU $max_gpu C" \
    || check TEMPERATURE "FAIL stopped at $TEMP_LIMIT_C C: $hot"
(( cpu_off == 0 && gpu_off == 0 )) && check CLOCKS_HELD "PASS $samples samples" \
    || check CLOCKS_HELD "FAIL CPU off its top in $cpu_off, GPU in $gpu_off of $samples samples"
if (( ${#measured[@]} > 0 )); then
    median=$(printf '%s\n' "${measured[@]}" | sort -n | sed -n "$(( (${#measured[@]} + 1) / 2 ))p")
    low=$(printf '%s\n' "${measured[@]}" | sort -n | head -n 1)
    # The DFLL sets the CPU's voltage to reach the rate it is asked for, up to
    # its table's top; its monitor shows whether it got there.
    (( median * 100 >= CPU_KHZ * 1000 * 99 )) && check CPU_MEASURED "PASS median $median Hz, lowest $low Hz" \
        || check CPU_MEASURED "FAIL median $median Hz, lowest $low Hz, asked $((CPU_KHZ * 1000))"
else
    check CPU_MEASURED "UNTESTED no $DEBUGFS/tegra_dfll_fcpu/rate"
fi
rounds=0 bad=0
for i in $(seq "$cores"); do
    read -r r b < "$work/worker-$i" || { r=0; b=1; }
    rounds=$((rounds + r)); bad=$((bad + b))
done
(( bad == 0 && rounds > 0 )) && check CPU_ROUND_TRIP "PASS $rounds rounds on $cores cores" \
    || check CPU_ROUND_TRIP "FAIL $bad of $rounds rounds came back changed"
read -r runs cbad < "$work/cuda" || { runs=0; cbad=1; }
(( cbad == 0 && runs > 0 )) && check CUDA "PASS $runs probe runs" \
    || check CUDA "FAIL $cbad of $((runs + cbad)) probe runs (cuda-fail-*.log)"
new=$(diff "$work/errors-before.txt" "$work/errors-after.txt" | sed -n 's/^> //p')
if [[ -z $new ]]; then
    check KERNEL_ERRORS PASS
else
    printf '%s\n' "$new" > "$record/kernel-errors.txt"
    head -n 5 <<< "$new"
    check KERNEL_ERRORS "FAIL $(wc -l <<< "$new") new (kernel-errors.txt)"
fi
[[ -s $record/tegrastats.txt ]] && printf 'POM_5V_IN max %s mW\n' \
    "$(grep -o 'POM_5V_IN [0-9]*' "$record/tegrastats.txt" | awk '$2 > m { m = $2 } END { print m + 0 }')"
printf 'U26_OC_CHECK=%s record=%s\n' "$result" "$record"
if [[ $result == PASS ]]; then
    printf 'To keep it: sudo bash %s/arm-u26-kernel.sh --keep (u26-prev keeps the stock device tree)\n' "$here"
else
    printf 'Not kept: if this is the armed boot, the next boot is stock again.\n'
fi
[[ $result == PASS ]]
