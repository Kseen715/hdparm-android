#!/usr/bin/env bash
set -euo pipefail

JOBS="${JOBS:-$(nproc)}"
OUT_DIR="${OUT_DIR:-/out}"
SRC_ROOT="${SRC_ROOT:-/work/src}"
HDPARM_VERSION="${HDPARM_VERSION:-9.65}"
HDPARM_URL="${HDPARM_URL:-https://sourceforge.net/projects/hdparm/files/hdparm/hdparm-${HDPARM_VERSION}.tar.gz/download}"
NDK_DIR="${ANDROID_NDK_HOME:-/opt/android-ndk-r10e}"
TOOLCHAIN_ROOT="${TOOLCHAIN_ROOT:-/work/toolchains}"
BUILD_ROOT="${BUILD_ROOT:-/work/build}"

if [[ ! -x "${NDK_DIR}/build/tools/make-standalone-toolchain.sh" ]]; then
	echo "NDK toolchain helper not found at ${NDK_DIR}" >&2
	exit 1
fi

mkdir -p "${OUT_DIR}" "${SRC_ROOT}" "${TOOLCHAIN_ROOT}" "${BUILD_ROOT}"

SRC_TARBALL="${SRC_ROOT}/hdparm-${HDPARM_VERSION}.tar.gz"
SRC_DIR="${SRC_ROOT}/hdparm-${HDPARM_VERSION}"

if [[ ! -d "${SRC_DIR}" ]]; then
	if [[ ! -f "${SRC_TARBALL}" ]]; then
		echo "==> Downloading hdparm ${HDPARM_VERSION}"
		curl -fL --retry 5 --retry-delay 2 -o "${SRC_TARBALL}" "${HDPARM_URL}"
	fi
	rm -rf "${SRC_DIR}"
	tar -xzf "${SRC_TARBALL}" -C "${SRC_ROOT}"
fi

build_one() {
	local name="$1"
	local arch="$2"
	local platform="$3"
	local toolchain_name="$4"
	local host="$5"
	local cflags="$6"

	local tc_dir="${TOOLCHAIN_ROOT}/${name}"
	local bdir="${BUILD_ROOT}/${name}"

	echo "==> Building ${name}"

	if [[ ! -x "${tc_dir}/bin/${host}-gcc" ]]; then
		rm -rf "${tc_dir}"
		"${NDK_DIR}/build/tools/make-standalone-toolchain.sh" \
			--platform="${platform}" \
			--toolchain="${toolchain_name}" \
			--arch="${arch}" \
			--install-dir="${tc_dir}" >/dev/null
	fi

	rm -rf "${bdir}"
	mkdir -p "${bdir}"
	tar -C "${SRC_DIR}" -cf - . | tar -xf - -C "${bdir}"

	# Android NDK headers do not provide Linux's <scsi/scsi.h> used by upstream
	# sgio.c/apt.c. Build with Android stubs so the binary links on all targets.
	cat > "${bdir}/android_stubs.c" <<'EOF'
#include <errno.h>
#include <string.h>
#include "sgio.h"

void tf_init(struct ata_tf *tf, __u8 ata_op, __u64 lba, unsigned int nsect) {
	memset(tf, 0, sizeof(*tf));
	tf->command = ata_op;
	tf->lob.nsect = (__u8)nsect;
	tf->lob.lbal = (__u8)(lba & 0xff);
	tf->lob.lbam = (__u8)((lba >> 8) & 0xff);
	tf->lob.lbah = (__u8)((lba >> 16) & 0xff);
}

int sg16(int fd, int rw, int dma, struct ata_tf *tf, void *data,
		unsigned int data_bytes, unsigned int timeout_secs) {
	(void)fd;
	(void)rw;
	(void)dma;
	(void)tf;
	(void)data;
	(void)data_bytes;
	(void)timeout_secs;
	errno = ENOSYS;
	return -1;
}

void init_hdio_taskfile(struct hdio_taskfile *r, __u8 ata_op, int rw,
		int force_lba48, __u64 lba, unsigned int nsect, int data_bytes) {
	(void)rw;
	(void)force_lba48;
	(void)lba;
	(void)nsect;
	memset(r, 0, sizeof(*r));
	r->lob.command = ata_op;
	r->dphase = 0;
	r->obytes = 0;
	r->ibytes = data_bytes > 0 ? (unsigned int)data_bytes : 0;
}

int do_drive_cmd(int fd, unsigned char *args, unsigned int timeout) {
	(void)fd;
	(void)args;
	(void)timeout;
	errno = ENOSYS;
	return -1;
}

int do_taskfile_cmd(int fd, struct hdio_taskfile *r, unsigned int timeout_secs) {
	(void)fd;
	(void)r;
	(void)timeout_secs;
	errno = ENOSYS;
	return -1;
}

int apt_detect(int fd, int verbose) {
	(void)fd;
	(void)verbose;
	return 0;
}

int apt_is_apt(void) {
	return 0;
}

int apt_sg16(int fd, int rw, int dma, struct ata_tf *tf, void *data,
		unsigned int data_bytes, unsigned int timeout_secs) {
	(void)fd;
	(void)rw;
	(void)dma;
	(void)tf;
	(void)data;
	(void)data_bytes;
	(void)timeout_secs;
	errno = ENOSYS;
	return -1;
}

char *getpass(const char *prompt) {
	static char empty[] = "";
	(void)prompt;
	errno = ENOSYS;
	return empty;
}

int mlockall(int flags) {
	(void)flags;
	return 0;
}

int munlockall(void) {
	return 0;
}
EOF
	sed -i 's/sgio\.o //g; s/ apt\.o//g' "${bdir}/Makefile"
	sed -i '0,/^OBJS = /s//OBJS = android_stubs.o /' "${bdir}/Makefile"

	export PATH="${tc_dir}/bin:${PATH}"
	export CC="${tc_dir}/bin/${host}-gcc"
	export STRIP="${tc_dir}/bin/${host}-strip"

	pushd "${bdir}" >/dev/null

	make -j"${JOBS}" \
		CC="${CC}" \
		STRIP="${STRIP}" \
		CFLAGS="${cflags} -Os -fdata-sections -ffunction-sections -fPIE" \
		LDFLAGS="-Wl,--gc-sections -fPIE -pie" \
		hdparm

	cp -f hdparm "${OUT_DIR}/hdparm-${name}"
	"${STRIP}" "${OUT_DIR}/hdparm-${name}" || true

	popd >/dev/null

	file "${OUT_DIR}/hdparm-${name}"
}

