#!/usr/bin/env bash
# Install ROS 2 Jazzy from the ROS project's apt repository on the converted
# Ubuntu 24.04, then check that two ROS processes exchange messages.
#
# Usage: sudo bash install-ros2-jazzy.sh [--desktop] [--dev-tools]
#
# Run on the Nano once stage 2 has finished (/var/log/nano26/report.txt), with
# the network up. Jazzy is ROS 2's release for Ubuntu 24.04 (Tier 1 on arm64,
# supported to May 2029). By default this installs ros-jazzy-ros-base (the
# libraries, the ros2 command, no GUI); --desktop installs ros-jazzy-desktop
# instead (RViz, rqt and the demos, on top of ros-base), and --dev-tools adds
# ros-dev-tools (colcon, rosdep, vcstool). All without recommends.
#
# The repository comes from ros2-apt-source, Open Robotics' package that sets
# up their apt source and key: downloaded from its GitHub release, checked
# against the SHA-256 pinned below, and its key checked to be the ROS
# archive key (fingerprint pinned below) before it is installed. apt then
# checks every ROS package against that repository's signed index.
#
# The plan may install and upgrade, never remove, and must leave systemd,
# glibc, the X server, and the NVIDIA, CUDA, cuDNN and TensorRT packages as
# they are (the same rule as add-u26-gcc11.sh, widened to the GPU stack stage
# 2 installs). Changes nothing else: no shell start-up file is edited. The
# record goes to ~/ros2-jazzy/<stamp> in the owner's home.
#
# Undo: sudo apt-get purge 'ros-jazzy-*' ros-dev-tools ros2-apt-source, then
# sudo apt-get autoremove --purge.
#
# Status: written for this project's 24.04 port on 2026-11-27 and not yet run
# on a Nano. ROS 2 Lyrical from apt ran on the Nano under Ubuntu 26.04 at an
# earlier stage, on the old kernel (README.md); nothing here is measured.
set -euo pipefail

KERNEL=5.10.216-tegra
APT_SOURCE_URL=https://github.com/ros-infrastructure/ros-apt-source/releases/download/1.3.0/ros2-apt-source_1.3.0.noble_all.deb
APT_SOURCE_SHA256=f31d84adf5054c7d60ded0e82c0f776a77ea33af53d08f40b9ad7c94cca55296
ROS_KEY_FINGERPRINT=C1CF6E31E6BADE8868B172B4F42ED6FBAB17C654
keep='(systemd|systemd-sysv|udev|libc6|libc-bin|libpam-systemd|libnss-systemd|xserver-xorg-core|nano-[a-z0-9-]+|cuda-[a-z0-9-]+|libcublas[a-z0-9-]*|libcu(fft|rand|solver|sparse)[a-z0-9-]*|libnpp[a-z0-9-]*|libcudnn[0-9a-z-]*|libnvinfer[a-z0-9-]*|libnvonnxparsers[0-9a-z-]*|libnvparsers[0-9a-z-]*|tensorrt[a-z0-9-]*)'

die() { printf 'ROS2_JAZZY=FAIL: %s\n' "$*" >&2; exit 1; }
packages=(ros-jazzy-ros-base)
for arg in "$@"; do
    case $arg in
        --desktop) packages[0]=ros-jazzy-desktop ;;
        --dev-tools) packages+=(ros-dev-tools) ;;
        *) printf 'Usage: sudo bash %s [--desktop] [--dev-tools]\n' "$0" >&2; exit 2 ;;
    esac
done
[[ $(id -u) -eq 0 ]] || die 'run with sudo'
. /etc/os-release
[[ ${VERSION_ID:-} == 24.04 ]] || die "needs Ubuntu 24.04 (this is ${PRETTY_NAME:-unknown})"
[[ $(uname -r) == "$KERNEL" ]] || die "needs the $KERNEL kernel (this is $(uname -r))"
[[ $(dpkg --print-architecture) == arm64 ]] || die 'needs arm64'
owner=${SUDO_USER:-jetson}
home=$(getent passwd "$owner" | cut -d: -f6)
[[ -d $home ]] || die "no home for $owner"
[[ $owner != root ]] || die 'run with sudo from the owner account, not as root'

