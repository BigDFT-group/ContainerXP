#!/usr/bin/env bash
set -euo pipefail

workdir=$(mktemp -d "$PWD/atlab-check.XXXXXX")
# Let the host collect artifacts written by a root container.
chmod a+rx "$workdir"
cd "$workdir"
printf 'ATlab build directory: %s\n' "$workdir"

compiler=${FC:?The diagnostic SDK must provide a Fortran compiler}
if [[ ${BIGDFT_DIAGNOSTIC_MPI:-1} != 0 ]]; then
    compiler=mpifort
    "$compiler" -show
fi
compiler=${BIGDFT_DIAGNOSTIC_FC:-$compiler}
"$compiler" --version

suite=${BIGDFT_SUITE_SOURCES:?The diagnostic SDK must provide the Suite sources}
rcfile=$(bigdft-rcfile "${CODENAME}.rc")
upstream_rcfile=$(bigdft-rcfile "${CODENAME}-upstream.rc")
test -r "$rcfile"
test -r "$upstream_rcfile"
test -r /opt/upstream/bin/bigdftvars.sh

python3 "$suite/Installer.py" autogen atlab -y
python3 "$suite/Installer.py" build atlab -f "$rcfile" -a no_upstream -y
test -s atlab/src/astruct.o

mkdir compiler-probe
cd compiler-probe
"$compiler" -v -save-temps=obj -O0 -fPIC -march=znver4 \
    -I"$workdir/atlab/src" -I"$workdir/install/include" -I"$workdir/install/include/futile" \
    -c "$suite/atlab/src/astruct.f90" -o astruct.o
test -s astruct.o
test -s astruct.ll
printf 'ATlab and the standalone astruct.f90 compile passed\n'
