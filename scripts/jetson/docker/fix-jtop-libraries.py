#!/usr/bin/env python3
"""Make jtop 7.3.0 show the Nano's CUDA, cuDNN and TensorRT versions.

Usage: fix-jtop-libraries.py .../jtop/core/jetson_libraries.py
jtop looks for CUDA in version.txt or nvcc, which the runtime packages do not
have; reads cuDNN 8's 8201 as 0.82.1; and asks TensorRT for its version with
functions added after 8.5. Running it twice changes nothing.
"""
import sys
EDITS = [
    ("            return f\"{dnn_vers // 10000}.{(dnn_vers % 10000) // 100}.{dnn_vers % 100}\"\n",
     "            if dnn_vers < 10000:  # nano: cuDNN 8 and older count major * 1000\n"
     "                return f\"{dnn_vers // 1000}.{(dnn_vers % 1000) // 100}.{dnn_vers % 100}\"\n"
     "            return f\"{dnn_vers // 10000}.{(dnn_vers % 10000) // 100}.{dnn_vers % 100}\"\n"),
    ("        try:\n            major = trt.getInferLibMajorVersion()\n",
     "        try:\n            if not hasattr(trt, 'getInferLibMajorVersion'):  # nano: TensorRT 8.5 and older\n"
     "                v = trt.getInferLibVersion()\n"
     "                return f\"{v // 1000}.{(v % 1000) // 100}.{v % 100}\"\n"
     "            major = trt.getInferLibMajorVersion()\n"),
    ("    return cuda_version\n",
     "    if not cuda_version:  # nano: the runtime library's own version\n"
     "        lib = os.path.realpath('/usr/local/cuda/targets/aarch64-linux/lib/libcudart.so.11.0')\n"
     "        if os.path.isfile(lib):\n"
     "            cuda_version = lib.rsplit('.so.', 1)[1]\n"
     "    return cuda_version\n"),
]
path = sys.argv[1]
text = open(path, encoding='utf-8').read()
for old, new in EDITS:
    if new in text:
        continue
    if text.count(old) != 1:
        sys.exit('%s is not the jtop 7.3.0 file this was written for' % path)
    text = text.replace(old, new)
with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
