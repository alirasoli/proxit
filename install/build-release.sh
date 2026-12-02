#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${PROXIT_VERSION:-1.0.0}"
VERSION="${VERSION#v}"

PROXIT_VERSION="$VERSION" ./install/build-app.sh
PROXIT_VERSION="$VERSION" ./install/build-pkg.sh

ditto -c -k --keepParent dist/Proxit.app "dist/Proxit-${VERSION}.zip"
(cd dist && shasum -a 256 "Proxit-${VERSION}.pkg" "Proxit-${VERSION}.zip" > SHA256SUMS)

echo "==> release assets"
ls -lh "dist/Proxit-${VERSION}.pkg" "dist/Proxit-${VERSION}.zip" dist/SHA256SUMS
