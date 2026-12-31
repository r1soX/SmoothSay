#!/usr/bin/env bash
set -euo pipefail

# Fetches official k2-fsa/sherpa-onnx v1.13.8 macOS arm64 static libraries
# and packages them into Vendor/sherpa_onnx.xcframework for SwiftPM & Xcode.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="v1.13.8"
ARCHIVE_NAME="sherpa-onnx-${VERSION}-osx-arm64-static-no-tts-lib.tar.bz2"
ARCHIVE_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/${VERSION}/${ARCHIVE_NAME}"
HEADER_URL="https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/${VERSION}/sherpa-onnx/c-api/c-api.h"

OUT_XCFW="${ROOT_DIR}/Vendor/sherpa_onnx.xcframework"
SLICE_DIR="${OUT_XCFW}/macos-arm64"
HEADERS_DIR="${SLICE_DIR}/Headers/sherpa_onnx"
OUT_LIB="${SLICE_DIR}/libsherpa_onnx.a"
STAMP_FILE="${OUT_XCFW}/.version"

if [[ -f "${OUT_LIB}" && -f "${HEADERS_DIR}/c-api.h" && -f "${STAMP_FILE}" ]] \
   && [[ "$(cat "${STAMP_FILE}")" == "${VERSION}-v2" ]]; then
  echo "sherpa_onnx.xcframework (${VERSION}) is already up to date."
  exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "Downloading sherpa-onnx ${VERSION} macOS arm64 static libraries..."
curl -fsSL -o "${TMP_DIR}/${ARCHIVE_NAME}" "${ARCHIVE_URL}"
curl -fsSL -o "${TMP_DIR}/c-api.h" "${HEADER_URL}"

tar -xjf "${TMP_DIR}/${ARCHIVE_NAME}" -C "${TMP_DIR}"
LIB_DIR="${TMP_DIR}/sherpa-onnx-${VERSION}-osx-arm64-static-no-tts-lib/lib"

rm -rf "${OUT_XCFW}"
mkdir -p "${HEADERS_DIR}"

echo "Merging static archives into libsherpa_onnx.a..."
libtool -static -o "${OUT_LIB}" \
  "${LIB_DIR}/libsherpa-onnx-c-api.a" \
  "${LIB_DIR}/libsherpa-onnx-core.a" \
  "${LIB_DIR}/libkaldi-native-fbank-core.a" \
  "${LIB_DIR}/libkissfft-float.a" \
  "${LIB_DIR}/libkaldi-decoder-core.a" \
  "${LIB_DIR}/libsherpa-onnx-fst.a" \
  "${LIB_DIR}/libsherpa-onnx-fstfar.a" \
  "${LIB_DIR}/libsherpa-onnx-kaldifst-core.a" \
  "${LIB_DIR}/libssentencepiece_core.a" \
  "${LIB_DIR}/libonnxruntime.a"

cp "${TMP_DIR}/c-api.h" "${HEADERS_DIR}/c-api.h"

cat > "${HEADERS_DIR}/module.modulemap" <<'EOF'
module sherpa_onnx {
    header "c-api.h"
    export *
}
EOF

cat > "${OUT_XCFW}/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AvailableLibraries</key>
	<array>
		<dict>
			<key>BinaryPath</key>
			<string>libsherpa_onnx.a</string>
			<key>HeadersPath</key>
			<string>Headers</string>
			<key>LibraryIdentifier</key>
			<string>macos-arm64</string>
			<key>LibraryPath</key>
			<string>libsherpa_onnx.a</string>
			<key>SupportedArchitectures</key>
			<array>
				<string>arm64</string>
			</array>
			<key>SupportedPlatform</key>
			<string>macos</string>
		</dict>
	</array>
	<key>CFBundlePackageType</key>
	<string>XFWK</string>
	<key>XCFrameworkFormatVersion</key>
	<string>1.0</string>
</dict>
</plist>
EOF

printf '%s\n' "${VERSION}-v2" > "${STAMP_FILE}"
echo "Built ${OUT_XCFW} ($(du -sh "${OUT_LIB}" | awk '{print $1}'))"
