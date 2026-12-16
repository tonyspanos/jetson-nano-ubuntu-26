# Ubuntu 24.04 and ROS 2 Jazzy

This branch builds **Ubuntu 24.04.5 LTS** on the Jetson Nano instead of
26.04.1, with the same kernel, the same GPU stack and the same converter,
and adds a script that installs **ROS 2 Jazzy**, ROS 2's release for 24.04.

**Status: nothing on this branch has run on a Nano.** What was checked, and
how, is listed below. Everything else in this repository's documentation
describes the 26.04 build that was measured on the project's Nano, and
stays true of that build only.

## Why 24.04

- **ROS 2 Jazzy.** Jazzy installs from apt only on Ubuntu 24.04, and it is
  the ROS 2 release most robots, packages and tutorials target today. It is
  supported to May 2029. On 26.04 the apt release is Lyrical instead.
- **Software that targets 24.04.** Much third-party software (vendor SDKs,
  prebuilt wheels, Docker images) is built for 24.04 first.
- **The cost.** 24.04's standard support ends in May 2029 (Ubuntu Pro
  extends it to 2034), two years before 26.04's.

## What changes from 26.04

| | 26.04 (main) | 24.04 (this branch) |
| --- | --- | --- |
| Ubuntu Base | 26.04.1 | 24.04.5, SHA-256 `a91d5a93…05914f2` |
| Archive suites | `resolute` | `noble` |
| systemd | 259 | 255 |
| glibc | 2.43 | 2.39 |
| Python | 3.14 | 3.12 |
| Wi-Fi firmware in Ubuntu's packages | `/usr/lib/firmware/*.zst` | `/lib/firmware/*.zst` |
| Wallpaper | Resolute Raccoon | Numbat |
| ROS 2 from apt | Lyrical | Jazzy (`install-ros2-jazzy.sh`) |

The edits, file by file:

- [nano26-convert](../scripts/jetson/convert/nano26-convert): the base's
  URL and pinned SHA-256, the apt suites, the systemd version it expects
  apt to fetch, and the messages.
- [nano26-first-boot](../scripts/jetson/convert/nano26-first-boot): the
  systemd version it checks, and the Wi-Fi firmware step, which now reads
  firmware from both `lib/firmware/` and `usr/lib/firmware/` in Ubuntu's
  packages. With 26.04's path alone it finds no firmware in 24.04's packages
  and the first boot stops ("no Wi-Fi firmware matched").
- [nano26-stage2](../scripts/jetson/convert/nano26-stage2) and the
  reference card's package lists it shares: the wallpaper package and file.
- [build-nano-l4t-debs.py](../scripts/host/build-nano-l4t-debs.py) and
  [build-nano-cuda12-debs.py](../scripts/host/build-nano-cuda12-debs.py):
  the newest glibc a packaged file may need is 2.39, 24.04's. The CUDA 12
  header change that declares `sinpi`, `cospi` and `rsqrt` noexcept now
  applies only with glibc 2.41 or later, which declares them so; with 2.39,
  NVIDIA's declarations stay as CUDA 12.6 ships them. The other header
  change (glibc's AArch64 vector math, from glibc 2.38) still applies.
- The scripts that check they run on the converted system now look for
  `VERSION_ID 24.04`.
- [test_convert_image.py](../tests/convert/test_convert_image.py) expects
  24.04 and systemd 255, and accepts LightDM enabled through
  `display-manager.service`, as 24.04's package does it (below).

What does not change, and why:

- **The kernel, the boot and NVIDIA's packages.** None depend on the Ubuntu
  release.
- **Ubuntu 20.04's X server 1.20.** 24.04's X server is the 21.1 series, like
  26.04's, which NVIDIA's X driver for this chip cannot load in.
- **GCC 11** as CUDA 11.4's host compiler: 24.04 has GCC 9 to 14; 11 is the
  newest CUDA 11.4 takes, as on 26.04.
- **TensorRT through ctypes.** TensorRT 8.2's and 8.5's Python modules are
  built for Python 3.6 and 3.8, which 24.04's 3.12 cannot load either.
- **The file names** (`nano26-convert`, `u26`, `/var/lib/nano26`): kept, so
  that the branch's differences stay small enough to read.
- [scripts/jetson/probes](../scripts/jetson/probes) and most of
  [scripts/reference-card](../scripts/reference-card): the record of how
  the 26.04 build was found, left as it was.

## ROS 2 Jazzy

Once stage 2 has finished (`/var/log/nano26/report.txt`), with the network
up:

```bash
cd jetson-nano-ubuntu-24/scripts/jetson
sudo bash install-ros2-jazzy.sh               # ros-jazzy-ros-base
sudo bash install-ros2-jazzy.sh --desktop     # ros-jazzy-desktop: RViz, rqt, demos
sudo bash install-ros2-jazzy.sh --dev-tools   # adds colcon, rosdep, vcstool
```

[install-ros2-jazzy.sh](../scripts/jetson/install-ros2-jazzy.sh) installs
Open Robotics' `ros2-apt-source` package from its GitHub release, checked
against a pinned SHA-256 and its key against the ROS archive key's
fingerprint, then installs ROS from that signed repository without
recommends. It refuses a plan that removes a package or changes systemd,
glibc, the X server or any NVIDIA, CUDA, cuDNN or TensorRT package. Then two
ROS processes on the Nano exchange a message over a random ROS domain, and
`ros2 doctor`'s result is recorded. The record goes to
`~/ros2-jazzy/<stamp>`. It edits no shell start-up file: run
`source /opt/ros/jazzy/setup.bash` in each shell, or add that line to
`~/.bashrc` yourself.

The converter does not install ROS: stage 2 runs with no network, and ROS
is a few hundred packages most conversions would not need.

## Overclock (optional)

[arm-u26-oc.sh](../scripts/jetson/arm-u26-oc.sh) ports nano-super's
CPU 1555.5 MHz and GPU 998.4 MHz overclock to the 5.10 kernel. It raises two
caps in the device tree and tries the result for one boot before you keep
it. [OVERCLOCK.md](OVERCLOCK.md) has how, why those numbers, the review of
nano-super and what was checked on a PC. It has not run on a Nano. It does
not depend on the Ubuntu release, so it applies to the 26.04 build too,
apart from the scripts' `VERSION_ID` check.

## What the 26.04 project never tested

[UNTESTED.md](UNTESTED.md) goes through each item from the source, the
built device tree and NVIDIA's U-Boot: Ethernet, the 40-pin header, USB
device mode, display, cameras, audio, throttling, unattended running and
other boards. It records what each has to go on, and the Ethernet
address's cause. [check-u26-io.sh](../scripts/jetson/check-u26-io.sh)
measures what can be read on the Nano.

The converter on this branch also accepts the **A02** developer kit, the
A02 carrier with its FAB 200 module, told from the B01 by the firmware's
board IDs ([patches/jp5/a02](../patches/jp5/a02/README.md)).
`build-jp5-kernel.sh` builds 11 device trees: the B01's and the A02's, and
variants for the header's SPI, PWM, an MCP2515 CAN controller
([CAN.md](CAN.md)) and the A02's CSI camera. The converter boots the
board's own tree and installs its variants beside it, and `arm-u26-dtb.sh`
tries one for one boot.

This branch also adds one kernel patch,
[0030](../patches/jp5/0030-r8168-ethernet-address-from-chosen-as-r32.patch).
With it, Ethernet takes the board's own address again (JetPack 4's r8168
fallback, which JetPack 5 lacks). `build-jp5-kernel.sh` applies it with the
others. It was compiled for arm64 on a PC and has not booted, so the first
kernel built from this branch is also its first test.

