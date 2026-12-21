"""Reject IPKs containing epoch-dated files before generating a release manifest."""
import io
import json
from pathlib import Path
import subprocess
import tarfile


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
    print(f"IPK timestamps verified: {package}")


if __name__ == "__main__":
    app = json.loads(Path("app/appinfo.json").read_text())
    check_ipk(Path(f"{app['id']}_{app['version']}_all.ipk"))
