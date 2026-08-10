#!/usr/bin/env bash
set -Eeuo pipefail

PREFIX="${PREFIX:-/usr/local}"

failures=0
check() {
	local label="$1"
	shift
	if "$@"; then
		printf '[ok] %s\n' "$label"
	else
		printf '[fail] %s\n' "$label" >&2
		failures=$((failures + 1))
	fi
}

check "nvtop binary" test -x "$PREFIX/bin/nvtop"
check "qcnpuperf sample" test -x "$PREFIX/bin/qcnpuperf_cli"
check "qcnpuperf shared library" test -e "$PREFIX/lib/libqcnpuperf.so"
check "qcnpuperf pkg-config file" test -e "$PREFIX/lib/pkgconfig/qcnpuperf.pc"

if command -v ldconfig >/dev/null 2>&1; then
	ldconfig -p 2>/dev/null | grep -q 'libcdsprpc.so' &&
		printf '[ok] libcdsprpc.so is in the dynamic linker cache\n' ||
		printf '[warn] libcdsprpc.so is not in the dynamic linker cache\n'
fi

if [[ -e /dev/fastrpc-cdsp || -e /dev/adsprpc-smd ]]; then
	printf '[ok] a standard CDSP FastRPC node exists\n'
else
	printf '[warn] no standard CDSP FastRPC node exists; see docs/PORTING.md\n'
fi

printf 'Run: sudo %s/bin/nvtop\n' "$PREFIX"
printf 'Sample: %s/bin/qcnpuperf_cli\n' "$PREFIX"

if [[ "$failures" -ne 0 ]]; then
	exit 1
fi
