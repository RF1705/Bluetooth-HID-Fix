#!/bin/sh
# Correct HID DATA report type 3 (feature) to 2 (output).
# Only the exact firmware library tested on hardware is supported.
set -eu

original_sha=bacb10519e5b3792a5c373aad24f3014ae692d2d016377ef4e129a982f2b6601
patched_sha=2009ec6056b79f8583c503a5012de25107991a3cb6966d86c81bf07ffab9c940

sha() { sha256sum "$1" | awk '{print $1}'; }
fail() { printf '%s\n' "$*" >&2; exit 1; }

build_copy() (
    source=$1
    destination=$2
    [ -f "$source" ] || fail 'Source library not found.'
    [ "$(sha "$source")" = "$original_sha" ] || fail 'Unsupported library SHA-256; no changes made.'
    [ ! -e "$destination" ] && [ ! -L "$destination" ] || fail 'Destination exists; refusing to overwrite it.'
    work=$(mktemp "$destination.XXXXXX")
    trap 'rm -f "$work"' EXIT
    trap 'exit 1' HUP INT TERM
    cp "$source" "$work"
    [ "$(sha "$work")" = "$original_sha" ] || fail 'Source changed during copy.'
    # Find the unique Thumb instruction sequence without a fixed file offset.
    positions=$(od -An -v -tx1 "$work" | awk '
    BEGIN { n=split("38 69 36 f0 86 fc 01 23 12 e0 bb 68 03 22 da 80 bb 69 1b 79 ba 68 f9 69 18 46", sig, " ") }
    { for(i=1;i<=NF;i++) { b=tolower($i); if(b==sig[k+1]) { k++ } else { k=(b==sig[1]?1:0) }; if(k==n) { print pos-n+1+12; k=0 }; pos++ } }
    ')
    case "$positions" in ''|*[!0-9]*) fail 'Expected exactly one instruction signature.';; esac
    printf '\002' | dd of="$work" bs=1 seek="$positions" count=1 conv=notrunc 2>/dev/null
    [ "$(sha "$work")" = "$patched_sha" ] || fail 'Patched hash mismatch.'
    chmod 755 "$work"
    ln "$work" "$destination" || fail 'Unable to publish output safely.'
    printf 'Created verified patched copy: %s\n' "$destination"
)

apply_fix() (
    [ "$(id -u)" = 0 ] || fail 'Root required.'
    library=/usr/lib/libbluetooth.default.so
    unit=webos-bluetooth-service.service
    [ -f "$library" ] || fail 'Bluetooth library not found.'
    actual=$(sha "$library")
    if [ "$actual" = "$patched_sha" ]; then
        echo 'Verified patch is already visible; nothing to do.'
        exit 0
    fi
    [ "$actual" = "$original_sha" ] || fail 'Unsupported Bluetooth library; skipped.'
    # Do not stack mounts on top of user modifications.
    if awk -v path="$library" '$5 == path { found=1 } END { exit !found }' /proc/self/mountinfo; then
        fail 'Library already bind-mounted; skipped.'
    fi
    systemctl is-active --quiet "$unit" || fail 'Bluetooth service is not active; skipped.'
    workdir=$(mktemp -d /tmp/bluetooth-hid-fix.XXXXXX)
    copy="$workdir/libbluetooth.default.so"
    if ! build_copy "$library" "$copy"; then
        rm -rf "$workdir"
        exit 1
    fi
    if [ "$(sha "$library")" != "$original_sha" ] || ! mount --bind "$copy" "$library"; then
        rm -rf "$workdir"
        fail 'Bind mount failed or original changed.'
    fi
    # Keep the private temporary backing file for the lifetime of the mount.
    if [ "$(sha "$library")" = "$patched_sha" ] &&
        systemctl restart "$unit" && sleep 2 && systemctl is-active --quiet "$unit"; then
        echo 'Bluetooth HID fix applied for this boot.'
        exit 0
    fi
    echo 'Bluetooth restart/verification failed; rolling back.' >&2
    if umount "$library"; then
        rm -rf "$workdir"
        systemctl restart "$unit" || echo 'Original Bluetooth service restart failed; reboot required.' >&2
    else
        echo 'Unmount failed; disable the tweak and reboot.' >&2
    fi
    exit 1
)


APP=/media/developer/apps/usr/palm/applications/com.github.rf1705.bluetoothhidfix
HOOK=/var/lib/webosbrew/init.d/85-bluetooth-hid-fix
LIB=/usr/lib/libbluetooth.default.so
LOG=/var/lib/webosbrew/bluetooth-hid-fix.log

root_required() { [ "$(id -u)" = 0 ] || fail 'Rooted Homebrew Channel required.'; }
status() {
    root_required
    actual=missing
    if [ -f "$LIB" ]; then actual=$(sha "$LIB"); fi
    case "$actual" in
      "$original_sha") state=supported;;
      "$patched_sha") state=patched;;
      *) state=unsupported;;
    esac
    enabled=no
    [ ! -f "$HOOK" ] || enabled=yes
    printf 'state=%s\nenabled=%s\nsha256=%s\n' "$state" "$enabled" "$actual"
    if [ -f "$LOG" ]; then printf 'Last boot: '; tail -n 8 "$LOG"; fi
}
enable() {
    root_required
    [ -f "$APP/appinfo.json" ] || fail 'App not installed.'
    actual=$(sha "$LIB")
    case "$actual" in "$original_sha"|"$patched_sha") ;; *) fail 'Unsupported library; no changes made.';; esac
    mkdir -p /var/lib/webosbrew/init.d
    # Install a root-owned copy, never execute a user-writable app file at boot.
    tmp=$(mktemp /var/lib/webosbrew/init.d/.bluetooth-hid-fix.XXXXXX)
    trap 'rm -f "$tmp"' EXIT
    cat "$APP/patch.sh" > "$tmp"
    chmod 700 "$tmp"
    mv -f "$tmp" "$HOOK"
    echo 'Enabled for next full reboot.'
}
boot() {
    root_required
    [ -f "$APP/appinfo.json" ] || exit 0
    umask 077
    # The Homebrew Channel startup hook is skipped automatically in failsafe mode.
    apply_fix > "$LOG" 2>&1 || exit 1
}
case "$#" in
  0) boot;;
  1)
    case "$1" in
      --status) status;;
      --enable) enable;;
      --disable) root_required; rm -f "$HOOK"; echo 'Disabled for next full reboot.';;
      *) fail 'Unknown operation.';;
    esac;;
  3) [ "$1" = --build ] || fail 'Expected --build SOURCE DESTINATION.'
     build_copy "$2" "$3";;
  *) fail 'Invalid arguments.';;
esac
