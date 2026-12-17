# Security and recovery

## Local data

The desktop app uses the application support directory for an encrypted SQLite record store, local host pin files, the rclone VFS cache and Mac WebDAV mount points. The operating system protects the randomly generated 32-byte vault key via flutter_secure_storage. Each saved record has a random nonce and a purpose bound to the record ID using XChaCha20-Poly1305. Losing the OS key makes the local records unusable.

The app starts rclone with an empty configuration and verifies the setting before configuring remotes in memory. The control interface uses a private Unix socket on macOS or a loopback port on Windows with a fresh process password. Provider credentials are sent as request data. rclone obscuring of SFTP passwords is reversible. Do not publish process diagnostics, local support directories or decrypted profile exports.

Credentials are available to the running application while it is unlocked. Disk caches, SSH host pins, native previews, clipboard contents and OS file history are outside the encrypted vault. Do not use a shared desktop account. Enable FileVault or BitLocker.

The optional Mac link helper stages only the profile name, R2 account ID and bucket in a user-only file until the next launch. r2Drive encrypts that reference in its vault and deletes the staging file. A separate rclone process reads your existing rclone configuration and serves that bucket over a private Unix socket. The link defaults to read-only. Enabling writes requires confirmation after ejecting and finishing transfers. The setting persists in the local vault. Provider permissions still apply. Disconnecting releases that process. The existing rclone configuration remains subject to its own permissions. The link never goes into a share or web sync snapshot. Disconnecting does not revoke credentials or invalidate previously issued signed URLs.

## Mac App Store transfers

The running rclone helper cannot rely on the file permissions a user grants to r2Drive in the system picker. For local transfers the app uses temporary copies in its sandbox. These copies are outside the encrypted vault and can be as large as the transferred file or folder. For a download to a different volume, the app may also create a temporary folder beside the destination. The app removes temporary copies after a finished transfer. A crash or cleanup failure can leave temporary files behind.

Downloads require a new destination. The app publishes the completed item with an exclusive rename. If the destination appears while a transfer is running or the filesystem does not support an exclusive rename, choose another destination. After a restart, select the file or folder again if its permission has expired. Remote-to-remote copies and the regular Finder edition do not use this staging process.

## Sharing

Create a separate provider key with access only to the intended bucket and operations. Test it with a new connection. Use **Share connection**, save the encrypted file and deliver the passphrase separately. Import assigns a new local profile ID and requires the recipient to review the endpoint and test access. Never import untrusted profiles. An SFTP export can include the private key.

The file contains a format identifier, 16-byte salt and an authenticated encrypted profile. The password KDF is Argon2id v1.3 with a 64 MiB memory budget and three passes. The encrypted data is a 24-byte nonce followed by XChaCha20-Poly1305 ciphertext and tag, encoded together as base64. Sync and sharing use distinct authenticated format identifiers.

A recipient can extract the provider secret. Removing an account, profile or exported file does not revoke it. Rotate or disable the dedicated credential at the provider. Signed object links can be forwarded by anyone who receives them.

## Web vault

Use a trusted deployment. Anyone able to change browser code could read the unlocked vault. Account credentials authenticate to PocketBase. Only the client uses the separate vault passphrase. The browser uses memory-only authentication and reloads after 15 minutes without pointer or keyboard activity. Keep a copy of the vault passphrase. Account recovery alone cannot recover the vault.

PocketBase persists account and operational metadata plus encrypted, owner-restricted vault revisions. A unique owner and revision pair rejects concurrent writes based on the same snapshot. Reload and merge again after a conflict. Old ciphertext remains in revision history and backups. Plan a retention policy before offering public registration. Removing from the browser changes the current snapshot. A later desktop merge can add a still-local profile again.

## Interrupted work

1. Stop editing and inspect the mount strip and transfer history. Restore network access and disk space. Use the cloud upload action to request immediate write-back.
2. If ejection fails, close open handles and retry after writes finish. Do not force eject, clear the cache or start another instance against the same cache.
3. After a crash, relaunch once. The encrypted recovery record contains the private control endpoint, temporary password, process ID and execution ID. The app verifies the engine, cache directory and in-memory configuration before reattaching mounts and transfers. If it cannot confirm the identity of a surviving engine, it stops startup to avoid a second writer. A missing engine can be replaced using the same cache. Recovery of incomplete writes is not guaranteed.
4. Verify file sizes and hashes against an independent provider client before deleting originals. An interrupted explicit job can be retried from the transfer history. Inspect the destination first, especially for moves.

Transfer history is encrypted per job. Jobs whose original execution can no longer be confirmed are marked interrupted. The app checks for overlapping source and destination paths within its own queue. It cannot coordinate other clients accessing the same provider. When Finder ejects a WebDAV volume, the app keeps the local server available until its write queue drains.
