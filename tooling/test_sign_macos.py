"""Offline safeguards for the local Apple Development export."""
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import sign_macos


class SigningTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.app = Path(temp.name) / "r2Drive.app"
        (self.app / "Contents").mkdir(parents=True)
        self.info = self.app / "Contents/Info.plist"
        self.metadata = {
            "CFBundleIdentifier": sign_macos.BUNDLE_ID,
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "100",
        }
        self.info.write_bytes(plistlib.dumps(self.metadata))
        self.team = "TESTTEAM01"

    @patch("sign_macos.subprocess.run")
    def test_refuse_wrong_team_format_or_store_app_before_signing(self, run):
        with self.assertRaises(ValueError):
            sign_macos.export(self.app, "bad-team")
        self.info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "art.arcane.r2drive"}))
        with self.assertRaises(ValueError):
            sign_macos.export(self.app, self.team)
        run.assert_not_called()

    @patch("sign_macos.subprocess.run")
    def test_export_stays_local_and_signing_failure_produces_no_output(self, run):
        def command(args, **kwargs):
            if args[0] != "xcodebuild":
                return
            options = plistlib.loads(args[args.index("-exportOptionsPlist") + 1].read_bytes())
            self.assertEqual(options["teamID"], self.team)
            self.assertEqual(options["method"], "debugging")
            self.assertEqual(options["destination"], "export")
            self.assertTrue(kwargs["check"])
            raise subprocess.CalledProcessError(1, args)

        run.side_effect = command
        with self.assertRaises(subprocess.CalledProcessError):
            sign_macos.export(self.app, self.team)
        self.assertEqual(list(self.app.parent.iterdir()), [self.app])

    @patch("sign_macos.subprocess.run")
    @patch("sign_macos.subprocess.check_output")
    def test_reject_build_specific_identity_or_debug_entitlements(self, output, run):
        output.side_effect = [b"", b"", b'designated => cdhash H"01234"']
        with self.assertRaisesRegex(ValueError, "build-specific"):
            sign_macos.verify(self.app, self.team, self.metadata)
        output.side_effect = [plistlib.dumps({"com.apple.security.get-task-allow": True})]
        with self.assertRaisesRegex(ValueError, "entitlements"):
            sign_macos.verify(self.app, self.team, self.metadata)
