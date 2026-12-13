#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Runs tests/integration.sh in OpenWrt rootfs containers (needs Docker and
# privileges for network namespaces). Also used by .github/workflows/test.yml.
#   tests/run.sh                 25.12 and 24.10
#   tests/run.sh 25.12.5         one release
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
DOCKER="${DOCKER:-docker}"
[ $# -gt 0 ] || set -- 25.12.5 24.10.5
rc=0
for v in "$@"; do
	echo "=== OpenWrt $v"
	$DOCKER run --rm --privileged -e TZ=MSK-3 -v "$REPO:/src:ro" "openwrt/rootfs:x86-64-$v" \
		sh /src/tests/integration.sh || rc=1
done
exit $rc
