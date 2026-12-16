#!/usr/bin/env bash
# Check an MCP2515 CAN controller on the 40-pin header under the 5.10 kernel.
#
# Usage: sudo bash check-u26-can.sh [BITRATE]        the controller alone
#        sudo bash check-u26-can.sh --bus [BITRATE]  also on a CAN bus
#
# Needs a device tree with the MCP2515 (variant can or all: arm-u26-dtb.sh
# can) and the controller wired as tegra210-p3449-0000-r35-mcp2515.dtsi says
# (SPI1, chip select 0, interrupt on header pin 31, all at 3.3 V). BITRATE
# defaults to 500000. Checks:
#   1. the device tree describes the MCP2515 at spi@7000d400 can@0, and
#      which crystal it assumes;
#   2. the mcp251x driver bound to it (spi0.0) and made a CAN interface;
#   3. with the controller in its own loopback mode (no bus, no other node
#      needed), 16 frames sent come back through its receive path and its
#      interrupt, unchanged. The kernel's local echo is turned off for this,
#      so only the controller can return them;
#   4. with --bus, loopback off: 4 frames sent must be acknowledged by
#      another node on the bus (a frame nobody acknowledges is never
#      reported sent), and frames other nodes send in 5 s are counted.
# The crystal frequency is not tested by loopback: the controller times its
# own frames. A wrong one shows in --bus as unacknowledged frames, or as
# errors on a bus with another node at the right bitrate.
#
# Changes the CAN interface's settings for the test and leaves it down. Uses
# Python's own CAN sockets (no can-utils needed). Writes nothing but its record,
# ~/u26-can-check/<stamp> of the account that ran sudo. The last line is
# U26_CAN_CHECK=PASS or FAIL.
#
# Status: written for the 24.04 port on 2026-11-28 and not yet run on a Nano.
set -uo pipefail

KERNEL=5.10.216-tegra
NODE=/proc/device-tree/spi@7000d400/can@0
SPI_DEVICE=/sys/bus/spi/devices/spi0.0

