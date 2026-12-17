# Verification guide

Use disposable data. The engine scripts start private test servers on random loopback ports. Set PATH to the pinned rclone executable directory. Run from the repository root.

```sh
(cd apps/desktop && flutter pub get && dart analyze)
(cd apps/desktop && dart test/engine_smoke.dart && dart test/sftp_smoke.dart && dart test/recovery_smoke.dart && dart test/relaunch_smoke.dart)
R2DRIVE_TEST_ENGINE=1 tooling/macos.sh test
(cd apps/desktop && R2DRIVE_MOUNT_TEST=1 dart test/linked_smoke.dart)
(cd apps/desktop && export R2DRIVE_MOUNT_TEST=1 && R2DRIVE_MULTIPART_TEST=1 dart test/engine_smoke.dart && dart test/sftp_smoke.dart && dart test/relaunch_smoke.dart)
apps/web/build.sh
(cd apps/web && dart analyze)
```

The recovery test interrupts its own disposable loopback service before write-back and verifies the original bytes after restarting against the same cache. The relaunch test kills a disposable frontend and verifies reconnection to the original engine. With mount testing enabled it checks recovery of a pending write and reconciliation of external ejection. The widget suite includes 100,000 synthetic rows. It checks virtualization and filtering, without asserting network or frame timing.

The optional Mac tests create real volumes under temporary directories. They verify read/write access over SFTP and S3 emulation. The S3 test copies a tree including an empty folder and a Unicode name, moves it, renames and downloads files, and verifies writes in both directions between the app and the mounted volume. It checks the pending-write ejection guard and backing store, ejects, remounts, compares content, attempts a write through a read-only mount and removes the fixture. If the OS refuses to eject it, preserve the directory until the volume has been detached. The optional large transfer uses 128 MiB plus 17 bytes and checks a nonzero preview range. The queue tests cover overlap, retry, encrypted history, engine reconnection and conflict handling.

The linked profile test uses a temporary alias and checks two complete connection cycles, including opt-in writes and returning to read-only. The drop widget tests simulate native events over list and grid folders, check modal and read-only protection and exercise internal copy and move. Also drag real files and directories in Finder and Explorer on disposable storage before release. The workspace tests use synthetic files and exercise the three styles in light and dark modes at 1120×740 and 880×580. They check that a disconnected drive stays offline after restart, that pending writes prevent disconnect, and that failed reconnections leave the profile available. To render 42 screenshots, set `FLUTTER_ROOT` to your Flutter SDK and `R2DRIVE_GALLERY` to an existing output directory, then run `tooling/macos.sh test test/workspace_test.dart`.

Run `tooling/macos.sh test test/adaptive_test.dart` for the resize sweep. It exercises 19 window sizes from 320 × 290 content pixels to 3440 × 1440 in each style. It changes size with lists, grids, previews, selections, mounts, disconnected drives and transfers visible. The same gallery variables capture selected sizes. The widget preview intentionally exercises a failed sample read. The native playback test checks real decoding.

Run `tooling/check-playback.sh --store` on macOS to test the Store sandbox with a temporary S3 server on loopback. This requires Xcode, Flutter, FFmpeg, Python 3 and rclone. It builds a separate test app with the Store entitlements, verifies an upload, download and reconnect, then checks native playback. The test uses temporary files inside the container. Separately verify uploads and downloads outside the container using the system file picker.

Run `tooling/check-playback.sh` on macOS with FFmpeg and rclone on PATH to open the native preview window against a temporary local alias. It generates a PNG, silent WAV and H.264 test video, verifies image decoding and the first video frame, pauses, seeks and resumes playback, then closes. The browser test below exercises PNG and WAV previews and adds a WebM playback test when FFmpeg is available.

On macOS, put PocketBase 0.40.6 on PATH. Install the following dependencies in a virtual environment.

```sh
python3 -m pip install -r tooling/web-test-requirements.txt
python3 -m playwright install chromium
TEST_DESKTOP_SYNC=1 python3 tooling/check_web.py
```

The test uses independent PocketBase data and S3 emulation. It checks all 25 palettes in light and dark modes at phone width, creates ordinary accounts, checks vault isolation, lists and uploads through browser CORS and checks that a duplicate upload leaves existing bytes untouched. It pulls and merges on desktop and reads the resulting profile in Chromium. Omit TEST_DESKTOP_SYNC for the browser-only run.

The browser sweep checks 21 portrait, landscape and desktop sizes up to 3440 × 1440 for overflow, touch target sizes and modal bounds. It also checks filtering, file actions and the compact upload toggle. Set `R2DRIVE_WEB_GALLERY` to a screenshot directory. To run the same checks in mobile WebKit, install it with `python3 -m playwright install webkit` and set `R2DRIVE_WEBKIT=1`. These tests emulate viewports. Check hardware keyboards, virtual keyboards, display zoom, safe areas and system media policies on real devices before release.

After updating Arcane Jaspr, regenerate the shared colors with `(cd apps/web && dart tool/palettes.dart) && dart format packages/core/lib/palettes.dart`. CI checks that the committed colors match.

## Before public release

| Area | Checks still required |
| --- | --- |
| Windows | Native build and tests, WinFsp installation, drive letter conflict, Explorer edit and safe eject, login startup, Windows secure storage |
| macOS | Additional OS versions, Intel hardware, separately installed macFUSE with FSKit and kernel backends, login |
| Providers | Separate test accounts on R2 and AWS, expiring session tokens, prefix restrictions, permission revocation, signed URL expiry, SFTP key variants |
| Durability | Kill client and engine separately during writes, test offline recovery, insufficient disk space, failed uploads, pending write protection, duplicate processes and orphan mount handling |
| Scale | 50 GB multipart transfer, 100,000 entries, memory profile, throughput against standalone rclone, repeated folder switching |
| Compatibility | Case and Unicode collisions, disallowed local names, folder marker semantics, streaming codecs, PDF rendering and large-image memory use |
| Distribution | Native dependency audit, code signing, notarization, updates, third-party notices and reproducible release provenance |

The browser paginates object listings. The current desktop implementation virtualizes file rows but materializes each requested folder before sorting. Search can recursively enumerate a large tree. Avoid unbounded scans of large buckets.

Connection scopes are enforced at the provider. The local read-only flag, signed URLs and portable connection files have different security properties. Review [security and recovery](security.md) before testing them.
