"""Reject IPKs containing epoch-dated files before generating a release manifest."""
import io
import json
from pathlib import Path
import subprocess
import struct
import tarfile



def check_scanners(archive: tarfile.TarFile) -> None:
    expected = {"hid-scan-armv7": (1, 40), "hid-scan-aarch64": (2, 183)}
    scanners = [member for member in archive.getmembers()
                if "/bin/hid-scan-" in member.name]
    if sorted(Path(member.name).name for member in scanners) != sorted(expected):
        raise SystemExit("IPK must contain exactly the two target scanner helpers")
    for member in scanners:
        if not member.isfile():
            raise SystemExit(f"Non-regular scanner: {member.name}")
        data = archive.extractfile(member).read()
        cls, machine = expected[Path(member.name).name]
        if (len(data) < 64 or data[:6] != b"\x7fELF" + bytes([cls, 1])
                or struct.unpack_from("<H", data, 18)[0] != machine):
            raise SystemExit(f"Wrong scanner architecture: {member.name}")
        if cls == 1:
            phoff = struct.unpack_from("<I", data, 28)[0]
            phsize, phnum = struct.unpack_from("<HH", data, 42)
            entry_size = 32
        else:
            phoff = struct.unpack_from("<Q", data, 32)[0]
            phsize, phnum = struct.unpack_from("<HH", data, 54)
            entry_size = 56
        if phsize != entry_size or not phnum or phoff + phsize * phnum > len(data):
            raise SystemExit(f"Malformed scanner program headers: {member.name}")
        if any(struct.unpack_from("<I", data, phoff + i * phsize)[0] in (2, 3)
               for i in range(phnum)):
            raise SystemExit(f"Scanner is not static: {member.name}")
        print(f"Static target scanner verified: {member.name}")


def check_ipk(package: Path) -> None:
    members = subprocess.check_output(["ar", "t", str(package)], text=True).splitlines()
    for prefix in ("control.tar", "data.tar"):
        matches = [name for name in members if name == prefix or name.startswith(prefix + ".")]
        if len(matches) != 1:
            raise SystemExit(f"Expected one {prefix} archive in {package}")
        payload = subprocess.check_output(["ar", "p", str(package), matches[0]])
        with tarfile.open(fileobj=io.BytesIO(payload), mode="r:*") as archive:
            files = [member for member in archive.getmembers() if member.isfile()]
            if not files:
                raise SystemExit(f"No files in {matches[0]}")
            for member in files:
                if member.mtime < 86400:
                    raise SystemExit(f"Invalid epoch timestamp in {matches[0]}: {member.name}")
            if prefix == "data.tar":
                check_scanners(archive)
    print(f"IPK timestamps verified: {package}")


if __name__ == "__main__":
    app = json.loads(Path("app/appinfo.json").read_text())
    check_ipk(Path(f"{app['id']}_{app['version']}_all.ipk"))
