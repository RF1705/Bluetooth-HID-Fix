"""Run packaged ARM host helpers against synthetic ELF32 data under QEMU."""
from pathlib import Path
import runpy
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
fixture = runpy.run_path(str(root / "tests/dynamic-test.py"))
elf = fixture["elf"]
variant = fixture["register_variant"]

with tempfile.TemporaryDirectory() as work:
    source = Path(work) / "fixture.so"
    for host, runner in (
        ("armv7", ["qemu-arm", "-cpu", "cortex-a7"]),
        ("aarch64", ["qemu-aarch64", "-cpu", "cortex-a53"]),
    ):
        binary = root / "app" / "bin" / f"hid-scan-{host}"
        fixed = bytearray(elf())
        fixed[0x18C] = 2
        for image, expected in (
            (elf(), "candidate 396"),
            (elf(positions=(0x280,), signature=variant()), "candidate 652"),
            (fixed, "fixed 396"),
            (elf(positions=(0x180, 0x280)), None),
            (elf(machine=183), None),
            (b"not an ELF", None),
        ):
            source.write_bytes(image)
            result = subprocess.run(
                [*runner, str(binary), str(source)], capture_output=True, text=True, timeout=20
            )
            if expected is None:
                assert result.returncode == 1, (host, result)
            else:
                assert result.returncode == 0 and result.stdout.strip() == expected, (host, result)
        print(f"{host}: six QEMU cases passed")
