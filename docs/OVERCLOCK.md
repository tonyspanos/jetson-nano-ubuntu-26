# Overclock: CPU 1555.5 MHz, GPU 998.4 MHz

[arm-u26-oc.sh](../scripts/jetson/arm-u26-oc.sh) raises the Nano's CPU from
1479 to 1555.5 MHz and its GPU from 921.6 to 998.4 MHz under the 5.10
kernel, by changing two numbers in the device tree. It is opt-in. The
converter does not use it, and a converted system runs at NVIDIA's clocks
until you run it.

It is a port of [nano-super](https://github.com/tonyspanos/nano-super)
(commit `4785860`, 2026-10-05), an overclock written for JetPack 4's 4.9
kernel. Its review is [below](#review-of-nano-super).

**Status: passed on one Nano, an A02, on 2026-12-16.** The trial boot, the
five-minute `--check` and `--keep` all worked, and that Nano has run at these
clocks since. The results are [at the end](#what-was-checked-on-a-nano-2026-12-16).
It has not run on a B01, or under load for longer than five minutes.

## What it changes, and why these numbers

| Device tree property | Stock | Overclock | Read by (both kernels) |
| --- | --- | --- | --- |
| `/clock@70110000` `nvidia,dfll-max-freq-khz` | 1479000 | 1555500 | the CPU's clock (DFLL) driver, `clk-tegra124-dfll-fcpu.c` |
| `/dvfs` `nvidia,gpu-max-freq-khz` | 921600 | 998400 | NVIDIA's Tegra210 voltage-table driver, `tegra210-dvfs.c` |

Each is a cap on NVIDIA's own voltage tables, which go higher. In both the
4.9 and 5.10 sources, each driver takes the lower of the table's top and
the device tree's cap, so the tables decide how far the overclock can go:

- **The chip.** The kernel picks the table from the chip's SKU and speedo
  fuses. The Nano's SKU, 0x8F, maps to CPU speedo 9 and GPU speedo 2
  (`speedo-tegra210.c`).
- **The CPU.** Speedo 9 uses NVIDIA's EUCM2 table, which has 1479 MHz at
  1090 mV and 1555.5 MHz at 1162 mV, the table's maximum. Its top
  frequency for speedo 9 is 1555.5 MHz. Under stock 5.10, the project's
  Nano offered CPU steps up to 1479 MHz (patches/jp5/NOTES.md, trial 15).
  Only NVIDIA's EUCM2 tables have a 1479 MHz step, so that board matched
  one of them, and speedo 9's continues to 1555.5 MHz.
- **The GPU.** The speedo 2 entry tops out at 998.4 MHz and at most 1150 mV.
  The table drops any step whose voltage for this chip would be higher. So
  998.4 MHz appears only if the chip's own fuse values allow it.
  nano-super saw it appear under 4.9, with the same table and code.

No voltage is set by the script: the kernel computes them from those tables
as it does at stock clocks. Two details:

- **The CPU's top voltage is rounded down.** The Nano's CPU rail moves in
  19.2 mV steps from 708 mV. The kernel rounds the table's 1162 mV maximum
  down to a step, so the 1555.5 MHz step gets 1149.6 mV, 12.4 mV below the
  table. 4.9 does the same (the same `cvb.c` code). The CPU's clock is
  closed-loop: the DFLL raises the voltage until it reaches the rate it is
  asked for, up to that top. `--check` reads the DFLL's own frequency
  monitor to see whether it got there.
- **More power and heat.** At the top step the CPU's switching power rises
  by about 16% (frequency × voltage², 1555.5/1479 × (1149.6/1092)²; an
  estimate). nano-super measured board power 8% higher on average and 14%
  at peak. Use a 5 V 4 A barrel supply and the fan, as nano-super's README
  says.
- **Heat can take it back.** From 66 °C the DFLL's thermal cap lowers the
  CPU's voltage limit (the device tree's `dfll-cap-trip0`), which can keep
  the CPU below 1555.5 MHz. `--check`'s measured rate and `CLOCKS_HELD`
  would show that ([UNTESTED.md](UNTESTED.md#thermal-throttling-and-shutdown)).

What it does not change:
- **The memory clock** (1600 MHz).
- **The power modes.** They stay NVIDIA's `nvpmodel` file, unchanged. 5 W
  mode keeps its lower limits. MAXN reaches the new tops: its file sets no
  CPU or GPU limit (`MAX_FREQ -1`), and on the A02 the limits read 1555.5
  and 998.4 MHz in that mode (2026-12-17). `jetson_clocks` and
  `--check` set the clocks directly.
- **The chip's own throttling** at 97 °C, which is still untested under
  5.10 ([SAFETY.md](SAFETY.md)).

## Using it

On the Nano, from a copy of this repository, after stage 2 has finished:

```bash
cd jetson-nano-ubuntu-24/scripts/jetson
sudo bash arm-u26-oc.sh             # make the device tree, arm one boot of it
sudo reboot
sudo bash arm-u26-oc.sh --check     # in that boot: about 5 minutes under load
sudo bash arm-u26-kernel.sh --keep  # only if the check passed
```

1. **The first command** reads the device tree that the boot menu's `u26`
   entry boots. It checks that it has the stock caps and that the running
   kernel matched the tables above: its CPU's top steps are 1326 and
   1479 MHz, and its GPU's top is 921.6 MHz. Then it writes a copy with the
   two caps raised, and checks that every other property is unchanged.
   [arm-u26-kernel.sh](../scripts/jetson/arm-u26-kernel.sh) then copies it
   to `/boot/jp5` and arms one boot of it.
2. **The next boot** puts the boot menu back before systemd starts. If
   anything in that boot fails, even a hang, a crash or a power cut, the
   boot after it is stock (a kernel panic restarts the Nano after 10 s).
3. **`--check`** must run in that boot.
   - It checks that the overclock device tree is the one running, and that
     the kernel offers 1555.5 and 998.4 MHz.
   - It pins both clocks there for 300 s (`--check SECONDS` for 60 to 3600).
   - During that time:
     - every CPU core compresses and decompresses data with gzip, which must
       come back unchanged;
     - the CUDA probe (`tests/cuda/cuda11_probe.py`, as your account) checks
       every output of its GPU launches;
     - every 2 s it samples the clocks, the DFLL's measured CPU rate and the
       CPU and GPU temperatures;
     - the load stops if either reaches 85 °C.
   - It fails on any changed result, a clock off its top, a measured CPU
     rate under 99% of 1555.5 MHz, or a new kernel error. Afterwards it puts
     the clock limits back.
4. **`--keep`** makes the overclock the `u26` entry's device tree. The
   stock one stays bootable as `u26-prev`, selected from U-Boot's menu on
   the serial console.

To go back to stock clocks, run `sudo bash arm-u26-oc.sh --stock` and
reboot. Before the trial boot, `sudo bash arm-u26-kernel.sh --disarm`
cancels it. Records go to `~/u26-oc/<stamp>`.

**What `--check` does not show:**
- It is not a long stability test: a few minutes of one load, at whatever
  temperature your board reaches.
- It does not test the chip's throttling or shutdown.
- It does not run every GPU library. Run `check-u26-r35.sh` and
  `check-nano-cuda12.sh` from their delivered folders afterwards, and watch
  `tegrastats` under your own workload.

## Review of nano-super

nano-super's three edits do what its README says under 4.9. Its numbers
come from NVIDIA's own tables for the Nano's chip, not from a guess, so as
overclocks go it is a mild one. Against this port, and in general:

1. **On this port it breaks the boot menu (tested on a copy).**
   - It clones the extlinux entry called `primary`, which JetPack 4 has and
     this port does not; this port's entry is `u26`.
   - It found nothing to clone, so it added no entry. It still printed
     "added LABEL oc" and set `DEFAULT oc`, a label that does not exist.
   - `--revert` sets `DEFAULT primary`, which does not exist either.
   - What U-Boot does with a missing default is not tested here. At best it
     needs the serial console to boot at all. Do not run nano-super on a
     converted card.
2. **`#` does not comment a line out in a device tree source.** It is a
   legal character in property names (as in `#address-cells`). So the sed
   renames `nvidia,dfll-max-freq-khz` to `#nvidia,dfll-max-freq-khz`, and
   the same for the GPU cap. The drivers no longer find the old names, so
   the caps go away and the result is the intended one. But the tree keeps
   two stray properties, and the README's "commented out" is not what
   happens. `/delete-property/`, `fdtput -d` or, as here, a new value are
   the clear ways to do it.
3. **Deleting a cap leaves only the speedo table as the limit.**
   - On the Nano's normal fuse reading that table stops at 1555.5 and
     998.4 MHz, as above.
   - But the 5.10 code maps SKU 0x8F to speedo 9 only on an A02 chip whose
     device tree sets `nvidia,tegra-always-on-personality`. Otherwise it
     logs "invalid combination" and uses speedo 0. That allows up to
     1912.5 MHz with the CPU's voltage held at 1170 mV, and 5.10's table
     builder keeps steps above that voltage instead of dropping them.
   - With the cap deleted, such a board would be offered 1912.5 MHz. Raising
     the caps to 1555.5 and 998.4 MHz instead gives the same result on a
     normal Nano and a fixed ceiling on any other.
4. **The CPU freq-table edit matters only on 4.9.** R32's cpufreq driver
   offers the steps in `/cpufreq/cpu-scaling-data`. That list has 1530 and
   1632 MHz but not 1555.5, so without the edit 4.9 would have stopped at
   1530 MHz. 5.10's cpufreq-dt takes its steps from the DFLL's voltage
   table instead, which has 1555.5 MHz, and ignores that list. This port
   leaves it alone.
5. **The overclock becomes the default before it has booted once.** If the
   new device tree does not boot, the way back is U-Boot's menu on the
   serial console (nano-super's README says so) or another computer that
   can write the card's ext4 partition. Here the first boot is a trial that
   undoes itself.
6. **Smaller points:**
   - It overwrites `extlinux.conf.bak` on every run, so a second run's
     backup is of the already-changed file.
   - `--dry-run --revert` still edits `extlinux.conf`.
   - `bench.sh`'s `restore` trap runs `kill $TSPID` under `set -u` before
     `TSPID` is set if it exits early.
   - Its thermal zone numbers (1 = CPU, 2 = GPU) are 4.9's order; look the
     zones up by type instead (`CPU-therm`, `GPU-therm`).
   - Its nbody path is a CUDA 10.2 sample this port does not install.
   - On the DFLL, `scaling_cur_freq` reports the rate asked for, not the
     rate reached. So the benchmark's throughput gains (CPU +5.0 to 5.3% for
     +5.2% clock) are the better evidence that 4.9 reached the new clock.
     Under 5.10, `--check` reads the DFLL's monitor
     (`/sys/kernel/debug/tegra_dfll_fcpu/rate`).

`bench.sh` is not carried over: its CUDA benchmark is not on a converted
system.

## What was checked, on a Nano (2026-12-16)

On one A02 with a fan and a barrel supply, through the steps above:

| | Result |
| --- | --- |
| Speedo IDs the kernel logs | CPU 9, GPU 2, as expected above |
| Clocks offered | CPU to 1555.5 MHz, GPU to 998.4 MHz |
| CPU voltage the kernel set for the top step | 1149 mV, as expected above (1479 MHz: 1092 mV) |
| Load | `--check` for 300 s: 294 gzip rounds on 4 cores and 47 CUDA probe runs, no wrong result |
| Clocks held | all 139 samples |
| Measured CPU rate | median 1555.5 MHz, lowest sample 1479 MHz |
| Highest temperature | CPU 52 °C, GPU 45 °C |
| New kernel errors | none |

The last line was `U26_OC_CHECK=PASS`, and `--keep` made it the default.
The board's power was not measured during the check: its sensor did not work
under 5.10 yet. With the sensor, later that day, the board drew 6.5 W with
four CPU cores busy and the GPU idle.

Not checked: a B01, a longer run, the GPU's voltage, the board's power with
the CPU and GPU both loaded, and the gain over the stock clocks.

## What was checked, on a PC (2026-11-28)

None of this by itself shows that a Nano boots the overclock or stays
correct at it.

- **The kernel sources.** Read at the commits the kernel build pins
  (OE4T's `linux-tegra-5.10` `4bce4d1`, `linux-tegra-4.9` `6944a5c`). In
  both, the two properties are read as described above. The CPU tables
  (EUCM2 and the per-speedo tops) and the GPU table are the same in both,
  apart from whitespace.
- **The device tree edit.** Run on this port's 5.10 Nano device tree, built
  from the pinned sources as `build-jp5-kernel.sh` builds it (with Ubuntu
  22.04's dtc 1.6.1 instead of the kernel's, under WSL):
  - Decompiled, the result differs from the stock tree in exactly the two
    cap lines (5 bytes of 230,448). The other 5,989 properties are
    unchanged, and so is the memory controller's phandle (0x21), which
    U-Boot needs to carry the boot's memory training over.
  - It refuses an already-overclocked tree, a truncated blob and a source
    file.
- **The boot menu helpers** (reading the `u26` and `u26-prev` entries,
  pointing `u26` at another device tree, refusing a path outside `/boot`)
  on a copy of the converter's `extlinux.conf`. The script's syntax was
  checked with `bash -n`.
- **nano-super, unchanged,** with `--dry-run` on the same 5.10 tree and on
  the matching 4.9 one: three lines changed, the caps renamed with `#`.
  Then its install step on a copy of this port's `extlinux.conf`, with
  `/boot` redirected: `DEFAULT oc` with no `oc` entry, and `--revert`
  giving `DEFAULT primary`.
