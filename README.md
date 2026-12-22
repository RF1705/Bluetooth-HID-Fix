# Bluetooth HID Fix for webOS

[![CI](https://github.com/RF1705/Bluetooth-HID-Fix/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/RF1705/Bluetooth-HID-Fix/actions/workflows/build.yml)
[![Latest release](https://img.shields.io/github/v/release/RF1705/Bluetooth-HID-Fix?label=latest%20release)](https://github.com/RF1705/Bluetooth-HID-Fix/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/RF1705/Bluetooth-HID-Fix/total?label=downloads)](https://github.com/RF1705/Bluetooth-HID-Fix/releases)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-FFDD00?logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/rf1705)

Independent experimental homebrew utility for **rooted LG webOS TVs** with affected MediaTek Bluedroid firmware. It fixes HID output report headers (0xA3 -> 0xA2), originally discovered while implementing Nintendo Switch Online SNES controller support in SonicWebMania.

App ID: `com.github.rf1705.bluetoothhidfix`. Version: 0.1.1.

## Install / test

**Migration from 0.1.0:** The application ID changed to comply with the Homebrew repository naming policy. Disable the old app's boot hook, fully reboot, and uninstall the old app before installing 0.1.1. The new ID is a separate app, not an in-place update.

Download the IPK from the [Actions build](https://github.com/RF1705/Bluetooth-HID-Fix/actions) or install a published release via the Homebrew Channel. After a release is published, add this custom repository URL to the Homebrew Channel:

https://github.com/RF1705/Bluetooth-HID-Fix/releases/latest/download/repo.json

Rooted Homebrew Channel is required. The app uses its existing local exec API for fixed commands only, so no additional privileged Luna service or modification of the channel is required. Access to that API from a standalone app must be confirmed on-device.

1. Open the app and check firmware compatibility.
2. Enable on boot and perform a full reboot (not standby).
3. Reopen the app, check the patched state and last boot log.
4. Test gamepad player LEDs and the Magic Remote.
5. Disable and reboot to restore the stock library. Disable before uninstalling.

## Safety

Opt-in only. The statically linked Capstone 5.0.8 helper decodes little-endian ARM ELF32 executable load segments and validates the previously hardware-tested Thumb instruction idiom, including operand types, register data flow, memory offsets and branch targets. It permits selected register allocation changes and relocated calls while requiring exactly one recognized sequence, including already-corrected matches. Other instruction layouts, ambiguous matches and AArch64 input libraries are rejected. The helper is included for both ARMv7 and AArch64 Linux hosts, using static musl binaries; it does not rely on the TV’s libc or an installed Python runtime. The known library retains its expected patched SHA-256 check; new matches are experimental, not proof of hardware compatibility.

If you tested an earlier unreleased build with the shell scanner, disable it and fully reboot before testing this build. Old cache metadata is not accepted by the new scanner.

Enabling prepares and hashes a patched copy once for the exact current library, in a root-owned private cache. At boot the hook verifies the input and cached output hashes, and refuses to apply a stale cache after an OTA update. Open the app and explicitly enable again to prepare a new firmware candidate. Disabling removes the cache and startup hook; a full reboot restores the original library. The firmware is never written; a private temporary copy is bind-mounted. Existing foreign mounts and inactive Bluetooth services are skipped. The Bluetooth service is restarted; on failure the script attempts to unmount and restart the original service. Bluetooth devices may disconnect temporarily.

A root-owned copy is installed as a standard Homebrew startup hook at `/var/lib/webosbrew/init.d/85-bluetooth-hid-fix`. Homebrew failsafe skips this hook. If the application has been uninstalled, the hook skips execution. To recover over SSH, remove that hook and reboot. The private cache is at `/var/lib/webosbrew/bluetooth-hid-fix` (it can be removed after disabling). The log is at `/var/lib/webosbrew/bluetooth-hid-fix.log`.

The tested one-byte patch was previously verified on hardware for SNES controller LEDs; this standalone integration, boot sequence, package installation and dynamic matches on other firmware are not yet verified. No LG binaries are included.

Inspect a local library without changing it: `sh app/patch.sh --scan /path/to/libbluetooth.default.so`. `--build SOURCE DESTINATION` creates a separate candidate copy; it does not install or activate it.

## Build

Build the bundled native helpers first. Checkout [Capstone 5.0.8](https://github.com/capstone-engine/capstone/tree/13f1decbc9181770e9211edb188c14f0699a41b6) at commit `13f1decbc9181770e9211edb188c14f0699a41b6` into `.deps/capstone`. Install GCC, make, binutils, QEMU user-mode and `python3 -m pip install ziglang==0.15.2`, then run:

```sh
sh tools/build-scanner.sh .deps/capstone host
sh tools/build-scanner.sh .deps/capstone armv7
sh tools/build-scanner.sh .deps/capstone aarch64
sh tests/patch-test.sh
python3 tests/dynamic-test.py
python3 tests/cross-test.py
rm app/bin/hid-scan-x86_64
```

Bundled Capstone, musl and Zig license notices are copied into `app/licenses`. The host build is for testing only; the IPK contains the ARMv7 and AArch64 helpers.

Run `cp assets/icon160.png icon160.png`, install `@webos-tools/cli@3.2.6`, then `ares-package app`, `python3 tools/check-ipk.py`, and `python3 tools/manifest.py`. CI builds and tests on main; matching version tags create a draft GitHub release containing the IPK, manifest, icon and repository index. Publish the draft only after hardware testing.

## Support development

If this project is useful to you, you can support its development on [Buy Me a Coffee](https://buymeacoffee.com/rf1705). Thank you!
