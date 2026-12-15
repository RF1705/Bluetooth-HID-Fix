#!/bin/sh
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf 'unsupported firmware' > "$tmp/original.so"
original=$(sha256sum "$tmp/original.so")
if sh app/patch.sh --build "$tmp/original.so" "$tmp/patched.so"; then
    echo 'Unexpected success with an unknown library' >&2
    exit 1
fi
[ ! -e "$tmp/patched.so" ]
[ "$(sha256sum "$tmp/original.so")" = "$original" ]
printf 'existing' > "$tmp/patched.so"
if sh app/patch.sh --build "$tmp/original.so" "$tmp/patched.so"; then exit 1; fi
[ "$(cat "$tmp/patched.so")" = existing ]
echo 'Unknown library rejected without modification.'
