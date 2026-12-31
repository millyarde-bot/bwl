#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/bwl-interop.XXXXXX")
trap 'rm -rf "$work"' EXIT
src=tests/libwayland_interop
version=$(pkg-config --modversion wayland-client)
protocols=$(pkg-config --modversion wayland-protocols)
echo "libwayland-client $version; wayland-protocols $protocols"
[[ $version == 1.26.0 && $protocols == 1.50 ]]

# Exercise our receiver directly: libwayland never sends an empty packet.
clang -std=c23 -Wall -Werror "$src/empty_rights.c" c/scm_rights.c -o "$work/empty_rights"
"$work/empty_rights"

# Keep main and the short-write layer outside the library's source tree.
mkdir "$work/ws"
cp -r *.blood package.lock c proto "$work/ws/"
cp "$src/server.blood.in" "$work/ws/interop.blood"
(cd "$work/ws" && blood build --dev bwl.main -o "$work/server")
xml="$BWL_WAYLAND_PROTOCOLS_DIR/stable/xdg-shell/xdg-shell.xml"
wayland-scanner client-header "$xml" "$work/xdg-shell.h"
wayland-scanner private-code "$xml" "$work/xdg-shell.c"
clang -std=c17 -Wall -Werror -I"$work" "$src/client.c" "$work/xdg-shell.c" \
    $(pkg-config --cflags --libs wayland-client) -o "$work/client"
cp "$src/seats_server.blood.in" "$work/ws/interop.blood"
(cd "$work/ws" && blood build --dev bwl.main -o "$work/seats_server")
xml="$BWL_WAYLAND_PROTOCOLS_DIR/unstable/text-input/text-input-unstable-v3.xml"
wayland-scanner client-header "$xml" "$work/text-input.h"
wayland-scanner private-code "$xml" "$work/text-input.c"
clang -std=c17 -Wall -Werror -I"$work" "$src/seats_client.c" "$work/xdg-shell.c" "$work/text-input.c"     $(pkg-config --cflags --libs wayland-client) -o "$work/seats_client"
cp "$src/recycle_server.blood.in" "$work/ws/interop.blood"
(cd "$work/ws" && blood build --dev bwl.main -o "$work/recycle_server")
xml="$BWL_WLR_PROTOCOLS_DIR/unstable/wlr-output-management-unstable-v1.xml"
wayland-scanner client-header "$xml" "$work/output-management.h"
wayland-scanner private-code "$xml" "$work/output-management.c"
clang -std=c17 -Wall -Werror -I"$work" "$src/recycle_client.c" "$work/output-management.c" \
    $(pkg-config --cflags --libs wayland-client) -o "$work/recycle_client"
unset WAYLAND_SOCKET
python3 -I -u "$src/matrix.py" "$work"