## What was checked, on a PC (2026-11-27)

None of this shows that a Nano boots or that its GPU computes.

- **Ubuntu Base 24.04.5 (arm64).** Its SHA-256 is the one in Ubuntu's
  `SHA256SUMS`, whose signature verified with Ubuntu's CD image key
  (`8439 38DF 228D 22F7 B374 2BC0 D94A A3F0 EFE2 1092`).
- **The converter's one apt request**, simulated against 24.04's signed
  arm64 indexes (noble, noble-updates, noble-security) from an empty
  system: all 105 packages it asks for (the boot packages, the desktops,
  GCC 11, what the NVIDIA packages depend on, the Wi-Fi firmware) resolve,
  757 packages in all, with systemd 255.4, glibc 2.39 and Python 3.12.3.
- **ROS 2 Jazzy**, simulated on top of that request with the ROS
  repository's signed arm64 index: `ros-jazzy-ros-base` adds 317 packages,
  `ros-jazzy-desktop` with `ros-dev-tools` 1,096, and neither changes the
  version of any package the converter installs. Mesa's GL drivers that
  Jazzy depends on are in the converter's set already.
- **The Wi-Fi firmware step**, run on 24.04's real `linux-firmware-realtek`
  package (checked against its index entry), with a stand-in for `zstd` that
  copies instead of uncompressing: 26.04's version matched 0 files, this
  branch's 99.
- **The repository's own PC checks** (`.github/workflows/checks.yml`),
  under WSL's Ubuntu 22.04: the syntax of every shell and Python file, and
  `tests/convert/test_nano26_convert.py`, `NANO26_CONVERT_TEST=PASS`.
- **The long PC test**, `tests/convert/test_convert_image.py`, as root
  under WSL's Ubuntu 22.04 (kernel 6.18) with qemu-user-static 6.2 for the
  arm64 chroot: `NANO26_IMAGE_TEST=PASS`, 103 checks, about 20 minutes.
  The converter built the image from Ubuntu's real archive (Ubuntu Base
  24.04.5, 695 packages and both firmware packages, each checked against
  Ubuntu's signed index); the first boot installed them offline, with
  systemd 255, and put 107 Wi-Fi firmware files in place, uncompressed;
  stage 2 ran with stand-ins for NVIDIA's builders and checks, stopped at
  the TensorRT 8.2 step the test makes fail, resumed there and finished.
  The first run failed one check: `systemctl is-enabled lightdm` says
  `indirect` on 24.04, where 26.04 says `enabled`. 24.04's
  `lightdm.service` has no `[Install]` section; its package links
  `display-manager.service` to it, which `graphical.target`, the default,
  wants. The check now accepts that link, and the second run passed.

## Not checked yet

- Anything on a Nano: the conversion, both boots, the GPU checks, the
  desktop, ROS.
- **24.04's apt and dpkg on JetPack 4's 4.9 kernel**, where the converter
  runs them in a chroot. 26.04's ran there (2026-10-11); 24.04's are older
  and expected to, but that is an inference.
- The first boot and stage 2 as PID 1 and a systemd service on the 5.10
  kernel: the long PC test runs them in a chroot on the PC's kernel, and
  NVIDIA's code not at all.
- Whether CUDA 12.6's `nvcc` needs either header change with glibc 2.39.
  `check-nano-cuda12.sh` records that on the Nano (`NVCC_FIX` lines).
- RViz and other OpenGL programs from `ros-jazzy-desktop` on NVIDIA's GL
  driver through X server 1.20. After installing it, run
  `check-u26-r35.sh` again to see that the GPU stack still passes.
- The converted system's size and time: the 26.04 figures (about 6 GB, 10
  and 70 minutes) are not measured for 24.04.
- The overclock: everything listed under "Not checked" in
  [OVERCLOCK.md](OVERCLOCK.md).
