<#
  RMLab Wiederherstellung
  Holt Dateien (z. B. Fotos, Dokumente) aus dem verschlüsselten Offsite-Backup (Hetzner Storage Box) zurück.
  Oberfläche: Windows Forms, läuft mit dem in Windows enthaltenen PowerShell 5.1.
  Gestartet wird sie über Start.cmd (Doppelklick). Es werden KEINE Zugangsdaten gespeichert.

  Zusammenspiel:  restic.exe (entschlüsselt/liest das Backup)  +  rclone.exe (Verbindung zur Storage Box)
  Verbindungsarten (in dieser Reihenfolge): WebDAV/HTTPS (Port 443), SFTP Port 23, SFTP Port 22.
  Das Backup wird nur GELESEN (restic --no-lock), nichts wird verändert oder gelöscht.
#>

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# ----------------------------------------------------------------------------------------------
# Einstellungen
# ----------------------------------------------------------------------------------------------
$script:Root     = $PSScriptRoot
$script:BinDir   = Join-Path $script:Root 'bin'
$script:Restic   = Join-Path $script:BinDir 'restic.exe'
$script:Rclone   = Join-Path $script:BinDir 'rclone.exe'
$script:LogFile  = Join-Path $env:TEMP ('RMLab-Wiederherstellung-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
$script:KnownHostsFile = $null

# Standardwerte, können in einstellungen.json (neben diesem Skript) überschrieben werden. Keine Geheimnisse!
$script:Backups = @()   # Auswahl "Was soll wiederhergestellt werden?" (aus einstellungen.json, Feld "sicherungen")
$script:Settings = @{
    repoPfad     = 'restic/photo'          # Ordner der Sicherung in der Storage Box (Standard)
    hostkeyDatei = 'hetzner-hostkeys.txt'  # öffentliche SSH-Host-Keys von Hetzner (für SFTP)
    kontakt      = ''                      # z. B. "Max Muster, Tel. 0151 1234567"
}
$settingsPath = Join-Path $script:Root 'einstellungen.json'
if (Test-Path -LiteralPath $settingsPath) {
    try {
        $json = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($name in @('repoPfad', 'hostkeyDatei', 'kontakt')) {
            $prop = $json.PSObject.Properties[$name]
            if ($null -ne $prop -and -not [string]::IsNullOrWhiteSpace([string]$prop.Value)) {
                $script:Settings[$name] = [string]$prop.Value
            }
        }
        $list = $json.PSObject.Properties['sicherungen']
        if ($null -ne $list) {
            foreach ($item in @($list.Value)) {
                if (-not [string]::IsNullOrWhiteSpace([string]$item.name) -and -not [string]::IsNullOrWhiteSpace([string]$item.repoPfad)) {
                    # "tag" (optional): nur Stände mit diesem restic-Tag anzeigen
                    $tag = ''
                    if ($null -ne $item.PSObject.Properties['tag']) { $tag = ([string]$item.tag).Trim() }
                    $script:Backups += [pscustomobject]@{ Name = [string]$item.name; Repo = ([string]$item.repoPfad).Trim().Trim('/'); Tag = $tag }
                }
            }
        }
    } catch { }
}
if ($script:Backups.Count -gt 0) { $script:Settings.repoPfad = $script:Backups[0].Repo }

$script:Busy            = $false
$script:CancelRequested = $false
$script:CurrentProcess  = $null
$script:Conn            = $null     # @{ Mode = ...; Env = @{...} }
$script:Snaps           = @()       # Liste der Snapshots (Objekte mit Id, Text, Root)
$script:SnapId          = ''
$script:SnapRoot        = ''
$script:Page            = 1
$script:RestoreDone     = $false
$script:SuppressCheck   = $false
$script:NetShare        = $null     # von diesem Programm angemeldete Freigabe

# ----------------------------------------------------------------------------------------------
# Hilfsfunktionen
# ----------------------------------------------------------------------------------------------
function Write-Log([string]$Text) {
    try { Add-Content -LiteralPath $script:LogFile -Value ((Get-Date -Format 'HH:mm:ss') + '  ' + $Text) -Encoding UTF8 } catch { }
}

function Show-Message([string]$Text, [string]$Title = 'Dateien wiederherstellen', [string]$Icon = 'Information') {
    [void][System.Windows.Forms.MessageBox]::Show($Text, $Title, 'OK', $Icon)
}

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1TB) { return ('{0:N2} TB' -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} Bytes' -f $Bytes)
}

# Windows-Kommandozeile: Argumente korrekt in Anführungszeichen setzen
function ConvertTo-ArgString([string[]]$Items) {
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($a in $Items) {
        if ($a -eq '') { $parts.Add('""'); continue }
        if ($a -notmatch '[\s"]') { $parts.Add($a); continue }
        $s = $a -replace '(\\*)"', '$1$1\"'
        $s = $s -replace '(\\+)$', '$1$1'
        $parts.Add('"' + $s + '"')
    }
    return ($parts -join ' ')
}

function Stop-ProcessTree($Proc) {
    try {
        if ($null -ne $Proc -and -not $Proc.HasExited) {
            & "$env:SystemRoot\System32\taskkill.exe" /PID $Proc.Id /T /F 2>&1 | Out-Null
        }
    } catch { }
}

