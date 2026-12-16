"""Offline checks. All test inputs are synthetic and stay in temporary directories."""
import hashlib
import io
import json
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import bundle
import release


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def test_tag_matches_pubspec(self):
        value = release.version()
        self.assertEqual(value, release.version("v" + value))
        with self.assertRaises(ValueError):
            release.version("v" + value + ".99")

    def test_cache_rechecks_downloads(self):
        data = b"fixture"
        key = "windows-amd64"
        with patch.dict(bundle.CHECKSUMS, {key: hashlib.sha256(data).hexdigest()}):
            with patch.object(bundle.subprocess, "run") as curl:
                def download(command, check):
                    Path(command[command.index("-o") + 1]).write_bytes(data)
                curl.side_effect = download
                path = bundle.fetch(key, self.root)
                self.assertEqual(path, bundle.fetch(key, self.root))
                curl.assert_called_once()
                path.write_bytes(b"bad cache")
                bundle.fetch(key, self.root)
                self.assertEqual(curl.call_count, 2)
                self.assertEqual(path.read_bytes(), data)
                path.unlink()
                curl.side_effect = lambda command, check: Path(command[command.index("-o") + 1]).touch()
                with self.assertRaises(ValueError):
                    bundle.fetch(key, self.root)
                self.assertFalse(path.exists())

    def fixtures(self):
        for name, files in release.PACKAGES.items():
            path = self.root / name
            if files:
                with zipfile.ZipFile(path, "w") as archive:
                    for entry in files:
                        archive.writestr(entry, "fixture")
            else:
                arch = name.split("-")[-1].split(".")[0]
                tag = f"r2drive-server:{release.version()}-{arch}"
                with tarfile.open(path, "w:gz") as archive:
                    for member, item in {
                        "manifest.json": [{"RepoTags": [tag], "Config": "config", "Layers": ["data"]}],
                        "config": {"architecture": arch, "os": "linux"},
                        "data": {},
                    }.items():
                        payload = json.dumps(item).encode()
                        info = tarfile.TarInfo(member)
                        info.size = len(payload)
                        archive.addfile(info, io.BytesIO(payload))
            release.write_checksum(path)

    def test_complete_set_only(self):
        self.fixtures()
        (self.root / "unexpected.zip").touch()
        out = self.root / "release"
        release.assemble(self.root, out)
        self.assertEqual({p.name for p in out.iterdir()}, {*release.PACKAGES, "SHA256SUMS"})
        self.assertEqual(len((out / "SHA256SUMS").read_text().splitlines()), 5)
        with self.assertRaises(ValueError):
            release.assemble(self.root, out)

    def test_reject_corrupt_missing_or_incomplete_package(self):
        self.fixtures()
        path = self.root / "r2Drive-Windows.zip"
        out = self.root / "release"
        path.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "Checksum"):
            release.assemble(self.root, out)
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr("r2drive.exe", "fixture")
        release.write_checksum(path)
        with self.assertRaisesRegex(ValueError, "missing"):
            release.assemble(self.root, out)
        path.unlink()
        with self.assertRaises(FileNotFoundError):
            release.assemble(self.root, out)
        self.assertFalse(out.exists())

    def test_reject_swapped_server_architectures(self):
        self.fixtures()
        path = self.root / "r2Drive-server-linux-amd64.tar.gz"
        path.write_bytes((self.root / "r2Drive-server-linux-arm64.tar.gz").read_bytes())
        release.write_checksum(path)
        with self.assertRaisesRegex(ValueError, "Expected image"):
            release.verify(path)
