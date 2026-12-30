# Kopplung und Abgleich zwischen Mac und iPhone

Ein gekoppeltes iPhone und der Mac haben dieselben Zertifikate und Store-Quellen, auch wenn sie in verschiedenen Netzen sind. Die Daten liegen Ende-zu-Ende-verschlüsselt im eigenen Cloudflare-Konto des Nutzers.

| Teil | Ort |
|---|---|
| Verschlüsselung, Kopplung, Zusammenführen (beide Apps) | `sync/Sources/SignSync` |
| Anmeldung bei Cloudflare, Worker einrichten (nur Mac) | `sync/Sources/SignCloud` |
| Worker (Postfach) | `sync/Worker/worker.js` |
| Mac-App | `mac/Sources/SyncCenter.swift`, `SyncView.swift`, `LinkCode.swift`, `SidebarDevice.swift`, `DeviceView.swift`, `Inventory.swift` |
| iPhone-App | `ios/Sign/Backend/Observable/SyncManager.swift`, `InstalledApps.swift` (gleicher Ordner), `ios/Sign/Views/Settings/Sync/` |
| Kopplungslink, Zugriff auf `certs/` und Schlüsselbund | `signcli/ota.py`, `signcli/bridge.py` |

## Stand der Prüfung

| Geprüft | Wie |
|---|---|
| Zusammenführen, Verschlüsselung, Kopplung, Worker | `make test-sync` |
| Python-Teil, Signieren der mitgelieferten iPhone-App | `make test` |
| Kopplung und Abgleich in beide Richtungen | Mac-App und iPhone-Simulator, Worker lokal hinter einem echten Tunnel |

| Schema erkennt installierte und gelöschte Apps | iPhone-Simulator mit einer kleinen Test-App |
| Apps eines Geräts auslesen, Geräteseite | Mac-App mit einem echten iPad und Testdaten |

**Noch nicht geprüft:** ein Update auf einem echten Gerät (vom Mac und vom iPhone aus), der Abgleich der App-Listen zwischen beiden echten Apps, Anmeldung und Einrichtung in einem echten Cloudflare-Konto, ein echtes iPhone mit Kamera, die Installation der iPhone-App aus der Seitenleiste oder über die Kopplungsseite, „Beim Anmelden öffnen“.

## Einrichten

1. **Pair iPhone…** auf dem Mac öffnen und **Sign In with Cloudflare** wählen. Das ist nur einmal nötig, ein kostenloses Konto reicht.
2. Den QR-Code mit der Kamera scannen, oder in Sign auf dem iPhone unter **Einstellungen → Abgleich**.
3. Auf beiden Geräten steht derselbe sechsstellige Code. Auf dem Mac bestätigen.

Weitere iPhones brauchen nur die Schritte 2 und 3.

## Anmeldung bei Cloudflare

Der Mac öffnet die Anmeldung im Browser (OAuth, Authorization Code mit PKCE, kein Geheimnis in der App). Zurück geht es über `http://127.0.0.1:47823/callback`.

Danach richtet Sign im Konto des Nutzers den Worker `sign-sync-<installation>` ein und gibt das Token sofort zurück. **Auf dem Mac bleibt kein Zugang zum Cloudflare-Konto.** Erst wenn der Worker gelöscht werden soll, ist eine neue Anmeldung nötig. Hat das Konto noch keine `workers.dev`-Adresse, legt Sign eine an.

### OAuth-Client des Herausgebers

| Einstellung | Wert |
|---|---|
| Client-ID | steht nicht im Repository, sondern als `CLOUDFLARE_CLIENT_ID = <ID>` in `mac/Local.xcconfig` (von Git ignoriert). Ohne sie baut die App, aber die Anmeldung geht nicht |
| Redirect-URL | genau `http://127.0.0.1:47823/callback` |
| Rechte | `workers-scripts.admin`, `account-settings.read` |
| Authentifizierung | keine (öffentlicher Client mit PKCE) |

