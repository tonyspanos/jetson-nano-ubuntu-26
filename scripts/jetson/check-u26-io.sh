#!/usr/bin/env bash
# Check the Nano's I/O that the 26.04 project left untested, under the 5.10
# kernel: Ethernet, the 40-pin header, USB device mode, the thermal throttle
# and shutdown setup, and what else the kernel exposes (watchdog, boot flash).
#
# Usage, from an SSH login or a terminal on the Nano:
#   sudo bash check-u26-io.sh              read-only checks
#   sudo bash check-u26-io.sh --loopback   also two wired tests (below)
#
# Root only to read debugfs and the kernel log, and for --loopback's GPIO and
# serial port. It writes nothing but its record, ~/u26-io-check/<stamp> of the
# account that ran sudo, and checks:
#   1. Ethernet: the PCIe device, its r8168 driver, the link, and where its
#      hardware address came from: the kernel's addr_assign_type, and whether
#      it equals the one the bootloader passes in /chosen/nvidia,ethernet-mac
#      (JetPack 4's r8168 reads that; JetPack 5's does not). Addresses are
#      compared, never recorded;
#   2. the 40-pin header: the GPIO controller (tegra-gpio, 256 lines), each
#      header pin's function in the pin multiplexer, the I2C buses on pins 3/5
#      (i2c-1) and 27/28 (i2c-0), the SPI controllers and spidev nodes for
#      pins 19-26 (spidev0.*) and 13-37 (spidev1.*), the UART on pins 8/10
#      (ttyTHS1) and the PWM controller for pins 32/33. Nothing on the header
#      is driven or probed;
#   3. USB device mode: tegra-xudc's UDC on the micro-USB port and any gadget;
#   4. thermal: soctherm's hardware throttle and shutdown temperatures from the
#      kernel log, and each zone's trips and bound cooling devices;
#   5. INFO only: watchdog devices and whether the boot flash (QSPI) is
#      exposed as an MTD device (it is never opened here).
# --loopback, with jumper wires placed while the Nano was off, and nothing else
# on those pins:
#   pin 8 to pin 10: 1 KiB sent on ttyTHS1 at 115200 baud must come back;
#   pin 29 to pin 31: GPIO 149 drives low then high, GPIO 200 must read it.
#   Both GPIOs start as inputs and end unexported.
#   pin 19 to pin 21, only when the SPI device tree routes those pins
#   (...-r35-spi.dtb): 64 bytes at 1 MHz through /dev/spidev0.0 must come
#   back on MISO.
# The last line is U26_IO_CHECK=PASS or FAIL. UNTESTED marks what needs a
# cable, a wire or a pin-mux change that is not there; it does not fail.
#
# Status: written for the 24.04 port on 2026-11-28 and not yet run on a Nano.
set -uo pipefail

KERNEL=5.10.216-tegra
SYS=/sys
DEBUGFS=/sys/kernel/debug
LOOPBACK=0

die() { printf 'U26_IO_CHECK=FAIL: %s\n' "$*" >&2; exit 1; }
case $# in
    0) ;;
    1) [[ $1 == --loopback ]] && LOOPBACK=1 || { printf 'Usage: sudo bash %s [--loopback]\n' "$0" >&2; exit 2; } ;;
    *) printf 'Usage: sudo bash %s [--loopback]\n' "$0" >&2; exit 2 ;;
esac
[[ $(id -u) -eq 0 ]] || die 'run this with sudo'
. /etc/os-release
[[ ${VERSION_ID:-} == 24.04 ]] || die "needs Ubuntu 24.04 (this is ${PRETTY_NAME:-unknown})"
[[ $(uname -r) == "$KERNEL" ]] || die "needs the $KERNEL kernel (this is $(uname -r))"
owner=${SUDO_USER:-}
[[ -n $owner && $owner != root ]] || die 'run with sudo from your own account'
home=$(getent passwd "$owner" | cut -d: -f6)
[[ -n $home && -d $home ]] || die "no home for $owner"
record=$home/u26-io-check/$(date -u +%Y%m%dT%H%M%SZ)
install -d -o "$owner" -g "$owner" "$home/u26-io-check" "$record" || die "cannot make $record"
exec > >(tee "$record/summary.txt") 2>&1
result=PASS
check() { printf '%s=%s\n' "$1" "$2"; [[ $2 == PASS* || $2 == UNTESTED* ]] || result=FAIL; }
info() { printf 'INFO %s\n' "$*"; }
get() { cat "$1" 2> /dev/null | tr -d '\0' || true; }
driver_of() { local d; d=$(readlink -f "$1/driver" 2> /dev/null) && printf '%s' "${d##*/}" || printf -- '-'; }
# The kernel log with hardware addresses masked.
dmesg 2> /dev/null | sed -E 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/xx:xx:xx:xx:xx:xx/g' > "$record/dmesg.txt"
cleanup() {
    local g
    for g in "${exported[@]:-}"; do
        [[ -n $g ]] && echo in > "$SYS/class/gpio/gpio$g/direction" 2> /dev/null
        [[ -n $g ]] && echo "$g" > "$SYS/class/gpio/unexport" 2> /dev/null
    done
    chown -R "$owner:$owner" "$record"
}
exported=()
trap cleanup EXIT

