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

# Only ELF32 little-endian ARM shared objects, and only executable PT_LOAD data.
# The known Thumb idiom is matched exactly except for the relocation-sensitive BL.
# This intentionally does not guess equivalent instruction sequences.
scan() (
    file=$1
    [ -f "$file" ] || fail 'Library missing.'
    size=$(wc -c < "$file")
    header=$(od -An -v -tu1 -N 52 "$file" | awk -v size="$size" '
      { for(i=1;i<=NF;i++) b[n++]=$i }
      function u16(i) {return b[i]+256*b[i+1]}
      function u32(i) {return u16(i)+65536*u16(i+2)}
      END {
        if(n!=52 || b[0]!=127 || b[1]!=69 || b[2]!=76 || b[3]!=70 ||
           b[4]!=1 || b[5]!=1 || b[6]!=1 || u16(16)!=3 || u16(18)!=40 ||
           u32(20)!=1 || u16(40)!=52 || u16(42)!=32) exit 1
        off=u32(28); count=u16(44)
        if(off<52 || count<1 || count>128 || off+count*32>size) exit 1
        printf "%.0f %.0f\n",off,count*32
      }') || fail 'Unsupported ELF header.'
    set -- $header
    ranges=$(od -An -v -tu1 -j "$1" -N "$2" "$file" | awk -v size="$size" -v expected="$2" '
      {for(i=1;i<=NF;i++) b[n++]=$i}
      function u16(i){return b[i]+256*b[i+1]}
      function u32(i){return u16(i)+65536*u16(i+2)}
      END {
        if(n!=expected) exit 1
        for(i=0;i<n;i+=32) {
          if(u32(i)!=1) continue
          off=u32(i+4); va=u32(i+8); len=u32(i+16); mem=u32(i+20); flags=u32(i+24)
          if(off+len>size || len>mem || va+mem>4294967296) exit 1
          if(flags%2==1 && len>=26) {
            if(off%2!=va%2) exit 1
            printf "%.0f %.0f %.0f\n",off,len,va
          }
        }
      }') || fail 'Invalid executable segment.'
    [ -n "$ranges" ] || fail 'No executable segment.'
    # Match the exact observed 13-halfword sequence; validate BL encoding and
    # resolve both branch targets within executable file-backed bytes.
    matches=$(printf '%s\n' "$ranges" | while read -r off len va; do
      od -An -v -tu1 -j "$off" -N "$len" "$file" |
      awk -v off="$off" -v len="$len" -v va="$va" -v ranges="$ranges" '
        BEGIN {k=0}
        function execaddr(a,  i,n,r,s) {
          n=split(ranges,r,"\n")
          for(i=1;i<=n;i++) {split(r[i],s," "); if(a>=s[3] && a+2<=s[3]+s[2]) return 1}
          return 0
        }
        function h(i){return w[(k+i)%13]}
        function bit(x,n){return int(x/(2^n))%2}
        function candidate(  a,b,s,j1,j2,i1,i2,d,target,loc) {
          if(h(0)!=26936 || h(3)!=8961 || h(4)!=57362 || h(5)!=26811 ||
             (h(6)!=8707 && h(6)!=8706) || h(7)!=32986 || h(8)!=27067 ||
             h(9)!=31003 || h(10)!=26810 || h(11)!=27129 || h(12)!=17944) return
          a=h(1); b=h(2)
          if(int(a/2048)!=30 || bit(b,15)!=1 || bit(b,14)!=1 || bit(b,12)!=1) return
          s=bit(a,10); j1=bit(b,13); j2=bit(b,11)
          i1=(s==j1); i2=(s==j2)
          d=s*16777216+i1*8388608+i2*4194304+(a%1024)*4096+(b%2048)*2
          if(s) d-=33554432
          loc=va+pos-26
          target=loc+2+4+d
          if(!execaddr(target) || !execaddr(loc+8+4+36)) return
          printf "%s %.0f\n",(h(6)==8707?"candidate":"fixed"),off+pos-26+12
        }
        {for(i=1;i<=NF;i++) {
          b=$i; pos++
          if((va+pos-1)%2==0) low=b
          else if(pos>=2) {
            w[k]=low+256*b; k=(k+1)%13; words++
            if(words>=13 && w[k]==26936) candidate()
          }
        }}
        END {if(pos!=len) exit 1}
      ' || exit 1
    done) || fail 'Unable to scan executable segment.'
    # Reject multiple hits including a mixture of patched/unpatched matches.
    [ "$(printf '%s\n' "$matches" | awk 'NF {n++} END {print n+0}')" = 1 ] ||
      fail 'Expected exactly one recognizable HID instruction sequence.'
    printf '%s\n' "$matches"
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
    position=$2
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
    read -r cached_original cached_patched extra < "$CACHE/meta" || return 1
    [ -z "$extra" ] && valid_hash "$cached_original" && valid_hash "$cached_patched" || return 1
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
      printf '%s %s\n' "$actual" "$(sha "$work/patched.so")" > "$work/meta"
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