# armv7
build_one \
	"armv7" \
	"arm" \
	"android-16" \
	"arm-linux-androideabi-4.9" \
	"arm-linux-androideabi" \
	"-march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=softfp"

# x86
build_one \
	"x86" \
	"x86" \
	"android-16" \
	"x86-4.9" \
	"i686-linux-android" \
	"-march=i686 -mtune=intel -mssse3 -mfpmath=sse"

 # armv5 (armeabi legacy)
build_one \
	"armv5" \
	"arm" \
	"android-16" \
	"arm-linux-androideabi-4.9" \
	"arm-linux-androideabi" \
	"-march=armv5te -mthumb -msoft-float"

# armv6
build_one \
	"armv6" \
	"arm" \
	"android-16" \
	"arm-linux-androideabi-4.9" \
	"arm-linux-androideabi" \
	"-march=armv6 -mfpu=vfp -mfloat-abi=softfp"

# aarch64
build_one \
	"aarch64" \
	"arm64" \
	"android-21" \
	"aarch64-linux-android-4.9" \
	"aarch64-linux-android" \
	"-march=armv8-a"

# x86_64
build_one \
	"x86_64" \
	"x86_64" \
	"android-21" \
	"x86_64-4.9" \
	"x86_64-linux-android" \
	"-march=x86-64"

echo
echo "Artifacts in ${OUT_DIR}:"
ls -lh "${OUT_DIR}"/hdparm-*

cat <<'EOF'

ADB test (push to /data/local/tmp):

	# x86 device: EAOKBC381276
	adb -s EAOKBC381276 push /out/hdparm-x86 /data/local/tmp/hdparm
	adb -s EAOKBC381276 shell chmod 755 /data/local/tmp/hdparm
	adb -s EAOKBC381276 shell /data/local/tmp/hdparm -I /dev/block/mmcblk0

	# armv7 device: DU2JLA141F024744
	adb -s DU2JLA141F024744 push /out/hdparm-armv7 /data/local/tmp/hdparm
	adb -s DU2JLA141F024744 shell chmod 755 /data/local/tmp/hdparm
	adb -s DU2JLA141F024744 shell /data/local/tmp/hdparm -I /dev/block/mmcblk0

EOF
