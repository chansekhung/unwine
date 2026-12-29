#!/bin/bash
# Usage: scripts/test-setup.sh <folder with the original Wine, Template, NotProton and two Valve archives>
set -euo pipefail
export UNWINE_TEST_ARCHIVES="$(cd "${1:?Supply the folder of test archives}" && pwd -P)"
cd "$(dirname "$0")/.."
if [ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk ]; then
  export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
fi
home="$(mktemp -d "${TMPDIR:-/tmp}/unwine-setup.XXXXXXXX")"
trap 'rm -rf "$home"' EXIT
mkdir -p "$home/Library/Application Support"
HOME="$home" CFFIXED_USER_HOME="$home" swift test --arch arm64
