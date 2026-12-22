# r2Drive

Browse R2, Amazon S3, S3-compatible storage and SFTP in Flutter. Mount connections in Finder or Windows Explorer, transfer files between providers, or share an encrypted connection with another user. The desktop app works without an account.

**Developer preview 0.5.0 · GPLv3.** Start with a disposable bucket or a provider-enforced read-only key. Keep independent backups. This build has not completed the production storage or platform test matrix.

Choose **Shad**, **Retro** (Win95) or **Comic** in the sidebar or web header. Each style remembers its palette. The 25 palettes come from the same pinned Arcane Jaspr renderers. Desktop uses native Flutter controls and web uses Jaspr stylesheets. Set system, dark or light appearance in Appearance or the web header.

## Downloads and builds

[Release guide](docs/releases.md) · [Verification](docs/verification.md) · [Storage and recovery](docs/security.md) · [Mac support](docs/support.md) · [Mac privacy policy](docs/privacy.md)

GitHub Actions builds a universal macOS app, a Windows x64 portable app, the web kit, and Linux server images for x64 and ARM64. Branch runs produce review artifacts. A matching version tag prepares a draft prerelease with SHA-256 checksums. The native desktop targets are macOS and Windows.

For a support report, open **Settings → About r2Drive → Copy details**. Check the details before sharing and leave out drive names, paths, credentials and signed links.

## Desktop