die() { printf 'U26_CAN_CHECK=FAIL: %s\n' "$*" >&2; exit 1; }
usage() { printf 'Usage: sudo bash %s [--bus] [BITRATE]\n' "$0" >&2; exit 2; }
bus=0
[[ ${1:-} == --bus ]] && { bus=1; shift; }
bitrate=${1:-500000}
[[ $# -le 1 && $bitrate =~ ^[0-9]+$ ]] && (( bitrate >= 10000 && bitrate <= 1000000 )) || usage
[[ $(id -u) -eq 0 ]] || die 'run this with sudo'
. /etc/os-release
[[ ${VERSION_ID:-} == 24.04 ]] || die "needs Ubuntu 24.04 (this is ${PRETTY_NAME:-unknown})"
[[ $(uname -r) == "$KERNEL" ]] || die "needs the $KERNEL kernel (this is $(uname -r))"
command -v python3 > /dev/null && command -v ip > /dev/null || die 'needs python3 and ip'
owner=${SUDO_USER:-}
[[ -n $owner && $owner != root ]] || die 'run with sudo from your own account'
home=$(getent passwd "$owner" | cut -d: -f6)
record=$home/u26-can-check/$(date -u +%Y%m%dT%H%M%SZ)
install -d -o "$owner" -g "$owner" "$home/u26-can-check" "$record" || die "cannot make $record"
exec > >(tee "$record/summary.txt") 2>&1
result=PASS
check() { printf '%s=%s\n' "$1" "$2"; [[ $2 == PASS* || $2 == UNTESTED* ]] || result=FAIL; }
get() { cat "$1" 2> /dev/null | tr -d '\0' || true; }

# --- 1. The device tree.
compat=$(get "$NODE/compatible")
[[ $compat == microchip,mcp2515 ]] || die "no MCP2515 at spi@7000d400 can@0 in this boot's device tree (sudo bash arm-u26-dtb.sh can)"
osc=$(od -An -tu4 --endian=big /proc/device-tree/mcp2515-osc/clock-frequency 2> /dev/null | tr -d ' ')
check CAN_DEVICE_TREE "PASS microchip,mcp2515 on SPI1 CS0, crystal ${osc:-?} Hz (device tree)"

# --- 2. The driver and its interface.
modprobe -q mcp251x 2> /dev/null; modprobe -q can_raw 2> /dev/null
for i in $(seq 20); do [[ -d $SPI_DEVICE/net ]] && break; sleep 0.5; done
driver=$(basename "$(readlink -f "$SPI_DEVICE/driver" 2> /dev/null)" 2> /dev/null)
dev=$(ls "$SPI_DEVICE/net" 2> /dev/null | head -n 1)
dmesg 2> /dev/null | grep -E 'mcp251x|spi0\.0' | tail -n 8 > "$record/kernel-log.txt"
sed 's/^/LOG /' "$record/kernel-log.txt"
if [[ $driver == mcp251x && -n $dev ]]; then
    check CAN_DRIVER "PASS mcp251x on spi0.0 as $dev"
else
    check CAN_DRIVER "FAIL driver ${driver:-none}, interface ${dev:-none} (a wiring or power fault shows as 'Cannot initialize' above)"
    printf 'U26_CAN_CHECK=%s record=%s\n' "$result" "$record"
    exit 1
fi

can_test() {  # MODE FRAMES: loopback (controller returns frames) or bus (another node acknowledges)
    python3 -I - "$dev" "$1" "$2" <<'PY'
import os, select, socket, struct, sys, time
dev, mode, n = sys.argv[1], sys.argv[2], int(sys.argv[3])
FRAME = '=IB3x8s'  # struct can_frame: id, length, padding, data
def sock():
    s = socket.socket(socket.AF_CAN, socket.SOCK_RAW, socket.CAN_RAW)
    s.bind((dev,))
    return s
rx = sock()
tx = sock()
if mode == 'loopback':
    # No local echo: only the controller's receive path can return a frame.
    tx.setsockopt(socket.SOL_CAN_RAW, socket.CAN_RAW_LOOPBACK, 0)
else:
    # The echo of an own frame comes back only once it was sent, which on a
    # bus means another node acknowledged it.
    tx.setsockopt(socket.SOL_CAN_RAW, socket.CAN_RAW_RECV_OWN_MSGS, 1)
sent = []
for i in range(n):
    data = os.urandom(8)
    frame = (0x123 + i, data)
    tx.send(struct.pack(FRAME, frame[0], 8, data))
    sent.append(frame)
want, got, other = list(sent), 0, 0
listen = tx if mode == 'bus' else rx
deadline = time.monotonic() + (2 if mode == 'loopback' else 5)
while time.monotonic() < deadline:
    if not select.select([listen], [], [], 0.2)[0]:
        continue
    can_id, length, data = struct.unpack(FRAME, listen.recv(16))
    frame = (can_id & 0x1fffffff, data[:length])
    if frame in want:
        want.remove(frame)
        got += 1
    else:
        other += 1
print('%d %d %d' % (got, n, other))
PY
}

link() { ip link set "$dev" down; ip link set "$dev" type can bitrate "$bitrate" "$@" && ip link set "$dev" up; }
cleanup() { ip link set "$dev" down 2> /dev/null; ip link set "$dev" type can loopback off 2> /dev/null; }
trap cleanup EXIT

# --- 3. The controller's own loopback.
if link loopback on 2> "$record/link.err"; then
    ip -details link show "$dev" > "$record/link-loopback.txt" 2>&1
    # mcp251x reports half the crystal as the CAN clock.
    grep -o 'clock [0-9]*' "$record/link-loopback.txt" | head -n 1 | sed 's/^clock /CAN_CLOCK (half the crystal) /'
    read -r got n other <<< "$(can_test loopback 16 2> "$record/loopback.err")"
    [[ ${got:-0} -eq 16 ]] && check CAN_LOOPBACK "PASS 16 frames back through the controller at $bitrate bit/s" \
        || check CAN_LOOPBACK "FAIL ${got:-0} of 16 frames back ($(tail -n 1 "$record/loopback.err"))"
else
    check CAN_LOOPBACK "FAIL could not set $dev up in loopback: $(head -n 1 "$record/link.err")"
fi
ip -statistics link show "$dev" > "$record/stats-loopback.txt" 2>&1

# --- 4. On the bus.
if (( bus )); then
    if link loopback off 2> "$record/link.err"; then
        read -r got n other <<< "$(can_test bus 4 2> "$record/bus.err")"
        ip -details -statistics link show "$dev" > "$record/link-bus.txt" 2>&1
        state=$(grep -o 'state [A-Z-]*' "$record/link-bus.txt" | head -n 1)
        printf 'CAN_BUS_RECEIVED %s frames from other nodes in 5 s; %s\n' "${other:-0}" "${state:-state unknown}"
        [[ ${got:-0} -eq 4 ]] && check CAN_BUS "PASS 4 frames acknowledged at $bitrate bit/s" \
            || check CAN_BUS "FAIL ${got:-0} of 4 frames acknowledged (no other node at $bitrate bit/s, wiring, termination or the crystal)"
    else
        check CAN_BUS "FAIL could not set $dev up: $(head -n 1 "$record/link.err")"
    fi
else
    check CAN_BUS 'UNTESTED (run with --bus on a bus with another node)'
fi
chown -R "$owner:$owner" "$record"
printf 'U26_CAN_CHECK=%s record=%s\n' "$result" "$record"
[[ $result == PASS ]]
