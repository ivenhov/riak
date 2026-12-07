#!/bin/bash
# rebar 2.5.1 adds -m64 on every 64-bit Linux, and gcc for aarch64 rejects that flag.
args=()
for a in "$@"; do
    [ "$a" = "-m64" ] || args+=("$a")
done
exec "/usr/bin/$(basename "$0")" "${args[@]}"
