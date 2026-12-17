# The A02 carrier

The project's Nano is a B01 (two camera connectors). This folder holds the
5.10 device trees for the earlier **A02** developer kit (one camera
connector): the A02 carrier with its FAB 200 module, as on the A02 this
branch is tested on.

| Tree | What it adds |
| --- | --- |
| `...-a02-r35` | The A02 under 5.10, as the B01 tree is for the B01, with the module's [power sensor](#the-power-sensor). The converter installs it and boots it when the board IDs say A02 |
| `...-a02-r35-spi` | The header's SPI1 and SPI2 routed |
| `...-a02-r35-pwm` | PWM on header pins 32 and 33 |
| `...-a02-r35-camera` | The CSI camera connector (Raspberry Pi camera v2, IMX219) |
| `...-a02-r35-can` | An MCP2515 CAN controller on SPI1 ([docs/CAN.md](../../../docs/CAN.md)) |
| `...-a02-r35-all` | Camera, SPI, CAN and PWM at once |

`build-jp5-kernel.sh` builds all six. On an A02 the converter boots the
first and installs the other five beside it in `/boot/jp5`. To try one for
a single boot:
- `bash arm-u26-dtb.sh` lists the variants;
- `sudo bash arm-u26-dtb.sh can` (or `spi`, `pwm`, `camera`, `all`) arms
  one boot of it, falling back to the current tree on the boot after.

