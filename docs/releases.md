# Building and reviewing r2Drive

## Pick a download

| File | Use | Current limits |
| --- | --- | --- |
| `r2Drive-macOS.zip` | Extract the universal Mac app. Finder mounts use WebDAV by default. | Apple Silicon and Intel slices are checked. Intel still needs a hardware test. Ad-hoc signing can trigger Gatekeeper or Keychain prompts. |
| `r2Drive-Windows.zip` | Extract the entire x64 folder before launching `r2drive.exe`. Install WinFsp to mount volumes. | Unsigned. Windows ARM64 and Explorer integration need separate validation. |
| `r2Drive-web.zip` | Compiled companion, Compose files, migrations, license and setup documentation | Use a supported desktop or mobile browser. SFTP and OS mounts stay on desktop. |
| `r2Drive-server-linux-amd64.tar.gz` | Offline Docker image for x64 Linux hosts | Use with the web kit. |
| `r2Drive-server-linux-arm64.tar.gz` | Offline Docker image for ARM64 Linux hosts and Apple Silicon Docker Desktop | Use with the web kit. |
| `SHA256SUMS` | SHA-256 digests of all five downloads | Detects damaged or mixed downloads. Verify publisher identity separately. |

**Release status** — developer preview. Native Flutter targets are macOS and Windows. Linux runs the web service. Phones and tablets use the web UI. Native Linux, iOS and Android clients have no runners in this repository.

### Verify a download

Keep the checksum file beside the download. On macOS, run `shasum -a 256 r2Drive-macOS.zip`. On Windows, run `Get-FileHash -Algorithm SHA256 .\r2Drive-Windows.zip`. Compare the result to the matching line in `SHA256SUMS`. With the entire set on Linux, run `sha256sum -c SHA256SUMS`.

### Local Mac signing

For a Mac you develop on, sign in to Xcode with an account that can use Apple Development signing for your team. In the repository root, replace `YOURTEAMID` with the ten-character team ID and run

```sh
printf '%s\n' YOURTEAMID > .r2drive-macos-team
tooling/package-macos.sh
```

This setting stays in your checkout and contains only a team ID. The environment variable `R2DRIVE_MAC_DEVELOPMENT_TEAM` overrides the file for a single build. With either setting, Xcode exports the direct release locally using automatic Apple Development signing. Xcode may contact Apple to provision signing assets. Packaging stops on signing failure. The Store archive and unconfigured CI builds are independent.

Quit r2Drive safely before replacing the application. On the first launch after changing signers, macOS may ask you to authorize r2Drive to read the existing vault key. Check that the prompt identifies r2Drive, then choose **Always Allow** if you trust the new build. Keep using the same Apple identity and bundle ID for subsequent builds. Do not delete the Keychain item or grant access to all apps. Losing the key can make the saved vault unreadable.

To check the installed app, run `codesign -d -r- /Applications/r2Drive.app`. An Apple Development build identifies the app by its bundle identifier and signing certificate. An ad hoc build lists hashes specific to that build. Local development packages are for testing. Public direct downloads still need Developer ID signing and notarization.

### Mac App Store preview

Run `sh tooling/package-mac-store.sh` on macOS to create an ad hoc sandbox preview at `dist/apple/preview/r2Drive.app`. The Store edition uses `art.arcane.r2drive`, a separate vault key and bundled rclone. It disables Finder mounts, automounts and adoption of an existing local profile. The regular Mac package keeps those features. The script checks the app and helper entitlements, both CPU architectures, version and signatures. The preview stays out of the direct release workflow.

Run `sh tooling/package-mac-store.sh --archive` for an Xcode archive under `dist/apple/archives`. The script creates a universal archive with dSYMs and an ad hoc signature. It neither contacts the developer portal for signing nor submits a build. The SDK probe wrapper applies only during this macOS archive and keeps missing optional iOS SDKs from failing the build.

