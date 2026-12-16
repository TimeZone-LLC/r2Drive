"""Package the self-hosted companion and assemble a checked release set."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import tarfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
WEB = "r2Drive-web.zip"
WEB_FILES = [
    "LICENSE", "README.md", "docs/security.md", "docs/releases.md", "docs/verification.md", ".dockerignore",
    "server/compose.yaml", "server/Dockerfile",
    *(str(f.relative_to(ROOT).as_posix()) for f in sorted((ROOT / "server/pb_migrations").glob("*.js"))),
    *(f"apps/web/build/{name}" for name in
      ("index.html", "cloud.js", "main.js", "drive.css", "drive.png", "storage.svg")),
]
PACKAGES = {
    "r2Drive-macOS.zip": [
        "r2Drive.app/Contents/Info.plist", "r2Drive.app/Contents/MacOS/r2drive",
        "r2Drive.app/Contents/MacOS/rclone", "r2Drive.app/Contents/Resources/LICENSE",
        "r2Drive.app/Contents/Resources/rclone-notices.txt",
    ],
    "r2Drive-Windows.zip": [
        "r2drive.exe", "rclone.exe", "flutter_windows.dll", "data/app.so",
        "LICENSE", "rclone-notices.txt",
    ],
    WEB: WEB_FILES,
    "r2Drive-server-linux-amd64.tar.gz": [],
    "r2Drive-server-linux-arm64.tar.gz": [],
}


def version(tag=None):
    text = (ROOT / "apps/desktop/pubspec.yaml").read_text()
    match = re.search(r"^version:\s+(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)\+\d+$", text, re.M)
    if not match:
        raise ValueError("Expected version: X.Y.Z+build in the desktop pubspec")
    value = match[1]
    if tag is not None and tag != "v" + value:
        raise ValueError(f"Tag {tag!r} must match the desktop version v{value}")
    return value


def checksum(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return f"{digest.hexdigest()}  {path.name}\n"


def write_checksum(path):
    path.with_name(path.name + ".sha256").write_bytes(checksum(path).encode())


def package_web(out):
    out.mkdir(parents=True, exist_ok=True)
    path = out / WEB
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
        for name in WEB_FILES:
            archive.write(ROOT / name, name)
    write_checksum(path)


def verify(path):
    expected = checksum(path)
    sidecar = path.with_name(path.name + ".sha256")
    if sidecar.read_text(encoding="ascii") != expected:
        raise ValueError(f"Checksum mismatch: {path.name}")
    required = PACKAGES[path.name]
    if required:
        with zipfile.ZipFile(path) as archive:
            names = {item.filename.replace("\\", "/") for item in archive.infolist() if item.file_size}
            missing = set(required) - names
            if missing or archive.testzip():
                raise ValueError(f"Invalid archive: {path.name}, missing {sorted(missing)}")
    else:
        arch = path.name.split("-")[-1].split(".")[0]
        tag = f"r2drive-server:{version()}-{arch}"
        with tarfile.open(path, "r:gz") as image:
            manifest = json.load(image.extractfile("manifest.json"))
            if len(manifest) != 1 or tag not in manifest[0]["RepoTags"]:
                raise ValueError(f"Expected image {tag}")
            config = json.load(image.extractfile(manifest[0]["Config"]))
            if config["architecture"] != arch or config["os"] != "linux":
                raise ValueError(f"Unexpected image platform for {tag}")
            for layer in manifest[0]["Layers"]:
                image.getmember(layer)
    return expected


def assemble(source, out):
    # Only explicitly expected files get attached to a release.
    lines = [verify(source / name) for name in PACKAGES]
    out.mkdir(parents=True, exist_ok=True)
    if any(out.iterdir()):
        raise ValueError("Choose an empty release output directory")
    for name in PACKAGES:
        shutil.copyfile(source / name, out / name)
    (out / "SHA256SUMS").write_bytes("".join(lines).encode())


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["version", "web", "assemble"])
    parser.add_argument("--tag")
    parser.add_argument("--source", type=Path, default=ROOT / "artifacts")
    parser.add_argument("--out", type=Path, default=Path(os.getenv("R2DRIVE_OUTPUT_DIR", ROOT / "dist")))
    args = parser.parse_args()
    if args.command == "version":
        print(version(args.tag))
    elif args.command == "web":
        package_web(args.out)
    else:
        assemble(args.source, args.out)