# --- 1. Ethernet.
eth='' pci=''
for dev in "$SYS"/bus/pci/devices/*; do
    [[ $(get "$dev/vendor") == 0x10ec && $(get "$dev/device") == 0x8168 ]] && pci=$dev
done
if [[ -z $pci ]]; then
    check ETHERNET_PCI 'FAIL no Realtek 10ec:8168 on PCIe'
else
    printf 'ETHERNET_PCI %s driver=%s link=%s x%s\n' "${pci##*/}" "$(driver_of "$pci")" \
        "$(get "$pci/current_link_speed")" "$(get "$pci/current_link_width")"
    [[ $(driver_of "$pci") == r8168 ]] && check ETHERNET_DRIVER PASS || check ETHERNET_DRIVER "FAIL driver $(driver_of "$pci")"
    for net in "$pci"/net/*; do [[ -d $net ]] && eth=${net##*/}; done
fi
if [[ -n $eth ]]; then
    n=$SYS/class/net/$eth
    assign=$(get "$n/addr_assign_type")
    case $assign in 0) how=permanent ;; 1) how=random ;; 2) how=stolen ;; 3) how='set from userspace' ;; *) how=unknown ;; esac
    chosen=$(get /proc/device-tree/chosen/nvidia,ethernet-mac | tr 'A-F' 'a-f')
    now=$(get "$n/address" | tr 'A-F' 'a-f')
    printf 'ETHERNET %s addr_assign_type=%s (%s) bootloader_address=%s\n' "$eth" "$assign" "$how" \
        "$([[ -n $chosen ]] && echo present || echo absent)"
    grep -E 'r8168.*(Invalid ether addr|Random ether addr)' "$record/dmesg.txt" | head -n 2 | sed 's/^/ETHERNET_LOG /'
    if [[ -n $chosen && $now == "$chosen" ]]; then
        check ETHERNET_ADDRESS "PASS the board's own address (as the bootloader passes it)"
    elif [[ -n $chosen ]]; then
        check ETHERNET_ADDRESS "FAIL $how address, not the one the bootloader passes (/chosen/nvidia,ethernet-mac)"
    else
        check ETHERNET_ADDRESS "FAIL $how address, and no /chosen/nvidia,ethernet-mac from the bootloader"
    fi
    carrier=$(get "$n/carrier")
    ipv4=no
    ip -4 -o addr show dev "$eth" 2> /dev/null | grep -q ' inet ' && ipv4=yes
    printf 'ETHERNET_LINK carrier=%s speed=%s duplex=%s ipv4=%s\n' "${carrier:--}" "$(get "$n/speed")" "$(get "$n/duplex")" "$ipv4"
    if [[ $carrier == 1 && $ipv4 == yes ]]; then check ETHERNET_LINK "PASS $(get "$n/speed") Mb/s with IPv4"
    elif [[ $carrier == 1 ]]; then check ETHERNET_LINK 'FAIL a link but no IPv4 address'
    else check ETHERNET_LINK 'UNTESTED no link (no cable?)'; fi
    printf 'ETHERNET_ERRORS rx=%s tx=%s\n' "$(get "$n/statistics/rx_errors")" "$(get "$n/statistics/tx_errors")"
elif [[ -n $pci ]]; then
    check ETHERNET_INTERFACE 'FAIL no network interface on the Realtek device'
fi

