# RMLab Wiederherstellung

Ein kleines Windows-Programm, mit dem man **Dateien aus einer verschlüsselten Offsite-Sicherung zurückholt** (alles, was gesichert wurde).
![Ablauf in vier Schritten](docs/img/ablauf.png)

## So geht es

1. **[Neueste Version herunterladen](../../releases/latest)** (Datei `RMLab-Wiederherstellung.zip`).
2. ZIP-Datei rechtsklicken, *Eigenschaften*, falls vorhanden **Zulassen** anhaken, dann *Alle extrahieren*.
3. `Start.cmd` doppelklicken. (Warnt Windows: *Weitere Informationen*, dann *Trotzdem ausführen*.)
4. Die drei Angaben vom Notfallblatt eintippen, Ordner oder Dateien auswählen, Zielordner wählen, starten.

![Die Fenster des Programms](docs/img/fenster.png)

Klappt die Verbindung nicht, hilft meist der **Hotspot des Handys**: Manche WLANs haben sperren.

## Vaultwarden: das Notfall-Paket (Kit) holen

Das Kit ist alles, was man braucht, um den Passwort-Server neu aufzubauen: Programm-Abbild, Installationspakete, Ubuntu-ISO, Vorlagen, Skripte und Anleitung. Es enthält **keine Tresore und keine Passwörter**.

1. Auf der ersten Seite bei *Was wiederherstellen?* den Eintrag **Vaultwarden (nur Notfall-Paket)** wählen und mit den Angaben vom Notfallblatt anmelden.
2. Den neuesten Stand nehmen, **Alles** anhaken und in einen leeren Ordner wiederherstellen (einige GB, mindestens 10 GB frei halten).
3. Weiter mit der Anleitung im wiederhergestellten Ordner: `deploy/README.md`.

## Erweitert: aus einer lokalen Sicherung zurückholen

Liegt eine Kopie der Sicherung im eigenen Netzwerk (z. B. auf einem Backup-NAS), geht es schneller: *Erweitert* anhaken, dann *Lokale Quelle (Netzlaufwerk)*, die IP-Adresse eintippen und den Ordner prüfen (`restic/photo` wird zu `\\ADRESSE\restic\photo`). Das Programm prüft zuerst, ob dort eine restic-Sicherung liegt. Die lokale Sicherung hat in der Regel ein **eigenes Passwort**.

## Was es tut und was nicht

- Es **liest** die Sicherung nur. Auf dem Server wird nichts verändert oder gelöscht.
- Die Daten sind mit [restic](https://restic.net) verschlüsselt. Ohne die Passphrase kann sie niemand lesen, auch nicht der Speicheranbieter.
- Verbunden wird mit [rclone](https://rclone.org), per WebDAV (HTTPS) oder SFTP. SFTP prüft den festen Schlüssel des Servers, damit niemand das Passwort abfangen kann.

## Inhalt

| Datei | Zweck |
|---|---|
| `Start.cmd` | Starter (Doppelklick) |
| `RMLab-Wiederherstellung.ps1` | Die Oberfläche (PowerShell 5.1, Windows Forms) |
| `bin\restic.exe`, `bin\rclone.exe` | Unveränderte Programme von den offiziellen Seiten, im ZIP mit geprüfter Prüfsumme |
| `einstellungen.json` | Welche Sicherungen es gibt (Liste `sicherungen`), Hilfe-Kontakt (keine Geheimnisse) |
| `hetzner-hostkeys.txt` | Öffentliche Server-Schlüssel (für SFTP) |
| `docs/Notfallblatt.pdf` | Druckvorlage mit Feldern zum Eintragen von Hand |

Dieses Repository enthält **keine Zugangsdaten**, keine Passwörter und keine Adressen privater Geräte. Einrichtung, Release und Testplan: [docs/EINRICHTUNG.md](docs/EINRICHTUNG.md).

## English (short)

A small Windows wizard (PowerShell + Windows Forms, German UI) that restores files (whatever was backed up) from an encrypted off-site [restic](https://restic.net) repository on a Hetzner Storage Box, meant for a non-technical person in an emergency. Download the ZIP from *Releases*, unblock and extract it, double-click `Start.cmd`, enter the three values from the printed sheet (Storage Box user, password, repository passphrase), tick folders or files, choose a target folder. Several backups can be offered in a drop-down (list `sicherungen` in `einstellungen.json`). Read-only, nothing stored. restic (BSD-2-Clause) and [rclone](https://rclone.org) (MIT) are bundled unmodified in the release ZIP.
