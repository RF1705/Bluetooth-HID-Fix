#!/bin/sh
# Correct HID DATA report type 3 (feature) to 2 (output).
set -eu

original_sha=bacb10519e5b3792a5c373aad24f3014ae692d2d016377ef4e129a982f2b6601
patched_sha=2009ec6056b79f8583c503a5012de25107991a3cb6966d86c81bf07ffab9c940
APP=/media/developer/apps/usr/palm/applications/com.github.rf1705.bluetoothhidfix
HOOK=/var/lib/webosbrew/init.d/85-bluetooth-hid-fix
CACHE=/var/lib/webosbrew/bluetooth-hid-fix
LIB=/usr/lib/libbluetooth.default.so
LOG=/var/lib/webosbrew/bluetooth-hid-fix.log

sha() { sha256sum "$1" | awk '{print $1}'; }
fail() { printf '%s\n' "$*" >&2; exit 1; }
valid_hash() { [ "${#1}" = 64 ] && case "$1" in *[!0-9a-f]*) false;; *) true;; esac; }

# Native Capstone scanner only runs during diagnosis/preparation, never at boot.
# Select the executable for the TV userland (32-bit ARM or AArch64).
scan() (
    case "$(uname -m)" in
        armv7l|armv8l) arch=armv7;;
        aarch64|arm64) arch=aarch64;;
        x86_64) arch=x86_64;; # host tests only
        *) echo 'Unsupported scanner host architecture.' >&2; exit 2;;
    esac
    scanner="$(dirname "$0")/bin/hid-scan-$arch"
    [ -f "$scanner" ] || { echo 'Capstone scanner missing.' >&2; exit 2; }
    # Some packagers strip executable permissions. Run a private copy if needed.
    if [ ! -x "$scanner" ]; then
        work=$(mktemp -d)
        trap 'rm -rf "$work"' EXIT
        cp "$scanner" "$work/hid-scan"
        chmod 700 "$work/hid-scan"
        scanner="$work/hid-scan"
    fi
    "$scanner" "$1"
)

build_copy() (
    source=$1
    destination=$2
    [ -f "$source" ] || fail 'Source library not found.'
    [ ! -e "$destination" ] && [ ! -L "$destination" ] || fail 'Destination exists; refusing to overwrite it.'
    actual=$(sha "$source")
    work=$(mktemp "$destination.XXXXXX")
    trap 'rm -f "$work"' EXIT
    trap 'exit 1' HUP INT TERM
    cp "$source" "$work"
    [ "$(sha "$work")" = "$actual" ] || fail 'Source changed during copy.'
    result=$(scan "$work") || exit 1
    set -- $result
    [ "$1" = candidate ] || fail 'Library already contains the corrected instruction.'
    [ "$#" = 2 ] || fail 'Invalid scanner response.'
    position=$2
    case "$position" in ''|*[!0-9]*) fail 'Invalid scanner offset.';; esac
    printf '\002' | dd of="$work" bs=1 seek="$position" count=1 conv=notrunc 2>/dev/null
    [ "$(scan "$work")" = "fixed $position" ] || fail 'Patched instruction verification failed.'
    [ "$(sha "$source")" = "$actual" ] || fail 'Source changed during scan.'
    if [ "$actual" = "$original_sha" ]; then
        [ "$(sha "$work")" = "$patched_sha" ] || fail 'Known patched hash mismatch.'
    fi
    chmod 600 "$work"
    ln "$work" "$destination" || fail 'Unable to publish output safely.'
    printf 'Created candidate patched copy: %s\n' "$destination"
)

root_required() { [ "$(id -u)" = 0 ] || fail 'Rooted Homebrew Channel required.'; }
# The cache is never sourced as shell code. A malformed or mismatched cache fails closed.
cache_info() {
    [ ! -L "$CACHE" ] && [ -d "$CACHE" ] && [ "$(stat -c '%u %a' "$CACHE")" = '0 700' ] || return 1
    [ ! -L "$CACHE/meta" ] && [ ! -L "$CACHE/patched.so" ] &&
      [ -f "$CACHE/meta" ] && [ -f "$CACHE/patched.so" ] || return 1
    read -r cache_version cached_original cached_patched extra < "$CACHE/meta" || return 1
    [ "$cache_version" = capstone-v1 ] && [ -z "$extra" ] && valid_hash "$cached_original" && valid_hash "$cached_patched" || return 1
    [ "$(sha "$CACHE/patched.so")" = "$cached_patched" ] || return 1
}