# --- 2. The 40-pin header (Jetson Nano B01 J41): pin, pad, GPIO offset.
HEADER='3:gen2_i2c_sda_pj3:75 5:gen2_i2c_scl_pj2:74 7:aud_mclk_pbb0:216 8:uart2_tx_pg0:48
10:uart2_rx_pg1:49 11:uart2_rts_pg2:50 12:dap4_sclk_pj7:79 13:spi2_sck_pb6:14 15:lcd_te_py2:194
16:spi2_cs1_pdd0:232 18:spi2_cs0_pb7:15 19:spi1_mosi_pc0:16 21:spi1_miso_pc1:17 22:spi2_miso_pb5:13
23:spi1_sck_pc2:18 24:spi1_cs0_pc3:19 26:spi1_cs1_pc4:20 27:gen1_i2c_sda_pj0:72 28:gen1_i2c_scl_pj1:73
29:cam_af_en_ps5:149 31:pz0:200 32:lcd_bl_pwm_pv0:168 33:pe6:38 35:dap4_fs_pj4:76 36:uart2_cts_pg3:51
37:spi2_mosi_pb4:12 38:dap4_din_pj5:77 40:dap4_dout_pj6:78'
base=''
for chip in "$SYS"/class/gpio/gpiochip*; do
    [[ $(get "$chip/label") == tegra-gpio ]] && base=$(get "$chip/base") ngpio=$(get "$chip/ngpio")
done
if [[ -n $base ]]; then
    [[ $ngpio == 256 ]] && check GPIO_CONTROLLER "PASS tegra-gpio, base $base, 256 lines (JetPack 4's numbers are base 0)" \
        || check GPIO_CONTROLLER "FAIL tegra-gpio has $ngpio lines"
else
    check GPIO_CONTROLLER 'FAIL no tegra-gpio chip in /sys/class/gpio'
fi
pins=$DEBUGFS/pinctrl/700008d4.pinmux/pinmux-pins
if [[ -r $pins ]]; then
    for entry in $HEADER; do
        IFS=: read -r pin pad offset <<< "$entry"
        line=$(grep -m 1 "(${pad^^})" "$pins")
        fn=$(sed -n 's/.* function \([a-z0-9_]*\) group .*/\1/p' <<< "$line")
        gpio=$(grep -oE 'GPIO UNCLAIMED|[^ ]*gpio[^ ]*:[0-9]+' <<< "$line" | head -n 1)
        printf 'HEADER pin %-2s %-17s gpio %-3s function=%-6s %s\n' "$pin" "$pad" $((${base:-0} + offset)) \
            "${fn:--}" "${gpio:-}"
    done > "$record/header-pins.txt"
    cat "$record/header-pins.txt"
    fn_of() { awk -v p="$1" '$3 == p { sub("function=", "", $7); print $7 }' "$record/header-pins.txt"; }
    [[ $(fn_of 3) == i2c2 && $(fn_of 5) == i2c2 && $(fn_of 27) == i2c1 && $(fn_of 28) == i2c1 ]] \
        && check HEADER_I2C_PINS PASS || check HEADER_I2C_PINS "FAIL pins 3/5/27/28 are $(fn_of 3)/$(fn_of 5)/$(fn_of 27)/$(fn_of 28)"
    [[ $(fn_of 8) == uartb && $(fn_of 10) == uartb ]] && check HEADER_UART_PINS PASS \
        || check HEADER_UART_PINS "FAIL pins 8/10 are $(fn_of 8)/$(fn_of 10)"
    [[ $(fn_of 19) == spi1 ]] && spi_pins0=yes || spi_pins0=no
    [[ $(fn_of 13) == spi2 ]] && spi_pins1=yes || spi_pins1=no
    [[ $(fn_of 32) == pwm0 || $(fn_of 33) == pwm2 ]] && pwm_pins=yes || pwm_pins=no
else
    check HEADER_PINMUX "FAIL cannot read $pins (debugfs)"
    spi_pins0=unknown spi_pins1=unknown pwm_pins=unknown
fi
for bus in 0:7000c000:'27/28' 1:7000c400:'3/5'; do
    IFS=: read -r n addr where <<< "$bus"
    dev=$SYS/bus/i2c/devices/i2c-$n
    parent=$(readlink -f "$dev/.." 2> /dev/null)
    if [[ -c /dev/i2c-$n && $parent == */$addr.i2c ]]; then
        check "HEADER_I2C$n" "PASS /dev/i2c-$n on $addr.i2c (pins $where), $(driver_of "$parent"), name $(get "$dev/name")"
    else
        check "HEADER_I2C$n" "FAIL no /dev/i2c-$n on $addr.i2c (pins $where)"
    fi
