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

Opt-in only. Exactly one tested library SHA-256 is accepted, the instruction signature must occur once, and the patched output hash must match. The firmware is never written; a private temporary copy is bind-mounted. Existing foreign mounts and inactive Bluetooth services are skipped. The Bluetooth service is restarted; on failure the script attempts to unmount and restart the original service. Bluetooth devices may disconnect temporarily.

A root-owned copy is installed as a standard Homebrew startup hook at `/var/lib/webosbrew/init.d/85-bluetooth-hid-fix`. Homebrew failsafe skips this hook. If the application has been uninstalled, the hook skips execution. To recover over SSH, remove that hook and reboot. The log is at `/var/lib/webosbrew/bluetooth-hid-fix.log`.

The tested one-byte patch was previously verified on hardware for SNES controller LEDs; this standalone integration, boot sequence, package installation and other devices are not yet verified. No LG binaries are included.

## Build

Run `cp assets/icon160.png icon160.png`, install `@webos-tools/cli@3.2.6`, then `ares-package app`, `python3 tools/check-ipk.py`, and `python3 tools/manifest.py`. CI builds and tests on main; matching version tags create a draft GitHub release containing the IPK, manifest, icon and repository index. Publish the draft only after hardware testing.

## Support development

If this project is useful to you, you can support its development on [Buy Me a Coffee](https://buymeacoffee.com/rf1705). Thank you!