For Store validation, sign in to Xcode with access to the app's developer team. Open the archive in Xcode Organizer, select **Validate App** and choose automatic signing. Xcode can use the team's cloud-managed distribution certificate if the account has that permission. Automatic signing may create a profile or managed certificate. With manual signing, use the correct distribution and installer identities with matching private keys. Validation sends data to Apple and is separate from uploading a build to App Store Connect for distribution.

To run the same validation from Terminal, use `sh tooling/validate-mac-store.sh "$archive" "$team_id"` with the archive path and the ten-character Apple developer team ID. This contacts Apple with automatic provisioning enabled. It selects Xcode's validation method and preserves the build number. Keep the output directory private and use a standard 022 umask during packaging so that regular users can verify the app signature after installation.

Before distribution, exercise Keychain storage, restart and recovery, user-selected uploads and downloads, SFTP and playback on a clean Mac with disposable data. Check that the app can read a file and save a download outside its container after selection in the system picker. Confirm only the app accesses the selected paths. The helper uses a temporary copy in the container. Review bundled licenses and encryption disclosures. Check the icon after the build has processed in App Store Connect. Keep the version on manual release until approval.

### Native Mac notices

Both Mac package scripts copy `apps/desktop/macos/Native-Notices.txt` to Resources. Open **Settings → Open-source licenses** and check the project and native library entries. The media binaries come from [libmpv-darwin-build v0.6.0](https://github.com/media-kit/libmpv-darwin-build/blob/v0.6.0/downloads.lock) through media_kit_libs_macos_video. For each native update, check the exact frameworks, sources, patches and license text against the packaged versions. Verify corresponding source availability and licensing terms before publication.

### Test without a storage account

In the packaged Store app, choose **Open sample drive** on the welcome screen or under **Add drive**. Five files ship in the signed app resources. They support browsing, filtering, previews, disconnecting, reconnecting and downloading. The sample is read-only and has no credentials. It never enters the saved connection list or sync. **Close sample drive** removes it from the sidebar for this session.

The Store packaging script copies the contents of `apps/desktop/samples` into the app. A plain Flutter build with a compile flag alone omits those resources. Keep the sample folder limited to unlinked, redistributable files. Review changes to these files before packaging.

### Recreate the Store artwork on macOS

Run the following from the project root after installing the desktop dependencies. The artwork scripts use Avenir Next and Georgia from macOS. The gallery uses local fixture connections, a generated illustration and the Store UI. No cloud accounts are needed.

```sh
python3 -m venv .dart_tool/art
.dart_tool/art/bin/python -m pip install Pillow==11.3.0 numpy==2.0.2
.dart_tool/art/bin/python tooling/brand.py
.dart_tool/art/bin/python tooling/store_art/landscape.py
mkdir -p dist/apple/raw
R2DRIVE_GALLERY="$PWD/dist/apple/raw" tooling/macos.sh test --no-pub --dart-define=R2DRIVE_MAC_STORE=true test/store_gallery.dart
.dart_tool/art/bin/python tooling/store_art/posters.py
```

The icon generator updates the Mac asset catalog, Windows icons, desktop assets and web icon. Review the six RGB screenshots at `dist/apple/screenshots` before uploading. The search, queue, sharing and theme images enlarge details from the captured windows. If a dialog moves, adjust the crop coordinates in `tooling/store_art/posters.py`.

### Self-host the web companion

Unzip the web kit and work from its root. The packaged assets are already compiled. Use Docker Compose v2 and either build on this host or load an image of the same version. Back up an existing data volume before upgrading. The default Compose project is `r2drive` and its named volume is `r2drive_vaults`. Use another project name for an isolated installation. Never point a test service at production data.

To build from the included files, run `docker compose -f server/compose.yaml up -d --build`.

For offline installation, place the matching image archive in the extracted directory. Substitute the release version and your host CPU below. The image name includes both. Run these commands in a POSIX shell.

```sh
version=0.5.0
arch=amd64  # or arm64
docker load -i "r2Drive-server-linux-$arch.tar.gz"
export R2DRIVE_IMAGE="r2drive-server:$version-$arch"
docker compose -f server/compose.yaml up -d --no-build --pull never
```

Compose listens on loopback port 8090. Keep this private. The browser needs CORS configured on each bucket. See the [project guide](../README.md#optional-web-companion) for account setup and [security notes](security.md) for storage boundaries. Keep the same image setting for future offline Compose commands. Stop with `docker compose -f server/compose.yaml stop`. Preserve the named volume. Test rollback on a restored copy before replacing an installation that has applied new migrations.

## GitHub Actions

The workflow lives in `.github/workflows/check.yml`. It runs after these files are committed and pushed to a GitHub repository with Actions enabled.

1. A branch push, pull request or manual run validates the version, packaging tests and shell scripts. Native hosted runners build Mac and Windows releases. Ubuntu builds the browser assets, then builds two server images **from the packaged web kit**. The x64 job runs Chromium against the packaged assets with disposable storage.
2. Under **Actions → r2Drive → Run workflow**, enable **mounts** for the extra driver tests. These use temporary data and may require OS capabilities unavailable on hosted runners. Always run the interactive checks below before public distribution.
3. Download the individual `package-*` artifacts or the combined `r2Drive-<version>` artifact. The combined job verifies every digest, ZIP structure and image platform. Workflow artifacts are kept for 14 days, subject to repository policy.
4. To prepare a release, update the app version and increment the build number in `apps/desktop/pubspec.yaml`, update documentation, and review a successful run on that commit. A pushed tag such as `v0.5.0` must match `0.5.0+9` without the build number. A matching tag push builds the full set and creates a **draft prerelease**. Manual runs and branch pushes cannot publish. The draft job alone has repository write access. It uses GitHub's job token and uploads the verified assets without checking out app code. No store uploads or registry pushes occur.
5. Check the draft before publishing manually. A repeat tag job will not replace an existing release. If creation was interrupted, inspect the draft and its attachments before retrying. Never move a published version tag to a different commit.

Protect release tags and restrict who can change workflows. A GitHub organization may need to allow the listed actions and release creation. No signing keys or cloud provider credentials are needed for these preview builds.

### Caching

Flutter SDK and Pub caches are separated by platform and pinned toolchain. Lockfiles key the dependency caches, including npm, pip and CocoaPods downloads. Docker layers use separate BuildKit cache scopes for each architecture. Rclone archives are verified on every use and fetched again after a cache mismatch. Locally they live in `~/.cache/r2drive/rclone`. Override the parent with `R2DRIVE_CACHE`. To discard a bad CI cache, remove that entry in **Actions → Caches** and rerun. App data, provider settings, signing identities, build outputs and test databases are excluded from dependency caches.

### Local verification

```sh
python3 -m unittest discover -s tooling -p 'test_*.py'
python3 tooling/release.py version --tag v0.5.0
apps/web/build.sh
python3 tooling/release.py web
docker compose -f server/compose.yaml config --quiet
```

Desktop packaging instructions are in the [project guide](../README.md#desktop). Set `R2DRIVE_OUTPUT_DIR` to a separate output directory for local builds. With the five packages and their individual `.sha256` sidecars in one directory, run `python3 tooling/release.py assemble --source artifacts --out release`. Use an empty output directory. More tests are documented in the source repository under `docs/verification.md`.

## Public release checklist

- Exercise a fresh installation, upgrade and uninstall on Apple Silicon, Intel and a clean Windows x64 machine. Check runtime dependencies, OS prompts, startup, tray controls and saved drive recovery.
- Verify Finder and Explorer mount, write, retry, eject, crash recovery and disconnect with disposable fixtures. Run provider checks using separate, scoped test accounts. Never use live user media for acceptance tests.
- Test mobile Safari and Android Chrome on hardware. Check playback, slow connections, keyboard overlap and failed uploads. Check an ARM64 deployment on a native Linux host.
- Complete the third-party notice and source distribution audit, including media codecs. Obtain Developer ID signing and notarization for Mac, Authenticode signing for Windows, and verify signatures after extraction on clean machines. Publish new checksums after signing.
- For support, select **Settings → About r2Drive → Copy details**. Review before sharing. Include the failing operation and expected result. Exclude private filenames, account identifiers, signed URLs, access keys and vault contents.
