#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT_DIR/versions.env"

PREFIX="${PREFIX:-/usr/local}"
WORKDIR="${WORKDIR:-${XDG_CACHE_HOME:-$HOME/.cache}/qcom-npu-monitor}"
BUILD_JOBS="${BUILD_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf '2')}"
SKIP_APT="${SKIP_APT:-0}"
FASTRPC_LIBRARY="${FASTRPC_LIBRARY:-}"

LIB_SRC="$WORKDIR/src/libqcnpuperf"
FASTRPC_SRC="$WORKDIR/src/fastrpc"
NVTOP_SRC="$WORKDIR/src/nvtop"
LIB_BUILD="$WORKDIR/build/libqcnpuperf"
NVTOP_BUILD="$WORKDIR/build/nvtop"

log() {
	printf '[qcom-npu-monitor] %s\n' "$*"
}

die() {
	printf '[qcom-npu-monitor] ERROR: %s\n' "$*" >&2
	exit 1
}

run_root() {
	if [[ "$EUID" -eq 0 ]]; then
		"$@"
	else
		command -v sudo >/dev/null 2>&1 || die "sudo is required for system installation"
		sudo "$@"
	fi
}

install_prefix() {
	case "$PREFIX" in
		"$HOME"|"$HOME"/*)
			"$@"
			;;
		*)
			run_root "$@"
			;;
	esac
}

install_dependencies() {
	if [[ "$SKIP_APT" == "1" ]]; then
		log "SKIP_APT=1; skipping package installation"
		return
	fi

	command -v apt-get >/dev/null 2>&1 ||
		die "apt-get is required unless SKIP_APT=1 is set"

	log "Installing Debian/Ubuntu build dependencies"
	run_root apt-get update
	run_root env DEBIAN_FRONTEND=noninteractive apt-get install -y \
		build-essential cmake git pkg-config libncurses-dev libdrm-dev libudev-dev
}

require_commands() {
	local command_name
	for command_name in git cmake make cc pkg-config nm; do
		command -v "$command_name" >/dev/null 2>&1 ||
			die "missing command: $command_name"
	done
}

check_platform() {
	local machine
	machine="$(uname -m)"
	case "$machine" in
		aarch64|arm64)
			;;
		*)
			die "this installer targets aarch64/arm64; detected $machine"
			;;
	esac

	if [[ -r /etc/os-release ]]; then
		# shellcheck disable=SC1091
		source /etc/os-release
		log "Detected ${PRETTY_NAME:-Linux} ($machine)"
	else
		log "Detected Linux ($machine)"
	fi
}

clone_at() {
	local url="$1"
	local commit="$2"
	local destination="$3"
	local patch_file="${4:-}"

	mkdir -p "$(dirname "$destination")"
	if [[ -d "$destination/.git" ]]; then
		local origin
		origin="$(git -C "$destination" remote get-url origin 2>/dev/null || true)"
		[[ "$origin" == "$url" ]] ||
			die "origin mismatch for $destination: $origin"
	else
		log "Cloning $url"
		git clone "$url" "$destination"
	fi

	git -C "$destination" fetch --tags origin "$commit"
	git -C "$destination" switch --detach "$commit"
	if [[ -n "$(git -C "$destination" status --porcelain)" ]]; then
		[[ -n "$patch_file" ]] ||
			die "source tree has local changes: $destination"
		git -C "$destination" apply --reverse --check "$patch_file" ||
			die "source tree has changes other than the expected patch: $destination"
		log "Keeping the expected patch in $destination"
	fi
}

apply_patch_once() {
	local source_dir="$1"
	local patch_file="$2"

	if git -C "$source_dir" apply --check "$patch_file" 2>/dev/null; then
		log "Applying $(basename "$patch_file")"
		git -C "$source_dir" apply "$patch_file"
	elif git -C "$source_dir" apply --reverse --check "$patch_file" 2>/dev/null; then
		log "Patch already applied: $(basename "$patch_file")"
	else
		die "patch does not apply cleanly: $patch_file"
	fi
}

find_fastrpc_library() {
	if [[ -n "$FASTRPC_LIBRARY" ]]; then
		[[ -f "$FASTRPC_LIBRARY" ]] ||
			die "FASTRPC_LIBRARY does not exist: $FASTRPC_LIBRARY"
		return
	fi

	local candidate
	for candidate in \
		/usr/lib/aarch64-linux-gnu/libcdsprpc.so \
		/usr/lib/libcdsprpc.so \
		/usr/local/lib/libcdsprpc.so; do
		if [[ -f "$candidate" ]]; then
			FASTRPC_LIBRARY="$candidate"
			break
		fi
	done

	if [[ -z "$FASTRPC_LIBRARY" ]] && command -v ldconfig >/dev/null 2>&1; then
		FASTRPC_LIBRARY="$(ldconfig -p 2>/dev/null |
			awk '/libcdsprpc\.so[[:space:]]/ {print $NF; exit}')"
	fi

	[[ -n "$FASTRPC_LIBRARY" && -f "$FASTRPC_LIBRARY" ]] ||
		die "libcdsprpc.so not found; set FASTRPC_LIBRARY=/path/to/libcdsprpc.so"
}

check_fastrpc_library() {
	nm -D "$FASTRPC_LIBRARY" 2>/dev/null |
		grep -q ' remote_handle64_open$' ||
		die "FASTRPC_LIBRARY does not export remote_handle64_open: $FASTRPC_LIBRARY"
	nm -D "$FASTRPC_LIBRARY" 2>/dev/null |
		grep -q ' rpcmem_alloc$' ||
		die "FASTRPC_LIBRARY does not export rpcmem_alloc: $FASTRPC_LIBRARY"
	log "Using FastRPC transport: $FASTRPC_LIBRARY"
}

check_runtime_hint() {
	if [[ ! -e /dev/fastrpc-cdsp && ! -e /dev/adsprpc-smd ]]; then
		log "WARNING: no standard CDSP FastRPC node found; runtime node may be board-specific"
	else
		log "Found a standard CDSP FastRPC node"
	fi
}

build_libqcnpuperf() {
	clone_at "$FASTRPC_URL" "$FASTRPC_COMMIT" "$FASTRPC_SRC"
	clone_at "$LIBQCNPU_URL" "$LIBQCNPU_COMMIT" "$LIB_SRC" \
		"$ROOT_DIR/patches/libqcnpuperf-ubuntu.patch"
	apply_patch_once "$LIB_SRC" "$ROOT_DIR/patches/libqcnpuperf-ubuntu.patch"

	cmake -S "$LIB_SRC" -B "$LIB_BUILD" \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_INSTALL_PREFIX="$PREFIX" \
		-DFASTRPC_INCLUDE_DIR="$FASTRPC_SRC/inc" \
		-DFASTRPC_LIBRARY="$FASTRPC_LIBRARY" \
		-DQCNPU_PERF_BUILD_CLI=ON
	cmake --build "$LIB_BUILD" --parallel "$BUILD_JOBS"
	install_prefix cmake --install "$LIB_BUILD"
}

build_nvtop() {
	local old_pkg_config_path="${PKG_CONFIG_PATH:-}"
	export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:$PREFIX/lib/aarch64-linux-gnu/pkgconfig"
	if [[ -n "$old_pkg_config_path" ]]; then
		export PKG_CONFIG_PATH="$PKG_CONFIG_PATH:$old_pkg_config_path"
	fi

	pkg-config --exists qcnpuperf ||
		die "qcnpuperf.pc is not visible through PKG_CONFIG_PATH=$PKG_CONFIG_PATH"

	clone_at "$NVTOP_URL" "$NVTOP_COMMIT" "$NVTOP_SRC" \
		"$ROOT_DIR/patches/nvtop-qualcomm-fallback-name.patch"
	apply_patch_once "$NVTOP_SRC" "$ROOT_DIR/patches/nvtop-qualcomm-fallback-name.patch"

	cmake -S "$NVTOP_SRC" -B "$NVTOP_BUILD" \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_INSTALL_PREFIX="$PREFIX" \
		-DMSM_SUPPORT=ON \
		-DNVIDIA_SUPPORT=OFF \
		-DAMDGPU_SUPPORT=OFF \
		-DRADEON_SUPPORT=OFF \
		-DINTEL_SUPPORT=OFF \
		-DV3D_SUPPORT=OFF \
		-DPANFROST_SUPPORT=OFF \
		-DPANTHOR_SUPPORT=OFF \
		-DROCKCHIP_SUPPORT=OFF \
		-DMETAX_SUPPORT=OFF \
		-DENFLAME_SUPPORT=OFF \
		-DTENSTORRENT_SUPPORT=OFF \
		-DIXML_SUPPORT=OFF \
		-DTPU_SUPPORT=OFF
	cmake --build "$NVTOP_BUILD" --parallel "$BUILD_JOBS"
	install_prefix cmake --install "$NVTOP_BUILD"
}

refresh_dynamic_linker() {
	case "$PREFIX" in
		"$HOME"|"$HOME"/*)
			;;
		*)
			command -v ldconfig >/dev/null 2>&1 && run_root ldconfig
			;;
	esac
}

main() {
	check_platform
	install_dependencies
	require_commands
	mkdir -p "$WORKDIR/src" "$WORKDIR/build"
	find_fastrpc_library
	check_fastrpc_library
	check_runtime_hint

	log "Work directory: $WORKDIR"
	log "Install prefix: $PREFIX"
	build_libqcnpuperf
	refresh_dynamic_linker
	build_nvtop
	refresh_dynamic_linker

	log "Installation complete"
	log "Start the monitor with: sudo $PREFIX/bin/nvtop"
	log "Run the library sample with: $PREFIX/bin/qcnpuperf_cli"
}

main "$@"
