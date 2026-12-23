# Setup, release and test plan (maintainer)

The repo is public on purpose: it holds only the restore tool and the guide. **No secret, address or account number belongs here** (user names, passwords, passphrases, IPs, host names of private devices). Those live in a password manager and on the printed sheet.

## 1. Recovery kit

| Item | Where it lives |
|---|---|
| Storage Box user + password of the **read-only** restore sub-account | handwritten on the printed Notfallblatt, sealed envelope |
| Passphrase of each off-site repository | same sheet, handwritten (one passphrase for all repositories) |
| Release link (QR code on the sheet) | printed |
| Helper contact (name, phone) | handwritten on the sheet |

Keep two sealed copies, **one outside the house** (trusted relative, bank safe-deposit box, solicitor). Add a cloud password manager as a second path (a free Bitwarden account is enough; Emergency Access needs Premium, alternatives: master password in the envelope, or a free 2-user organization sharing one "emergency" collection). Nothing may depend on a device in the house.

## 2. Hetzner Storage Box

1. Writer sub-account (used by the backup VM): SSH on, not read-only.
2. Restore sub-account: **read-only**, **SSH on**, external access on, own password, **same base directory** as the writer account (Hetzner lets two sub-accounts share one). WebDAV is optional: the wizard tries it first and falls back to SFTP, so leaving it off is fine (it costs about two seconds).
3. Check with the restore account: it lists the repositories (e.g. `restic/photo`), any write fails.
4. The tool signs in with the sub-account password; no key files for the user.

Connection modes, in the order the wizard tries them: WebDAV (443), SFTP 23, SFTP 22. Some public networks block 22/23, so the guide tells the user to use a phone hotspot.

Optional quick test of the WebDAV route on any Linux box (`apt install rclone`), only if WebDAV is enabled for the account:
```bash
export RCLONE_CONFIG_RMHZ_TYPE=webdav RCLONE_CONFIG_RMHZ_VENDOR=owncloud
export RCLONE_CONFIG_RMHZ_URL=https://<user>.your-storagebox.de RCLONE_CONFIG_RMHZ_USER=<user>
export RCLONE_CONFIG_RMHZ_PASS="$(rclone obscure -- '<password>')"
rclone lsf RMHZ:restic/photo --max-depth 1     # expect: config, data/, index/, keys/, locks/, snapshots/
```
A `405 Method Not Allowed` means WebDAV is not active for that account. A plain `curl -I` can still return 200 (normal web page), so test with `-X PROPFIND -H "Depth: 0"`.

## 2a. Several backups (drop-down)

`einstellungen.json` lists what the wizard offers. One entry hides the drop-down, two or more show it:
```json
"sicherungen": [
  {"name": "Fotos",     "repoPfad": "restic/photo"},
  {"name": "Dokumente", "repoPfad": "restic/documents"}
]
```
An entry may carry `"tag": "kit"` to list only snapshots with that restic tag (used for the Vaultwarden emergency kit). This is a filter in the wizard, not access control: the same login and passphrase can read every snapshot in that repository.

Rules for every new entry: its own restic repository (one folder under `restic/`), and the same off-site passphrase as the other repositories (a deliberate choice: whoever restores files may open the whole backup, and the backup tool uses one password file for the whole off-site base). Anything that needs a second secret to be useful (for example a password-manager export) must not rely on the repository passphrase alone: keep that secret on the sheet or in the envelope as well. Names and paths are not secrets, but keep them neutral.

## 3. Passphrase

Use 6-7 random words (diceware, e.g. `diceware -n 7 -d '-' -w en_eff`) for the off-site repository so it can be typed from paper. Set it before the first run. For an existing repository: `restic key add`, then `restic key remove`.

## 4. Host key (SFTP)

SFTP needs the server's public host key so nobody on public Wi-Fi can take the password. Fetch it from a Linux machine (the old Windows `ssh-keyscan` fails on the key exchange) and compare the fingerprint with the one Hetzner publishes:
```bash
ssh-keyscan -p 23 -t ed25519 <user>.your-storagebox.de | tee /tmp/hk
ssh-keygen -lf /tmp/hk        # must match Hetzner's published ED25519 fingerprint
```
Put the `ssh-ed25519 AAAA...` part (no host name) into `hetzner-hostkeys.txt`. Without a key the wizard skips SFTP.

## 5. Release

`git tag vX.Y.Z && git push origin vX.Y.Z` runs `.github/workflows/release.yml`: it downloads restic and rclone, checks pinned SHA256 values, builds `RMLab-Wiederherstellung.zip` plus a `.sha256` and publishes the release. Update a tool by changing version and hash in the workflow. Never re-tag a published version; use the next number. Repo setting: Actions needs read and write permission.

## 6. Notfallblatt and drawings

```bash
pip install reportlab
python3 docs/build_notfallblatt.py --out docs/Notfallblatt.pdf --url https://github.com/<account>/<repo>/releases/latest
```
`docs/img/*.svg` are the sources of the drawings (render with `rsvg-convert -w 1800 x.svg -o x.png`). They use fake placeholder values only. Print the sheet and write user, password and passphrase **by hand**; never type them into the generator.

## 7. Yearly test (about 30 minutes)

On a real Windows laptop, once on a phone hotspot:
1. Download the ZIP like a non-technical user: unblock, extract, start.
2. Restore one folder and one single file, open them.
3. Note the connection mode from the log in `%TEMP%` and the time taken.
4. Check that the sheet still matches the live passwords and passphrase.

## 8. Known limitations

- Windows PowerShell 5.1 is required (it is part of Windows 10/11). Parse check: `$e=$null;$t=$null;[void][System.Management.Automation.Language.Parser]::ParseFile("$PWD\RMLab-Wiederherstellung.ps1",[ref]$t,[ref]$e); $e`
- Files with characters Windows forbids (`: * ? " < > |`) cannot be restored on Windows; the log lists them.
- Large folders list slowly (each listing is a restic call over the internet).
- Restoring happens in pieces; an interrupted run keeps what was already copied.
