#!/usr/bin/env bash
# Vercel builds the site from GitHub, and its machines have no Zig.
set -euo pipefail
version=0.17.1
mkdir -p /tmp/zig
if ! curl -fsSL "https://ziglang.org/download/$version/zig-x86_64-linux-$version.tar.xz" | tar -xJ -C /tmp/zig --strip-components=1; then
    # The same compiler from PyPI, for when that host is down.
    python3 -m pip install --quiet --target /tmp/zig-pypi "ziglang==$version"
    rm -rf /tmp/zig && mv /tmp/zig-pypi/ziglang /tmp/zig
fi
/tmp/zig/zig version
