# Kopplung und Abgleich zwischen Mac und iPhone

Ein gekoppeltes iPhone und der Mac haben dieselben Zertifikate und Store-Quellen, auch wenn sie in verschiedenen Netzen sind. Die Daten liegen Ende-zu-Ende-verschlüsselt im eigenen Cloudflare-Konto des Nutzers.

| Teil | Ort |
|---|---|
| Verschlüsselung, Kopplung, Zusammenführen (beide Apps) | `sync/Sources/SignSync` |
| Anmeldung bei Cloudflare, Worker einrichten (nur Mac) | `sync/Sources/SignCloud` |
| Worker (Postfach) | `sync/Worker/worker.js` |
| Mac-App | `mac/Sources/SyncCenter.swift`, `SyncView.swift`, `LinkCode.swift`, `SidebarDevice.swift` |
| iPhone-App | `ios/Sign/Backend/Observable/SyncManager.swift`, `ios/Sign/Views/Settings/Sync/` |
| Kopplungslink, Zugriff auf `certs/` und Schlüsselbund | `signcli/ota.py`, `signcli/bridge.py` |

## Stand der Prüfung

| Geprüft | Wie |
|---|---|
| Zusammenführen, Verschlüsselung, Kopplung, Worker | `make test-sync` |
| Python-Teil, Signieren der mitgelieferten iPhone-App | `make test` |
| Kopplung und Abgleich in beide Richtungen | Mac-App und iPhone-Simulator, Worker lokal hinter einem echten Tunnel |

**Noch nicht geprüft:** Anmeldung und Einrichtung in einem echten Cloudflare-Konto, ein echtes iPhone mit Kamera, die Installation der iPhone-App aus der Seitenleiste oder über die Kopplungsseite, „Beim Anmelden öffnen“.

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

Beim Koppeln und beim Klick auf ein Gerät in der Seitenleiste (**Install Sign**) signiert der Mac diese Datei mit einem Zertifikat, das zum Gerät passt. Das Ergebnis liegt in `~/Library/Application Support/Sign/companion/`, bis sich App oder Zertifikat ändern. Ohne passendes Zertifikat klappt die Installation nicht, die Kopplung einer schon installierten App aber schon.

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
- Ein verlorenes iPhone hat die Zertifikate bereits. Entkoppeln stoppt nur neue Daten, sonst hilft nur der Widerruf bei Apple.

## Testen ohne Cloudflare

`make test-sync` startet den Worker auf diesem Mac und löscht danach alles wieder. Ein Debug-Build der Mac-App nutzt mit der Umgebungsvariable `SIGN_WORKER=<Adresse>` einen solchen Worker und überspringt die Anmeldung. Release-Builds enthalten das nicht.
