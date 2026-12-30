#!/usr/bin/env bash
set -euo pipefail

# Reproducibly builds Vendor/tinyasr.xcframework (arm64 macOS static library, Apache-2.0)
# from https://github.com/dkaraush/tinyasr without requiring Rust during normal Swift/Xcode builds.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PINNED_SHA="c2e03f26442ab2e4b9e14c3919a85eede2f86d84"
OUT_XCFRAMEWORK="${REPO_ROOT}/Vendor/tinyasr.xcframework"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tinyasr-build.XXXXXX")"
trap 'rm -rf "${WORK_DIR}"' EXIT

if [[ -n "${TINYASR_SRC_DIR:-}" && -f "${TINYASR_SRC_DIR}/Cargo.toml" ]]; then
    SRC_DIR="${TINYASR_SRC_DIR}"
else
    SRC_DIR="${WORK_DIR}/tinyasr"
    git clone --depth 1 --filter=blob:none --sparse https://github.com/dkaraush/tinyasr.git "${SRC_DIR}"
    git -C "${SRC_DIR}" sparse-checkout set src include
    git -C "${SRC_DIR}" fetch --depth 1 origin "${PINNED_SHA}"
    git -C "${SRC_DIR}" checkout "${PINNED_SHA}"
fi

(cd "${SRC_DIR}" && cargo build --release --features c-api)

LIB_STAGE="${WORK_DIR}/libtinyasr.a"
cp "${SRC_DIR}/target/release/libtinyasr.a" "${LIB_STAGE}"
strip -S -x "${LIB_STAGE}"

HEADERS_DIR="${WORK_DIR}/Headers"
mkdir -p "${HEADERS_DIR}"
cp "${SRC_DIR}/include/tinyasr.h" "${HEADERS_DIR}/tinyasr.h"
cp "${SRC_DIR}/include/tinylid.h" "${HEADERS_DIR}/tinylid.h"

cat > "${HEADERS_DIR}/module.modulemap" <<'EOF'
module tinyasr {
    header "tinyasr.h"
    header "tinylid.h"
    export *
}
EOF

mkdir -p "${REPO_ROOT}/Vendor"
rm -rf "${OUT_XCFRAMEWORK}"

xcodebuild -create-xcframework \
    -library "${LIB_STAGE}" \
    -headers "${HEADERS_DIR}" \
    -output "${OUT_XCFRAMEWORK}"

cp "${SRC_DIR}/LICENSE" "${OUT_XCFRAMEWORK}/LICENSE"
echo "Built ${OUT_XCFRAMEWORK} ($(du -sh "${OUT_XCFRAMEWORK}" | awk '{print $1}'))"