Install Flutter 3.47.9 or compatible, Python 3 and the platform build tools listed by `flutter doctor`. Source runs use [rclone 1.76.0](https://rclone.org/downloads/) on PATH. The packaging scripts download the pinned official binary and verify SHA-256.

### macOS

The direct macOS build includes Finder mounts. The separate Mac App Store target uses the App Sandbox and an independent vault. It browses drives inside r2Drive and omits Finder mounts and linked profiles. See the [Store build instructions](docs/releases.md).

Use Xcode and CocoaPods. Build from the repository root.

```sh
tooling/macos.sh run -d macos
# Build the local release and zip
tooling/package-macos.sh
open dist/r2Drive.app
```

The wrapper selects Xcode for the current command, including the sodium build hook. The default ad hoc signature changes with the build and can trigger another Keychain prompt. For repeated local use, [configure Apple Development signing](docs/releases.md#local-mac-signing) before packaging. Public distribution requires separate Developer ID signing and notarization.

The default mount uses macOS WebDAV and an authenticated rclone server bound to 127.0.0.1 with a per-mount password. Use **Open volume** in the app to locate it. macOS may create AppleDouble files such as `._photo.jpg` in the remote bucket. For FUSE, install [macFUSE](https://macfuse.io/) separately and turn off **Use built-in WebDAV**. FSKit requires macOS 15.4 or later. macFUSE has closed-source components. The WebDAV path avoids that dependency.

### Link an existing R2Client drive on macOS

If you already have an rclone Cloudflare profile for the same account and one active R2Client bucket, quit r2Drive and run `python3 tooling/link-local-r2.py`. This reads the account ID and active bucket from R2Client in read-only mode, matches the endpoint in rclone's redacted profile list and verifies access with a root listing. Start r2Drive to accept the local link. The linked drive starts read-only. To allow changes, eject it, choose **Drive options → Enable writes** and confirm. The original key must have write permission. You can switch back with **Make read only**. Credentials stay in the original rclone profile. Linked drives are excluded from export and web sync. Keep the rclone profile available while using the link.

### Connecting and mounting

**Connect** opens a saved drive in the file browser. **Mount** also makes it available in Finder or Explorer. **Eject** closes the OS volume and leaves the browser connected. **Disconnect** safely ejects a mounted volume, closes the drive and remembers the disconnected state across restarts. Pending writes, open handles and active transfers can block disconnection. **Remove drive** deletes the local reference. It leaves remote files and external profiles intact.

### Windows x64

Use Visual Studio with the Desktop development with C++ workload. Enable Developer Mode for Flutter plugin symlinks. Install [WinFsp](https://winfsp.dev/) for mounting. Run in the same non-elevated desktop session as Explorer.

```powershell
.\tooling\package-windows.ps1
```

Extract the entire zip from `dist`, run `r2drive.exe`, and choose an unused drive letter. The app checks availability again when mounting. The Windows job in GitHub Actions builds the portable archive and runs the storage smoke test. The manual **mounts** option also installs WinFsp on the runner and exercises a drive letter. An interactive Windows machine is required for Explorer acceptance.

## Everyday use

1. Pick a provider. R2 uses the account ID and bucket-scoped S3 API keys. AWS uses region and IAM credentials. Custom endpoints require an HTTPS origin or loopback for local testing. For SFTP obtain the public server key body from the administrator, for example the algorithm and base64 fields from the server public key. Use a password or load a private key.
2. **Test and save** lists the selected root. A successful list establishes read access only. Choose **Read only in r2Drive** for an extra local safeguard.
3. Double-click folders in the full desktop layout. In compact windows, click a folder once. Click audio, video, images, PDFs or text files once to preview them. Use the previous and next controls to browse files, or Escape to close. Hold Command, Control or Shift while clicking to select files without opening previews. Space opens a selected file. Right-click for copy, move, duplicate, download, rename, delete, metadata or a signed link. Use the folder icon in the search field to include subfolders. Recursive listings may incur API fees. Set bandwidth, concurrent jobs (1–8) and file conflict behavior in Settings. Pausing the queue lets active jobs finish. Cancel or retry individual jobs in Transfers. A retry can restart at byte zero.
4. Drop local files or folders into the open folder or onto a folder, breadcrumb, tab, favorite or drive. Check the highlighted destination before releasing. Uploads keep the local originals. Use **Upload** for the picker. Drag a selection inside r2Drive and choose **Copy here** or **Move here**. When either drive is mounted, copy between drives and verify the upload before removing originals.
5. Choose **Mount** to use Finder or Explorer. Drag files to the volume as you would to a local folder. r2Drive routes edits through the same mounted filesystem. The current folder refreshes automatically while mounted, except in recursive view. **Transfers** shows app jobs. A job can finish on the volume while the mount strip still shows pending uploads.
6. Close files, wait for pending writes to finish, then choose **Eject**. Closing the window leaves the tray or menu bar running. **Quit safely** checks transfers and ejects volumes.

### Window sizes and touch controls

The desktop window can shrink to 320 × 320. Below 880 pixels wide or 560 high, the menu at the top left opens your drives, favorites, settings and transfers. Use the file menu for sorting and file actions. Hold a file to select it, or use the selection circles in a narrow list. Transfers use the full workspace when space is limited. At 1500 pixels wide and above, the details pane shows the current location or selected item.

On phones and tablets, use the web companion in a browser. Tap a media filename to preview it. Use **More** for additional file actions and **Upload** to reveal the picker on writable buckets. With a mouse, drop files or folders onto the file panel or a folder. Confirm the destination. The web app skips existing keys. The filter searches loaded entries only. The native app targets macOS and Windows. Mounts, SFTP and locally linked profiles stay on desktop.

### Protect your files

- A local save can precede remote upload. The cache budget is soft. Leave room for open files. Never delete the cache while writes are pending or after an unexplained crash. Reopen the same profile and check the remote copy independently.
- Object stores emulate directories. Moves may copy and delete objects. Directory removal is limited to empty directories. No distributed locking, trash or rollback is guaranteed. Avoid active databases, virtual disks, multi-writer document stores and other transactional workloads.
- Use portable filenames. Windows-reserved names or case and Unicode collisions can make some objects inaccessible. Test before moving large trees. Desktop copies default to stopping on conflicts. Skip and replace are optional. Moves require an unused destination. Concurrent changes can race conflict checks. Finder and Explorer use their own overwrite behavior.
- Audio and video previews stream using temporary loopback range reads. Playback may start automatically. Desktop image and PDF previews have a 32 MiB limit. Text previews show up to 256 KiB. Supported formats depend on the native decoder or browser. Preview only trusted files. Mounted files can remain in the local disk cache in plaintext. Use OS disk encryption.
- See [security and recovery](docs/security.md) for credentials, sharing and sync boundaries.

## Optional web companion

Build the Jaspr frontend with Dart, Node 24 and npm, then run the PocketBase container.

```sh
apps/web/build.sh
docker compose -f server/compose.yaml up -d --build
```

Open [localhost:8090](http://127.0.0.1:8090). Create an ordinary account with a separate vault passphrase of at least 12 characters. Keep the passphrase in a password manager. On desktop, choose **Encrypted sync** and enter the same origin and account. **Pull** adds missing connections. **Merge** additionally publishes local R2 and S3 connections. SFTP stays local.

The browser signs requests directly. Apply the CORS configuration shown under **Add bucket** to the target bucket. Use the exact origin including port. Restrict methods for read-only use. Browser media and downloads use short-lived signed URLs. Browser uploads skip listed files and send conditional writes with `If-None-Match: *`. Check that your provider honors conditional writes including multipart completion. Other S3 implementations must support browser SigV4 and CORS.

The server builds for Linux x64 or ARM64 and listens only on loopback through Compose. Keep it private until TLS, registration policy, rate limiting, email recovery, backups and reverse-proxy access controls are configured. The initial PocketBase setup link is sensitive. Back up the named volume using PocketBase's backup tools and test restoration. Never publish the superadmin interface as part of the user workflow.

## Development

- `apps/desktop` contains Flutter UI, jobs, encryption and the private rclone controller.
- `apps/web` contains the Jaspr client, pinned Arcane themes, browser storage adapter and web crypto.
- `packages/core` defines shared profiles, validation and path handling.
- `server` contains the PocketBase migration and container configuration.
- [Verification guide](docs/verification.md) lists automated checks and remaining manual release gates.

r2Drive is licensed under the [GNU GPL version 3](LICENSE). The packaged application includes rclone's manual and notices. Bangers and Comic Neue are distributed with their SIL Open Font Licenses under `apps/desktop/assets`. Review native media, PDF, platform and driver licenses before redistribution.
