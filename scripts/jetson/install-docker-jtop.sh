#!/usr/bin/env bash
# Docker (Ubuntu's packages), the GPU in containers, and jtop (jetson-stats)
# on the Nano's Ubuntu 24.04 with the 5.10 kernel and the GPU stack.
# Usage: sudo bash install-docker-jtop.sh    (again after a failure: it repeats safely)
# - The 5.10 kernel has no nf_tables, so iptables is switched to its legacy
#   backend before Docker starts; Docker cannot set up its network otherwise.
# - Containers get the GPU with --device nvidia.com/gpu=all: a CDI description,
#   /etc/cdi/nano-gpu.json, made by docker/make-nano-cdi.py and refreshed by apt
#   when packages change. No NVIDIA container toolkit; --gpus does not work.
# - jtop goes into its own Python environment, /opt/jtop, from files pinned by
#   SHA-256, so Ubuntu's Python (and ROS 2, which uses it) stays as it is.
# - The account is not put in the docker group: that is the same as root.
# Undo: sudo apt purge docker.io docker-buildx docker-compose-v2
#   sudo rm /etc/cdi/nano-gpu.json /usr/local/sbin/make-nano-cdi /etc/apt/apt.conf.d/90nano-cdi
#   sudo systemctl disable --now jtop; sudo rm -rf /opt/jtop /usr/local/bin/{jtop,jetson_config,jetson_release,jetson_swap} \
#     /etc/systemd/system/jtop.service /etc/profile.d/jtop_env.sh
set -uo pipefail
[[ $(id -u) -eq 0 ]] || { echo 'run this with sudo'; exit 1; }
owner=${SUDO_USER:-}; [[ -n $owner && $owner != root ]] || { echo 'run with sudo from your own account'; exit 1; }
here=$(cd "$(dirname "$0")" && pwd); probes=$(realpath -e "$here/../../tests/cuda") || exit 1
mkdir -p /var/log/nano26; log=/var/log/nano26/docker-jtop.log
: > "$log"; chmod 0644 "$log"; exec > >(tee "$log") 2>&1
bad=0; check() { if eval "$2"; then echo "$1=PASS"; else echo "$1=FAIL"; bad=1; fi; }
stop() { echo "DOCKER_JTOP=FAIL $*"; exit 1; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
export DEBIAN_FRONTEND=noninteractive
apt=(apt-get -y -qq --no-install-recommends -o DPkg::Lock::Timeout=300)
pkgs() { dpkg-query -W -f '${Package} ${Version}\n' | sort; }
pkgs > "$work/before"

echo '== Docker'
apt-get -qq -o DPkg::Lock::Timeout=300 update || stop 'apt update'
"${apt[@]}" install iptables ca-certificates pigz python3-venv > /dev/null || stop 'apt install (iptables, python3-venv)'
for t in iptables ip6tables; do update-alternatives --set $t /usr/sbin/$t-legacy > /dev/null || stop "$t-legacy"; done
"${apt[@]}" install docker.io docker-buildx docker-compose-v2 > /dev/null || stop 'apt install docker.io'
systemctl enable docker.service > /dev/null 2>&1
systemctl is-active -q docker || { systemctl reset-failed docker; systemctl restart docker; }
check DOCKER_SERVICE 'systemctl is-active -q docker'
docker version --format 'docker {{.Server.Version}}'
img=python:3.12-slim
had=$(docker image inspect $img > /dev/null 2>&1 && echo 1)
docker pull -q $img || stop 'docker pull'
check DOCKER_NETWORK 'docker run --rm $img python3 -c "import urllib.request as u; u.urlopen(\"http://ports.ubuntu.com/ubuntu-ports/\", timeout=20)"'

echo '== The GPU in containers'
install -m 0755 "$here/docker/make-nano-cdi.py" /usr/local/sbin/make-nano-cdi || stop make-nano-cdi
install -d -m 0755 /etc/cdi
/usr/local/sbin/make-nano-cdi --update /etc/cdi/nano-gpu.json || stop 'no device description'
cat > /etc/apt/apt.conf.d/90nano-cdi <<'A'
// The GPU libraries containers get follow package changes (install-docker-jtop.sh).
DPkg::Post-Invoke { "if [ -x /usr/local/sbin/make-nano-cdi ] && [ -f /etc/cdi/nano-gpu.json ]; then /usr/local/sbin/make-nano-cdi --update /etc/cdi/nano-gpu.json || true; fi"; };
A
dev=(--device nvidia.com/gpu=all) vol=(-v "$probes:/p:ro" -e CUDA_CACHE_DISABLE=1)
probe=(python3 -I /p/cuda11_probe.py --driver libcuda.so.1 --runtime libcudart.so.11.0 --expect-driver 11040)
if ! docker run --rm "${dev[@]}" $img true; then
    [[ -z $(docker ps -q) ]] || stop 'Docker does not see the GPU yet: restart it when your containers can stop'
    systemctl restart docker
fi
check GPU_ROOT 'docker run --rm "${dev[@]}" "${vol[@]}" $img "${probe[@]}" | grep -qx PROBE=PASS'
check GPU_CUBLAS 'docker run --rm "${dev[@]}" "${vol[@]}" $img python3 -I /p/cuda_libs_probe.py --runtime libcudart.so.11.0 --cublas libcublas.so.11 | grep -qx LIBS_PROBE=PASS'
check GPU_ORDINARY_USER 'docker run --rm -u 1000:1000 --group-add "$(getent group video | cut -d: -f3)" "${dev[@]}" "${vol[@]}" $img "${probe[@]}" | grep -qx PROBE=PASS'
check NO_GPU_WITHOUT_OPTION '! docker run --rm "${vol[@]}" $img "${probe[@]}" 2> /dev/null | grep -qx PROBE=PASS'
[[ $had ]] || docker rmi -f $img > /dev/null 2>&1

echo '== jtop'
systemctl stop jtop 2> /dev/null
python3 -m venv --clear /opt/jtop || stop venv
cat > "$work/req.txt" <<'R'
jetson-stats==7.3.0 --hash=sha256:e3deeff7fa23322a5d497f065e1da01bba8cd1c0612602a0502cef254fac04fb
smbus2==0.6.1 --hash=sha256:650feeb27ca0ed58b07db4c10201c2a662c41305b7bf6e5fab9d888056f48180
distro==1.9.0 --hash=sha256:7bffd925d65168f85027d8da9af6bddab658135b840670a223589bc0c8ef02b2
nvidia-ml-py==13.620.70 --hash=sha256:fc0f62c93a180e6b19ab3f95942aca08d6139ed4208968c95863af499605d201
R
/opt/jtop/bin/pip install -q --disable-pip-version-check --only-binary :all: --require-hashes -r "$work/req.txt" || stop 'pip install jetson-stats'
check JTOP_LIBRARIES_FIX 'python3 "$here/docker/fix-jtop-libraries.py" "$(echo /opt/jtop/lib/python3.*/site-packages/jtop/core/jetson_libraries.py)"'
for b in jtop jetson_config jetson_release jetson_swap; do [[ -x /opt/jtop/bin/$b ]] && ln -sfn /opt/jtop/bin/$b /usr/local/bin/$b; done
/opt/jtop/bin/jtop --install-service || echo 'jtop --install-service reported an error'
systemctl is-active -q jtop || systemctl restart jtop
sleep 8
check JTOP_SERVICE 'systemctl is-active -q jtop && systemctl is-enabled -q jtop'
check JTOP_GROUP 'id -nG "$owner" | grep -qw jtop'
check JTOP_READS 'timeout 40 /opt/jtop/bin/python -c "
from jtop import jtop
with jtop() as j:
    l = j.board[\"libraries\"]; print(l); print(\"power\", j.power)
    raise SystemExit(not (j.stats and l[\"CUDA\"] and l[\"cuDNN\"] and l[\"TensorRT\"]))
"'

echo '== Nothing else changed'
pkgs > "$work/after"; diff "$work/before" "$work/after" | grep '^<'
check OTHER_PACKAGES_UNCHANGED '! diff "$work/before" "$work/after" | grep -q "^<"'
check SERVICES '! systemctl is-failed -q docker jtop'
(( bad == 0 )) && echo 'DOCKER_JTOP=PASS' || { echo 'DOCKER_JTOP=FAIL'; exit 1; }