# Startet ein Programm, hält die Oberfläche bedienbar und liefert Ausgabe + Fehlertext.
function Invoke-Native {
    param(
        [string]$Exe,
        [string[]]$Arguments = @(),
        [hashtable]$EnvVars = @{},
        [int]$TimeoutSec = 0,
        [scriptblock]$OnLine = $null
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = ConvertTo-ArgString $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    foreach ($k in $EnvVars.Keys) { $psi.EnvironmentVariables[[string]$k] = [string]$EnvVars[$k] }

    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    [void]$p.Start()
    $script:CurrentProcess = $p
    $errTask = $p.StandardError.ReadToEndAsync()
    $lines = New-Object System.Collections.Generic.List[string]
    $task = $p.StandardOutput.ReadLineAsync()
    $started = Get-Date
    $timedOut = $false
    $cancelled = $false
    while ($true) {
        if ($task.IsCompleted) {
            $line = $task.Result
            if ($null -eq $line) { break }
            $lines.Add($line)
            if ($null -ne $OnLine) { & $OnLine $line }
            $task = $p.StandardOutput.ReadLineAsync()
        } else {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 25
            if ($script:CancelRequested) { $cancelled = $true; Stop-ProcessTree $p; break }
            if ($TimeoutSec -gt 0 -and ((Get-Date) - $started).TotalSeconds -gt $TimeoutSec) {
                $timedOut = $true; Stop-ProcessTree $p; break
            }
        }
    }
    [void]$p.WaitForExit(5000)
    $err = ''
    if ($errTask.Wait(3000)) { $err = [string]$errTask.Result }
    $code = -1
    if ($p.HasExited) { $code = $p.ExitCode }
    $script:CurrentProcess = $null
    return [pscustomobject]@{ ExitCode = $code; Output = $lines.ToArray(); Error = $err; TimedOut = $timedOut; Cancelled = $cancelled }
}

# ----------------------------------------------------------------------------------------------
# Verbindung zur Storage Box (rclone) und Backup-Zugriff (restic)
# ----------------------------------------------------------------------------------------------
function Get-HostKeys {
    $file = Join-Path $script:Root $script:Settings.hostkeyDatei
    $keys = @()
    if (Test-Path -LiteralPath $file) {
        foreach ($l in (Get-Content -LiteralPath $file -Encoding UTF8)) {
            $t = $l.Trim()
            if ($t -ne '' -and -not $t.StartsWith('#') -and $t -match '^(ssh-|ecdsa-)') { $keys += $t }
        }
    }
    return $keys
}

function New-KnownHostsFile([string]$HostName, [string[]]$Keys) {
    $path = Join-Path $env:TEMP ('rmlab-known-hosts-' + $PID + '.txt')
    $lines = @()
    foreach ($k in $Keys) {
        $lines += ('[' + $HostName + ']:23 ' + $k)
        $lines += ($HostName + ' ' + $k)
    }
    Set-Content -LiteralPath $path -Value $lines -Encoding ASCII
    return $path
}

function Get-HostKeyAlgorithms {
    # Nur Schluesselarten anfordern, die in hetzner-hostkeys.txt stehen. Sonst waehlt rclone z. B. ECDSA/RSA
    # und die Pruefung meldet faelschlich 'knownhosts: key mismatch'.
    $types = @(Get-HostKeys | ForEach-Object { ($_ -split '\s+')[0] } | Select-Object -Unique)
    return ($types -join ' ')
}

function New-RcloneEnv([string]$Mode, [string]$User, [string]$ObscuredPass) {
    $hostName = $User + '.your-storagebox.de'
    $e = @{}
    $e['RCLONE_CONFIG_RMHZ_USER'] = $User
    $e['RCLONE_CONFIG_RMHZ_PASS'] = $ObscuredPass
    switch ($Mode) {
        'webdav-owncloud' {
            $e['RCLONE_CONFIG_RMHZ_TYPE'] = 'webdav'
            $e['RCLONE_CONFIG_RMHZ_URL'] = 'https://' + $hostName
            $e['RCLONE_CONFIG_RMHZ_VENDOR'] = 'owncloud'
        }
        'webdav-other' {
            $e['RCLONE_CONFIG_RMHZ_TYPE'] = 'webdav'
            $e['RCLONE_CONFIG_RMHZ_URL'] = 'https://' + $hostName
            $e['RCLONE_CONFIG_RMHZ_VENDOR'] = 'other'
        }
        'sftp-23' {
            $e['RCLONE_CONFIG_RMHZ_TYPE'] = 'sftp'
            $e['RCLONE_CONFIG_RMHZ_HOST'] = $hostName
            $e['RCLONE_CONFIG_RMHZ_PORT'] = '23'
            $hka = Get-HostKeyAlgorithms
            if ($hka -ne '') { $e['RCLONE_CONFIG_RMHZ_HOST_KEY_ALGORITHMS'] = $hka }
            $e['RCLONE_CONFIG_RMHZ_SHELL_TYPE'] = 'none'
            $e['RCLONE_CONFIG_RMHZ_DISABLE_HASHCHECK'] = 'true'
            $e['RCLONE_CONFIG_RMHZ_KNOWN_HOSTS_FILE'] = $script:KnownHostsFile
        }
        'sftp-22' {
            $e['RCLONE_CONFIG_RMHZ_TYPE'] = 'sftp'
            $e['RCLONE_CONFIG_RMHZ_HOST'] = $hostName
            $e['RCLONE_CONFIG_RMHZ_PORT'] = '22'
            $hka = Get-HostKeyAlgorithms
            if ($hka -ne '') { $e['RCLONE_CONFIG_RMHZ_HOST_KEY_ALGORITHMS'] = $hka }
            $e['RCLONE_CONFIG_RMHZ_SHELL_TYPE'] = 'none'
            $e['RCLONE_CONFIG_RMHZ_DISABLE_HASHCHECK'] = 'true'
            $e['RCLONE_CONFIG_RMHZ_KNOWN_HOSTS_FILE'] = $script:KnownHostsFile
        }
    }
    $e['PATH'] = $script:BinDir + ';' + $env:PATH
    return $e
}

function Get-ModeName([string]$Mode) {
    switch ($Mode) {
        'webdav-owncloud' { return 'WebDAV (verschlüsselt, Port 443)' }
        'webdav-other'    { return 'WebDAV (verschlüsselt, Port 443)' }
        'sftp-23'         { return 'SFTP (Port 23)' }
        'sftp-22'         { return 'SFTP (Port 22)' }
        'local'           { return 'Netzlaufwerk (lokale Quelle)' }
    }
    return $Mode
}

function Get-ResticEnv([string]$Phrase) {
    $e = @{}
    foreach ($k in $script:Conn.Env.Keys) { $e[$k] = $script:Conn.Env[$k] }
    $e['RESTIC_PASSWORD'] = $Phrase
    return $e
}

function Get-ResticRepoArg {
    if ($null -ne $script:Conn -and $script:Conn.Mode -eq 'local') { return $script:Conn.Path }
    return ('rclone:RMHZ:' + $script:Settings.repoPfad)
}

# ---- Lokale Quelle (erweitert): Sicherung auf einem Netzlaufwerk, z. B. einem Backup-NAS ----------
# "restic/photo" auf der Quelle 192.0.2.10 wird zu \\192.0.2.10\restic\photo
function Get-LocalRepoPath([string]$HostName, [string]$Folder) {
    return ('\\' + $HostName + '\' + ($Folder -replace '/', '\'))
}

function Test-SourceReachable([string]$HostName) {
    $client = New-Object System.Net.Sockets.TcpClient
    try { return ($client.ConnectAsync($HostName, 445).Wait(5000) -and $client.Connected) }
    catch { return $false }
    finally { $client.Close() }
}

function Test-ResticRepo([string]$Path) {
    foreach ($part in @('config', 'keys', 'snapshots', 'data')) {
        if (-not (Test-Path -LiteralPath (Join-Path $Path $part) -ErrorAction SilentlyContinue)) { return $false }
    }
    return $true
}

function Disconnect-Local {
    if ($script:NetShare) {
        try { (New-Object -ComObject WScript.Network).RemoveNetworkDrive($script:NetShare, $true) } catch { }
        $script:NetShare = $null
    }
}

# Gibt '' zurück, wenn dort eine restic-Sicherung liegt, sonst eine Meldung
function Connect-Local([string]$HostName, [string]$User, [string]$Pass, [scriptblock]$Status) {
    $folder = $script:Settings.repoPfad -replace '\\', '/'
    if ($HostName -notmatch '^[A-Za-z0-9][A-Za-z0-9.-]*$') { return 'Bitte nur die IP-Adresse oder den Namen eingeben, ohne Schrägstriche, z. B. 192.168.1.20.' }
    if ($folder -eq '' -or $folder -match '(^|/)\.\.(/|$)|[:*?"<>|]') { return 'Der Ordner der Sicherung sieht nicht richtig aus, z. B. restic/photo.' }

    & $Status ('Quelle wird gesucht: ' + $HostName + ' ...')
    if (-not (Test-SourceReachable $HostName)) { return 'Unter dieser Adresse antwortet keine Dateifreigabe. Ist das Gerät eingeschaltet und bist du im selben Netzwerk?' }

    $share = '\\' + $HostName + '\' + ($folder -split '/')[0]
    $why = ''
    if ($User -ne '') {
        & $Status 'Anmeldung an der Freigabe ...'
        Disconnect-Local
        try {
            # ohne Laufwerksbuchstaben; das Passwort erscheint auf keiner Befehlszeile
            (New-Object -ComObject WScript.Network).MapNetworkDrive('', $share, $false, $User, $Pass)
            $script:NetShare = $share
        } catch {
            $why = $_.Exception.Message.Trim()
            Write-Log ('Anmeldung an der Freigabe: ' + $why)
        }
    }
    if (-not (Test-Path -LiteralPath $share -ErrorAction SilentlyContinue)) { return ('Kein Zugriff auf ' + $share + '. Bitte prüfe Benutzername und Passwort der Freigabe (oder öffne sie einmal im Explorer und melde dich dort an).' + $(if ($why) { ' Meldung von Windows: ' + $why })) }

    & $Status 'Es wird geprüft, ob dort eine Sicherung liegt ...'
    $path = Get-LocalRepoPath $HostName $folder
    if (-not (Test-ResticRepo $path)) {
        $msg = 'Unter ' + $path + ' liegt keine restic-Sicherung.'
        $parent = Split-Path -Parent $path
        if (-not $parent) { $parent = $share }
        $found = @(Get-ChildItem -LiteralPath $parent -Directory -ErrorAction SilentlyContinue | Where-Object { Test-ResticRepo $_.FullName } | ForEach-Object { $_.Name })
        if ($found.Count -gt 0) { $msg += ' Sicherungen daneben: ' + ($found -join ', ') + '.' }
        return $msg
    }
    $script:Conn = @{ Mode = 'local'; Env = @{}; Path = $path }
    Write-Log 'Verbindung ok: lokale Quelle'
    return ''
}

# Argumente für die Liste der Stände; der Tag gehört zum Eintrag mit demselben Ordner
function Get-SnapshotArgs {
    $cmd = @('snapshots', '--json', '--no-lock', '-r', (Get-ResticRepoArg))
    $entry = @($script:Backups | Where-Object { $_.Repo -eq $script:Settings.repoPfad })
    if ($entry.Count -gt 0 -and $entry[0].Tag) { $cmd += @('--tag', $entry[0].Tag) }
    return $cmd
}

function Connect-Backup {
    param([string]$User, [string]$Pass, [string]$Phrase, [scriptblock]$Status, [string]$NasHost = '')

    $User = $User.Trim()
    $script:Conn = $null
    if ($NasHost -ne '') {
        $problem = Connect-Local $NasHost $User $Pass $Status
        if ($problem -ne '') { return @{ Ok = $false; Message = $problem } }
        return (Read-Snapshots $Phrase $Status)
    }
    if ($User -notmatch '^u\d+(-sub\d+)?$') {
        return @{ Ok = $false; Message = 'Der Benutzername sieht nicht richtig aus. Er beginnt mit "u", dann Ziffern, z. B. u123456-sub2. Bitte vom Notfallblatt abschreiben.' }
    }
    $keys = @(Get-HostKeys)
    if ($keys.Count -gt 0) {
        if ($script:KnownHostsFile -and (Test-Path -LiteralPath $script:KnownHostsFile)) { Remove-Item -LiteralPath $script:KnownHostsFile -Force -ErrorAction SilentlyContinue }
        $script:KnownHostsFile = New-KnownHostsFile ($User + '.your-storagebox.de') $keys
    }

    & $Status 'Passwort wird vorbereitet ...'
    $obs = Invoke-Native -Exe $script:Rclone -Arguments @('obscure', '--', $Pass) -EnvVars @{ PATH = $script:BinDir + ';' + $env:PATH } -TimeoutSec 20
    $obscured = ($obs.Output | Select-Object -First 1)
    if ($obs.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($obscured)) {
        Write-Log ('rclone obscure fehlgeschlagen: ' + $obs.Error)
        return @{ Ok = $false; Message = 'Das Programm rclone konnte nicht gestartet werden. Wurde das ZIP vollständig entpackt? Eventuell blockiert Windows die Datei bin\rclone.exe (Rechtsklick > Eigenschaften > Zulassen).' }
    }

    $modes = @('webdav-owncloud', 'webdav-other')
    if ($keys.Count -gt 0) { $modes += @('sftp-23', 'sftp-22') }

    $reasons = New-Object System.Collections.Generic.List[string]
    $authFailed = $false
    $notFound = $false
    $davOff = $false
    foreach ($mode in $modes) {
        & $Status ('Verbindung wird geprüft: ' + (Get-ModeName $mode) + ' ...')
        $e = New-RcloneEnv $mode $User $obscured
        $lsArgs = @('lsf', ('RMHZ:' + $script:Settings.repoPfad), '--max-depth', '1', '--contimeout', '10s', '--timeout', '25s', '--retries', '1', '--low-level-retries', '1')
        $r = Invoke-Native -Exe $script:Rclone -Arguments $lsArgs -EnvVars $e -TimeoutSec 60
        if ($script:CancelRequested) { return @{ Ok = $false; Message = 'Abgebrochen.' } }
        $names = @($r.Output | ForEach-Object { $_.Trim() })
        if ($r.ExitCode -eq 0 -and ($names -contains 'config')) {
            $script:Conn = @{ Mode = $mode; Env = $e }
            Write-Log ('Verbindung ok: ' + $mode)
            break
        }
        $errText = ($r.Error -split "`n" | Where-Object { $_.Trim() -ne '' } | Select-Object -Last 1)
        Write-Log ('Verbindung ' + $mode + ' fehlgeschlagen (Code ' + $r.ExitCode + '): ' + $errText)
        if ($r.ExitCode -eq 0 -and -not ($names -contains 'config')) { $notFound = $true }
        if ($errText -match '401|403|authenticat|unauthori|permission denied|login') { $authFailed = $true }
        if ($errText -match '405|Method Not Allowed') { $davOff = $true }
        if ($errText -match 'not found|404|directory not found') { $notFound = $true }
        $reasons.Add((Get-ModeName $mode) + ': ' + $errText)
    }
    if ($null -eq $script:Conn) {
        if ($authFailed) { return @{ Ok = $false; Message = 'Benutzername oder Passwort der Storage Box stimmen nicht. Bitte genau vom Notfallblatt abschreiben (Groß-/Kleinschreibung beachten).' } }
        if ($davOff -and -not $notFound) { Write-Log 'WebDAV nicht aktiv (405)' }
        if ($notFound) { return @{ Ok = $false; Message = 'Die Sicherung wurde auf dem Server nicht gefunden. Im Feld "Erweitert" kann der Ordner angepasst werden. Bitte frage die Person auf dem Notfallblatt.' } }
        return @{ Ok = $false; Message = ('Es kam keine Verbindung zustande. Bitte prüfe das Internet. Tipp: Verbinde den Laptop mit dem Hotspot deines Handys, manche öffentlichen WLANs blockieren die Verbindung.' + "`r`n`r`n" + 'Technische Details stehen in: ' + $script:LogFile) }
    }

    return (Read-Snapshots $Phrase $Status)
}

function Read-Snapshots([string]$Phrase, [scriptblock]$Status) {
    & $Status 'Passphrase wird geprüft und Sicherungen werden gelesen ...'
    $res = Invoke-Native -Exe $script:Restic -Arguments (Get-SnapshotArgs) -EnvVars (Get-ResticEnv $Phrase) -TimeoutSec 180
    if ($script:CancelRequested) { return @{ Ok = $false; Message = 'Abgebrochen.' } }
    if ($res.ExitCode -ne 0) {
        Write-Log ('restic snapshots fehlgeschlagen: ' + $res.Error)
        $local = ($script:Conn.Mode -eq 'local')
        $script:Conn = $null
        if ($local -and $res.Error -match 'wrong password|no key found') {
            return @{ Ok = $false; Message = 'Das Passwort der Sicherung stimmt nicht. Eine lokale Sicherung hat ein eigenes Passwort, nicht die Passphrase vom Notfallblatt.' }
        }
        if ($res.Error -match 'wrong password|no key found') {
            return @{ Ok = $false; Message = 'Die Passphrase stimmt nicht. Bitte vom Notfallblatt abschreiben: alle Wörter, mit den Trennzeichen, die dort stehen.' }
        }
        return @{ Ok = $false; Message = ('Die Sicherung konnte nicht gelesen werden.' + "`r`n`r`n" + 'Technische Details stehen in: ' + $script:LogFile) }
    }
    try {
        # erst zuweisen: PowerShell 5.1 gibt die JSON-Liste sonst als EIN Element weiter
        $parsed = ($res.Output -join "`n") | ConvertFrom-Json
        $snaps = @($parsed)
    } catch {
        return @{ Ok = $false; Message = 'Die Antwort der Sicherung konnte nicht gelesen werden.' }
    }
    if ($snaps.Count -eq 0) { return @{ Ok = $false; Message = 'In der Sicherung gibt es keine Stände (Snapshots).' } }

    $list = @()
    foreach ($s in $snaps) {
        $ts = [string]$s.time
        $ts = $ts -replace '(\.\d{1,7})\d*', '$1'
        $dt = [DateTimeOffset]::Parse($ts, [System.Globalization.CultureInfo]::InvariantCulture)
        $root = [string](@($s.paths)[0])
        $list += [pscustomobject]@{
            Id   = [string]$s.id
            Time = $dt
            Root = $root
            Text = ($dt.ToLocalTime().ToString('dd.MM.yyyy HH:mm') + ' Uhr   (' + [string]$s.short_id + ')')
        }
    }
    $script:Snaps = @($list | Sort-Object -Property Time -Descending)
    return @{ Ok = $true; Message = '' }
}

# Auflistung eines Ordners im Backup (nur direkte Unterelemente)
function Get-BackupChildren([string]$Path) {
    $res = Invoke-Native -Exe $script:Restic -Arguments @('ls', '--json', '--no-lock', '-r', (Get-ResticRepoArg), $script:SnapId, $Path) -EnvVars (Get-ResticEnv $script:PhraseValue) -TimeoutSec 180
    if ($res.ExitCode -ne 0) {
        Write-Log ('restic ls fehlgeschlagen: ' + $res.Error)
        throw 'Der Ordner konnte nicht gelesen werden. Bitte prüfe die Internetverbindung.'
    }
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($line in $res.Output) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $o = $line | ConvertFrom-Json
        if ($o.message_type -ne 'node') { continue }
        if ([string]$o.path -eq $Path) { continue }
        if ($o.type -ne 'dir' -and $o.type -ne 'file') { continue }
        $size = 0
        if ($o.type -eq 'file' -and $null -ne $o.PSObject.Properties['size']) { $size = [double]$o.size }
        $items.Add([pscustomobject]@{ Name = [string]$o.name; Path = [string]$o.path; Type = [string]$o.type; Size = $size })
    }
    return @($items | Sort-Object -Property @{ Expression = { if ($_.Type -eq 'dir') { 0 } else { 1 } } }, @{ Expression = { $_.Name.ToLowerInvariant() } })
}

# Dateinamen für restic --include schützen (Platzhalter * ? [ wortwörtlich nehmen)
function ConvertTo-IncludePattern([string]$Name) {
    $s = $Name.Replace('[', '[[]')
    $s = $s.Replace('*', '[*]')
    $s = $s.Replace('?', '[?]')
    return $s
}

# ----------------------------------------------------------------------------------------------
# Oberfläche
# ----------------------------------------------------------------------------------------------
$fontNormal = New-Object System.Drawing.Font('Segoe UI', 10)
$fontSmall  = New-Object System.Drawing.Font('Segoe UI', 9)
$fontTitle  = New-Object System.Drawing.Font('Segoe UI', 18, [System.Drawing.FontStyle]::Bold)
$fontMono   = New-Object System.Drawing.Font('Consolas', 9)
$colorAccent = [System.Drawing.Color]::FromArgb(0, 102, 180)

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Dateien wiederherstellen'
$form.Size = New-Object System.Drawing.Size(900, 700)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.Font = $fontNormal
$form.BackColor = [System.Drawing.Color]::White

$script:Form = $form

$header = New-Object System.Windows.Forms.Panel
$header.Location = New-Object System.Drawing.Point(0, 0)
$header.Size = New-Object System.Drawing.Size(900, 80)
$header.BackColor = $colorAccent
$form.Controls.Add($header)

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = 'Dateien wiederherstellen'
$lblTitle.Font = $fontTitle
$lblTitle.ForeColor = [System.Drawing.Color]::White
$lblTitle.Location = New-Object System.Drawing.Point(24, 12)
$lblTitle.AutoSize = $true
$header.Controls.Add($lblTitle)

$lblStep = New-Object System.Windows.Forms.Label
$lblStep.Font = $fontSmall
$lblStep.ForeColor = [System.Drawing.Color]::White
$lblStep.Location = New-Object System.Drawing.Point(28, 52)
$lblStep.AutoSize = $true
$header.Controls.Add($lblStep)

function New-Page {
    $p = New-Object System.Windows.Forms.Panel
    $p.Location = New-Object System.Drawing.Point(24, 96)
    $p.Size = New-Object System.Drawing.Size(844, 490)
    $p.Visible = $false
    $form.Controls.Add($p)
    return $p
}

function New-Label([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H, [bool]$Small = $false) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text
    $l.Location = New-Object System.Drawing.Point($X, $Y)
    $l.Size = New-Object System.Drawing.Size($W, $H)
    if ($Small) { $l.Font = $fontSmall; $l.ForeColor = [System.Drawing.Color]::DimGray }
    return $l
}

# ---- Seite 1: Anmeldung -----------------------------------------------------------------------
$page1 = New-Page
$page1.Controls.Add((New-Label ("Willkommen! Hier holst du Dateien aus der Sicherung zurück.`r`n`r`nDazu brauchst du die drei Angaben vom Notfallblatt (Umschlag). Tippe sie bitte genau so ein, wie sie dort stehen.") 0 4 830 80))

$lblUser = New-Label 'Benutzername der Storage Box (beginnt mit u):' 0 100 600 24
$page1.Controls.Add($lblUser)
$txtUser = New-Object System.Windows.Forms.TextBox
$txtUser.Location = New-Object System.Drawing.Point(0, 126); $txtUser.Size = New-Object System.Drawing.Size(420, 28)
$page1.Controls.Add($txtUser)

$lblPass = New-Label 'Passwort der Storage Box:' 0 168 600 24
$page1.Controls.Add($lblPass)
$txtPass = New-Object System.Windows.Forms.TextBox
$txtPass.Location = New-Object System.Drawing.Point(0, 194); $txtPass.Size = New-Object System.Drawing.Size(420, 28)
$txtPass.UseSystemPasswordChar = $true
$page1.Controls.Add($txtPass)

$lblPhrase = New-Label 'Passphrase der Sicherung (die Wörter):' 0 236 600 24
$page1.Controls.Add($lblPhrase)
$txtPhrase = New-Object System.Windows.Forms.TextBox
$txtPhrase.Location = New-Object System.Drawing.Point(0, 262); $txtPhrase.Size = New-Object System.Drawing.Size(780, 28)
$txtPhrase.UseSystemPasswordChar = $true
$page1.Controls.Add($txtPhrase)

$chkShow = New-Object System.Windows.Forms.CheckBox
$chkShow.Text = 'Eingaben anzeigen'
$chkShow.Location = New-Object System.Drawing.Point(0, 300); $chkShow.Size = New-Object System.Drawing.Size(260, 26)
$page1.Controls.Add($chkShow)
$chkShow.Add_CheckedChanged({
    $script:TxtPass.UseSystemPasswordChar = -not $script:ChkShow.Checked
    $script:TxtPhrase.UseSystemPasswordChar = -not $script:ChkShow.Checked
})

$lblBackup = New-Label 'Was wiederherstellen?' 300 303 150 24
$cmbBackup = New-Object System.Windows.Forms.ComboBox
$cmbBackup.DropDownStyle = 'DropDownList'
$cmbBackup.Location = New-Object System.Drawing.Point(450, 299); $cmbBackup.Size = New-Object System.Drawing.Size(330, 28)
foreach ($bk in $script:Backups) { [void]$cmbBackup.Items.Add($bk.Name) }
if ($cmbBackup.Items.Count -gt 0) { $cmbBackup.SelectedIndex = 0 }
$lblBackup.Visible = ($script:Backups.Count -gt 1)
$cmbBackup.Visible = ($script:Backups.Count -gt 1)
$page1.Controls.Add($lblBackup)
$page1.Controls.Add($cmbBackup)
$cmbBackup.Add_SelectedIndexChanged({
    $i = $script:CmbBackup.SelectedIndex
    if ($i -ge 0 -and $i -lt $script:Backups.Count) { $script:TxtRepo.Text = $script:Backups[$i].Repo }
})

$chkAdv = New-Object System.Windows.Forms.CheckBox
$chkAdv.Text = 'Erweitert (nur nach Anweisung)'
$chkAdv.Location = New-Object System.Drawing.Point(0, 330); $chkAdv.Size = New-Object System.Drawing.Size(320, 26)
$page1.Controls.Add($chkAdv)

$lblRepo = New-Label 'Ordner der Sicherung auf dem Server:' 0 362 400 24
$lblRepo.Visible = $false
$page1.Controls.Add($lblRepo)
$txtRepo = New-Object System.Windows.Forms.TextBox
$txtRepo.Location = New-Object System.Drawing.Point(0, 388); $txtRepo.Size = New-Object System.Drawing.Size(420, 28)
$txtRepo.Text = $script:Settings.repoPfad
$txtRepo.Visible = $false
$page1.Controls.Add($txtRepo)
$chkAdv.Add_CheckedChanged({
    $script:LblRepo.Visible = $script:ChkAdv.Checked
    $script:TxtRepo.Visible = $script:ChkAdv.Checked
    $script:ChkLocal.Visible = $script:ChkAdv.Checked
    if (-not $script:ChkAdv.Checked) { $script:ChkLocal.Checked = $false }
})

$chkLocal = New-Object System.Windows.Forms.CheckBox
$chkLocal.Text = 'Lokale Quelle (Netzlaufwerk)'
$chkLocal.Location = New-Object System.Drawing.Point(450, 330); $chkLocal.Size = New-Object System.Drawing.Size(330, 26)
$chkLocal.Visible = $false
$page1.Controls.Add($chkLocal)

$lblHost = New-Label 'IP-Adresse oder Name der Quelle:' 450 362 380 24
$lblHost.Visible = $false
$page1.Controls.Add($lblHost)
$txtHost = New-Object System.Windows.Forms.TextBox
$txtHost.Location = New-Object System.Drawing.Point(450, 388); $txtHost.Size = New-Object System.Drawing.Size(330, 28)
$txtHost.Visible = $false
$page1.Controls.Add($txtHost)
$chkLocal.Add_CheckedChanged({
    $on = $script:ChkLocal.Checked
    $script:LblHost.Visible = $on
    $script:TxtHost.Visible = $on
    if ($on) {
        $script:LblUser.Text = 'Benutzername der Freigabe (leer: Windows-Anmeldung):'
        $script:LblPass.Text = 'Passwort der Freigabe:'
        $script:LblPhrase.Text = 'Passwort der lokalen Sicherung (restic):'
    } else {
        $script:LblUser.Text = 'Benutzername der Storage Box (beginnt mit u):'
        $script:LblPass.Text = 'Passwort der Storage Box:'
        $script:LblPhrase.Text = 'Passphrase der Sicherung (die Wörter):'
    }
})

$lblStatus1 = New-Label '' 0 430 830 52
$lblStatus1.ForeColor = $colorAccent
$page1.Controls.Add($lblStatus1)

# ---- Seite 2: Auswahl ---------------------------------------------------------------------------
$page2 = New-Page
$page2.Controls.Add((New-Label 'Stand der Sicherung (neuester zuerst):' 0 4 400 24))
$cmbSnap = New-Object System.Windows.Forms.ComboBox
$cmbSnap.DropDownStyle = 'DropDownList'
$cmbSnap.Location = New-Object System.Drawing.Point(0, 30); $cmbSnap.Size = New-Object System.Drawing.Size(520, 28)
$page2.Controls.Add($cmbSnap)

$page2.Controls.Add((New-Label 'Setze einen Haken bei allen Ordnern oder Dateien, die zurückkommen sollen. Ordner lassen sich mit dem kleinen Pfeil öffnen.' 0 66 830 24 $true))

$tree = New-Object System.Windows.Forms.TreeView
$tree.Location = New-Object System.Drawing.Point(0, 94); $tree.Size = New-Object System.Drawing.Size(840, 330)
$tree.CheckBoxes = $true
$tree.HideSelection = $false
$page2.Controls.Add($tree)

$lblSel = New-Label '' 0 432 830 24
$page2.Controls.Add($lblSel)

# ---- Seite 3: Ziel ------------------------------------------------------------------------------
$page3 = New-Page
$page3.Controls.Add((New-Label ("Wohin sollen die Dateien kopiert werden?`r`nWähle einen neuen, leeren Ordner auf einer Festplatte mit genug freiem Platz.") 0 4 830 60))
$txtTarget = New-Object System.Windows.Forms.TextBox
$txtTarget.Location = New-Object System.Drawing.Point(0, 80); $txtTarget.Size = New-Object System.Drawing.Size(640, 28)
$page3.Controls.Add($txtTarget)
$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Text = 'Ordner wählen ...'
$btnBrowse.Location = New-Object System.Drawing.Point(654, 78); $btnBrowse.Size = New-Object System.Drawing.Size(170, 32)
$page3.Controls.Add($btnBrowse)
$lblFree = New-Label '' 0 120 830 28 $true
$page3.Controls.Add($lblFree)
$lblSummary = New-Label '' 0 160 830 200
$page3.Controls.Add($lblSummary)

# ---- Seite 4: Wiederherstellung -------------------------------------------------------------------
$page4 = New-Page
$lblRun = New-Label 'Die Dateien werden zurückgeholt ...' 0 4 830 28
$page4.Controls.Add($lblRun)
$bar = New-Object System.Windows.Forms.ProgressBar
$bar.Location = New-Object System.Drawing.Point(0, 38); $bar.Size = New-Object System.Drawing.Size(840, 26)
$bar.Minimum = 0; $bar.Maximum = 1000
$page4.Controls.Add($bar)
$lblRunInfo = New-Label '' 0 70 830 26 $true
$page4.Controls.Add($lblRunInfo)
$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Multiline = $true; $txtLog.ReadOnly = $true; $txtLog.ScrollBars = 'Vertical'
$txtLog.Font = $fontMono
$txtLog.Location = New-Object System.Drawing.Point(0, 102); $txtLog.Size = New-Object System.Drawing.Size(840, 330)
$page4.Controls.Add($txtLog)
$btnOpen = New-Object System.Windows.Forms.Button
$btnOpen.Text = 'Zielordner öffnen'
$btnOpen.Location = New-Object System.Drawing.Point(0, 442); $btnOpen.Size = New-Object System.Drawing.Size(220, 36)
$btnOpen.Visible = $false
$page4.Controls.Add($btnOpen)

# ---- Untere Knöpfe ---------------------------------------------------------------------------------
$btnHelp = New-Object System.Windows.Forms.Button
$btnHelp.Text = 'Hilfe'
$btnHelp.Location = New-Object System.Drawing.Point(24, 610); $btnHelp.Size = New-Object System.Drawing.Size(110, 38)
$form.Controls.Add($btnHelp)

$btnBack = New-Object System.Windows.Forms.Button
$btnBack.Text = 'Zurück'
$btnBack.Location = New-Object System.Drawing.Point(480, 610); $btnBack.Size = New-Object System.Drawing.Size(120, 38)
$form.Controls.Add($btnBack)

$btnNext = New-Object System.Windows.Forms.Button
$btnNext.Text = 'Weiter'
$btnNext.Location = New-Object System.Drawing.Point(610, 610); $btnNext.Size = New-Object System.Drawing.Size(150, 38)
$btnNext.BackColor = $colorAccent
$btnNext.ForeColor = [System.Drawing.Color]::White
$btnNext.FlatStyle = 'Flat'
$form.Controls.Add($btnNext)

$btnCancel = New-Object System.Windows.Forms.Button
$btnCancel.Text = 'Beenden'
$btnCancel.Location = New-Object System.Drawing.Point(770, 610); $btnCancel.Size = New-Object System.Drawing.Size(100, 38)
$form.Controls.Add($btnCancel)

# Controls für Ereignisbehandlung im Skript-Scope erreichbar machen
$script:TxtUser = $txtUser; $script:TxtPass = $txtPass; $script:TxtPhrase = $txtPhrase
$script:CmbBackup = $cmbBackup; $script:ChkShow = $chkShow; $script:ChkAdv = $chkAdv; $script:LblRepo = $lblRepo; $script:TxtRepo = $txtRepo
$script:ChkLocal = $chkLocal; $script:LblHost = $lblHost; $script:TxtHost = $txtHost
$script:LblUser = $lblUser; $script:LblPass = $lblPass; $script:LblPhrase = $lblPhrase
$script:LblStatus1 = $lblStatus1; $script:CmbSnap = $cmbSnap; $script:Tree = $tree; $script:LblSel = $lblSel
$script:TxtTarget = $txtTarget; $script:LblFree = $lblFree; $script:LblSummary = $lblSummary
$script:LblRun = $lblRun; $script:Bar = $bar; $script:LblRunInfo = $lblRunInfo; $script:TxtLog = $txtLog
$script:BtnOpen = $btnOpen; $script:BtnBack = $btnBack; $script:BtnNext = $btnNext; $script:BtnCancel = $btnCancel
$script:BtnHelp = $btnHelp; $script:BtnBrowse = $btnBrowse
$script:Pages = @($page1, $page2, $page3, $page4)
$script:LblStep = $lblStep

function Show-Page([int]$N) {
    $script:Page = $N
    for ($i = 0; $i -lt $script:Pages.Count; $i++) { $script:Pages[$i].Visible = (($i + 1) -eq $N) }
    switch ($N) {
        1 { $script:LblStep.Text = 'Schritt 1 von 4: Anmelden'; $script:BtnBack.Visible = $false; $script:BtnNext.Visible = $true; $script:BtnNext.Text = 'Verbindung testen'; $script:BtnCancel.Text = 'Beenden' }
        2 { $script:LblStep.Text = 'Schritt 2 von 4: Auswählen'; $script:BtnBack.Visible = $true; $script:BtnNext.Visible = $true; $script:BtnNext.Text = 'Weiter'; $script:BtnCancel.Text = 'Beenden' }
        3 { $script:LblStep.Text = 'Schritt 3 von 4: Zielordner'; $script:BtnBack.Visible = $true; $script:BtnNext.Visible = $true; $script:BtnNext.Text = 'Starten'; $script:BtnCancel.Text = 'Beenden' }
        4 { $script:LblStep.Text = 'Schritt 4 von 4: Wiederherstellen'; $script:BtnBack.Visible = $false; $script:BtnNext.Visible = $false; $script:BtnCancel.Text = 'Abbrechen' }
    }
}

function Set-Busy([bool]$On) {
    $script:Busy = $On
    if ($On) { $script:CancelRequested = $false }
    $script:BtnNext.Enabled = -not $On
    $script:BtnBack.Enabled = -not $On
    $script:BtnBrowse.Enabled = -not $On
    $script:Form.UseWaitCursor = $On
    if ($On) { $script:BtnCancel.Enabled = $true }
}

# ---- Baum (Ordnerauswahl) ---------------------------------------------------------------------------
function New-TreeNode($Item) {
    $text = $Item.Name
    if ($Item.Type -eq 'file') { $text = $Item.Name + '   (' + (Format-Size $Item.Size) + ')' }
    $n = New-Object System.Windows.Forms.TreeNode($text)
    $n.Tag = [pscustomobject]@{ Path = $Item.Path; Type = $Item.Type; Name = $Item.Name; Loaded = ($Item.Type -eq 'file'); Size = $Item.Size }
    if ($Item.Type -eq 'dir') { [void]$n.Nodes.Add((New-Object System.Windows.Forms.TreeNode('...'))) }
    return $n
}

function Import-TreeChildren($Node) {
    $info = $Node.Tag
    if ($info.Loaded) { return }
    $info.Loaded = $true
    $Node.Nodes.Clear()
    $kids = @(Get-BackupChildren $info.Path)
    $script:Tree.BeginUpdate()
    $script:SuppressCheck = $true
    foreach ($k in $kids) {
        $child = New-TreeNode $k
        $child.Checked = $Node.Checked
        [void]$Node.Nodes.Add($child)
    }
    $script:SuppressCheck = $false
    $script:Tree.EndUpdate()
    if ($kids.Count -eq 0) {
        $empty = New-Object System.Windows.Forms.TreeNode('(leer)')
        $empty.ForeColor = [System.Drawing.Color]::Gray
        $empty.Tag = $null
        [void]$Node.Nodes.Add($empty)
    }
}

function Set-ChildrenChecked($Node, [bool]$Value) {
    foreach ($c in $Node.Nodes) {
        $c.Checked = $Value
        if ($c.Nodes.Count -gt 0) { Set-ChildrenChecked $c $Value }
    }
}

function Get-CheckedItems {
    # oberste angehakte Elemente; Kinder angehakter Ordner zählen nicht extra
    $result = New-Object System.Collections.Generic.List[object]
    $walk = $null
    $walk = {
        param($nodes)
        foreach ($n in $nodes) {
            if ($null -eq $n.Tag) { continue }
            if ($n.Checked) { $result.Add($n.Tag) }
            elseif ($n.Nodes.Count -gt 0) { & $walk $n.Nodes }
        }
    }
    & $walk $script:Tree.Nodes
    # nicht @($result): Windows PowerShell 5.1 wirft dabei "Argument types do not match"
    return $result.ToArray()
}

function Update-SelectionLabel {
    $items = @(Get-CheckedItems)
    if ($items.Count -eq 0) { $script:LblSel.Text = 'Noch nichts ausgewählt.' }
    elseif ($items.Count -eq 1) { $script:LblSel.Text = '1 Auswahl: ' + $items[0].Name }
    else { $script:LblSel.Text = [string]$items.Count + ' Elemente ausgewählt.' }
}

$tree.Add_BeforeExpand({
    param($sender, $e)
    try {
        if ($script:Busy) { $e.Cancel = $true; return }
        $info = $e.Node.Tag
        if ($null -ne $info -and -not $info.Loaded) {
            Set-Busy $true
            try { Import-TreeChildren $e.Node } finally { Set-Busy $false }
        }
    } catch {
        $e.Cancel = $true
        Write-Log ('Fehler beim Öffnen: ' + $_.Exception.Message)
        Show-Message ('Der Ordner konnte nicht geöffnet werden.' + "`r`n`r`n" + $_.Exception.Message) 'Fehler' 'Warning'
    }
})

$tree.Add_AfterCheck({
    param($sender, $e)
    if ($script:SuppressCheck) { return }
    $script:SuppressCheck = $true
    try { Set-ChildrenChecked $e.Node $e.Node.Checked } finally { $script:SuppressCheck = $false }
    Update-SelectionLabel
})

function Initialize-Tree {
    $script:Tree.Nodes.Clear()
    $script:SnapId = $script:Snaps[$script:CmbSnap.SelectedIndex].Id
    $script:SnapRoot = $script:Snaps[$script:CmbSnap.SelectedIndex].Root
    $rootItem = [pscustomobject]@{ Name = 'Alles'; Path = $script:SnapRoot; Type = 'dir'; Size = 0 }
    $rootNode = New-TreeNode $rootItem
    $rootNode.NodeFont = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
    [void]$script:Tree.Nodes.Add($rootNode)
    Update-SelectionLabel
    Set-Busy $true
    try {
        Import-TreeChildren $rootNode
    } finally { Set-Busy $false }
    $rootNode.Expand()
}

$cmbSnap.Add_SelectedIndexChanged({
    if ($script:Page -eq 2 -and $script:CmbSnap.SelectedIndex -ge 0 -and -not $script:Busy) {
        try { Initialize-Tree } catch { Show-Message $_.Exception.Message 'Fehler' 'Warning' }
    }
})

# ---- Zielordner -------------------------------------------------------------------------------------
function Update-FreeSpace {
    $t = $script:TxtTarget.Text.Trim()
    $script:LblFree.Text = ''
    try {
        if ($t.Length -ge 2 -and $t[1] -eq ':') {
            $di = New-Object System.IO.DriveInfo($t.Substring(0, 1))
            $script:LblFree.Text = 'Freier Platz auf Laufwerk ' + $t.Substring(0, 1).ToUpper() + ': ' + (Format-Size $di.AvailableFreeSpace)
        }
    } catch { }
}

$btnBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Wähle den Ordner, in den die Dateien kopiert werden sollen (am besten einen neuen, leeren Ordner).'
    $dlg.ShowNewFolderButton = $true
    if ($dlg.ShowDialog() -eq 'OK') { $script:TxtTarget.Text = $dlg.SelectedPath; Update-FreeSpace }
})
$txtTarget.Add_TextChanged({ Update-FreeSpace })

