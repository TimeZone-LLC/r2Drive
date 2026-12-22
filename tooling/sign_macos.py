"""Export a local Apple Development build of the direct Mac app via Xcode."""
from datetime import datetime, timezone
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

BUNDLE_ID = "io.timezonellc.r2drive"


def metadata(app):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != BUNDLE_ID:
        raise ValueError("Expected the direct r2Drive application")
    return {key: info[key] for key in (
        "CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion"
    )}


def verify(app, team, expected):
    if metadata(app) != expected:
        raise ValueError("Xcode changed the app identity or version")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", app],
                   check=True)
    requirement = (f'anchor apple generic and certificate leaf[subject.OU] = "{team}" '
                   'and certificate 1[field.1.2.840.113635.100.6.2.1] exists')
    for binary in (app, app / "Contents/MacOS/rclone"):
        test = requirement
        if binary == app:
            test += f' and identifier "{BUNDLE_ID}"'
        subprocess.run(["codesign", "--verify", "--all-architectures", "-R=" + test, binary],
                       check=True)
        entitlements = subprocess.check_output(
            ["codesign", "-d", "--entitlements", "-", "--xml", binary])
        if entitlements and any(plistlib.loads(entitlements).values()):
            raise ValueError(f"Unexpected direct build entitlements on {binary.name}")
    identity = subprocess.check_output(["codesign", "-d", "-r-", app], stderr=subprocess.STDOUT)
    if b"designated =>" not in identity or b"cdhash " in identity:
        raise ValueError("The app still depends on a build-specific signing identity")


def export(app, team):
    if not re.fullmatch("[A-Z0-9]{10}", team):
        raise ValueError("Invalid Apple team ID")
    info = metadata(app)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    output = app.parent / "development"
    if output.exists():
        raise FileExistsError(output)
    # Keep Xcode's archive, distribution summary and signing logs out of the zip.
    with tempfile.TemporaryDirectory(dir=app.parent) as temp:
        work = Path(temp)
        archive = work / "r2Drive.xcarchive"
        products = archive / "Products/Applications"
        products.mkdir(parents=True)
        subprocess.run(["ditto", app, products / "r2Drive.app"], check=True)
        (archive / "Info.plist").write_bytes(plistlib.dumps({
            "ArchiveVersion": 2, "Name": "r2Drive", "SchemeName": "Runner",
            "CreationDate": datetime.now(timezone.utc).replace(tzinfo=None),
            "ApplicationProperties": {
                **info, "ApplicationPath": "Applications/r2Drive.app",
                "Architectures": ["arm64", "x86_64"], "SigningIdentity": "", "Team": "",
            },
        }))
        options = work / "Options.plist"
        options.write_bytes(plistlib.dumps({
            "teamID": team, "method": "debugging", "destination": "export",
            "signingStyle": "automatic", "manageAppVersionAndBuildNumber": False,
            "stripSwiftSymbols": False,
        }))
        env = os.environ.copy()
        env.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
        result = work / "result"
        subprocess.run([
            "xcodebuild", "-exportArchive", "-archivePath", archive, "-exportPath", result,
            "-exportOptionsPlist", options, "-allowProvisioningUpdates",
        ], check=True, env=env)
        signed = result / "r2Drive.app"
        verify(signed, team, info)
        output.mkdir()
        signed.rename(output / signed.name)


if __name__ == "__main__":
    export(Path(sys.argv[1]).resolve(), sys.argv[2])
