# r2Drive for Mac support

For help with r2Drive or a privacy request, email Arcane Arts Inc. at [support@arcane.art](mailto:support@arcane.art).

## Try r2Drive offline

In the Mac App Store edition, choose **Open sample drive** on the welcome screen or in **Add drive**. Click a sample to preview it or download a copy. The read-only sample drive works without a storage account. Close it from the drive menu and reopen it anytime.

## Connect your first drive

1. Select **Add drive** and choose Cloudflare R2, Amazon S3, an S3-compatible service or SFTP.
2. Enter the connection details supplied by your provider. Use a dedicated credential limited to the bucket or folder you need. For SFTP, verify the host key with your server administrator.
3. For browsing, choose **Read only in r2Drive** and use a provider credential with read-only permissions.
4. Select **Test and save**. Open a folder and click a file to preview it.

In the 0.5 developer preview, drop files or folders on the open folder, a folder row or a drive in the sidebar. For read-only drives, finish transfers and eject any volume before using **Drive options → Enable writes**. This cannot grant permission at your provider. In direct desktop builds you can also drop onto the mounted drive in Finder or Explorer. Check pending writes before ejecting.

The Mac App Store edition browses files inside r2Drive and does not mount volumes in Finder. No r2Drive account or subscription is required. Your provider may charge for storage, requests and transfers.

## Common questions

**How do I disconnect?** Open the drive menu and choose **Disconnect**. Choose **Connect** to browse again. **Remove drive** removes the local connection and leaves the files on your provider.

**Why was access denied?** Check your endpoint, region, bucket or folder and permission to list its contents. Ask your provider or administrator to confirm the permissions. Stop if an SFTP host key changes unexpectedly.

**Why won't a file preview?** Check read permissions and try a small file in a supported format. File size, format and codec restrictions apply. You can also download a trusted file and open it locally.

**What if a transfer stops?** Check your network and free space on both your Mac and the destination. The Store edition uses temporary copies for local transfers. Select the file or folder again if permission expired after a restart. Inspect the destination before retrying from Transfers. Keep the original until you have verified the copy.

**How do I share access safely?** Create a separate, limited credential at your provider and save it as its own drive. Choose **Share connection** on that drive. Send the encrypted file and passphrase through separate channels. The recipient can recover and use the credential independently. Revoke it at the provider to end access.

## Report a problem

Open **Settings → About r2Drive → Copy details**. Review the text before sending it. Include your provider type, what you expected and steps to reproduce with sample files. Never send passwords, keys, signed links, connection files or private filenames.

[Privacy policy](privacy.md)
