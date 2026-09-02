#!/usr/bin/env bash
# Validate the host-driver, CUDA, and oneAPI/UR prerequisites before BigDFT.
set -euo pipefail
set +u
source /etc/bigdft-toolchain-init.sh
set -u
if [ -f /etc/container-init.d/10-cuda-runtime.sh ]; then
  source /etc/container-init.d/10-cuda-runtime.sh
fi
nvidia-smi
ls -l /dev/nvidia*
ldconfig -p | grep -E 'libcuda\.so|libcudart'
printf '%s\n' "${LD_LIBRARY_PATH:-}" | tr ':' '\n'
if printf '%s\n' "${LD_LIBRARY_PATH:-}" | grep -q '/targets/x86_64-linux/lib/stubs'; then
  echo 'CUDA stubs directory is present in LD_LIBRARY_PATH' >&2
  exit 1
fi
python3 - <<'PY'
import ctypes
cuda = ctypes.CDLL("libcuda.so.1")
cuda.cuInit.argtypes = [ctypes.c_uint]
cuda.cuInit.restype = ctypes.c_int
r = cuda.cuInit(0)
print("cuInit(0) =", r)
if r:
    raise SystemExit(r)
n = ctypes.c_int()
r = cuda.cuDeviceGetCount(ctypes.byref(n))
print("cuDeviceGetCount =", r, "devices =", n.value)
if r or n.value < 1:
    raise SystemExit(1)
for line in open("/proc/self/maps"):
    if "libcuda" in line:
        print("LOADED:", line.strip())
PY
for command in icpx ifx mpirun sycl-ls; do command -v "$command"; done
icpx --version
ifx --version
mpirun --version
adapter_dir=/opt/upstream/lib/ur-adapters
if ! find "$adapter_dir" -maxdepth 1 -name 'libur_adapter_cuda.so*' -print -quit 2>/dev/null | grep -q .; then
  echo "UR CUDA adapter is not installed in this ground image."
  echo "Ground validation A-C: OK; continue D-F from the SDK after intellvm v6.3.0 is built."
  exit 0
fi
export UR_ADAPTERS_SEARCH_PATH="$adapter_dir${UR_ADAPTERS_SEARCH_PATH:+:${UR_ADAPTERS_SEARCH_PATH}}"
sycl-ls
cat >/tmp/test_sycl.cpp <<'EOF_CPP'
#include <sycl/sycl.hpp>
#include <iostream>
int main() {
  try {
    for (const auto &p : sycl::platform::get_platforms()) {
      std::cout << "PLATFORM: " << p.get_info<sycl::info::platform::name>() << "\n";
      for (const auto &d : p.get_devices())
        std::cout << "  DEVICE: " << d.get_info<sycl::info::device::name>() << "\n";
    }
    sycl::queue q{sycl::gpu_selector_v};
    std::cout << "SELECTED: " << q.get_device().get_info<sycl::info::device::name>() << "\n";
  } catch (const sycl::exception &e) { std::cerr << "SYCL ERROR: " << e.what() << "\n"; return 1; }
}
EOF_CPP
icpx -fsycl /tmp/test_sycl.cpp -o /tmp/test_sycl
/tmp/test_sycl
cat >/tmp/test_sycl_kernel.cpp <<'EOF_CPP'
#include <sycl/sycl.hpp>
#include <iostream>
int main() {
  try {
    sycl::queue q{sycl::gpu_selector_v}; constexpr size_t N = 1024;
    int *x = sycl::malloc_shared<int>(N, q); if (!x) return 1;
    q.parallel_for(sycl::range<1>(N), [=](sycl::id<1> i) { x[i] = int(i[0]) * 2; }).wait();
    for (size_t i = 0; i < N; ++i) if (x[i] != int(i) * 2) return 1;
    std::cout << "SYCL CUDA kernel test: OK\nDEVICE: " << q.get_device().get_info<sycl::info::device::name>() << "\n";
    sycl::free(x, q);
  } catch (const sycl::exception &e) { std::cerr << "SYCL ERROR: " << e.what() << "\n"; return 1; }
}
EOF_CPP
icpx -fsycl /tmp/test_sycl_kernel.cpp -o /tmp/test_sycl_kernel
/tmp/test_sycl_kernel
