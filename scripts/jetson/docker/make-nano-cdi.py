#!/usr/bin/env python3
"""Print a CDI spec that gives containers the Nano's GPU (device nvidia.com/gpu=all).

It names the GPU's device nodes and mounts, read-only, the host's driver
(nano-l4t: L4T R35.6) and CUDA 11.4 runtime libraries into the container's
/usr/lib/aarch64-linux-gnu. The loader searches that folder by default, so
every process finds them, also in `docker exec`, and a CUDA the image brings
in its own library path still comes first.
Usage: make-nano-cdi > FILE, or make-nano-cdi --update FILE, which replaces FILE
only when its contents would change (apt runs that after installing packages).
"""
import json, os, re, sys
LIB = '/usr/lib/aarch64-linux-gnu'
FOLDERS = (LIB + '/tegra', LIB + '/tegra-egl', '/usr/local/cuda-11.4/targets/aarch64-linux/lib')
OURS = re.compile(r'lib(nv|cuda|cu[a-z]+|npp|EGL_nvidia|GLX_nvidia|GLES\w*_nvidia|tegra|sensors_hal)[\w.+-]*\.so[\w.]*$')
IGPU = '/dev/nvgpu/igpu0/'
NODES = ['/dev/nvmap', '/dev/nvhost-ctrl', '/dev/tegra_dc_ctrl'] + [IGPU + n for n in ('as', 'channel', 'ctrl', 'power', 'tsg')]
FILES = ['/usr/share/glvnd/egl_vendor.d/10_nvidia.json', '/usr/share/vulkan/icd.d/nvidia_icd.json', '/etc/nv_tegra_release']
mounts, skipped = {}, []
for folder in FOLDERS:
    for name in sorted(os.listdir(folder)):
        path = os.path.join(folder, name)
        if '.so' not in name or not os.path.isfile(path):
            continue
        if OURS.match(name):
            mounts.setdefault(LIB + '/' + name, os.path.realpath(path))
        else:
            skipped.append(name)
missing = [n for n in NODES if not os.path.exists(n)]
if missing or LIB + '/libcuda.so.1' not in mounts or LIB + '/libcudart.so.11.0' not in mounts:
    sys.exit('missing: %s' % (missing or 'libcuda.so.1 or libcudart.so.11.0'))
mounts.update({f: os.path.realpath(f) for f in FILES if os.path.isfile(f)})
if sys.argv[1:2] != ['--update']:
    print('%d libraries and files, %d nodes; not NVIDIA\'s own, left out: %s' % (len(mounts), len(NODES), ' '.join(skipped) or 'none'), file=sys.stderr)
spec = json.dumps({'cdiVersion': '0.6.0', 'kind': 'nvidia.com/gpu', 'devices': [{'name': 'all', 'containerEdits': {
    'deviceNodes': [{'path': n} for n in NODES],
    'mounts': [{'hostPath': h, 'containerPath': c, 'options': ['ro', 'nosuid', 'nodev', 'bind']} for c, h in sorted(mounts.items())],
}}]}, indent=1) + '\n'
if sys.argv[1:2] == ['--update']:
    target = sys.argv[2]
    if not os.path.isfile(target) or open(target).read() != spec:
        with open(target + '.new', 'w') as f:
            f.write(spec)
        os.chmod(target + '.new', 0o644)
        os.replace(target + '.new', target)
else:
    sys.stdout.write(spec)