Solange der Client privat ist, können sich nur Mitglieder des Kontos anmelden, dem er gehört. [Damit jeder ihn nutzen kann](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/), braucht er ein Logo, eine Adresse (`https://signingservices.designedbycarl.de`) und einen TXT-Eintrag, der die Domain bestätigt. Für diese Domain gibt es am 27.12.2026 noch keine DNS-Einträge. **Öffentlich lässt sich nicht zurücknehmen.** Für den Abgleich selbst wird die Domain nicht gebraucht.

## Kopplung

```
https://<zufällig>.trycloudflare.com/<token>/#1.<schlüssel>
```

- `1` ist die Version, `<schlüssel>` sind 32 zufällige Bytes in base64url. Der Teil hinter `#` steht in keiner Anfrage.
- Link und Schlüssel gelten nur, solange der Code zu sehen ist. **New Link** ersetzt beide.
- Die Seite öffnet `sign://pair?link=<Link>`. Fehlt Sign auf dem iPhone, bietet sie **Install Sign** an (siehe unten).

Ablauf:

1. Kommt der Link von außerhalb der App, fragt das iPhone erst nach. Dann schickt es `POST <link>hello`: Name, Modell und einen neuen X25519-Schlüssel, verschlüsselt mit dem Schlüssel aus dem QR-Code.
2. Beide Geräte zeigen denselben Code, abgeleitet aus dem QR-Schlüssel und dieser Nachricht.
3. Bestätigt der Nutzer auf dem Mac, bekommt das iPhone Adresse, Token und Schlüssel seines Postfachs. Verschlüsselt ist das mit dem QR-Schlüssel und dem X25519-Geheimnis zusammen.

Antworten des Servers: 202 noch warten, 200 gekoppelt, 403 abgelehnt, 409 ein anderes Gerät koppelt gerade, 404 Link ersetzt.

## Mitgelieferte iPhone-App

`mac/build.sh` baut zuerst die iPhone-App und legt sie als `Sign.ipa` in die Mac-App. Ein Release-Build ohne sie bricht ab. So passen beide Versionen immer zusammen.

Beim Koppeln und auf der Seite eines Geräts (**Install Sign**) signiert der Mac diese Datei mit einem Zertifikat, das zum Gerät passt. Das Ergebnis liegt in `~/Library/Application Support/Sign/companion/`, bis sich App oder Zertifikat ändern. Ohne passendes Zertifikat klappt die Installation nicht, die Kopplung einer schon installierten App aber schon.

Die Build-Nummer der iPhone-App ist das Datum der letzten Änderung am Code (`ios/build.sh`). Daran erkennt der Mac beim Auslesen eines Geräts, ob dort eine ältere Version installiert ist, und zeigt Sign dann als erstes Update.

Wer die Mac-App weitergibt, gibt damit auch die iPhone-App weiter. Sie steht unter der GPLv3: Die Lizenz liegt bei, der Quellcode von `ios/` und `sync/` muss angeboten werden.

## Postfach

Jedes iPhone hat ein eigenes Postfach mit eigenem Schlüssel. Der Mac gleicht alle Postfächer miteinander ab. Darum lässt sich ein iPhone entkoppeln, ohne die anderen neu zu koppeln.

Ein Postfach enthält ein einziges verschlüsseltes Dokument mit allen Einträgen. `ETag` und `If-Match` verhindern, dass zwei Geräte sich überschreiben: Wer zu spät kommt, liest neu und versucht es noch einmal. Hat sich nichts geändert, besteht ein Abgleich aus einer kurzen Anfrage mit Antwort 304.

- **Entkoppeln** löscht den Inhalt und schließt das Postfach. Das andere Gerät bekommt 410 und vergisst die Kopplung. Zertifikate und Quellen bleiben auf beiden Geräten.
- Schaut 180 Tage niemand hinein, löscht sich der Inhalt. Danach füllen die Geräte das Postfach beim nächsten Abgleich neu.

