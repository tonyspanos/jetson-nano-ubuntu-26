# Ubuntu 24.04 and ROS 2 Jazzy

This branch builds **Ubuntu 24.04.5 LTS** on the Jetson Nano instead of
26.04.1, with the same kernel, the same GPU stack and the same converter,
and adds a script that installs **ROS 2 Jazzy**, ROS 2's release for 24.04.

**Status: it runs on one Nano, an A02 (2026-12-16).** A card image built
from this branch went from its first start to the desktop, with the GPU
stack, ROS 2 Jazzy and the overclock passing their checks. What was checked
[on the Nano](#what-was-checked-on-a-nano-2026-12-16) and
[on a PC](#what-was-checked-on-a-pc-2026-11-27), and
[what was not](#not-checked-yet), is listed below. It has not run on a B01.
Unless a page says otherwise, the rest of this repository's documentation
describes the 26.04 build that was measured on the project's B01.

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
sudo apt install curl                         # the converter does not install it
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
nano-super and what was checked. It passed its five-minute check on an A02
(2026-12-16) and is in use there. It does not depend on the Ubuntu release, so it applies to the 26.04 build too,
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
others. On the A02 (2026-12-16) the port's address is the one the boot
firmware passes.

## The power sensor, Docker and jtop

- **Power sensor (A02).** The A02's device tree reads the module's INA3221
  ([patches/jp5/a02](../patches/jp5/a02/README.md#the-power-sensor)), so
  `sensors`, jtop and other hwmon programs show the board's input, GPU and
  CPU power. The B01's tree does not have it yet.
- **Docker and jtop.**
  [install-docker-jtop.sh](../scripts/jetson/install-docker-jtop.sh)
  installs both and describes the GPU to Docker, as stage 2's last step or
  by hand. A container gets the GPU with `--device nvidia.com/gpu=all` (in
  Compose, `devices: - nvidia.com/gpu=all`); `--gpus all` does not work.
  - It suits arm64 images with glibc (Debian, Ubuntu), not Alpine. The
    driver and CUDA 11.4's libraries come from the Nano.
  - A container that does not run as root also needs `--group-add 44`, the
    `video` group.
  - Video encoding, cuDNN and TensorRT are not shared. OpenGL and Vulkan in
    a container are untested.

## What was checked, on a Nano (2026-12-16)

On one A02 (the A02 carrier, a FAB 200 module) with a 64 GB card, a fan and
a barrel supply. The card image was built on a PC with
`nano26-convert --release-image --board A02`.

- **The first start and stage 2.** The setup's questions were answered on
  the screen, the system grew to the card, and stage 2 finished in 1 h 23 min,
  including the overclock's restarts and two steps run again:
  - `r35-check`, `trt82-install` and `video` use checks that refused 24.04's
    library paths, which it reports under `/lib` instead of `/usr/lib`. The
    three scripts now accept both. `r35-check` and `video` had failed on
    that and passed when run again.
  - The report's remaining `gpu=FAIL` is the known fault in JetPack 5's
    video converter (README), which nothing uses.
- **The GPU stack.** `U26_R35_CHECK=PASS` before and after ROS was
  installed, `NANO_CUDA12_CHECK=PASS`, `TRT82_INSTALL=PASS`. With glibc
  2.39, CUDA 12.6's `nvcc` needs neither header change (`NVCC_FIX` lines:
  `not needed`).
- **Video encoding.** H.264 and H.265 at 1080p through
  `nano-r32-video gst-launch-1.0`: 300 frames each, all decoded on a PC.
- **ROS 2 Jazzy.** `ROS2_JAZZY=PASS` with `ros-jazzy-ros-base` and
  `--dev-tools`: 393 packages, the core packages unchanged, a message
  between two processes, and `ros2 doctor`'s 5 checks passed.
- **The overclock.** `U26_OC_CHECK=PASS`
  ([OVERCLOCK.md](OVERCLOCK.md#what-was-checked-on-a-nano-2026-12-16)).
- **Ethernet.** 1000 Mbit/s full duplex, 867 and 694 Mbit/s in the two
  directions, no errors. It first linked at 100 Mbit/s; a new cable fixed
  that.
- **The screen.** 3840x2160 over HDMI, once the framebuffer's limit was
  raised from 16 to 32 MiB. With 16 MiB, a 4K screen stopped the boot.
- **The power sensor.** 3.2 W into the board with little running and 6.5 W
  with four CPU cores busy, with the overclock on.
- **Docker and jtop.** `DOCKER_JTOP=PASS` and `DOCKER_GPU=PASS`: CUDA and
  cuBLAS in a container as root and, for CUDA, as an ordinary user, and no
  GPU without the option.
- **Size.** 11 GB used with everything above installed.

An earlier kernel on this board failed to boot;
[patches/jp5/a02](../patches/jp5/a02/README.md#boots-on-an-a02) has that
record.

## What was checked, on a PC (2026-11-27)

None of this by itself shows that a Nano boots or that its GPU computes.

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

- **A B01.** Every result above is from one A02.
- **A conversion that ends in a working system.** On 2026-11-28 the
  converter ran on the A02 under JetPack 4.6.6 and wrote a second card
  (`NANO26_CONVERT=DONE`), so 24.04's apt and dpkg do run on the 4.9 kernel.
  That card never mounted its root file system under 5.10. The system that
  works came from the image built on a PC.
- The newest image, which installs Docker and jtop in stage 2 and has the
  power sensor: its parts were tested on the running Nano, but the image
  itself has not been started.
- A long run under load. The longest load was the overclock's 5 minutes.
- RViz and other OpenGL programs from `ros-jazzy-desktop` on NVIDIA's GL
  driver through X server 1.20. After installing it, run
  `check-u26-r35.sh` again to see that the GPU stack still passes.
- The 40-pin header's SPI, PWM and CAN variants, the camera, and the rest of
  [UNTESTED.md](UNTESTED.md).
