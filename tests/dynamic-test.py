"""Synthetic ARM ELF fixtures; no proprietary firmware or root access required."""
import hashlib
import os
import shutil
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "app/patch.sh"
SIGNATURE = bytes.fromhex("38 69 00 f0 10 f8 01 23 12 e0 bb 68 03 22 da 80 bb 69 1b 79 ba 68 f9 69 18 46")


def register_variant(frame=6, scratch=4, tmp=1):
    def ldr(r, base, disp):
        return 0x6800 | (disp // 4 << 6) | (base << 3) | r

    return struct.pack(
        "<13H", ldr(0, frame, 16), 0xF000, 0xF810, 0x2301, 0xE012,
        ldr(scratch, frame, 8), 0x2003 | (tmp << 8),
        0x8000 | (3 << 6) | (scratch << 3) | tmp,
        ldr(scratch, frame, 24), 0x7800 | (4 << 6) | (scratch << 3) | scratch,
        ldr(2, frame, 8), ldr(1, frame, 28), 0x4600 | (scratch << 3),
    )


def elf(*, positions=(0x180,), signature=SIGNATURE, machine=40, flags=5):
    image = bytearray(0x1000)
    ident = b"\x7fELF\x01\x01\x01" + bytes(9)
    image[:52] = struct.pack("<16sHHIIIIIHHHHHH", ident, 3, machine, 1, 0, 52, 0, 0, 52, 32, 1, 0, 0, 0)
    image[52:84] = struct.pack("<IIIIIIII", 1, 0x100, 0x100, 0, 0x800, 0x800, flags, 0x1000)
    for position in positions:
        image[position:position + len(signature)] = signature
    return bytes(image)


def run(*args):
    return subprocess.run(["sh", str(SCRIPT), *map(str, args)], capture_output=True, text=True)


class DynamicPatchTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.source = Path(self.temp.name) / "original.so"
        self.dest = Path(self.temp.name) / "patched.so"

    def tearDown(self):
        self.temp.cleanup()

    def patch(self, image, position):
        self.source.write_bytes(image)
        result = run("--scan", self.source)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), f"candidate {position}")
        result = run("--build", self.source, self.dest)
        self.assertEqual(result.returncode, 0, result.stderr)
        expected = bytearray(image)
        expected[position] = 2
        self.assertEqual(self.dest.read_bytes(), expected)
        self.assertEqual(self.source.read_bytes(), image)
        self.assertEqual(run("--scan", self.dest).stdout.strip(), f"fixed {position}")
        self.assertNotEqual(run("--build", self.dest, self.dest.with_suffix(".again")).returncode, 0)

    def rejected(self, image):
        self.source.write_bytes(image)
        digest = hashlib.sha256(image).hexdigest()
        self.assertNotEqual(run("--scan", self.source).returncode, 0)
        self.assertNotEqual(run("--build", self.source, self.dest).returncode, 0)
        self.assertFalse(self.dest.exists())
        self.assertEqual(hashlib.sha256(self.source.read_bytes()).hexdigest(), digest)

    def test_patch(self):
        self.patch(elf(), 0x18C)

    def test_relocated_call_and_instruction_offset(self):
        relocated = SIGNATURE[:2] + bytes.fromhex("00 f0 20 f8") + SIGNATURE[6:]
        self.patch(elf(positions=(0x280,), signature=relocated), 0x28C)

    def test_backward_bl(self):
        relocated = SIGNATURE[:2] + bytes.fromhex("ff f7 f0 ff") + SIGNATURE[6:]
        self.patch(elf(signature=relocated), 0x18C)

    def test_alternate_registers(self):
        self.patch(elf(signature=register_variant()), 0x18C)

    def test_inconsistent_register_flow(self):
        wrong = bytearray(register_variant())
        wrong[14] ^= 1  # STRH no longer uses the MOV temporary.
        self.rejected(elf(signature=wrong))

    def test_clobbered_frame_register(self):
        self.rejected(elf(signature=register_variant(frame=6, scratch=6)))

    def test_wrong_report_field_offset(self):
        wrong = bytearray(SIGNATURE)
        wrong[14] ^= 0x40
        self.rejected(elf(signature=wrong))

    def test_branch_does_not_skip_hid_path(self):
        wrong = SIGNATURE[:8] + bytes.fromhex("02 e0") + SIGNATURE[10:]
        self.rejected(elf(signature=wrong))

    def test_ambiguous_variant(self):
        image = bytearray(elf())
        image[0x280:0x280 + len(SIGNATURE)] = register_variant()
        self.rejected(image)

    def test_ambiguous(self):
        self.rejected(elf(positions=(0x180, 0x280)))

    def test_mixed_fixed_and_unfixed(self):
        image = bytearray(elf(positions=(0x180, 0x280)))
        image[0x28C] = 2
        self.rejected(image)

    def test_only_data(self):
        self.rejected(elf(positions=(0x980,)))

    def test_not_executable(self):
        self.rejected(elf(flags=4))

    def test_wrong_machine(self):
        self.rejected(elf(machine=183))

    def test_wrong_bl(self):
        self.rejected(elf(signature=SIGNATURE[:2] + b"\x00\x00\x00\x00" + SIGNATURE[6:]))

    def test_branch_outside_executable_data(self):
        self.rejected(elf(signature=SIGNATURE[:2] + bytes.fromhex("36 f0 86 fc") + SIGNATURE[6:]))

    def test_truncated_elf(self):
        self.rejected(elf()[:100])

    def test_unaligned_sequence(self):
        self.rejected(elf(positions=(0x181,)))

    def test_no_match(self):
        self.rejected(elf(positions=()))

    def test_no_overwrite(self):
        self.source.write_bytes(elf())
        self.dest.write_bytes(b"existing")
        self.assertNotEqual(run("--build", self.source, self.dest).returncode, 0)
        self.assertEqual(self.dest.read_bytes(), b"existing")

    def test_cache_prepare_and_stale_boot(self):
        # Exercise only private fixtures. Replace every system path and the
        # root check in the test copy; forbid real mount/service commands.
        base = Path(self.temp.name)
        app = base / "app"
        app.mkdir()
        (app / "appinfo.json").write_text("{}")
        cache = base / "cache"
        hook = base / "hooks" / "85-bluetooth-hid-fix"
        log = base / "boot.log"
        text = SCRIPT.read_text()
        substitutions = {
            "/media/developer/apps/usr/palm/applications/com.github.rf1705.bluetoothhidfix": str(app),
            "/var/lib/webosbrew/init.d/85-bluetooth-hid-fix": str(hook),
            "/var/lib/webosbrew/init.d": str(hook.parent),
            "/var/lib/webosbrew/bluetooth-hid-fix.log": str(log),
            "/var/lib/webosbrew/bluetooth-hid-fix": str(cache),
            "/usr/lib/libbluetooth.default.so": str(self.source),
            '[ "$(id -u)" = 0 ]': 'true',
            "'0 700'": f"'{os.getuid()} 700'",
        }
        for old, new in substitutions.items():
            text = text.replace(old, new)
        script = app / "patch.sh"
        script.write_text(text)
        shutil.copytree(SCRIPT.parent / "bin", app / "bin")
        mockbin = base / "bin"
        mockbin.mkdir()
        for name in ("mount", "umount", "systemctl"):
            mock = mockbin / name
            mock.write_text("#!/bin/sh\nprintf 'Unexpected system call\\n' >&2\nexit 99\n")
            mock.chmod(0o755)
        env = dict(os.environ, PATH=f"{mockbin}:{os.environ['PATH']}")
        def invoke(target, *args):
            return subprocess.run(["sh", str(target), *args], env=env, capture_output=True, text=True)
        self.source.write_bytes(elf())
        self.assertIn("state=candidate", invoke(script, "--status").stdout)
        enabled = invoke(script, "--enable")
        self.assertEqual(enabled.returncode, 0, enabled.stderr)
        self.assertTrue(hook.exists())
        self.assertIn("prepared=yes", invoke(script, "--status").stdout)
        old_meta = (cache / "meta").read_text()
        self.assertTrue(old_meta.startswith("capstone-v1 "))
        cached_inode = (cache / "patched.so").stat().st_ino
        self.assertEqual(invoke(script, "--enable").returncode, 0)
        self.assertEqual((cache / "patched.so").stat().st_ino, cached_inode)
        self.source.write_bytes(elf(positions=(0x280,)))
        self.assertIn("prepared=no", invoke(script, "--status").stdout)
        self.assertNotEqual(invoke(hook).returncode, 0)
        self.assertIn("Firmware changed", log.read_text())
        self.assertNotIn("Unexpected system call", log.read_text())
        self.assertEqual(invoke(script, "--enable").returncode, 0)
        self.assertNotEqual((cache / "meta").read_text(), old_meta)
        (cache / "patched.so").write_bytes(b"tampered")
        self.assertNotEqual(invoke(hook).returncode, 0)
        self.assertIn("No valid prepared patch", log.read_text())
        self.assertNotIn("Unexpected system call", log.read_text())
        self.assertEqual(invoke(script, "--disable").returncode, 0)
        self.assertFalse(cache.exists())
        self.assertFalse(hook.exists())


if __name__ == "__main__":
    unittest.main()