## Was abgeglichen wird

| | Kennung | Inhalt |
|---|---|---|
| Zertifikat | SHA-256 aus `.p12` und Profil, wie `identity_id` in `signcli/bridge.py` | `.p12`, `.mobileprovision`, Passwort, Name |
| Quelle | Adresse | Adresse, Name, Icon |

Nicht abgeglichen werden das ausgewählte Zertifikat, der Sperrstatus, `.p12` ohne bekanntes Passwort, signierte Apps und Tweaks.

### Zusammenführen

- Die neuere Änderung gewinnt, jeder Eintrag für sich. Änderungszeiten laufen nie rückwärts, auch wenn eine Uhr falsch geht.
- Gelöschtes bleibt 90 Tage als Vermerk erhalten, sonst brächte das andere Gerät es zurück.
- Die erste Kopplung führt nur zusammen und löscht nichts.
- Fehlt der Bibliotheksordner oder lässt sich ein Zertifikat nicht mehr öffnen, gilt das nicht als gelöscht.
- Würde ein Abgleich mehr als zwei und mehr als die Hälfte der Zertifikate oder Quellen löschen, fragt die App vorher.
- Der Mac legt gelöschte Zertifikate in den Papierkorb.

## Installierte Apps

iOS verrät einer App nicht, was sonst installiert ist. Sign kombiniert darum mehrere Wege:

1. **URL-Schema (iPhone):** Jede App, die Sign signiert, bekommt ein eigenes Schema `signapp-00` bis `signapp-23`. Mit `canOpenURL` sieht Sign, ob sie noch da ist. iOS 27 beachtet nur die ersten 25 Schemas in der `Info.plist` (gemessen im Simulator), eines davon braucht Sign für LocalDevVPN. Das iPhone vergibt sie von unten, der Mac von oben.
2. **Geräteliste (Mac):** `devicectl` liest alle Apps, auch die ohne Schema. Der Mac meldet dem iPhone neue Versionen, neue Apps und gelöschte Apps.
3. **Direkter Zugriff (iPhone):** Ist **Ohne Nachfrage installieren** an, liest Sign die Liste selbst von iOS (nächster Abschnitt): beim Öffnen von **Installiert** höchstens alle 30 Minuten und beim Herunterziehen immer. Fehlende Icons holt es dabei vom Home-Bildschirm.

Beim Signieren schreibt Sign unter `SignMark` in die `Info.plist`: ursprüngliche Bundle-ID, Name und Version im Store, Kennung der Quelle (gekürzter SHA-256, nicht die Adresse), Team und Nummer des Schemas. Apps, die vorher signiert wurden, haben das nicht. Das iPhone kennt sie erst nach dem nächsten Signieren oder über den Mac.

| Feld im Postfach | schreibt | Inhalt |
|---|---|---|
| `installed` | iPhone | seine Liste, mit der gewählten Quelle für Updates |
| `sighting` | Mac | Zeitpunkt, gefundene Apps, gelöschte Apps (`gone`) |
| `pairingFile` | Mac | Kopplungsdatei dieses iPhones |

Als gelöscht gilt eine App nur, wenn sie in der vollständigen Liste fehlt und vor dem Auslesen installiert wurde. Der Mac schreibt nur, wenn sich etwas geändert hat.

Der Mac liest gekoppelte Geräte alle 15 Minuten aus (im Stromsparmodus jede Stunde), auch nur in der Menüleiste. Dazu kommt es, wenn ein Gerät erreichbar wird, beim Öffnen seiner Seite und nach jeder Installation. Das Gerät muss per USB oder im selben WLAN erreichbar sein.

## Ohne Nachfrage installieren

Sign auf dem iPhone kann sich mit iOS verbinden wie ein gekoppelter Computer. Damit installiert, aktualisiert, löscht und listet es Apps selbst. Es braucht dafür zwei Dinge.

