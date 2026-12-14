# Adastra compiler diagnostics SDKs

These CPU SDKs isolate the Fortran compilation failures observed on Adastra
MI300A with CPE 26.03. Build the first failing component and compare the error
with the native log before changing the Suite. The portable SDK uses BLAS and
LAPACK from its Ubuntu base. It can build with MPI disabled or with compiler-local
MPICH. MI300A device code, Cray MPI GTL, Kokkos and oneMath remain in the native
validation path.

| Compiler | Adastra failure to investigate | SDK input |
| --- | --- | --- |
| ROCm 7.0.1 classic Flang | ATlab `astruct.f90` generates an undefined `struct.BSS24` in LLVM IR | Ubuntu 24.04 `openmp-extras-dev` from AMD's public ROCm 7.0.1 APT repository |
| AOCC 5.2.0 | liborbs `io.f90` cannot resolve `wvf_manager_new` through `liborbs_functions` | Licensed AOCC 5.2.0 Ubuntu Debian package supplied to the build |
| CCE 21.0.0 | CheSS cannot import `read_sparse_matrix` from `sparsematrix_io` | HPE CPE 26.03 container with licensed compiler, MPI and LibSci packages |

Use the Suite revision `1a73391b6b0e9feaa883fed8de05bfdafbbe4801` and the paired
`rcfiles/compiler-diagnostics.rc` and `rcfiles/compiler-diagnostics-upstream.rc`
from the diagnostic checkout. Set `SUITE_CHECKOUT` to that checkout and prepare
a clean context with the original liborbs sources for a baseline test.

```bash
SUITE_CONTEXT=$(mktemp -d)
git -C "$SUITE_CHECKOUT" archive 1a73391b6b0e9feaa883fed8de05bfdafbbe4801 \
  | tar -x -C "$SUITE_CONTEXT"
cp "$SUITE_CHECKOUT"/rcfiles/compiler-diagnostics{,-upstream}.rc "$SUITE_CONTEXT/rcfiles/"
```

To test the candidate fix in a separate SDK build, copy the diagnostic
checkout's `liborbs/src/manager.f90` into the corresponding context path.

## ROCm 7.0.1 classic Flang

From the ContainerXP checkout, build the compiler ground and SDK. The recipe
uses `bigdft/ground:gnu-ubuntu24`. If the tag is absent, create it from
`Dockerfiles/Dockerfile-ground-gnu-ubuntu` with `UBUNTU_VERSION=24.04`.

```bash
docker build -f Dockerfiles/Dockerfile-ground-amd-fortran --target compiler \
  -t bigdft/ground:rocm701-classic-compiler-local Dockerfiles

BASE_IMAGE=bigdft/ground:rocm701-classic-compiler-local
SDK_TAG=bigdft/sdk:rocm701-classic-serial-diagnostics-local

docker build -f Dockerfiles/Dockerfile-bigdft-sdk --target sdk \
  --build-arg BASE_IMAGE="$BASE_IMAGE" \
  --build-arg BIGDFT_SUITE_SOURCE_MODE=copy \
  --build-arg CODENAME=compiler-diagnostics \
  --build-arg SDK_PACKAGES=libyaml \
  --build-arg SDK_CONDITIONS=-kokkos,-sycl,-oneapi \
  --build-arg SDK_APT_PACKAGES='python3-yaml libglib2.0-dev' \
  --build-arg SDK_APT_UPGRADE=0 \
  -t "$SDK_TAG" "$SUITE_CONTEXT"
```