done
tty=$(readlink -f "$SYS/class/tty/ttyTHS1/device" 2> /dev/null)
[[ -c /dev/ttyTHS1 && ${tty##*/} == 70006040.serial ]] && check HEADER_UART "PASS ttyTHS1 on 70006040.serial ($(driver_of "$tty"))" \
    || check HEADER_UART "FAIL no ttyTHS1 on 70006040.serial"
for bus in 0:7000d400 1:7000d600; do
    IFS=: read -r n addr <<< "$bus"
    ctl=$SYS/bus/platform/devices/$addr.spi
    nodes=$(ls /dev/spidev"$n".* 2> /dev/null | tr '\n' ' ')
    printf 'SPI%s %s driver=%s nodes=%s\n' "$n" "$addr" "$(driver_of "$ctl")" "${nodes:-none}"
    muxed=spi_pins$n
    if [[ $(driver_of "$ctl") == spi-tegra114 && -n $nodes ]]; then
        if [[ ${!muxed} == yes ]]; then check "HEADER_SPI$n" "PASS controller and ${nodes% }"
        else check "HEADER_SPI$n" "UNTESTED controller and ${nodes% } ready; the pins are not muxed to SPI (as in JetPack 4)"; fi
    else
        check "HEADER_SPI$n" "FAIL controller driver $(driver_of "$ctl"), spidev nodes ${nodes:-none}"
    fi
done
pwm=''
for chip in "$SYS"/class/pwm/pwmchip*; do
    [[ $(readlink -f "$chip/device") == */7000a000.pwm ]] && pwm=$chip
done
if [[ -n $pwm ]]; then
    [[ $pwm_pins == yes ]] && check HEADER_PWM "PASS ${pwm##*/} ($(get "$pwm/npwm") channels)" \
        || check HEADER_PWM "UNTESTED ${pwm##*/} ($(get "$pwm/npwm") channels) ready; pins 32/33 are not muxed to PWM (as in JetPack 4)"
else
    check HEADER_PWM 'FAIL no pwmchip for 7000a000.pwm'
fi

# --- 3. USB device mode on the micro-USB port.
udc=$SYS/class/udc/700d0000.xudc
if [[ -e $udc ]]; then
    gadgets=$(grep -lx 700d0000.xudc /sys/kernel/config/usb_gadget/*/UDC 2> /dev/null | cut -d/ -f6 | tr '\n' ' ')
    printf 'USB_DEVICE udc=700d0000.xudc state=%s role=%s gadget=%s\n' "$(get "$udc/state")" \
        "$(get "$SYS/class/usb_role/usb2-0-role-switch/role" 2> /dev/null)" "${gadgets:-none}"
    if [[ -n $gadgets ]]; then check USB_DEVICE "PASS UDC with gadget ${gadgets% }"
    else check USB_DEVICE 'UNTESTED the UDC is there; no gadget is configured (a converted system sets up none)'; fi
else
    check USB_DEVICE 'FAIL no 700d0000.xudc UDC'
fi

# --- 4. Thermal throttle and shutdown.
trips=$(grep -E 'soctherm.*(thermtrip|throttrip):' "$record/dmesg.txt")
printf '%s\n' "$trips" | sed '/^$/d; s/^/THERMAL_LOG /'
grep -q 'thermtrip: will shut down when' <<< "$trips" && check THERMAL_SHUTDOWN "PASS $(grep -c 'thermtrip: will shut down' <<< "$trips") sensor groups" \
    || check THERMAL_SHUTDOWN 'FAIL soctherm logged no hardware shutdown temperature'
grep -q 'throttrip: will throttle when' <<< "$trips" && check THERMAL_THROTTLE "PASS $(grep -c 'throttrip: will throttle' <<< "$trips") sensor groups" \
    || check THERMAL_THROTTLE 'FAIL soctherm logged no hardware throttle temperature'
for zone in "$SYS"/class/thermal/thermal_zone*; do
    line="$(get "$zone/type") temp=$(get "$zone/temp") mode=$(get "$zone/mode")"
    for t in "$zone"/trip_point_*_type; do
        [[ -f $t ]] || continue
        i=${t##*trip_point_}; i=${i%_type}
        line+=" trip$i=$(get "$t")@$(get "$zone/trip_point_${i}_temp")"
    done
    for c in "$zone"/cdev[0-9]*; do
        [[ -d $c ]] && line+=" ${c##*/}=$(get "$c/type")@trip$(get "${c}_trip_point")"
    done
    printf 'THERMAL_ZONE %s\n' "$line"
done
for c in "$SYS"/class/thermal/cooling_device*; do
    printf 'COOLING_DEVICE %s type=%s state=%s/%s\n' "${c##*/}" "$(get "$c/type")" "$(get "$c/cur_state")" "$(get "$c/max_state")"
done

# --- 5. What else the kernel exposes (not judged).
info "watchdog devices: $(ls /dev/watchdog* 2> /dev/null | tr '\n' ' ')$(ls /dev/watchdog* > /dev/null 2>&1 || echo none)"
for m in "$SYS"/class/mtd/mtd*; do
    [[ -e $m/name ]] && info "MTD ${m##*/} name=$(get "$m/name") size=$(get "$m/size") on $(readlink -f "$m/device" | sed 's|.*/||')"
done
[[ -e $SYS/class/mtd ]] || info 'MTD: no MTD class (the boot flash is not exposed)'

# --- Wired tests.
if (( LOOPBACK )); then
    if [[ -c /dev/ttyTHS1 ]]; then
        work=$(mktemp -d)
        head -c 1024 /dev/urandom > "$work/sent"
        if stty -F /dev/ttyTHS1 115200 raw -echo -crtscts -ixon -ixoff cs8 -cstopb -parenb 2> "$work/stty.err"; then
            timeout 5 head -c 1024 < /dev/ttyTHS1 > "$work/got" &
            reader=$!
            sleep 0.5
            cat "$work/sent" > /dev/ttyTHS1
            wait "$reader"
            if cmp -s "$work/sent" "$work/got"; then check LOOPBACK_UART 'PASS 1024 bytes back on pins 8-10'
            else check LOOPBACK_UART "FAIL $(stat -c %s "$work/got") of 1024 bytes back$(cmp -s <(head -c "$(stat -c %s "$work/got")" "$work/sent") "$work/got" || echo ', changed')"; fi
        else
            check LOOPBACK_UART "FAIL stty: $(head -n 1 "$work/stty.err")"
        fi
        rm -rf "$work"
    else
        check LOOPBACK_UART 'FAIL no /dev/ttyTHS1'
    fi
    if [[ -n $base ]]; then
        out=$((base + 149)) in=$((base + 200)) ok=1
        for g in "$in" "$out"; do
            if echo "$g" > "$SYS/class/gpio/export" 2> /dev/null; then exported+=("$g")
            else ok=0; fi
            echo in > "$SYS/class/gpio/gpio$g/direction" 2> /dev/null || ok=0
        done
        if (( ok )); then
            echo low > "$SYS/class/gpio/gpio$out/direction"; sleep 0.1; lo=$(get "$SYS/class/gpio/gpio$in/value")
            echo 1 > "$SYS/class/gpio/gpio$out/value"; sleep 0.1; hi=$(get "$SYS/class/gpio/gpio$in/value")
            echo in > "$SYS/class/gpio/gpio$out/direction"
            [[ $lo == 0 && $hi == 1 ]] && check LOOPBACK_GPIO 'PASS pin 31 read pin 29 low and high' \
                || check LOOPBACK_GPIO "FAIL pin 31 read $lo then $hi for low then high"
        else
            check LOOPBACK_GPIO "FAIL could not export GPIO $out and $in as inputs (in use?)"
        fi
    else
        check LOOPBACK_GPIO 'FAIL no tegra-gpio chip'
    fi
    if [[ ${spi_pins0:-no} != yes ]]; then
        check LOOPBACK_SPI 'UNTESTED pins 19/21 are not SPI (boot the -spi device tree for this test)'
    elif [[ ! -c /dev/spidev0.0 ]]; then
        check LOOPBACK_SPI 'FAIL no /dev/spidev0.0'
    else
        # One full-duplex transfer (SPI_IOC_MESSAGE(1), struct spi_ioc_transfer).
        spi=$(python3 -I - /dev/spidev0.0 2>&1 <<'PY'
import ctypes, fcntl, os, struct, sys
n = 64
tx = ctypes.create_string_buffer(os.urandom(n), n)
rx = ctypes.create_string_buffer(n)
xfer = struct.pack('=QQIIHBBBBBB', ctypes.addressof(tx), ctypes.addressof(rx), n, 1000000, 0, 8, 0, 0, 0, 0, 0)
fd = os.open(sys.argv[1], os.O_RDWR)
try:
    fcntl.ioctl(fd, 0x40206b00, xfer)
finally:
    os.close(fd)
bad = sum(a != b for a, b in zip(rx.raw, tx.raw))
print('PASS 64 bytes back on pin 21 at 1 MHz' if not bad else 'FAIL %d of 64 bytes differ' % bad)
PY
)
        spi=$(tail -n 1 <<< "$spi")
        [[ $spi == PASS* || $spi == FAIL* ]] || spi="FAIL $spi"
        check LOOPBACK_SPI "$spi"
    fi
else
    check LOOPBACK 'UNTESTED (run with --loopback and wires on pins 8-10 and 29-31, and 19-21 with the SPI device tree)'
fi

printf 'U26_IO_CHECK=%s record=%s\n' "$result" "$record"
[[ $result == PASS ]]