record=$home/ros2-jazzy/$(date -u +%Y%m%dT%H%M%SZ)
install -d -o "$owner" -g "$owner" "$home/ros2-jazzy" "$record"
exec > >(tee "$record/summary.txt") 2>&1
result=PASS
check() { printf '%s=%s\n' "$1" "$2"; [[ $2 == PASS ]] || result=FAIL; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
printf 'installing: %s\n' "${packages[*]}"

# --- The ROS apt source, checked before it is installed.
if dpkg-query -W -f '${db:Status-Abbrev}' ros2-apt-source 2> /dev/null | grep -q '^ii'; then
    printf 'ros2-apt-source %s is installed already\n' "$(dpkg-query -W -f '${Version}' ros2-apt-source)"
else
    command -v curl > /dev/null || die 'no curl (sudo apt install curl)'
    command -v gpg > /dev/null || die 'no gpg (stage 2 installs it; sudo apt install gpg)'
    curl -fsSL --proto '=https' --tlsv1.2 -o "$work/ros2-apt-source.deb" "$APT_SOURCE_URL" \
        || die "could not download $APT_SOURCE_URL"
    got=$(sha256sum "$work/ros2-apt-source.deb" | cut -d' ' -f1)
    [[ $got == "$APT_SOURCE_SHA256" ]] || die "ros2-apt-source's SHA-256 is $got, not the pinned $APT_SOURCE_SHA256"
    dpkg-deb -x "$work/ros2-apt-source.deb" "$work/x"
    install -d -m 0700 "$work/gnupg"
    keys=$(GNUPGHOME=$work/gnupg gpg --batch --no-default-keyring --show-keys --with-colons \
        "$work/x/usr/share/keyrings/ros2-archive-keyring.gpg" 2> /dev/null | awk -F: '$1 == "fpr" {print $10}')
    [[ $keys == "$ROS_KEY_FINGERPRINT" ]] || die "ros2-apt-source's key is ${keys:-none}, not $ROS_KEY_FINGERPRINT"
    grep -qx 'Suites: noble' "$work/x/usr/share/ros-apt-source/ros2.sources" || die 'ros2-apt-source is not for noble'
    printf 'ros2-apt-source checked: SHA-256 %s, key %s\n' "$got" "$ROS_KEY_FINGERPRINT"
    dpkg -i "$work/ros2-apt-source.deb" > "$record/apt-source-install.txt" 2>&1 \
        || { tail -n 10 "$record/apt-source-install.txt"; die 'could not install ros2-apt-source'; }
fi

# --- The plan, then the install.
dpkg-query -W -f '${Package} ${Version}\n' | sort > "$record/packages-before.txt"
export DEBIAN_FRONTEND=noninteractive
apt-get update > "$record/apt-update.txt" 2>&1 || { tail -n 5 "$record/apt-update.txt"; die 'apt-get update failed'; }
grep -q 'packages.ros.org/ros2/ubuntu noble' "$record/apt-update.txt" || die "apt did not read the ROS 2 repository's index"
apt-get -s --no-install-recommends install "${packages[@]}" > "$record/plan.txt" 2>&1 \
    || { tail -n 20 "$record/plan.txt"; die 'apt cannot plan the install'; }
if grep -E '^(Remv|Purg) ' "$record/plan.txt"; then die 'the plan removes packages'; fi
if grep -E "^Inst $keep " "$record/plan.txt"; then
    die 'the plan changes systemd, glibc, the X server or the NVIDIA, CUDA or TensorRT packages'
fi
printf 'plan: %s packages to install or upgrade\n' "$(grep -c '^Inst ' "$record/plan.txt")"
apt-get --yes --no-install-recommends -o Dpkg::Options::=--force-confold \
    install "${packages[@]}" > "$record/apt-install.txt" 2>&1 \
    || { tail -n 20 "$record/apt-install.txt"; die 'apt-get install failed'; }
grep -E '^(E|W):' "$record/apt-install.txt" || true
dpkg-query -W -f '${Package} ${Version}\n' | sort > "$record/packages-after.txt"
printf 'packages: %s before, %s after\n' "$(wc -l < "$record/packages-before.txt")" \
    "$(wc -l < "$record/packages-after.txt")"
apt-get clean

# --- Checks.
dpkg --audit > "$record/dpkg-audit.txt" 2>&1
[[ ! -s $record/dpkg-audit.txt ]] && check DPKG_AUDIT PASS || check DPKG_AUDIT FAIL
diff <(grep -E "^$keep " "$record/packages-before.txt") <(grep -E "^$keep " "$record/packages-after.txt") \
    && check CORE_PACKAGES_UNCHANGED PASS || check CORE_PACKAGES_UNCHANGED FAIL
for p in "${packages[@]}"; do
    dpkg-query -W -f '${db:Status-Abbrev}' "$p" 2> /dev/null | grep -q '^ii' \
        && check "INSTALLED_${p//-/_}" PASS || check "INSTALLED_${p//-/_}" FAIL
done

# Two ROS processes on this machine only, as the owner: one publishes a
# string, the other must receive it. A random domain keeps other ROS
# machines on the network out of the check.
domain=$(( (RANDOM % 100) + 1 ))
cat > "$work/pubsub.sh" <<'EOF'
set +u
. /opt/ros/jazzy/setup.bash
set -u
export ROS_DOMAIN_ID=$1 ROS_AUTOMATIC_DISCOVERY_RANGE=LOCALHOST
ros2 --help > /dev/null || exit 3
timeout -k 5 60 ros2 topic echo --once /nano_ros2_check std_msgs/msg/String > "$2/echo.txt" 2>&1 &
echo_pid=$!
sleep 5
timeout -k 5 45 ros2 topic pub --rate 2 --times 20 /nano_ros2_check std_msgs/msg/String \
    '{data: nano-jazzy-check}' > "$2/pub.txt" 2>&1 &
pub_pid=$!
wait "$echo_pid"; status=$?
kill "$pub_pid" 2> /dev/null; wait "$pub_pid" 2> /dev/null
exit "$status"
EOF
chmod 0755 "$work" && chmod 0644 "$work/pubsub.sh"
chown "$owner:$owner" "$record"
as_owner=(runuser -u "$owner" -- env HOME="$home" ROS_LOG_DIR="$record/ros-log")
if "${as_owner[@]}" bash "$work/pubsub.sh" "$domain" "$record" \
        && grep -q 'data: nano-jazzy-check' "$record/echo.txt"; then
    check ROS2_PUB_SUB PASS
else
    tail -n 5 "$record/echo.txt" "$record/pub.txt" 2> /dev/null || true
    check ROS2_PUB_SUB FAIL
fi
# ros2 doctor's own verdict, recorded but not counted: its network and
# platform checks can warn on a board ROS does not list.
"${as_owner[@]}" bash -c 'set +u; . /opt/ros/jazzy/setup.bash; ros2 doctor' \
    > "$record/ros2-doctor.txt" 2>&1 || true
printf 'ros2 doctor: %s\n' "$(grep -m 1 -E 'checks? (passed|failed)|[0-9]+/[0-9]+ check' "$record/ros2-doctor.txt" || echo 'see ros2-doctor.txt')"

chown -R "$owner:$owner" "$record"
printf 'ROS2_JAZZY=%s record=%s\n' "$result" "$record"
if [[ $result == PASS ]]; then
    printf 'To use ROS 2 in a shell: source /opt/ros/jazzy/setup.bash\n'
    printf 'To check that the GPU stack is unchanged: sudo bash check-u26-r35.sh (as stage 2 ran it)\n'
fi
[[ $result == PASS ]]