**Kopplungsdatei:** Sie entsteht auf dem Mac (`mac/Sources/CablePairing.swift`), sobald ein gekoppeltes iPhone per Kabel verbunden ist. Das Kabel ist nur einmal nötig. Die Datei kommt verschlüsselt in das Postfach dieses iPhones und beim nächsten Abgleich an. Vor iOS 17.4 ist es die Datei, die auch der Finder benutzt. Man kann sie auch unter **Einstellungen → Installation** importieren. Erneuern geht auf der Seite des Geräts im Menü.

**VPN:** iOS nimmt solche Verbindungen nur von außen an. Die Erweiterung `ios/Tunnel` ist ein VPN, das auf dem Gerät endet und die Pakete mit vertauschten Adressen zurückgibt. Es verlässt das Gerät nie und ist nur an, während Sign arbeitet. Ein anderes VPN wird dabei getrennt. Ob schon eines läuft, prüft Sign nicht: iOS betreibt eigene Tunnel, die sich davon nicht sicher unterscheiden lassen.

Ablauf (`ios/Sign/Backend/Device/DeviceAccess.swift`):

1. WLAN prüfen. Ohne WLAN startet Sign kein VPN und öffnet LocalDevVPN nicht. Beim Installieren fragt dann gleich iOS, alles andere meldet, dass WLAN fehlt. Auch Sign selbst lässt sich dann nicht aktualisieren.
2. VPN starten. Läuft LocalDevVPN schon, nimmt Sign dieses und lässt es an.
3. Port suchen: zuerst den vom letzten Mal, dann 49152, dann alle, die sich im lokalen Netz als `_remotepairing._tcp` melden. Vor iOS 17.4 ist es immer 62078.
4. Verbinden und arbeiten. Gleichzeitige Aufgaben teilen sich die Verbindung.
5. VPN aus, auch nach Fehlern und Abbruch.

Die Seite einer installierten App (`InstalledInfoView.swift`) nutzt dieselbe Verbindung:

| Dienst | liefert |
|---|---|
| `installation_proxy` | `Info.plist`, Rechte, Zertifikat und Größe (iOS zählt dafür einige Sekunden) |
| `misagent` | Profile auf dem Gerät, daraus das Ablaufdatum |
| `house_arrest` | alle Daten bei `get-task-allow`, sonst die Dokumente bei `UIFileSharingEnabled` |
| `crashreportcopymobile` | Absturzberichte, auch die im Ordner `Retired` |

Die Seiten für Dateien und Absturzberichte halten die Verbindung und damit das VPN offen, bis man sie verlässt oder Sign in den Hintergrund geht.

Klappt etwas davon nicht, fragt iOS wie früher nach (Installationsserver), und Sign zeigt den Grund. Nur sich selbst kann Sign nicht auf diesem Weg aktualisieren, denn dabei wird es beendet.

Das VPN braucht ein Profil mit `packet-tunnel-provider`, und zwar auch in der Erweiterung. Darum legen `signcli/ipa.py` und `SigningHandler.swift` das Profil in jede App-Erweiterung. Fehlt das Recht, benutzt Sign die App LocalDevVPN, falls sie installiert ist.

iOS fragt beim Einschalten einmal nach dem VPN und einmal nach dem lokalen Netzwerk. Sign erklärt beides vorher.

## UDID und passendes Zertifikat

Eine App kann die UDID ihres Geräts nicht lesen, der Mac sieht sie aber in der Geräteliste von Xcode. Er ordnet jedes gekoppelte iPhone einmal zu (Modell, bei mehreren gleichen auch der Name), merkt sich die UDID und legt sie verschlüsselt in das Postfach dieses iPhones. Dafür muss das Gerät einmal per USB oder WLAN sichtbar sein, während das Fenster von Sign offen ist.

