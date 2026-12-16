"""Bundle verified rclone releases. Never trust a restored CI cache blindly."""
import hashlib
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile
import zipfile

VERSION = "v1.76.0"
CHECKSUMS = {
    "osx-arm64": "e72dc90b70f4947a7b72b61bde4a4fbba5777b2874fb448951ffdde67ebd0ab7",
    "osx-amd64": "4f5835733d52b818340f97b1fc0348a70461534d123363a183ca2b660219595a",
    "windows-amd64": "8b4fd2737ade4e70c057ef4a49deb7cffe94b0fb9d7587c189d149823f21a1dc",
}


def verified(path, expected):
    if not path.is_file():
        return False
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest() == expected


def fetch(build, cache):
    expected = CHECKSUMS[build]
    name = f"rclone-{VERSION}-{build}.zip"
    cache.mkdir(exist_ok=True, parents=True)
    archive = cache / name
    if verified(archive, expected):
        print(f"Verified cached {name}")
        return archive
    with tempfile.TemporaryDirectory(dir=cache) as temp:
        download = Path(temp) / name
        subprocess.run([
            "curl", "-fsSL", "--retry", "3", "--max-time", "180",
            "-o", str(download), f"https://downloads.rclone.org/{VERSION}/{name}",
        ], check=True)
        if not verified(download, expected):
            raise ValueError(f"Checksum mismatch for {name}")
        download.replace(archive)
    return archive


def install(target, system, cache):
    builds = {"Darwin": ["osx-arm64", "osx-amd64"], "Windows": ["windows-amd64"]}[system]
    mac = system == "Darwin"
    binary = "rclone" if mac else "rclone.exe"
    target.mkdir(exist_ok=True, parents=True)
    resources = target.parent / "Resources" if mac else target
    resources.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory() as temp:
        slices = []
        for build in builds:
            archive = fetch(build, cache)
            part = Path(temp) / build
            with zipfile.ZipFile(archive) as z:
                part.write_bytes(z.read(f"{archive.stem}/{binary}"))
                if not slices:
                    (resources / "rclone-notices.txt").write_bytes(z.read(f"{archive.stem}/README.txt"))
            slices.append(part)
        output = target / binary
        if mac:
            subprocess.run(["lipo", "-create", *slices, "-output", output], check=True)
            output.chmod(0o755)
        else:
            output.write_bytes(slices[0].read_bytes())


if __name__ == "__main__":
    cache = Path(os.environ.get("R2DRIVE_CACHE", Path.home() / ".cache" / "r2drive"))
    install(Path(sys.argv[1]), platform.system(), cache / "rclone")
