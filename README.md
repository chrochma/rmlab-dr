# RMLab Wiederherstellung

Ein kleines Windows-Programm, mit dem man **Fotos aus einer verschlüsselten Offsite-Sicherung zurückholt**, ohne Kommandozeile und ohne Computerkenntnisse. Es ist für den Notfall gedacht: Wer die drei Angaben vom Notfallblatt hat (Benutzername, Passwort, Passphrase), kann damit von jedem Windows-Laptop und aus jedem WLAN ganze Ordner oder einzelne Fotos wiederherstellen.

## So geht es

1. Unter **Releases** die Datei `RMLab-Wiederherstellung.zip` herunterladen.
2. Rechtsklick auf die ZIP-Datei, Eigenschaften, falls vorhanden **Zulassen** anhaken, dann **Alle extrahieren**.
3. Im Ordner `Start.cmd` doppelklicken (Meldet Windows eine Warnung: *Weitere Informationen*, dann *Trotzdem ausführen*).
4. Die drei Angaben eintippen, Ordner oder Fotos mit Haken auswählen, Zielordner wählen, starten.

Eine ausgedruckte Anleitung mit Feldern zum Eintragen der Zugangsdaten liegt im ZIP (`Notfallblatt.pdf`).

## Was es tut (und nicht tut)

- Das Programm **liest** die Sicherung nur. Es verändert und löscht nichts auf dem Server.
- Es **speichert keine Zugangsdaten**. Alles bleibt im Arbeitsspeicher und wird beim Schließen verworfen.
- Die Fotos sind mit **restic** verschlüsselt. Ohne die Passphrase sind sie auch für den Speicheranbieter unlesbar.
- Die Verbindung zur Hetzner Storage Box läuft über **rclone**, erst per WebDAV über HTTPS (Port 443), danach per SFTP (Port 23, dann 22). So klappt es auch in WLANs, die einzelne Ports sperren.
- Ein Protokoll (ohne Passwörter) landet im Windows-Ordner für temporäre Dateien. Der Pfad steht unter *Hilfe*.

## Bestandteile

| Datei | Zweck |
|---|---|
| `Start.cmd` | Starter (Doppelklick) |
| `RMLab-Wiederherstellung.ps1` | Die Oberfläche (PowerShell 5.1, Windows Forms) |
| `bin\restic.exe`, `bin\rclone.exe` | Unveränderte Programme von den offiziellen Releases (im ZIP, werden beim Build geprüft) |
| `einstellungen.json` | Ordner der Sicherung auf dem Server, Hilfe-Kontakt (keine Geheimnisse) |
| `hetzner-hostkeys.txt` | Öffentliche SSH-Host-Keys von Hetzner (für den SFTP-Weg) |
| `docs/Notfallblatt.pdf` | Druckbare Anleitung mit Feldern zum Eintragen von Hand |

Dieses Repository enthält **keine Zugangsdaten**, keine Passwörter und keine Hostnamen.

## English (short)

A small Windows wizard (PowerShell + Windows Forms, German UI) that restores photos from an encrypted off-site restic repository on a Hetzner Storage Box. Download the ZIP from *Releases*, unblock and extract it, double-click `Start.cmd`, enter the three values from the printed emergency sheet (Storage Box user, password, repository passphrase), tick folders or files, choose a target folder. It only reads the backup and stores no credentials. For setup, release process and the test plan see [docs/EINRICHTUNG.md](docs/EINRICHTUNG.md).

Third-party programs: [restic](https://restic.net) (BSD-2-Clause) and [rclone](https://rclone.org) (MIT), bundled unmodified in the release ZIP.
