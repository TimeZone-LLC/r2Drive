"""Link one active macOS R2Client bucket to the existing matching rclone profile.

Only account and bucket metadata are read. rclone itself handles authentication.
Run this locally before opening r2Drive. No provider writes are performed.
"""
from pathlib import Path
import json
import os
import re
import sqlite3
import subprocess
import sys

support = Path.home() / "Library/Application Support"
source = support / "com.example.r2desktop/db.sqlite"
target = support / "io.timezonellc.r2drive/pending-r2.json"
if sys.platform != "darwin" or not source.is_file():
    sys.exit("A local Mac installation of R2Client is required.")

db = sqlite3.connect(source.as_uri() + "?mode=ro", uri=True)
try:
    rows = db.execute("""
        SELECT a.account_identifier, b.name
        FROM accounts a JOIN buckets b ON b.account_id=a.id WHERE b.is_active=1
    """).fetchall()
finally:
    db.close()
if len(rows) != 1:
    sys.exit("Expected exactly one active bucket. Nothing was linked.")
host, bucket = rows[0]
if not (re.fullmatch("[0-9a-fA-F]{32}", host)
        and re.fullmatch("[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]", bucket)
        and ".." not in bucket):
    sys.exit("Unsupported bucket or account format.")

def run(*args, capture=False):
    result = subprocess.run(["rclone", *args, "--ask-password=false"],
                            stdout=subprocess.PIPE if capture else subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL, timeout=90, text=True,
                            env={"HOME": str(Path.home()), "PATH": os.environ["PATH"]})
    if result.returncode:
        sys.exit("Unable to confirm access using rclone. No profile was added.")
    return result.stdout

profiles = []
profile = None
for line in run("config", "redacted", capture=True).splitlines():
    if line.startswith("[") and line.endswith("]"):
        profile = line[1:-1]
    if line.rstrip("/") == f"endpoint = https://{host}.r2.cloudflarestorage.com":
        profiles.append(profile)
if len(profiles) != 1 or not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_. -]{0,127}", profiles[0]):
    sys.exit("Expected one rclone profile for this account.")
profile = profiles[0]
run("lsf", f"{profile}:{bucket}", "--max-depth=1", "--s3-no-check-bucket")
target.parent.mkdir(exist_ok=True, mode=0o700)
with os.fdopen(os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as out:
    json.dump(dict(host=host, bucket=bucket, profile=profile), out)
print("Verified root listing. Local read-only R2 link ready for r2Drive.")