The AMD package is `openmp-extras-dev=20.70.0.70001-42~24.04` and brings in
`rocm-llvm=20.0.0.25314.70001-42~24.04`. The compiler banner includes revision
`01f4a3088ad8048bf474d03ad5f65964f49ee0dc`, which matches Adastra's AMD Fortran
module. The `7.0ClassicFlang.tar` archive contains runtime libraries. Use the
APT package to obtain the compiler and its front-end executables.
[AMD package index](https://repo.radeon.com/rocm/apt/7.0.1/pool/main/o/openmp-extras-dev/)

Run the isolated ATlab build and retain the configure and compiler output.

```bash
docker run --rm --network none -e BIGDFT_DIAGNOSTIC_MPI=0 \
  "$SDK_TAG" bash -ec '
    "$FC" --version
    mkdir /tmp/repro
    cd /tmp/repro
    rc=$(bigdft-rcfile "$CODENAME.rc")
    python3 "$BIGDFT_SUITE_SOURCES/Installer.py" autogen atlab -y
    python3 "$BIGDFT_SUITE_SOURCES/Installer.py" build atlab -f "$rc" -a no_upstream -y
  ' > atlab-classic-flang.log 2>&1
```

For an MPI comparison, build `--target ground` in the same Dockerfile to
compile MPICH 4.3.2 with classic Flang. Use that image as `BASE_IMAGE` for the
SDK and omit `BIGDFT_DIAGNOSTIC_MPI=0` when running the build. The MPICH
libraries are static and PIC for this diagnostic. This avoids a libtool shared
link command that passes bare linker switches to the classic Flang driver.
For a local two-rank run with `--network none`, also set `--hostname localhost`.

The serial and MPICH SDKs both built ATlab, including `astruct.f90`, with
`-O2 -g -fPIC -fopenmp`. An isolated `astruct.f90` compile also passed with
`-O0 -fPIC -march=znver4` and the installed module files. The local run with
`-v -save-temps=obj` produced `astruct.o` and retained this LLVM IR:

```llvm
%struct.BSS24 = type <{[160 x i8]}>
@.BSS24 = internal global %struct.BSS24 <{[160 x i8] zeroinitializer }> , align 32
```

The local `astruct_yaml_output` lowering uses this type. On Adastra, a
single-file replay under CPE 26.03 with `amd/7.0.1` and
`ftn -craype-verbose -save-temps=obj` reproduced the undefined type.
The saved host IR references `%struct.BSS24` in the internal function
`at_struct_astruct_yaml_output_extra_info` and contains no definition for it.
Compiler-generated type names can change across builds, so compare the
function and the instructions at the reference as well as the type name.

The native replay used `-O2 -fPIC -fopenmp -g`, the Genoa CPU target, the
MI300A `gfx942` OpenMP offload target and the Cray-provided include paths.
The portable image compiled the original source with the recovered CPU and
OpenMP target flags and the Docker-built modules. The offload compile used
`-nogpulib` for this compiler-only check. The image is a portable comparison
point for ATlab CI. The malformed IR has been reproduced on Adastra.

On Adastra, giving the nested helper an explicit `atomic_structure`
argument still produced invalid LLVM IR. Moving the same helper to private
module scope compiled `astruct.o` with the original native flags. The two
call sites and the charge, spin and frozen-atom predicates are retained.
A local YAML smoke test produced equal positions and attribute values for
plain, charged, spin-bearing and frozen atoms before and after the change.
[HPE CPE 26.03 `ftn` reference](https://cpe.ext.hpe.com/docs/26.03/craype/ftn.html)

## Compact CI images

Build from the matching ground and full SDK using the generic CI-SDK recipe.
The resulting image retains the paired rcfiles, Suite source export, upstream
prefix and the NTPoly archive required by the Suite moduleset. Prerequisite
packages are installed during image construction. The job itself can run offline.

| Variant | Ground | CI image |
| --- | --- | --- |
| `serial` | `bigdft/ground:rocm701-classic-compiler-local` | `bigdft/ci-sdk:rocm701-classic-serial-diagnostics-r1` |
| `mpich` | `bigdft/ground:rocm701-classic-mpich-local` | `bigdft/ci-sdk:rocm701-classic-mpich-diagnostics-r1` |

Set `variant` and `ground` from the table.

```bash
docker build -f Dockerfiles/Dockerfile-bigdft-ci-sdk \
  --build-arg "SDK_IMAGE=bigdft/sdk:rocm701-classic-$variant-diagnostics-local" \
  --build-arg "BASE_IMAGE=$ground" \
  --build-arg CODENAME=compiler-diagnostics \
  --build-arg CI_APT_PACKAGES='python3-yaml libglib2.0-dev' \
  -t "bigdft/ci-sdk:rocm701-classic-$variant-diagnostics-r1" Dockerfiles
```

The [ATlab check](diagnostics/check-atlab.sh) builds in a fresh directory
and saves a verbose Genoa-target recompile, LLVM IR and object file. From
ContainerXP, choose `mpi=0` for the serial image or `mpi=1` for the MPI image.

```bash
artifacts=$(mktemp -d)
docker run --rm --network none --hostname localhost \
  -e "BIGDFT_DIAGNOSTIC_MPI=$mpi" \
  --mount "type=bind,source=$PWD/Dockerfiles/diagnostics/check-atlab.sh,target=/check-atlab.sh,readonly" \
  --mount "type=bind,source=$artifacts,target=/work" --workdir /work \
  "bigdft/ci-sdk:rocm701-classic-$variant-diagnostics-r1" bash /check-atlab.sh \
  > "$artifacts/build.log" 2>&1
```

CI jobs can override `BIGDFT_SUITE_SOURCES` and `BIGDFT_RCFILES_DIR` to
point at the job checkout and its `rcfiles` directory when testing a change
to the pinned baseline. Retain `build.log` and `atlab-check.*/compiler-probe/astruct.ll`
as job artifacts for compiler comparisons.

Both CI variants passed the offline ATlab rebuild and the standalone compile.
Both saved IR files define `%struct.BSS24`, and the MPICH image passed a
two-rank Fortran check. These image tags are local.

The BigDFT Suite `classic-flang-atlab-liborbs` job uses the MPICH variant
and builds the merge request checkout with the diagnostic rcfile. It checks
`astruct.o` and liborbs `io.o`, then saves the `astruct.f90` compiler trace
and LLVM IR. Once the MPICH image is available in the registry, set
`BIGDFT_CLASSIC_FLANG_CI_IMAGE` to its image reference with `@sha256:…` to
activate the job on merge request and default-branch pipelines. The
ordinary Suite library checks still cover runtime behavior. The native
Adastra result remains documented alongside the portable check.

## AOCC 5.2.0

Set `AOCC_DEB` to the package obtained under AMD's license and build with
BuildKit. The recipe checks AMD's SHA-256 and mounts the package as a build
secret to keep the installer out of the image layers.
[AMD AOCC downloads and checksums](https://www.amd.com/en/developer/aocc.html)

```bash
DOCKER_BUILDKIT=1 docker build -f Dockerfiles/Dockerfile-ground-amd-fortran \
  --target aocc --secret id=aocc_deb,src="$AOCC_DEB" \
  -t bigdft/ground:aocc520-compiler-local Dockerfiles

docker build -f Dockerfiles/Dockerfile-ground-amd-fortran --target ground \
  --build-arg COMPILER_FLAVOR=bigdft/ground:aocc520-compiler-local \
  -t bigdft/ground:aocc520-mpich-local Dockerfiles
```

Use either ground in the SDK command, with the corresponding MPI setting.
Build `liborbs` in the two Installer commands to target `io.f90`. The
[reduced reproducer](diagnostics/wvf-manager-generic.f90) imports a generic
constructor from a facade, just as `io.f90` imports `wvf_manager_new`.

```bash
docker run --rm --network none -i "$SDK_TAG" bash -ec '
  ulimit -c 0
  cd /tmp
  cat > generic.f90
  "${FC}" -O0 generic.f90 -o generic
  ./generic
' < Dockerfiles/diagnostics/wvf-manager-generic.f90
```

ROCm classic Flang emits `F90-S-0155` (generic resolution) and `F90-S-0091`
(wrong data type), matching the diagnostic categories from Adastra AOCC.
GNU compiles and runs the same test. Both compilers pass if the program
imports from `manager_module` directly or if the defining module gives the
private specific procedure a different name from the generic. The Suite
candidate fix applies the private rename so clients can keep importing
`wvf_manager_new` from `liborbs_functions`.

The unmodified liborbs sources also reproduced both diagnostics at
`io.f90:547` in the ROCm classic Flang SDK. The private rename cleared that
compilation error. Set `BIGDFT_DIAGNOSTIC_LIBS=-lstdc++` for the diagnostic
liborbs build to link test executables against the C++ runtime used by
ATlab. This is the same flag used for the native CheSS link workaround.
With that flag, the patched liborbs built and installed, and a client linked
against the installed library verified both the default and explicit spinor
counts through the public constructor. The existing `wvf` test compiled
and linked, then segfaulted in BLAS `dnrm2` during `mesh_nrm` after converting
into a caller-provided buffer using the scalar-address overload
(`liborbs/tests/unit-tests/wvf.f90:447–449`). Record that runtime result
separately when comparing the compiler builds.

## CCE 21.0.0

Build the entitled HPE CPE 26.03 image using the vendor's instructions, then
run the Suite build inside its `/ccpe-entry` environment. Confirm
`cce/21.0.0`, `cray-mpich/9.1.0` and `cray-libsci/26.03.0` with `module list`.
The paired rcfiles accept `BIGDFT_DIAGNOSTIC_FC=ftn`,
`BIGDFT_DIAGNOSTIC_CC=cc`, `BIGDFT_DIAGNOSTIC_CXX=CC`,
`BIGDFT_DIAGNOSTIC_LINALG=-lsci_cray_mpi` and
`BIGDFT_DIAGNOSTIC_FCFLAGS='-O2 -g -fPIC -h omp -ef'`. The `-ef` flag preserves
the lowercase module filenames expected by dependency install rules. Build
the needed upstream dependencies into `/opt/upstream` before compiling CheSS.
[HPE CPE 26.03 container guide](https://cpe.ext.hpe.com/docs/26.03/install/installation-guidance-container.html)

Check the CheSS module writer and reader in the same clean build. After
compiling `sparsematrix_io.f90`, compile a separate test containing
`use sparsematrix_io, only: read_sparse_matrix` with the generated module
directory explicitly in the include path. Record which module file the compiler
opened and repeat with GNU as a control.