**Status: the main tree runs on an A02 (2026-12-16); the five variants have
never booted.** The converter accepts the A02 carrier with a FAB 200 module
only ([below](#what-the-a02-needs-that-the-b01-does-not)). The board IDs, and
the JetPack 4 settings the tree copies, were read on that A02 under JetPack
4.6.6 (2026-11-28).

## Boots on an A02

All on one board, the failures included:

| Date | Kernel and tree | Result |
| --- | --- | --- |
| 2026-11-28 | This branch's kernel and first A02 tree, on a card that the converter wrote on the A02 itself | **Failed.** Two boots, neither mounted the card. The HDMI screen went blank |
| 2026-12-02 | The published 26.04 image's kernel (without patch 0030), this tree with the OC1 change below | **Half worked.** The first boot brought the system up, with a black HDMI screen, a random Ethernet address, a link that dropped about every 7 seconds, and PCIe errors. The second never mounted the card |
| 2026-12-16 | This branch's kernel and tree, with OC1 and a 32 MiB framebuffer, in an image built on a PC | **Works.** Every boot that day mounted the card: the first start, stage 2, two one-boot trials and the restarts between. HDMI at 3840x2160, Ethernet, USB and the GPU work, with no PCIe errors in the log |

Two faults were found on the way:
- **OC1.** 5.10's soctherm reads whether a property is there, where JetPack
  4's driver reads its value. The common description's placeholders then
  made the over-current alarm OC1 active-low with its interrupt on, and its
  pad reads low on this module. The tree deletes the two properties.
- **The framebuffer.** A 4K frame needs 31.64 MiB, and
  `nvidia,fbmem-size` allowed 16 MiB, which stopped the boot with a 4K screen
  attached. It is 32 MiB now.

What caused the PCIe errors, the dropping link and the failed second boot of
2026-12-02 is not known. Several things changed between the trials, so they
may come back.

## The power sensor

The module's INA3221 (0x40) measures the 5 V input, the GPU and the CPU. It
sits on the camera connector's I2C bus (PS2, PS3), which JetPack 4 drives
with the VI's I2C controller. 5.10's `i2c-tegra` cannot: for
`nvidia,tegra210-i2c-vi`, its runtime resume calls a function that waits for
that same resume to end. That was found by reading the code, not by a trial.

So the A02 tree runs the two pins as plain GPIOs (`i2c-gpio`) with hwmon's
`ina3221` driver. On the A02 (2026-12-16):

| | Input | CPU | GPU |
| --- | --- | --- | --- |
| Little running | 3.2 W | 0.7 W | 0.04 W |
| Four CPU cores busy | 6.5 W | 3.7 W | 0.04 W |

The sensor was not compared with an external meter. The B01's tree does not
have it. The `camera` and `all` variants turn it off, because they need the
same two pins.

## What the A02 needs that the B01 does not

NVIDIA's R32.7.6 trees for the two carriers differ in:
- the camera path (one sensor on the VI's own I2C bus, against the B01's
  two behind an I2C mux);
- the GPIO names;
- one plugin-manager fragment.

The 4.9 kernel's plugin manager picks fragments by board ID, and 5.10 has
none, so the B01 file applies the B01's fragments by hand:

| Fragment | Board IDs | Changes | B01 tree | A02 tree |
| --- | --- | --- | --- | --- |
| 0 | module from FAB 100 | power monitor rail names | applied | applied |
| 1 | module from FAB 101 | SD0 minimum voltage | applied | applied |
| 2 | module before FAB 200 | audio on I2S1 | not applied | not applied |
| 5 | carrier `3449-0000-100`, `-200` (A01, A02) | USB hub enable regulator on GPIO PA6, as the hub port's VBUS; system-suspend GPIO off | not applied | **applied** |
| 9 | module before FAB 300 | LDO6 off; SDMMC3 non-removable | not applied | **applied** |
| 13 | module from FAB 300 | PCIe Ethernet GPIO; SDMMC3 UHS modes on LDO6; OC1 throttle; LEDs | applied | not applied |

So the B01 tree fits a B01 carrier with a module from FAB 300, and the A02
tree fits the A02 developer kit as it was sold: the A02 carrier with a
FAB 200 module. NVIDIA's `a02` and `b00` are module revisions as well; the
A02 tree's compatible string names the module `p3448-0000-a02`. The A02
file sets `NANO_R35_MODULE_FAB200`, which makes the B01 file apply
fragment 9 instead of 13.

The converter picks the tree from the board IDs:
- **The running tree says B01 on an A02.** JetPack 4.6's SD card image
  boots the B01 tree on both carriers, and its plugin manager fits that
  tree to the board IDs at each boot. On the A02 tested here (2026-11-28):
  - the boot partitions RP1 and DTB both hold the B01 tree;
  - `/proc/device-tree/compatible` names the B01;
  - `nv_boot_control.conf` names module 200.

  5.10 has no plugin manager, so the converter picks the tree itself, from
  the board IDs.
- **Where the IDs are.** The boot firmware lists the board IDs as property
  names under `/chosen/plugin-manager/ids`, which is how JetPack 4's
  plugin manager (`drivers/of/plugin-manager.c`) reads them. The converter
  reads the FABs from them with the same arithmetic.
- **Which pairs.**
  - The B01: carrier and module both from FAB 300.
  - The A02: carrier `3449-0000-200` and a module of FAB 200.

  It refuses any other pair. That includes a newer module on an A02
  carrier, which needs fragment 13 instead of 9, and the A00 carrier
  (fragment 4).
- **No IDs.** It refuses an A02 without them. A B01, known by its
  compatible string, passes with the IDs noted as not checked, because the
  B01 converted before this check existed.

To see yours under JetPack 4:

```bash
ls /proc/device-tree/chosen/plugin-manager/ids/
```

It prints the module (3448), the carrier (3449) and two entries of the node
itself. On the A02 tested here it prints
`3448-0000-200  3449-0000-200  connection  name`.

What fragment 9, without 13, gives under 5.10, against what JetPack 4 made
of the same settings on that A02 (2026-11-28):

| Setting | JetPack 4 (`/proc/device-tree`) | 5.10 A02 tree |
| --- | --- | --- |
| LDO6 (`vddio-sdmmc3-ap`) | disabled | disabled |
| SDMMC3 (`sdhci@700b0400`) | disabled, non-removable, kept powered, no UHS modes | the same |
| The PCIe Ethernet chip's GPIO (`pci@2,0`) | `0xbb` (fragment 13 would set CC7, `0xe7`) | `0xbb` |
| The OC1 throttle | every field 0 | every field 0 |
| LEDs | disabled | disabled |

Two things neither fragment touches:
- The microSD slot is SDMMC1 (`sdhci@700b0000`), which runs at SDR104
  under JetPack 4.
- Three touch-panel nodes on the disabled SPI4 name LDO6 as their supply.
  Nothing else does.

Without fragment 5, nothing in 5.10 would drive the USB hub's enable pin
(PA6) on an A02. 5.10's fixed regulator driver still handles NVIDIA's
`regulator-fixed-sync`, so the fragment applies unchanged.

## SPI, PWM and CAN on the 40-pin header

The A02's header and the default setup of its pads are the same as the
B01's, as under JetPack 4:
- I2C on pins 3/5 and 27/28;
- the UART on pins 8/10;
- every other pin a GPIO.

The SPI and PWM controllers are on in the tree, and 5.10's `spi-tegra114`,
`spidev` and `tegra-pwm` drivers match them; only the pin mux is missing.
Three shared files in `..` add it, with the settings NVIDIA's `jetson-io`
writes (R32.7.6 `tegra210-p3448-0000-p3449-0000-hdr40.dtsi`):

| File | Pins | Device |
| --- | --- | --- |
| `tegra210-p3449-0000-r35-hdr40-spi.dtsi` | SPI1: 19 MOSI, 21 MISO, 23 SCK, 24 CS0, 26 CS1 | `/dev/spidev0.0`, `0.1` |
| | SPI2: 37 MOSI, 22 MISO, 13 SCK, 18 CS0, 16 CS1 | `/dev/spidev1.0`, `1.1` |
| `tegra210-p3449-0000-r35-hdr40-pwm.dtsi` | 32 (channel 0), 33 (channel 2) | `/sys/class/pwm/pwmchip0/pwm0`, `pwm2` |
| `tegra210-p3449-0000-r35-mcp2515.dtsi` | SPI1 with CS0 (pin 24), interrupt on pin 31 | `can0` (replaces `spidev0.0`) |

PWM channels 1 and 3 are the GPU's voltage regulator and the fan, which
these leave alone.

`check-u26-io.sh` lists every header pin's function as the running kernel
reports it. With `--loopback` it tests:
- the UART (pin 8 wired to 10);
- a GPIO (pin 29 to 31);
- SPI (pin 19 to 21), when SPI is routed.

`check-u26-can.sh` checks the MCP2515.

## The CSI camera

NVIDIA's A02 tree describes one Raspberry Pi camera v2 (Sony IMX219):
- on the VI's own I2C bus (`host1x/i2c@546c0000`) at 0x10;
- on CSI port A, two lanes, with its reset on GPIO PS7.

The B01 tree turns the whole camera path off. Under JetPack 4, which boots
the B01 tree on an A02 too, the camera driver looks behind the B01's I2C
mux. On the A02 tested here (2026-11-28), `imx219 7-0010` failed its probe
with -121: nothing answered at that address. Whether a camera was
connected was not recorded.

Under 5.10 the kernel side is there, all on by default for Tegra210:
- NVIDIA's VI driver (`nvhost-vi`) with its VI2 and CSI2 capture code;
- the camera platform driver;
- MIPI pad calibration;
- the VI bus clock;
- `nv_imx219` (`CONFIG_NV_VIDEO_IMX219=m`).

The B01 file drops host1x's camera clock defaults because `CLK_OUT_3` no
longer exists in 5.10's clock driver. That does not matter here: the
camera's 24 MHz clock is on the camera board, and the A02's sensor node
asks for no clock.

`...-a02-r35-camera` turns the path on, with what 5.10's drivers expect:

| Node | R32 | 5.10 tree |
| --- | --- | --- |
| `host1x/vi` | on, downstream SMMU | on, upstream SMMU group 23 (`TEGRA_SWGROUP_VI` in R35's header), as VIC is |
| `host1x/i2c@546c0000` | `nvidia,tegra210-vii2c`, clocks `vii2c`, `i2cslow`, `host1x` | `nvidia,tegra210-i2c-vi` (5.10's `i2c-tegra`), clocks `div-clk`, `slow`, reset `i2c`, power domain `ve-pd` |
| the IMX219 | `nvidia,imx219` | `sony,imx219` (R35's `nv_imx219`) |
| `mipical`, `camera-pcl`, `tegra-camera-platform` | on | on (the B01 file turns them off) |

The ISPs stay off. That is enough for raw Bayer capture through V4L2,
which needs only the VI (`v4l-utils` is not installed by the converter):

```bash
v4l2-ctl -d /dev/video0 --set-fmt-video=width=3264,height=2464,pixelformat=RG10 \
  --stream-mmap --stream-count=10 --stream-to=frames.raw
```

**Expect this variant, and `all`, to hang:** it starts the VI's I2C bus, where
5.10's driver waits for itself ([above](#the-power-sensor)). It needs a fix in
`i2c-tegra` first.

JetPack 4's Argus (`nvarguscamerasrc`) also needs an ISP and its camera
daemon's requests answered by R35's drivers. That is a further step, not
started.

## What was checked, on a PC (2026-11-28)

Sources: OE4T's `linux-tegra-5.10` `4bce4d1` and `linux-tegra-4.9`
`6944a5c`, the commits `build-jp5-kernel.sh` pins.

- **Built by the build script's own code.** All 11 trees (5 B01, 6 A02)
  built from `build-jp5-kernel.sh`'s device tree steps, cut from the
  script, with the kernel's dtc (1.6.0, from the pinned tree with all 28
  patches). The script's own checks pass for each: the board's compatible
  string, and the memory controller's phandle 0x21, which U-Boot needs to
  copy the boot's memory training.
- **The B01 tree.** Unchanged by the three `#ifndef` guards that let the
  A02 file reuse it. Decompiled, it differs only in `nvidia,dtbbuildtime`,
  which NVIDIA's source stamps with the build time.
- **Fragment 9 instead of 13.** After that change, the five B01 trees
  decompile the same as before it. Each of the six A02 trees changes in
  27 lines, all in the five settings of the table above.
- **What each variant changes**, decompiled against its base:
  - SPI: the 10 pads.
  - PWM: the 2 pads.
  - Camera: only the nodes in the table above.
  - CAN: the MCP2515 node (GPIO 200 level-low interrupt, 8 MHz clock,
    NVIDIA's chip select timing), with `spidev0.1` and SPI2's two spidevs
    left. Its new clock node moves later phandle numbers, but not the
    memory controller's.
  - All: the camera path, the MCP2515, three spidevs and the 12 routed
    pads.
- **A02 base.** Its USB hub regulator has PA6 and is `usb2-1`'s VBUS
  supply. Against the B01 tree it differs in the camera nodes, the
  system-suspend GPIO and the GPIO names.
- **The MCP2515 driver.** `mcp251x.o` compiles for arm64 in the same tree;
  R35's defconfig already has `CONFIG_CAN_MCP251X=m`.
- **The converter, against stand-ins** (`tests/convert/test_nano26_convert.py`):
  - it takes the A02 tree for IDs `3448-0000-200` and `3449-0000-200`,
    whether the running tree is the B01's, as JetPack 4.6 boots it, or
    the A02's;
  - it refuses a FAB 400 module on the A02 carrier, a FAB 200 module on
    the B01's, the A00 carrier, and an A02 without board IDs;
  - it still accepts the B01 without them;
  - it needs the A02 tree in the kernel folder;
  - on an A02 running the B01 tree, it installs the A02 tree and its
    variants, with their SHA-256 list, and none of the B01's.

These are the checks of 2026-11-28; the power sensor was added later.

Not checked on a board:
- any of the five variants;
- the signals on the header pins;
- the camera probing and capturing;
- the MCP2515 on SPI under 5.10.
