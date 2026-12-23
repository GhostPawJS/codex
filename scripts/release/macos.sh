#!/bin/sh
# Builds the macOS executable for this machine: sh scripts/release/macos.sh <output directory>
# It links nothing but libSystem, which macOS does not allow linking statically.
set -eu
out="$1/ghostpaw-codex"
opam exec -- dune build --profile release ./bin/main.exe
mkdir -p "$1"
rm -f "$out"
strip -o "$out" _build/default/bin/main.exe
chmod 755 "$out"
codesign --sign - --force "$out"
if otool -L "$out" | tail -n +2 | grep -v /usr/lib/libSystem; then
	echo "macos.sh: unexpected library dependency" >&2
	exit 1
fi
