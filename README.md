# Tarno Link

Familienplaner für **Web** und **Android**: Kalender, Listen und alles rund um die Kinder, auf allen Geräten der Familie gleich.

| Teil | Ordner | Technik |
| --- | --- | --- |
| App | [`app`](app) | Flutter |
| Server | [`server`](server) | Node.js 26, MySQL 8.4 |

Eine Integration für Home Assistant ist geplant. Was sie dafür wissen muss, steht in [docs/SYNC.md](docs/SYNC.md).

## Funktionen

- **Familienkalender:** Termine der Familie und der Kinder in einer Monatsansicht, nach Familie oder Kind filterbar. Ganztägig, mehrtägig und mit Wiederholung (täglich bis jährlich); einzelne Wiederholungen lassen sich löschen.
- **Listen** mit eigenem Icon, geordnet in Kategorien (z. B. „Einkaufen“ mit Supermarkt und Drogeriemarkt). Jeder Eintrag kann einen Termin haben und steht dann auch im Kalender.
- **Angebote:** Listen, deren Einträge nach Supermarkt gruppiert sind, mit Preis und „Gültig bis“. Angebote werden von Hand eingetragen.
- **Kinder** mit Name, Bild und Farbe. Jedes Kind hat eigene Termine, Listen und Notizen.
- **Sync:** Änderungen erscheinen sofort auf allen offenen Geräten. Alles funktioniert auch ohne Netz und wird später abgeglichen.
- **Verschlüsselt:** Die Daten werden auf dem Gerät verschlüsselt. Der Server kann sie nicht lesen.

## Familie verbinden

1. Auf dem ersten Gerät *Einstellungen → Geräte synchronisieren → Neuer Code*. In der Webapp ist der Server schon eingetragen, in der Android-App die Adresse des Servers angeben.
2. Auf jedem weiteren Gerät denselben Server und unter *Vorhandener Code* den angezeigten Code eingeben.

Der Code ist der einzige Schlüssel zu den Daten. Geht er zusammen mit allen Geräten verloren, sind sie nicht wiederherstellbar. Ohne Sync liegen die Daten nur auf dem einen Gerät; eine Sicherung ins Google-Konto ist abgeschaltet, weil sie den Code enthielte.

## Server starten

Mit Docker, samt Datenbank und Webapp auf http://localhost:8080:

```bash
cd server
docker compose up --build
```

Ohne Docker braucht der Server Node.js 26 und eine MySQL-Datenbank (ab 8.0.19). Das Schema legt er selbst an:

```bash
(cd app && flutter build web --release --no-web-resources-cdn)
cd server && npm ci && npm run build        # dist/tarno-link-server.cjs, eine Datei mit Webapp
DB_HOST=… DB_USER=… DB_PASSWORD=… DB_NAME=… node dist/tarno-link-server.cjs
```

Der Server spricht nur HTTP. Öffentlich gehört ein Reverse-Proxy mit TLS davor, der WebSockets auf `/sync` durchreicht.

Die wichtigsten Einstellungen, alle weiteren stehen in [`server/src/config.ts`](server/src/config.ts):

| Variable | Standard | |
| --- | --- | --- |
| `PORT`, `HOST` | `8080`, `0.0.0.0` | |
| `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD`, `DB_NAME` | `localhost`, `3306`, `tarnolink`, –, `tarnolink` | oder alles in `DATABASE_URL` |
| `SERVER_PRIVATE_KEY` | – | Nur Apps mit dem passenden Server-Schlüssel hereinlassen. Schlüsselpaar erzeugen: `npm run keygen` |
| `MAX_VAULTS` | `0` | Höchstzahl an Familien, `0` = unbegrenzt |
| `VAULT_TTL_DAYS` | `365` | Daten einer Familie, die so lange kein Gerät benutzt hat, werden gelöscht, `0` = nie |
| `CLIENT_IP_HEADER` | – | Hinter einem Proxy: Header mit der Client-IP, z. B. `x-forwarded-for` |
| `LOG_FILE` | – | Meldungen zusätzlich in diese Datei schreiben |

## Entwicklung

```bash
cd server && STORE=memory WEB_DIR=../app/build/web npm run dev   # ohne Datenbank
cd app && flutter run -d chrome                                  # Server von Hand eintragen
```

Tests: `npm run typecheck && npm test` im Server, `flutter analyze && flutter test` in der App. Der Test des Abgleichs braucht einen laufenden Server, siehe [`app/test/sync_integration_test.dart`](app/test/sync_integration_test.dart).

**Android:** `flutter build apk --release`. Ohne `app/android/key.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`) wird mit dem Debug-Schlüssel signiert. Eine so signierte App lässt sich später nicht durch eine richtig signierte aktualisieren.