# ---- Wiederherstellung ----------------------------------------------------------------------------
function Add-LogLine([string]$Text) {
    $script:TxtLog.AppendText($Text + "`r`n")
    Write-Log $Text
}

function Get-RelativeWindowsPath([string]$Path) {
    $root = $script:SnapRoot.TrimEnd('/')
    $rel = $Path
    if ($Path.StartsWith($root + '/')) { $rel = $Path.Substring($root.Length + 1) }
    elseif ($Path -eq $root) { $rel = '' }
    return ($rel -replace '/', '\')
}

function Start-Restore {
    $items = @(Get-CheckedItems)
    $target = $script:TxtTarget.Text.Trim().TrimEnd('\')
    $script:RestoreDone = $false
    $script:CancelRequested = $false
    $script:TxtLog.Clear()
    $script:BtnOpen.Visible = $false
    $script:Bar.Style = 'Continuous'
    $script:Bar.Value = 0
    Show-Page 4
    Set-Busy $true
    $script:BtnNext.Visible = $false
    $script:BtnBack.Visible = $false
    $problems = 0
    $done = 0
    $totalItems = $items.Count
    $bytesTotal = [double]0
    try {
        Add-LogLine ('Ziel: ' + $target)
        Add-LogLine ('Verbindung: ' + (Get-ModeName $script:Conn.Mode))
        for ($i = 0; $i -lt $totalItems; $i++) {
            $it = $items[$i]
            $rel = Get-RelativeWindowsPath $it.Path
            $label = $it.Name
            $script:LblRun.Text = 'Teil ' + ($i + 1) + ' von ' + $totalItems + ': ' + $label
            Add-LogLine ('--- ' + $label)
            if ($it.Type -eq 'dir') {
                $dest = $target
                if ($rel -ne '') { $dest = Join-Path $target $rel }
                $rArgs = @('restore', ($script:SnapId + ':' + $it.Path), '--target', $dest, '--json', '--no-lock', '-r', (Get-ResticRepoArg))
            } else {
                $parent = $it.Path.Substring(0, $it.Path.LastIndexOf('/'))
                if ($parent -eq '') { $parent = '/' }
                $relParent = Get-RelativeWindowsPath $parent
                $dest = $target
                if ($relParent -ne '') { $dest = Join-Path $target $relParent }
                $rArgs = @('restore', ($script:SnapId + ':' + $parent), '--target', $dest, '--include', ('/' + (ConvertTo-IncludePattern $it.Name)), '--json', '--no-lock', '-r', (Get-ResticRepoArg))
            }
            $idx = $i
            $onLine = {
                param($line)
                if ([string]::IsNullOrWhiteSpace($line)) { return }
                try { $o = $line | ConvertFrom-Json } catch { return }
                $mt = [string]$o.message_type
                if ($mt -eq 'status' -and $null -ne $o.PSObject.Properties['percent_done']) {
                    $pct = [double]$o.percent_done
                    $v = [int]((($idx + $pct) / [double]$totalItems) * 1000)
                    if ($v -gt 1000) { $v = 1000 }
                    if ($v -lt 0) { $v = 0 }
                    $script:Bar.Value = $v
                    $info = ('{0:N1} %' -f ($pct * 100))
                    if ($null -ne $o.PSObject.Properties['files_restored'] -and $null -ne $o.PSObject.Properties['total_files']) {
                        $info += '   -   ' + [string]$o.files_restored + ' von ' + [string]$o.total_files + ' Dateien'
                    }
                    if ($null -ne $o.PSObject.Properties['bytes_restored']) { $info += '   -   ' + (Format-Size ([double]$o.bytes_restored)) }
                    $script:LblRunInfo.Text = $info
                } elseif ($mt -eq 'error') {
                    $msg = ''
                    if ($null -ne $o.PSObject.Properties['item']) { $msg = [string]$o.item }
                    $script:TxtLog.AppendText('Problem bei: ' + $msg + "`r`n")
                    Write-Log ('restore error: ' + $line)
                } elseif ($mt -eq 'summary') {
                    $msg = 'Fertig: ' + [string]$o.files_restored + ' Dateien'
                    if ($null -ne $o.PSObject.Properties['bytes_restored']) { $msg += ', ' + (Format-Size ([double]$o.bytes_restored)) }
                    $script:TxtLog.AppendText($msg + "`r`n")
                    Write-Log ('restore summary: ' + $line)
                }
            }
            $r = Invoke-Native -Exe $script:Restic -Arguments $rArgs -EnvVars (Get-ResticEnv $script:PhraseValue) -OnLine $onLine
            if ($script:CancelRequested) { Add-LogLine 'Abgebrochen.'; break }
            if ($r.ExitCode -ne 0) {
                $problems++
                Add-LogLine ('Hinweis: Dieser Teil wurde nicht ganz fehlerfrei beendet (Code ' + $r.ExitCode + ').')
                $e1 = ($r.Error -split "`n" | Where-Object { $_.Trim() -ne '' } | Select-Object -First 3) -join ' | '
                if ($e1) { Add-LogLine $e1 }
            } else {
                $done++
            }
        }
    } catch {
        $problems++
        Add-LogLine ('Fehler: ' + $_.Exception.Message)
    }
    Set-Busy $false
    $script:RestoreDone = $true
    $script:BtnCancel.Text = 'Schließen'
    $script:BtnOpen.Visible = $true
    if ($script:CancelRequested) {
        $script:LblRun.Text = 'Abgebrochen. Bereits kopierte Dateien bleiben im Zielordner.'
    } elseif ($problems -eq 0) {
        $script:Bar.Value = 1000
        $script:LblRun.Text = 'Fertig! Alle ausgewählten Dateien sind im Zielordner.'
        $script:LblRunInfo.Text = $target
        Show-Message ('Fertig! Die Dateien liegen jetzt hier:' + "`r`n`r`n" + $target) 'Fertig'
    } else {
        $script:LblRun.Text = 'Fertig, aber nicht alles war fehlerfrei. Bitte lies das Protokoll unten.'
        Show-Message ('Es gab bei ' + $problems + ' Teil(en) Probleme. Das Meiste ist wahrscheinlich trotzdem da.' + "`r`n`r`n" + 'Details: ' + $script:LogFile) 'Hinweis' 'Warning'
    }
}

$btnOpen.Add_Click({
    try { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $script:TxtTarget.Text.Trim() + '"') } catch { }
})

# ---- Knöpfe: Weiter / Zurück / Beenden / Hilfe -----------------------------------------------------
$btnNext.Add_Click({
    if ($script:Busy) { return }
    try {
        switch ($script:Page) {
            1 {
                $user = $script:TxtUser.Text.Trim()
                $nasHost = ''
                if ($script:ChkLocal.Checked) {
                    $nasHost = $script:TxtHost.Text.Trim()
                    if ($nasHost -eq '' -or $script:TxtPhrase.Text.Trim() -eq '' -or ($user -ne '' -and $script:TxtPass.Text -eq '')) {
                        Show-Message 'Bitte die IP-Adresse und das Passwort der Sicherung ausfüllen (und zum Benutzernamen auch das Passwort der Freigabe).' 'Eingabe fehlt' 'Warning'
                        return
                    }
                } elseif ($user -eq '' -or $script:TxtPass.Text -eq '' -or $script:TxtPhrase.Text.Trim() -eq '') {
                    Show-Message 'Bitte alle drei Felder ausfüllen (Benutzername, Passwort, Passphrase).' 'Eingabe fehlt' 'Warning'
                    return
                }
                $script:Settings.repoPfad = $script:TxtRepo.Text.Trim().Trim('/')
                $script:PhraseValue = $script:TxtPhrase.Text.Trim()
                $script:CancelRequested = $false
                Set-Busy $true
                $script:LblStatus1.ForeColor = $colorAccent
                $r = $null
                try {
                    $r = Connect-Backup -User $user -Pass $script:TxtPass.Text -Phrase $script:PhraseValue -NasHost $nasHost -Status { param($t) $script:LblStatus1.Text = $t; [System.Windows.Forms.Application]::DoEvents() }
                } finally { Set-Busy $false }
                if (-not $r.Ok) {
                    $script:LblStatus1.ForeColor = [System.Drawing.Color]::Firebrick
                    $script:LblStatus1.Text = $r.Message
                    return
                }
                $script:LblStatus1.Text = ''
                $script:CmbSnap.Items.Clear()
                foreach ($s in $script:Snaps) { [void]$script:CmbSnap.Items.Add($s.Text) }
                Show-Page 2
                $script:CmbSnap.SelectedIndex = 0
                if ($script:Tree.Nodes.Count -eq 0) { Initialize-Tree }
            }
            2 {
                $items = @(Get-CheckedItems)
                if ($items.Count -eq 0) {
                    Show-Message 'Bitte setze mindestens einen Haken bei einem Ordner oder einer Datei (oder bei "Alles").' 'Nichts ausgewählt' 'Warning'
                    return
                }
                $lines = @('Du holst zurück:', '')
                foreach ($it in ($items | Select-Object -First 12)) { $lines += ('  - ' + $it.Name) }
                if ($items.Count -gt 12) { $lines += ('  ... und ' + ($items.Count - 12) + ' weitere') }
                $script:LblSummary.Text = ($lines -join "`r`n")
                Show-Page 3
                Update-FreeSpace
            }
            3 {
                $t = $script:TxtTarget.Text.Trim()
                if ($t -eq '' -or $t -notmatch '^[A-Za-z]:\\') {
                    Show-Message 'Bitte wähle einen Zielordner auf deinem Laptop oder einer Festplatte (Knopf "Ordner wählen").' 'Zielordner fehlt' 'Warning'
                    return
                }
                if (Test-Path -LiteralPath $t) {
                    $count = @(Get-ChildItem -LiteralPath $t -Force -ErrorAction SilentlyContinue | Select-Object -First 1).Count
                    if ($count -gt 0) {
                        $ans = [System.Windows.Forms.MessageBox]::Show('Der Ordner ist nicht leer. Die Dateien werden dort hineinkopiert, bereits vorhandene Dateien mit gleichem Namen werden ersetzt. Fortfahren?', 'Ordner ist nicht leer', 'YesNo', 'Warning')
                        if ($ans -ne 'Yes') { return }
                    }
                }
                Start-Restore
            }
        }
    } catch {
        Set-Busy $false
        Write-Log ('Fehler: ' + $_.Exception.ToString())
        Show-Message ('Es ist ein Fehler aufgetreten:' + "`r`n`r`n" + $_.Exception.Message + "`r`n`r`n" + 'Details: ' + $script:LogFile) 'Fehler' 'Error'
    }
})

$btnBack.Add_Click({
    if ($script:Busy) { return }
    if ($script:Page -eq 2) { Show-Page 1 }
    elseif ($script:Page -eq 3) { Show-Page 2 }
})

$btnCancel.Add_Click({
    if ($script:Busy) {
        $ans = [System.Windows.Forms.MessageBox]::Show('Soll der Vorgang wirklich abgebrochen werden?', 'Abbrechen', 'YesNo', 'Question')
        if ($ans -eq 'Yes') { $script:CancelRequested = $true; Stop-ProcessTree $script:CurrentProcess }
        return
    }
    $script:Form.Close()
})

$btnHelp.Add_Click({
    $text = "So geht es:`r`n1. Benutzername, Passwort und Passphrase vom Notfallblatt eintippen.`r`n2. Ordner oder Dateien mit Haken auswählen.`r`n3. Zielordner wählen und starten.`r`n`r`nEs kann nichts kaputtgehen: die Sicherung wird nur gelesen.`r`n`r`nKommt keine Verbindung zustande, hilft oft der Hotspot deines Handys.`r`n"
    if ($script:Settings.kontakt -ne '') { $text += "`r`nHilfe bekommst du hier: " + $script:Settings.kontakt + "`r`n" }
    $text += "`r`nProtokoll (ohne Passwörter): " + $script:LogFile
    Show-Message $text 'Hilfe'
})

$form.Add_FormClosing({
    param($sender, $e)
    if ($script:Busy) {
        $ans = [System.Windows.Forms.MessageBox]::Show('Es läuft gerade etwas. Wirklich beenden?', 'Beenden', 'YesNo', 'Question')
        if ($ans -ne 'Yes') { $e.Cancel = $true; return }
        $script:CancelRequested = $true
        Stop-ProcessTree $script:CurrentProcess
    }
    try {
        if ($script:KnownHostsFile -and (Test-Path -LiteralPath $script:KnownHostsFile)) { Remove-Item -LiteralPath $script:KnownHostsFile -Force -ErrorAction SilentlyContinue }
    } catch { }
    Disconnect-Local
    $script:PhraseValue = $null
    $script:Conn = $null
})

# ----------------------------------------------------------------------------------------------
# Start
# ----------------------------------------------------------------------------------------------
try { [System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException) } catch { }
[System.Windows.Forms.Application]::add_ThreadException({
    param($sender, $e)
    Write-Log ('Unbehandelter Fehler: ' + $e.Exception.ToString())
    Show-Message ('Es ist ein unerwarteter Fehler aufgetreten:' + "`r`n`r`n" + $e.Exception.Message + "`r`n`r`n" + 'Details: ' + $script:LogFile) 'Fehler' 'Error'
})

try {
    foreach ($exe in @($script:Restic, $script:Rclone)) {
        if (-not (Test-Path -LiteralPath $exe)) {
            Show-Message ('Die Datei "' + (Split-Path -Leaf $exe) + '" fehlt im Ordner "bin". Bitte das ZIP vollständig entpacken (Rechtsklick > Alle extrahieren) und Start.cmd erneut starten.') 'Datei fehlt' 'Error'
            exit 1
        }
    }
    Write-Log 'Start'
    Show-Page 1
    [void]$form.ShowDialog()
} catch {
    Write-Log ('Startfehler: ' + $_.Exception.ToString())
    Show-Message ('Das Programm konnte nicht starten:' + "`r`n`r`n" + $_.Exception.Message + "`r`n`r`n" + 'Details: ' + $script:LogFile) 'Fehler' 'Error'
}
