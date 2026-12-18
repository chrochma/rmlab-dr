# Setup, release and test plan (for the maintainer)

This repo is public on purpose: it contains only the restore tool and the guide. All secrets live outside it (see below).

## 1. What the recovery kit contains

| Item | Where it is kept |
|---|---|
| Storage Box user + password of the **read-only** restore sub-account | handwritten on the printed Notfallblatt, in a sealed envelope |
| Repository passphrase of the off-site `photo` repo | same sheet, handwritten |
| Link to the release page | printed (with QR code if you pass `--url`) |
| Helper contact (name + phone) | handwritten on the sheet |

Keep at least two sealed copies, **one outside the house** (bank safe-deposit box, a trusted relative, your solicitor). A second digital path is a cloud password manager with emergency access (see the main homelab docs). Do not depend on anything that lives in the house.

## 2. Hetzner Storage Box

1. Console > Storage Box > *Change settings*: enable **WebDAV** (it is off by default) and keep SSH support on.
2. Create a second sub-account for restores: same directory as the backup sub-account, **read-only**, reachable externally, with its own password. Hetzner's docs say a sub-account can only see its own directory, so check in the console that you can point the second account at the same directory.
3. Verify with the restore account: it sees `restic/photo`, writing fails.
4. Passwords: the tool authenticates with the sub-account password (no key files for the user).

Quick test from any Linux box with rclone (this is exactly what the wizard does; it validates the WebDAV path before you rely on it):
```bash
export RCLONE_CONFIG_RMHZ_TYPE=webdav RCLONE_CONFIG_RMHZ_VENDOR=owncloud
export RCLONE_CONFIG_RMHZ_URL=https://uXXXXXX-subN.your-storagebox.de RCLONE_CONFIG_RMHZ_USER=uXXXXXX-subN
export RCLONE_CONFIG_RMHZ_PASS="$(rclone obscure -- 'THE-SUBACCOUNT-PASSWORD')"
rclone lsf RMHZ:restic/photo --max-depth 1     # should list: config, data/, index/, keys/, locks/, snapshots/
```

## 3. Passphrase

Use a passphrase of 6-7 random words (diceware) for the off-site repository instead of a random base64 string, so it can be typed from paper. For a new repo set it before the first run. For an existing repo add a new key and remove the old one: `restic key add`, then `restic key remove`.

## 4. Host keys for the SFTP path

WebDAV is protected by TLS. The SFTP fallback needs the Storage Box host key so a man in the middle on public Wi-Fi cannot take the password. Get the key and compare its fingerprint with the values Hetzner publishes:
```bash
ssh-keyscan -p 23 -t ed25519 uXXXXXX-subN.your-storagebox.de > /tmp/hk
ssh-keygen -lf /tmp/hk        # compare with Hetzner docs "SSH host keys"
cut -d' ' -f2- /tmp/hk        # this line goes into hetzner-hostkeys.txt (ssh-ed25519 AAAA...)
```
Until a key is in `hetzner-hostkeys.txt` the tool skips SFTP and only uses WebDAV.

## 5. Release

`git tag v1.0.0 && git push origin v1.0.0` runs `.github/workflows/release.yml`: it downloads restic and rclone, checks them against pinned SHA256 values, builds `RMLab-Wiederherstellung.zip` and publishes it. To update a tool, change the version and the hash in the workflow (hashes from the official `SHA256SUMS`).

## 6. Notfallblatt

```bash
pip install reportlab
python3 docs/build_notfallblatt.py --out Notfallblatt.pdf --url https://github.com/<account>/rmlab-restore/releases/latest --name <first name>
```
Print it and fill in user, password and passphrase **by hand**. Never type the secrets into the generator.

## 7. Yearly test (about 30 minutes)

On a real Windows laptop, on a phone hotspot and once on a restrictive network:
1. Download the ZIP as a non-technical user would, unblock, extract, start.
2. Restore one folder and one single file. Open them.
3. Note which connection mode was used (WebDAV or SFTP; the log in `%TEMP%` shows it) and how long it took.
4. Check that the passphrase and passwords on the sheet still match the live ones.

## 8. Known limitations and what is untested

- The script could not be run on Windows when it was written. First thing to do: parse-check it and try it on a laptop:
  ```powershell
  [void][System.Management.Automation.Language.Parser]::ParseFile("$PWD\RMLab-Wiederherstellung.ps1",[ref]$null,[ref]$e); $e
  ```
- rclone WebDAV against a Hetzner sub-account (vendor `owncloud`/`other`) and `rclone obscure` usage were not tested against a real Storage Box.
- Files with characters that Windows forbids (`: * ? " < > |`) cannot be restored on Windows; the log lists them.
- Very large folders list slowly because every listing is a restic call over the internet.
- Some public networks block ports 22 and 23; WebDAV uses 443.