foreign_mount() {
    awk -v path="$LIB" '$5 == path { found=1 } END { exit !found }' /proc/self/mountinfo
}
apply_fix() (
    root_required
    actual=$(sha "$LIB")
    cache_info || fail 'No valid prepared patch; open the app to enable the fix.'
    if [ "$actual" = "$cached_patched" ]; then
        echo 'Prepared patch is already visible.'
        exit 0
    fi
    [ "$actual" = "$cached_original" ] || fail 'Firmware changed; open the app to prepare a new patch.'
    foreign_mount && fail 'Library already bind-mounted; skipped.'
    unit=webos-bluetooth-service.service
    systemctl is-active --quiet "$unit" || fail 'Bluetooth service is not active; skipped.'
    workdir=$(mktemp -d /tmp/bluetooth-hid-fix.XXXXXX)
    copy="$workdir/libbluetooth.default.so"
    if ! cp "$CACHE/patched.so" "$copy" || ! chmod 644 "$copy" ||
       [ "$(sha "$copy")" != "$cached_patched" ] || [ "$(sha "$LIB")" != "$actual" ] ||
       ! mount --bind "$copy" "$LIB"; then
        rm -rf "$workdir"
        fail 'Bind mount failed or source/cache changed.'
    fi
    # Keep the private backing file for the lifetime of the mount.
    if [ "$(sha "$LIB")" = "$cached_patched" ] &&
        systemctl restart "$unit" && sleep 2 && systemctl is-active --quiet "$unit"; then
        echo 'Bluetooth HID fix applied for this boot.'
        exit 0
    fi
    echo 'Bluetooth restart/verification failed; rolling back.' >&2
    if umount "$LIB"; then
        rm -rf "$workdir"
        systemctl restart "$unit" || echo 'Original Bluetooth service restart failed; reboot required.' >&2
    else
        echo 'Unmount failed; disable the tweak and reboot.' >&2
    fi
    exit 1
)

status() {
    root_required
    actual=missing; state=unsupported; prepared=no; enabled=no
    [ ! -f "$HOOK" ] || enabled=yes
    if [ -f "$LIB" ]; then
      actual=$(sha "$LIB")
      if cache_info && [ "$actual" = "$cached_patched" ]; then
        state=patched; prepared=yes
      elif cache_info && [ "$actual" = "$cached_original" ]; then
        prepared=yes
        if [ "$actual" = "$original_sha" ]; then state=supported; else state=candidate; fi
      elif [ "$actual" = "$patched_sha" ]; then state=patched
      elif ! foreign_mount; then
        if result=$(scan "$LIB" 2>/dev/null); then
          case "$result" in
            candidate*) if [ "$actual" = "$original_sha" ]; then state=supported; else state=candidate; fi;;
            fixed*) state=stockfixed;;
          esac
        elif [ "$?" != 1 ]; then state=unavailable
        fi
      fi
    fi
    printf 'state=%s\nenabled=%s\nprepared=%s\nsha256=%s\n' "$state" "$enabled" "$prepared" "$actual"
    if [ -f "$LOG" ]; then printf 'Last boot: '; tail -n 8 "$LOG"; fi
}

enable() (
    root_required
    umask 077
    [ -f "$APP/appinfo.json" ] || fail 'App not installed.'
    foreign_mount && fail 'Library is already mounted; reboot before preparing a patch.'
    actual=$(sha "$LIB")
    [ ! -L "$CACHE" ] || fail 'Invalid cache directory.'
    mkdir -p "$CACHE"
    [ "$(stat -c '%u %a' "$CACHE")" = '0 700' ] || fail 'Unsafe cache directory.'
    work=$(mktemp -d "$CACHE/prepare.XXXXXX")
    hook=
    trap 'rm -rf "$work"; if [ -n "$hook" ]; then rm -f "$hook"; fi' EXIT
    if ! (cache_info && [ "$actual" = "$cached_original" ]); then
      build_copy "$LIB" "$work/patched.so" || exit 1
      [ "$(sha "$LIB")" = "$actual" ] || fail 'Source changed.'
      printf 'capstone-v1 %s %s\n' "$actual" "$(sha "$work/patched.so")" > "$work/meta"
      mv -f "$work/patched.so" "$CACHE/patched.so"
      mv -f "$work/meta" "$CACHE/meta"
    fi
    mkdir -p /var/lib/webosbrew/init.d
    # Root-owned script and cache; no user-writable application code at boot.
    hook=$(mktemp /var/lib/webosbrew/init.d/.bluetooth-hid-fix.XXXXXX)
    cat "$APP/patch.sh" > "$hook"
    chmod 700 "$hook"
    mv -f "$hook" "$HOOK"
    echo 'Patch prepared for this exact library; enabled for next full reboot.'
)

boot() {
    root_required
    [ -f "$APP/appinfo.json" ] || exit 0
    umask 077
    apply_fix > "$LOG" 2>&1 || exit 1
}
case "$#" in
  0) boot;;
  1)
    case "$1" in
      --status) status;;
      --enable) enable;;
      --disable) root_required; rm -f "$HOOK"; rm -rf "$CACHE"; echo 'Disabled for next full reboot.';;
      *) fail 'Unknown operation.';;
    esac;;
  2) [ "$1" = --scan ] || fail 'Expected --scan SOURCE.'; scan "$2";;
  3) [ "$1" = --build ] || fail 'Expected --build SOURCE DESTINATION.'
     build_copy "$2" "$3";;
  *) fail 'Invalid arguments.';;
esac