Das iPhone prüft die UDID gegen das Profil, mit dem Sign selbst installiert ist, und ignoriert sie, wenn sie dort fehlt. Enthält dieses Profil nur ein Gerät, kennt das iPhone seine UDID auch ohne Mac.

Damit wählt das iPhone das Zertifikat (`selectFittingCertificate` in `Storage+Certificate.swift`): Ist das ausgewählte gesperrt, abgelaufen oder nicht für dieses Gerät, nimmt es das neueste passende. Geprüft wird beim Start, beim Öffnen der Signierseite und nach jeder Änderung an Zertifikaten. Eine andere Wahl auf der Signierseite gilt nur, solange die Seite offen ist.

## Wann abgeglichen wird

| | Mac (auch nur in der Menüleiste) | iPhone (nur bei geöffneter App) |
|---|---|---|
| erste Minute nach dem Koppeln | alle 5 s | alle 5 s |
| anderes Gerät war in den letzten 10 min aktiv | jede Minute | jede Minute |
| sonst | alle 15 min, im Stromsparmodus jede Stunde | alle 5 min |
| zusätzlich | nach eigenen Änderungen, beim Öffnen des Fensters, nach dem Aufwachen | nach eigenen Änderungen, beim Öffnen der App |

Beide müssen nicht gleichzeitig an sein: Das iPhone legt seine Änderungen ins Postfach, der Mac holt sie später ab. Läuft Sign auf dem Mac in der Menüleiste, kommen sie dort nach höchstens 15 Minuten an, im Stromsparmodus nach einer Stunde.

## Sicherheit

- Cloudflare sieht nur verschlüsselte Daten, ihre Größe und die Zeitpunkte der Zugriffe. Verschlüsselt wird mit ChaCha20-Poly1305.
- Auf dem Mac liegt ein Geheimnis im Schlüsselbund (Dienst `sign-cli`). Alle Schlüssel und Tokens sind mit HKDF und HMAC daraus abgeleitet. Der Worker kennt nur den Teil, mit dem er Tokens prüft. Damit lässt sich nichts entschlüsseln.
- Ohne gültiges Token antwortet der Worker mit 404 und legt nichts an.
- Der Stand des letzten Abgleichs (`sync.json`) enthält auf dem Mac keine Geheimnisse. Auf dem iPhone steht darin auch der Schlüssel des Postfachs. Die Datei liegt im geschützten Bereich der App und kommt nicht in Backups.
- **Grenze des sechsstelligen Codes:** Die Kopplungsseite kommt durch den Tunnel. Wer sie dort verändern kann, also praktisch nur Cloudflare, käme an den QR-Schlüssel und könnte mit Rechenaufwand auch einen passenden Code erzeugen. Der Scanner in der iPhone-App lädt die Seite nicht und vermeidet das.
- **Kopplungsdatei:** Sie gibt weitreichenden Zugriff auf das iPhone, zu dem sie gehört. Der Mac hält sie nur bis zum nächsten Abgleich im Speicher und speichert sie nicht. Auf dem iPhone liegt sie geschützt im privaten Bereich der App, nicht in Backups. Sie steht in keinem Protokoll. Welches iPhone sie bekommt, hängt an der Zuordnung der UDID oben: Koppelt man ein fremdes iPhone, das der Mac nicht kennt, vom selben Modell wie ein eigenes, könnte er beide verwechseln.
- Ein verlorenes iPhone hat die Zertifikate bereits. Entkoppeln stoppt nur neue Daten, sonst hilft nur der Widerruf bei Apple.

## Testen ohne Cloudflare

`make test-sync` startet den Worker auf diesem Mac und löscht danach alles wieder. Ein Debug-Build der Mac-App nutzt mit der Umgebungsvariable `SIGN_WORKER=<Adresse>` einen solchen Worker und überspringt die Anmeldung. Release-Builds enthalten das nicht.
