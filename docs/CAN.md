# CAN bus on the Jetson Nano

**The Nano has no CAN controller.** Its Tegra X1 has none, unlike the
Xavier and Orin modules, whose MTTCAN controllers need only a transceiver.
A transceiver such as the SN65HVD230 on its own does nothing here: it only
turns the controller's logic-level TX and RX into the bus's CANH and CANL.
So a Nano needs a controller as well. Either:
- **an MCP2515 SPI controller** on the 40-pin header, with a 3.3 V
  transceiver (the SN65HVD230). This port has a device tree for it, below;
- **a USB CAN adapter** with its own controller and transceiver. The 5.10
  kernel builds the drivers for the common ones: `gs_usb` (candleLight,
  CANable firmware), `slcan` (serial-line adapters), PEAK, Kvaser, ESD and
  8devices. Such an adapter needs no device tree change: plug it in and it
  appears as `can0`.

**Status: nothing here has run on a Nano.** The device trees were compiled
and the check script tested against Linux's virtual CAN on a PC
(2026-11-28).

## MCP2515 and SN65HVD230 on the header

The layout is NVIDIA's own for the Nano, from `jetson-io`'s "MCP251x CAN
Controller" configuration (R32.7.6 `overlays/jetson-mcp251x.dts`): SPI1,
chip select 0, interrupt on pin 31.

| Header pin | Nano signal | Wire to |
| --- | --- | --- |
| 1 | 3.3 V | MCP2515 VDD and SN65HVD230 VCC |
| 6 (or any ground) | GND | MCP2515 VSS and SN65HVD230 GND |
| 19 | SPI1 MOSI | MCP2515 SI |
| 21 | SPI1 MISO | MCP2515 SO |
| 23 | SPI1 SCK | MCP2515 SCK |
| 24 | SPI1 CS0 | MCP2515 CS |
| 31 | GPIO PZ0 (GPIO 200) | MCP2515 INT |
| | | MCP2515 TXCAN to SN65HVD230 D, RXCAN to R |
| | | SN65HVD230 CANH and CANL to the bus, 120 Ω across them at each end of the bus |

- **3.3 V only.** The Nano's header pins are 3.3 V and not 5 V tolerant.
  Many blue MCP2515 modules run the MCP2515 and a TJA1050 from 5 V, and an
  MCP2515 on 5 V drives 5 V into pin 21. Power the MCP2515 from 3.3 V. The
  SN65HVD230 runs at 3.3 V, which is why it suits the Nano.
- **The crystal.** The MCP2515 times the bus from the crystal on its board.
  The device tree says 8 MHz, the usual module crystal; NVIDIA's overlay
  says 20 MHz, and 12 MHz and 16 MHz boards exist too (read the marking on
  the crystal). A wrong value means no traffic with other nodes. Another
  frequency is a one-line variant: `#define NANO_MCP2515_OSC_HZ 16000000`
  before the `#include` of `tegra210-p3449-0000-r35-mcp2515.dtsi`, built by
  `build-jp5-kernel.sh`.
- **The interrupt** is level-low, as the MCP2515's INT is active low.
  NVIDIA's overlay says rising edge.

Header pin 31's pad is a pulled-up input at boot already. The MCP2515 takes
SPI1's first chip select, so `/dev/spidev0.0` goes; `spidev0.1` and SPI2's
two stay.

## Using it

The device tree is the `can` variant (or `all`, which also has the camera,
SPI and PWM). The converter installs it beside the default one. On the
Nano, after the conversion:

```bash
cd jetson-nano-ubuntu-24/scripts/jetson
bash arm-u26-dtb.sh                     # lists the variants on this card
sudo bash arm-u26-dtb.sh can            # arms one boot with the MCP2515
sudo reboot
sudo bash check-u26-can.sh              # in that boot: the controller alone
sudo bash check-u26-can.sh --bus 500000 # with another node on the bus
sudo bash arm-u26-kernel.sh --keep      # keep it as the default
```

`check-u26-can.sh`:
1. **Device tree and driver.** It finds the MCP2515 in the running device
   tree and the `mcp251x` driver bound to it. A wiring or power fault shows
   as the driver's "Cannot initialize" message.
2. **Loopback.** It puts the controller in its own loopback mode and sends
   16 frames, which must come back through the controller's receive path
   and its interrupt. The kernel's local echo is off for this, so only the
   controller can return them. This needs no bus and no other node.
3. **Bus (`--bus`).** It sends 4 frames, which another node at the same
   bitrate must acknowledge. It also counts frames other nodes send.

Loopback does not test the crystal value, because the controller times its
own frames; the bus test does. The check needs no extra package. For your
own work, Ubuntu's `can-utils` has `candump` and `cansend`:

```bash
sudo apt install can-utils
sudo ip link set can0 type can bitrate 500000 && sudo ip link set can0 up
candump can0
```

## What was checked, on a PC (2026-11-28)

- **The device trees.** The `can` and `all` variants, for the B01 and the
  A02, built with `build-jp5-kernel.sh`'s own steps. The MCP2515 node is
  `microchip,mcp2515` at `spi@7000d400` `can@0`, 10 MHz SPI, an 8 MHz fixed
  clock, and interrupt GPIO 200 level-low, with NVIDIA's chip select
  timing. `spidev0.1` stays.
- **The driver.** `mcp251x.o` compiles for arm64 from the pinned 5.10 tree;
  R35's defconfig has `CONFIG_CAN_MCP251X=m`, `CAN_RAW` and `CAN_GS_USB`.
- **The check's socket logic**, on Linux's virtual CAN (`vcan`) under WSL:
  - In loopback mode, with no controller, none of 16 frames came back, so a
    pass needs the hardware.
  - In bus mode, the kernel's echo stood in for another node's
    acknowledgement: 4 of 4. Frames from another sender were counted
    apart.

Not checked: the MCP2515 on a Nano, its interrupt on pin 31, and traffic on
a real bus.
