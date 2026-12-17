# What was never tested, and what the code says about it

The 26.04 project lists what it never tested on its Nano
([README.md](../README.md), "Untested", and [SAFETY.md](SAFETY.md)). For
each item, this page says whether anything in the 5.10 kernel, its device
tree or the boot firmware gives a reason to expect it to work, and what is
missing.

**How this was checked (2026-11-28), on a PC only.** Sources read:
- The kernel source at the commits the build pins: OE4T's `linux-tegra-5.10`
  `4bce4d1` and, for comparison, `linux-tegra-4.9` `6944a5c`.
- NVIDIA's L4T U-Boot for the Nano: OE4T's `u-boot-tegra`, branch
  `l4t/l4t-r32.6.1-v2020.04`.
- This port's 5.10 device tree, built from the pinned sources as
  `build-jp5-kernel.sh` builds it (with Ubuntu's dtc), and decompiled.

None of this is a hardware result. A "basis" below means the code and
device tree are there, not that the feature works.
[check-u26-io.sh](../scripts/jetson/check-u26-io.sh) reads what can be read
on the Nano without wiring, and with `--loopback` it tests two jumper-wired
loops. It has not run on a Nano yet.

**Since then, on an A02 (2026-12-16 and 17):** Ethernet and 4K over HDMI
work, the over-temperature limits are read back from the kernel's log, and
the board itself runs. Those rows and sections say so; the others are
unchanged.

| Feature | 26.04 status | Basis under 5.10 | What it still needs |
| --- | --- | --- | --- |
| [Ethernet](#ethernet) | Driver loads, made-up address, no cable | Driver and PCIe link: yes. Address: patch 0030 | **Works on an A02** (2026-12-16): 1000 Mbit/s, the board's own address |
| [40-pin GPIO](#the-40-pin-header) | Untested | Strong | A wire (`--loopback`) |
| 40-pin I2C (pins 3/5, 27/28) | Untested | Strong | A device on the bus |
| 40-pin UART (pins 8/10) | `ttyTHS1` came up, no data sent | Strong | A wire (`--loopback`) |
| 40-pin SPI | Untested | Controllers and spidev yes; pins not routed, as in JetPack 4 | The `spi` device tree variant (built, not booted) |
| 40-pin PWM | Untested | Controller yes; pins not routed, as in JetPack 4 | The `pwm` variant (built, not booted) |
| [CAN bus](CAN.md) | Not listed | No CAN controller in the Nano; MCP2515 and USB adapters' drivers built | The `can` variant (MCP2515 on SPI1) and a boot, or a USB adapter |
| 40-pin I2S | Audio off | None while audio is off | Audio |
| [USB device mode](#usb-device-mode) | Driver bound, gadget attached on the reference card, never plugged in | Good | A gadget set up, and a host cable |
| [4K over HDMI](#display-4k-and-displayport) | Untested | Driver yes; framebuffer limit raised | **Works on an A02** (2026-12-16) |
| DisplayPort | Off in the device tree | Medium to low | Device tree work and trial boots |
| [CSI cameras](#csi-cameras) | Off in the device tree | Kernel side built; device tree changes known | A02: the `camera` variant is built, but expected to hang; B01: the same plus its camera mux |
| [Board audio](#audio) | Off in the device tree | HDMI audio: medium. I2S: low | Device tree work, trial boots |
| [Throttling and shutdown](#thermal-throttling-and-shutdown) | Untested | Strong in the code; limits read back on an A02 | Nothing that is safe to try |
| [Long unattended running](#long-unattended-running) | Untested | No watchdog | A soak test |
| [M.2 Wi-Fi card](#m2-wi-fi) | Not listed; only USB Wi-Fi tested | Good | A card |
| [Other boards](#other-boards) | Refused by the converter | A02: accepted by the converter (by board IDs, FAB 200 module). Others: low | **The A02 runs** (2026-12-16). Others: a device tree |

## Ethernet

The Nano's port is a Realtek RTL8111 on the PCIe port `pci@2,0`. Under
5.10 it is driven by NVIDIA's copy of Realtek's `r8168` driver
(`CONFIG_R8168=m`; the kernel build checks that `r8168.ko` exists). The
upstream `r8169` driver is not built.
- **The PCIe link** was fixed in the 26.04 port: the device tree selects the
  pad states that wake the PCIe pads.
- **The driver** loads (README). Its PHY setup is inside the driver, so no
  firmware file is needed.

**The made-up address has a cause in the code.** On the Nano the chip holds
no address. JetPack 4's driver has an NVIDIA addition for that case
(`r8168_get_mac_address_from_dtb` in 4.9's
`nvidia/drivers/net/ethernet/realtek/r8168_n.c`): it reads the board's
address from the device tree property `/chosen/nvidia,ethernet-mac`, which
the boot firmware fills in. JetPack 5's driver is a newer Realtek release
without that addition: `rtl8168_get_mac_address` in
`r8168/r8168_n.c` goes straight to `eth_random_addr`.

The address still reaches the 5.10 kernel. This port boots its device tree
from extlinux `FDT`, and NVIDIA's L4T U-Boot for the Nano copies
`/chosen/nvidia,ethernet-mac` from the firmware's own device tree into it
(`fdt_copy_prop_paths` in `include/configs/tegra210-common.h`, read at
R32.6.1; the Nano runs R32.7.6's, assumed the same). The tree has no
`ethernet` alias, so U-Boot's other route, a `local-mac-address` on the
Ethernet node, does not apply.

[Patch 0030](../patches/jp5/0030-r8168-ethernet-address-from-chosen-as-r32.patch)
adds JetPack 4's fallback back to the 5.10 r8168 driver. When the chip's
address is not valid, it reads `/chosen/nvidia,ethernet-mac` before falling
back to a random one.

**On an A02 (2026-12-16)** with 0030, the interface's address is the one the
boot firmware passes. The port linked at 1000 Mbit/s full duplex and moved
867 and 694 Mbit/s in the two directions with no errors. Its first cable gave
only 100 Mbit/s. An earlier boot of that board, on a kernel without 0030, had
a random address and a link that dropped about every 7 seconds, with PCIe
errors; neither has come back, and why is not known
([patches/jp5/a02](../patches/jp5/a02/README.md#boots-on-an-a02)).

A kernel built without it behaves as below:
- DHCP may hand out a different address after each boot.
- Anything keyed to the board's MAC does not match.
- Whether systemd's default link policy turns the random address into a
  stable made-up one is not recorded.

`check-u26-io.sh` reports:
- `ETHERNET_ADDRESS`: whether the interface's address is the one the boot
  firmware passed. It compares the two but never records either. It fails
  on a kernel without 0030, and it is the test of 0030 on one with it.
- `ETHERNET_LINK`: the link and an IPv4 address, once a cable is in.

## The 40-pin header

The header's pin setup in the 5.10 device tree is NVIDIA's R32.7.6 one,
identical to JetPack 4's apart from phandle numbers. The 5.10 kernel's
pin-mux driver (`nvidia,tegra210-pinmux`, upstream's) applies it at boot,
so the pins should come up as they do under JetPack 4. The pins 5.10 is
known to use (SD card, the power-management chip's I2C, the serial console)
are also set by the boot firmware, so they show the driver does no harm, not
that it sets each pin. `check-u26-io.sh` reads what the kernel reports for
each header pin:

| Pins | Function at boot | Controller under 5.10 | Linux device |
| --- | --- | --- | --- |
| 3, 5 | I2C (`i2c2`) | `i2c@7000c400`, `tegra-i2c` | `/dev/i2c-1` |
| 27, 28 | I2C (`i2c1`) | `i2c@7000c000`, `tegra-i2c` | `/dev/i2c-0` |
| 8, 10 | UART TX, RX (`uartb`) | `serial@70006040`, `serial-tegra` | `/dev/ttyTHS1` |
| 11, 36 | GPIO (RTS, CTS not routed) | | |
| 19, 21, 23, 24, 26 | GPIO (SPI1 not routed) | `spi@7000d400`, `spi-tegra114` | `/dev/spidev0.0`, `0.1` |
| 13, 16, 18, 22, 37 | GPIO (SPI2 not routed) | `spi@7000d600`, `spi-tegra114` | `/dev/spidev1.0`, `1.1` |
| 32, 33 | GPIO (PWM not routed) | `pwm@7000a000`, `tegra-pwm` | a `pwmchip` |
| 12, 35, 38, 40 | GPIO (I2S4 not routed) | audio is off | |
| 7, 15, 29, 31 | GPIO | | |

- **GPIO.** The controller is upstream's `gpio-tegra`
  (`CONFIG_GPIO_TEGRA` defaults on for Tegra), with sysfs GPIO
  (`CONFIG_GPIO_SYSFS=y`) and the character device. It works under 5.10:
  the micro-USB port's VBUS detection reads GPIO CC4 through it (trial 31).
  Upstream numbers its 256 lines from 0, as JetPack 4 does, so the
  usual Jetson Nano numbers hold (pin 7 is GPIO 216, pin 29 is 149, pin 31
  is 200). No GPIO library (Jetson.GPIO, libgpiod's tools) is installed by
  the converter.
- **I2C.** Same driver as the power-management chip's bus, which works.
  `CONFIG_I2C_CHARDEV=y` gives `/dev/i2c-*`. No device is described on
  either header bus. `i2c-tools` is not installed.
- **UART.** `ttyTHS1` and `ttyTHS2` came up under 5.10 after trial 30
  (patches/jp5/NOTES.md). No data has gone through them. No login runs on
  `ttyTHS1`.
- **SPI.** The device tree describes both controllers, each with two
  `tegra-spidev` children:
  - 5.10's `spi-tegra114` matches `nvidia,tegra210-spi`, and its `spidev`
    lists `tegra-spidev`. Both are modules, loaded on demand, with the APB
    DMA they use built in.
  - The pins are not routed to SPI at boot, exactly as under JetPack 4,
    where NVIDIA's `jetson-io` tool changes the pin mux. `jetson-io` is not
    on a converted system, and its device tree overlays are for JetPack 4's
    tree.
  - [tegra210-p3449-0000-r35-hdr40-spi.dtsi](../patches/jp5/tegra210-p3449-0000-r35-hdr40-spi.dtsi)
    routes them with `jetson-io`'s settings. `build-jp5-kernel.sh` builds
    it into the `spi` variant of each board's tree, and the converter
    installs it beside the default. `sudo bash arm-u26-dtb.sh spi` tries it
    for one boot. Compiled on a PC; not booted.
- **PWM.** The controller works under 5.10: the fan runs on its channel 3
  and the GPU's voltage regulator on channel 1. Pins 32 and
  33 are not routed to PWM at boot, the same as SPI. The `pwm` variant
  routes them to channels 0 and 2 (`sudo bash arm-u26-dtb.sh pwm`).
- **CAN.** The Nano has no CAN controller. The `can` variant adds an
  MCP2515 on SPI1 ([CAN.md](CAN.md)).
- **I2S** needs the audio engine, which is off ([Audio](#audio)).

`check-u26-io.sh` lists every header pin's function as the running kernel
reports it (debugfs), and checks each controller and device node. With
`--loopback` it sends 1 KiB from pin 8 to pin 10, and drives pin 29 while
reading pin 31. Place the jumper wires with the Nano off, with nothing else
on those pins.

## USB device mode

Trial 31 turned the micro-USB port's device controller on in the device
tree (`xudc@700d0000`, with the names 5.10's `tegra-xudc` reads). On the
reference card, JetPack 4's own device-mode service then attached its
gadget (patches/jp5/NOTES.md). The kernel has the gadget functions built in
(`CONFIG_USB_CONFIGFS` with ACM, ECM, NCM, RNDIS and mass storage).

A converted system carries none of NVIDIA's services, so it sets up no
gadget. Nothing has been connected to the port as a host either. What is
missing is a configfs gadget (for example network over USB) and a cable to
a computer.

## Display: 4K and DisplayPort

- **4K over HDMI.** HDMI runs through display head 0 and `sor1`, on
  NVIDIA's display driver with its HDMI 2.0 support built in
  (`TEGRA_HDMI2_0`, NOTES.md). The 26.04 build was tested at 1080p only. On
  an A02 (2026-12-16), a 3840x2160 screen runs at its own size. It first
  stopped the boot: one 4K frame needs 31.64 MiB and the device tree's
  `nvidia,fbmem-size` allowed 16 MiB. It is 32 MiB now, for both boards.
- **DisplayPort** uses head 1 (`dc@54240000`), `sor` and `dpaux`, all off
  in the device tree. Turning them on means the same kind of work trial 18
  did for head 0 (power domains by name, then trial boots), on a display
  path R35 never ran on this chip.

## CSI cameras

The camera nodes are off in the device tree. The kernel side is there,
built and on by default for Tegra210:
- NVIDIA's VI driver (`nvhost-vi`, `VIDEO_TEGRA_VI`) with its VI2 and CSI2
  capture code;
- the camera platform driver;
- MIPI pad calibration;
- the VI bus clock (`vi_v4l2.cbus`);
- the Raspberry Pi camera v2's IMX219 driver (`nv_imx219`, a module).

Host1x's camera clock defaults were removed because `CLK_OUT_3` moved out
of 5.10's clock driver. The IMX219 camera board has its own 24 MHz clock,
so that one does not matter for it.

What has to change is the device tree:
- the VI's I2C bus gets 5.10's compatible and clock names
  (`nvidia,tegra210-i2c-vi`);
- the sensor gets `sony,imx219`, which R35's driver matches instead of
  R32's `nvidia,imx219`;
- the VI goes behind the upstream SMMU, like VIC.

[patches/jp5/a02](../patches/jp5/a02/README.md) has those changes for the
A02's one connector, compiled, not booted. Expect that variant to hang: by
its code, 5.10's `i2c-tegra` waits for itself when it starts the VI's I2C
bus ([why](../patches/jp5/a02/README.md#the-power-sensor)). That needs a
kernel fix first. The B01's two connectors also
need its I2C mux on. Raw capture through V4L2 needs only the VI. JetPack
4's Argus also needs an ISP, which is not started.

## Audio

All audio nodes are off: the audio engine (`aconnect`, `ahub`), the sound
card and the HDA controller.
- **HDMI audio** goes through the HDA controller (`hda@70030000`). 5.10
  builds its driver and the HDMI codec as modules (`SND_HDA_TEGRA`,
  `SND_HDA_CODEC_HDMI`), and NVIDIA's display driver already handles HDMI
  audio's part of the display (NOTES.md, patch 0028). Turning the node on
  and trying it is the plausible first step.
- **I2S** (and the header's I2S pins) needs the audio engine. R35 builds its
  Tegra210-generation drivers, but R32's sound card node is written for
  JetPack 4's machine driver, which R35 replaces, so it needs a new sound
  card description.

## Thermal throttling and shutdown

The thermal sensor and throttle driver is upstream's `soctherm`
(`CONFIG_TEGRA_SOCTHERM=y`, matching `nvidia,tegra210-soctherm`). The Nano's
device tree already uses upstream's binding for its hardware throttle:

| Sensor | Throttle (software) | Hardware throttle | Shutdown |
| --- | --- | --- | --- |
| CPU | 97 °C, NVIDIA's balanced throttle | 100.5 °C, `heavy`: CPU throttled 85%, GPU at level 3 (high) | 102 °C |
| GPU | 97.5 °C, NVIDIA's balanced throttle | 101 °C, `heavy` | 102.5 °C |

Below those, the DFLL's thermal caps lower the CPU's voltage limit at 66
and 86 °C (the limits are in the kernel's tables).

- R35 still carries NVIDIA's drivers for the softer stages
  (`tegra_throttle.c` for the balanced throttle, `tegra-dfll-action.c`,
  `userspace_alert.c`).
- `soctherm` logs what it programmed into the hardware at boot ("thermtrip:
  will shut down when …", "throttrip: will throttle when …").
- `check-u26-io.sh` reads those lines and every zone's trips and bound
  cooling devices. That shows whether the setup is in place, not that it
  acts. Making the board that hot on purpose is not suggested.
- On an A02 (2026-12-17) the kernel's log gives these limits: throttle at
  100.5 °C (CPU) and 101 °C (GPU), as in the table, and shutdown at 102.5 °C
  (CPU) and 103 °C (GPU), each 0.5 °C above the table's.

## Long unattended running

There is no hardware watchdog in either kernel's device tree: the Tegra
watchdog is disabled in R32's too. R32's software watchdog node is enabled
there and disabled in this port's tree. `panic=10` restarts the Nano after
a kernel panic, and ramoops keeps the last console log across a warm reset,
but a hang needs a power cycle. A soak test (days under a typical load) has
not been done.

## M.2 Wi-Fi

Not on the 26.04 list, which tested Wi-Fi only through a USB adapter. The
M.2 Key E slot's PCIe port (`pci@1,0`) is on, and the kernel builds Intel
(`iwlwifi`, `iwlmvm`), Realtek (`rtl8822ce`), Qualcomm (`ath10k`) and
Broadcom (`brcmfmac`) PCIe Wi-Fi drivers. The converter installs the Intel
8265's and Realtek's firmware. Untested with a card.

## Other boards

The 26.04 converter refuses the A02 carrier, the 2GB Nano and the eMMC
module. Each has its own NVIDIA device tree, and this port's 5.10 overlay is the
B01's.

- **The A02 carrier** with the 4GB module is the closest. On the 24.04
  branch, the converter and the arming scripts accept it.
  [patches/jp5/a02](../patches/jp5/a02/README.md) has its tree. It reuses
  the B01 overlay. It adds the A02 carrier's own fragment (the USB hub's
  enable regulator on GPIO PA6). It also applies fragment 9 instead of 13,
  for the A02's FAB 200 module. It also has SPI, PWM, camera, CAN and
  combined variants. The main tree runs on an A02 (2026-12-16); the variants
  are compiled on a PC and have not booted.

  The converter picks the board from the firmware's board IDs, because
  JetPack 4.6 boots the B01 tree on an A02 too. Its settings for the
  module fragments match what JetPack 4 made of them on an A02
  (2026-11-28). It refuses a newer module on the A02 carrier, which
  needs fragment 13.
- **The 2GB Nano and the eMMC module** need a device tree overlay of their
  own and boots on the board.

## And one thing the kernel exposes

The module's boot flash (QSPI, `spi@70410000` with its `MX25U3235F` flash)
is enabled in the device tree. Its drivers are built as modules
(`QSPI_TEGRA210`, `MTD_QSPI_FLASH`), so 5.10 may present it as an MTD
device, as JetPack 4 does. Nothing in this repository opens it (SAFETY.md).
`check-u26-io.sh` only reports whether it is there.
