# Tarno Link

Familienplaner für **Web** und **Android**: Kalender, Listen und alles rund um Eltern und Kinder, auf allen Geräten der Familie gleich.

| Teil | Ordner | Technik |
| --- | --- | --- |
| App | [`app`](app) | Flutter |
| Server | [`server`](server) | Node.js 26, MySQL, PostgreSQL oder SQLite |
| Integration für [Home Assistant](#home-assistant) | [`custom_components/tarno_link`](custom_components/tarno_link) | Python |

Was weitere Clients wissen müssen, steht in [docs/SYNC.md](docs/SYNC.md).

## Funktionen

- **Familienkalender:** Termine der Familie, einzelner Eltern und Kinder in einer Monatsansicht, nach Familie oder Person filterbar. Ein Termin kann mehrere Personen betreffen; Elternteile stehen zur Wahl, sobald sie ein Konto haben. Die Dauer lässt sich mit einem Tipp auf 15, 20, 30 oder 60 Minuten setzen. Ganztägig, mehrtägig und mit Wiederholung: täglich, an Wochentagen, wöchentlich, monatlich, jährlich oder in eigenen Abständen wie alle 5 Wochen oder alle 3 Monate; einzelne Wiederholungen lassen sich löschen. Auf Wunsch kommt eine Benachrichtigung, wenn jemand einen Termin einträgt.
- **Listen** mit eigenem Icon oder Emoji, geordnet in Kategorien (z. B. „Einkaufen“ mit Supermarkt und Drogeriemarkt). Die Übersicht zeigt schmale Zeilen oder, in den Einstellungen umschaltbar, Karten; ihre Gruppen lassen sich zuklappen. Beides merkt sich jedes Gerät für sich. Lange gedrückt lässt sich eine Liste an eine andere Stelle, in eine andere Kategorie oder zu einer anderen Person ziehen; dasselbe geht in der Liste unter *Mehr → Liste verschieben*. Die Reihenfolge gilt für alle. Jeder Eintrag kann einen Termin haben und steht dann auch im Kalender; Überfälliges bleibt dort oben in einem eigenen Abschnitt, bis es abgehakt ist.
- **Unteraufgaben:** Jeder Eintrag kann welche haben, anzulegen und umzuordnen beim Bearbeiten. In der Liste steht, wie viele erledigt sind; aufgeklappt lassen sie sich dort abhaken. Sie wandern beim Verschieben mit, und bei Wiederholungen beginnt der nächste Eintrag mit offenen. Wer eine Liste per Link ansieht, sieht auch sie.
- **Einträge zuordnen:** Jeder Eintrag kann einer oder mehreren Personen gehören, wählbar beim Hinzufügen und beim Bearbeiten. Ihre Bilder stehen am Eintrag. Mit Termin erscheint er im Kalender bei diesen Personen, ohne Termin auf ihrer Seite unter „Familie“. Wer eine Liste per Link ansieht, erfährt nichts von der Zuordnung.
- **Wiederholte Einträge:** täglich, an Wochentagen, wöchentlich, monatlich, jährlich oder eigen, zum Beispiel alle zwei Wochen montags und mittwochs. Nach dem Abhaken verschwindet der Eintrag kurz und steht dann mit dem nächsten Termin wieder in der Liste. Wiederholungen lassen sich pausieren, bis zu einem Datum oder bis man sie fortsetzt.
- **Einträge verschieben:** beim Bearbeiten eine andere Liste wählen oder den Eintrag lange drücken; Termin, Notiz, Links und Bilder kommen mit. In Angebotslisten lassen sich alle gültigen Angebote eines Supermarkts auf einmal verschieben, etwa auf die Einkaufsliste.
- **Einträge sortieren:** je Liste unter *Mehr* nach Fälligkeitsdatum, alphabetisch oder nach Erstellungsdatum, auch umgekehrt; das gilt nur auf dem eigenen Gerät. Unter *Einträge neu anordnen* lassen sie sich mit Pfeilen oder durch Ziehen in eine eigene Reihenfolge bringen, die für alle gilt.
- **Merklisten:** Listen, deren Punkte sich nicht abhaken lassen, etwa für Ideen. Aus jedem Punkt lassen sich beliebig viele Aufgaben erstellen, jede in einer Liste nach Wahl und auf Wunsch mit Termin; Notiz, Links und Bilder kommen mit. Der Punkt bleibt stehen. Auch bestehende Listen lassen sich umstellen: Termine und Wiederholungen ihrer Einträge ruhen dann.
- **Listen nur für Eltern:** Alle Elternteile sehen sie, Kinderkonten nicht.
- **Persönliche Listen**, zum Beispiel für Geschenkideen: Nur das eigene Konto sieht sie, auf allen seinen Geräten. Auch bestehende Listen lassen sich umstellen, in beide Richtungen.
- **Listen per Link freigeben:** Wer den Link hat, sieht die Liste im Browser, ohne Anmeldung und immer aktuell. Auf Wunsch können Besucher Einträge abhaken und geben dafür einen Namen an, sonst lässt sich nichts ändern. Der Link lässt sich jederzeit zurückziehen.
- **Listen importieren und exportieren:** In der Übersicht der Listen oder in einer Liste unter *Mehr* (drei Punkte). Der Export ist eine JSON-Datei mit einer oder mehreren Listen samt Terminen, Wiederholungen, Tags, Links und Bildern, beschrieben in [docs/LISTS.md](docs/LISTS.md). Sie ist nicht verschlüsselt. Der Import versteht außerdem Microsoft To Do, Todoist, TickTick, Google Tasks, Google Notizen, Trello, Asana, iCalendar, Markdown, CSV und einfachen Text, als Datei, ZIP oder eingefügt. Vor dem Anlegen zeigt er, was er gefunden hat, und fragt, wohin es soll. Danach steht da, was wo angekommen ist und was wegfiel.
- **Vorschläge:** Beim Hinzufügen schlägt eine Liste vor, was früher schon einmal darin stand, Häufiges und Neueres zuerst. Antippen genügt, lange drücken blendet einen Vorschlag aus.
- **Angebote:** Listen, deren Einträge nach Supermarkt gruppiert sind, mit Preis und „Gültig bis“. Angebote werden von Hand eingetragen; ein Preis am Ende, etwa „Butter 1,99“ oder „Butter 2 €“, kommt von selbst ins Preisfeld.
- **Tags:** je Liste einschaltbar, mit eigenen Tags nur für diese Liste, etwa „Obst“ und „Kühlregal“, auf Wunsch mit Icon oder Emoji. Die Einträge stehen dann nach Tag gruppiert, wie bei den Angeboten nach Supermarkt, und lassen sich je Tag auf einmal verschieben.
- **Bilder an Einträgen:** mehrere je Eintrag, etwa vom gesuchten Produkt. Je Liste lässt sich einstellen, ob sie schon in der Übersicht der Einträge erscheinen. Sie werden verkleinert, sind verschlüsselt und nur für die sichtbar, die auch die Liste sehen. Auf dem Server zählt ein Bild meist 50 bis 180 KB zum Speicherplatz der Familie (`MAX_VAULT_BYTES`, voreingestellt 64 MB).
- **Links an Einträgen:** mehrere je Eintrag, aus der Liste heraus zu öffnen. Auf Wunsch sucht die App auf der Seite nach Bildern; ausgewählte hängen danach wie eigene am Eintrag. Per Link freigegebene Listen zeigen Links von Einträgen nicht. Seiten, die automatische Abrufe sperren oder ihre Bilder erst per JavaScript laden, geben dabei keine her.
- **Rezepte** mit Bild, Zutaten, Zubereitung und eigenen Notizen, umrechenbar auf andere Portionen und durchsuchbar nach Name oder Zutat. Lieblingsrezepte bekommen ein Herz, dazu kommen eigene Kategorien wie „Suppen“, auch mehrere je Rezept. Nach beidem lässt sich filtern. Per Link lassen sie sich von Webseiten übernehmen, die ihre Rezepte maschinenlesbar anbieten (schema.org, das tun die meisten). Jedes Rezept lässt sich als PDF exportieren, mit den Mengen für die gewählten Portionen.
- **Kochplan** für die Woche, mit Rezepten oder freien Einträgen wie „Reste“. Gerichte, für die alles da ist, sammeln sich auf der Seite „Ohne Tag“ und lassen sich von dort auf einen Tag legen. Die Zutaten eines Rezepts oder der ganzen Woche kommen zusammengefasst auf eine Einkaufsliste.
- **Haushalt:** Aufgaben wie „Haus EG saugen“ mit Rhythmus (täglich bis jährlich, an Wochentagen oder eigen, etwa alle 5 Tage), auf Wunsch gezählt ab dem Erledigen. Sie gehören fest einer oder mehreren Personen oder liegen im Pool, aus dem sich jeder etwas nehmen kann. Jede hat einen Wert, den man beim Erledigen als Punkte bekommt; mit den Punkten steigt man Level auf, deren Namen und Schwellen sich ändern lassen. Fälliges und Überfälliges steht auch im Kalender.
- **Module:** „Kochen“ (Rezepte und Kochplan) und „Haushalt“ lassen sich unter *Einstellungen → Module* für die ganze Familie ausschalten. Sie verschwinden dann aus Navigation, Kalender und Suche; die Daten bleiben erhalten und sind nach dem Einschalten wieder da.
- **Wer hat was wann abgehakt:** steht am Eintrag und gesammelt unter *Zuletzt abgehakt*, auf Wunsch mit Benachrichtigung.
- **Konten** für jedes Familienmitglied mit den Rollen Elternteil und Kind, Anmeldung mit Passwort, Code aus einer Authenticator-App (TOTP) oder Passkey.
- **Familie:** Eltern und Kinder mit Name, Bild, Geburtstag und Farbe. Mit Geburtstag steht am Bild das Alter, im ersten Lebensjahr in Monaten, und der Kalender zeigt ihn jedes Jahr von selbst; beides lässt sich unter *Einstellungen* für jedes Gerät ausschalten. Ein grüner Kreis am Bild zeigt, wer die App gerade offen hat. Alle haben eigene Termine, Listen, Notizen und Tagebücher. Dazu gibt es Notizen für die ganze Familie. Notizen öffnen sich zum Lesen, Links darin lassen sich antippen; sichtbar sind sie für die Familie, nur für Eltern oder nur für das eigene Konto, auch nachträglich umstellbar; bearbeitet wird über den Stift, mit fett, kursiv, durchgestrichen, Überschriften, Listen und Tabellen (`| Tag | Essen |`, auch aus anderen Markdown-Texten eingefügt). Jede Notiz lässt sich als PDF exportieren. Lange gedrückt lassen sie sich an eine andere Stelle ziehen, die Reihenfolge gilt für alle. Die Seite einer Person zeigt die nächsten drei Termine und auf Wunsch alle der nächsten 60 Tage; von dort geht es auch zu allen übrigen, auch den vergangenen. Wer ein Konto hat, erscheint von selbst. Gibt es das Kind schon als Eintrag, verknüpft man das Konto beim Bearbeiten des Kindes, dann bleibt es bei einem Eintrag.
- **Tagebücher** je Person, zum Beispiel für Bauchschmerzen, mit eigenem Icon. Ein Eintrag hat ein Datum, auf Wunsch Uhrzeit und Notiz, dazu frei angelegte Felder (Text, Zahl, Ja/Nein, Auswahl), auf Wunsch mit einer Beschreibung, die beim Ausfüllen hilft. Reihenfolge und Art der Felder lassen sich später ändern. Die Übersicht zeigt, wie lange der letzte Eintrag her ist. Als PDF exportierbar, zum Beispiel für den Arztbesuch. Sichtbar für die Familie, nur für Eltern oder nur für das eigene Konto.
- **Suche:** Die Lupe in Kalender, Listen, Kochen, Haushalt und Familie durchsucht alles, was das Konto sehen darf. Innerhalb einer Liste, eines Tagebuchs, der Familiennotizen und bei einer Person sucht sie nur dort. Gesucht wird auf dem Gerät, auch ohne Netz; der Server erfährt nichts davon.
- **Pling beim Abhaken:** Wer einen Eintrag oder eine Haushaltsaufgabe erledigt, hört einen kurzen Ton. Er lässt sich unter *Einstellungen* für jedes Gerät ausschalten.
- **Darstellung:** hell, dunkel oder wie das System, dazu eine Akzentfarbe, die jede Person für sich wählt. Sie gilt auf allen Geräten ihres Kontos, die anderen behalten ihre eigene.
- **Sync:** Änderungen erscheinen sofort auf allen offenen Geräten. Alles funktioniert auch ohne Netz und wird später abgeglichen.
- **Home Assistant:** sieht Listen und Kalender und kann selbst etwas eintragen, zum Beispiel wenn die Waschmaschine fertig ist. Siehe [unten](#home-assistant).
- **Updates:** Die Android-App findet neue Versionen selbst und installiert sie auf Wunsch.
- **Verschlüsselt:** Die Daten werden auf dem Gerät verschlüsselt. Der Server kann sie nicht lesen. Eine Ausnahme: Übernimmt die Webapp ein Rezept per Link oder sucht sie auf einer Seite nach Bildern, ruft der Server die Seite ab und sieht dabei den Link. Dasselbe gilt für die Bilder daraus. Die Android-App ruft alles selbst ab.

## Familie und Konten

1. *Neue Familie anlegen* mit Name, Benutzername und Passwort. In der Webapp ist der Server schon eingetragen, in der Android-App seine Adresse angeben.
2. Unter *Einstellungen → Familienmitglieder → Einladen* für jede weitere Person einen Link erzeugen. Er gilt sieben Tage und für ein Konto. Dabei wird die Rolle festgelegt, und das Konto lässt sich mit einem Kind aus der App verknüpfen.

| | Elternteil | Kind |
| --- | --- | --- |
| Termine, Listen, Rezepte, Kochplan, Notizen und Tagebücher sehen, anlegen, ändern, abhaken | ja | ja |
| Eigene persönliche Listen, Tagebücher und Notizen, für alle anderen unsichtbar | ja | ja |
| Listen, Tagebücher und Notizen nur für Eltern sehen, anlegen, ändern | ja | nein |
| Kinder anlegen und löschen, Name, Bild und Farbe aller ändern | ja | nein |
| Module ein- und ausschalten | ja | nein |
| Haushaltsaufgaben übernehmen und erledigen | ja | ja |
| Haushaltsaufgaben und Level anlegen, ändern, löschen; Erledigtes anderer zurücknehmen | ja | nein |
| Listen per Link freigeben, Freigaben zurückziehen | ja | nein |
| Konten einladen, entfernen, Rollen ändern | ja | nein |
| Zugänge für Home Assistant einrichten und zurückziehen | ja | nein |

Die Rechte an Konten, an Listen, Tagebüchern und Notizen nur für Eltern und am Freigeben per Link setzt auch der Server durch, die übrigen Rechte nur die App: Der Server sieht die Inhalte nicht und kann sie deshalb nicht unterscheiden. Die Rechte stehen an einer Stelle, in [`app/lib/permissions.dart`](app/lib/permissions.dart).

**Anmeldung:** Unter *Einstellungen → Anmeldung und Sicherheit* lassen sich eine Bestätigung in zwei Schritten (TOTP) und Passkeys einrichten. Ein Passkey ersetzt Passwort und Code.

**Persönliche Listen, Tagebücher und Notizen** gleicht jedes Konto über einen eigenen Bereich ab, den der Server nur diesem Konto gibt. Den Geräten der anderen schickt er davon nichts, auch keine Benachrichtigung. Den Schlüssel dazu schützt der Schlüssel der Familie: Wer zur Familie gehört und zugleich an die Datenbank des Servers kommt, könnte sie mit eigenem Aufwand entschlüsseln. Wird das Konto entfernt, löscht der Server sie. Kategorien sind immer für alle sichtbar. Wer auf einem Gerät ein anderes Konto anmeldet, entfernt dort alles Persönliche des vorigen, nach einer Rückfrage.

**Listen, Tagebücher und Notizen nur für Eltern** liegen ebenso in einem eigenen Bereich, den der Server nur Konten mit der Rolle Elternteil öffnet. Wird ein Konto zum Kinderkonto, verschwinden sie von seinen Geräten, sobald diese verbunden sind. Wird es wieder Elternteil, sind sie nach dem nächsten Verbinden zurück. Für den Schlüssel gilt dasselbe wie bei persönlichen Listen.

**Listen per Link freigeben:** In der Liste oben auf das Teilen-Symbol tippen. Der Link enthält einen eigenen Schlüssel, der nur diese eine Liste öffnet, nicht den der Familie. Er steht hinter dem `#` und kommt nie zum Server, der die Liste deshalb auch hier nicht lesen kann. Zu sehen sind Einträge mit Termin, Wiederholung, Notiz, Markt und Preis, nicht aber, wem sie zugeordnet sind und wer aus der Familie sie abgehakt hat. Änderungen erscheinen nach wenigen Sekunden, sobald ein Gerät der Familie sie mit dem Server abgeglichen hat. Wer den Link weitergibt, gibt auch die Ansicht weiter. Der Link funktioniert nur, wenn der Server auch die Webapp ausliefert (nicht mit `WEB_DIR=off`). Mit *Abhaken erlauben* können Besucher Einträge abhaken. Beim ersten Mal geben sie einen Namen an; er steht dann am Eintrag, für die Familie und für alle mit dem Link, und in der Benachrichtigung. Der Name ist frei gewählt und wird nicht geprüft, in der App steht deshalb „(per Link)“ dahinter. Besucher können zurücknehmen, was über den Link abgehakt wurde, nicht aber, was die Familie abgehakt hat. Der Schalter lässt sich jederzeit umlegen, der Link bleibt gleich. *Zurückziehen* löscht die Kopie auf dem Server; ohne Netz geschieht das beim nächsten Verbinden. Ändert sich, wer die Liste in der Familie sieht, endet die Freigabe ebenfalls.

**Vergessenes Passwort:** Der Server kann es nicht zurücksetzen, weil es die Daten entschlüsselt. Wer noch einen Passkey hat, kommt damit hinein; sonst entfernt ein Elternteil das Konto und lädt neu ein. Verliert das einzige Mitglied seinen Zugang, sind die Daten nicht wiederherstellbar. Am besten haben zwei Erwachsene ein Konto als Elternteil.

**Benachrichtigungen** kommen, wenn jemand anderes etwas abhakt oder einen neuen Termin einträgt. Beides schaltet man unter *Einstellungen* für jedes Gerät einzeln ein. Sie kommen sofort, solange die App läuft oder die Webapp in einem Tab offen ist. Bei geschlossener Android-App dauert es etwa 15 Minuten, je nach Akkusparmodus auch länger. Bei geschlossener Webapp kommen keine.

Ohne Konto liegen die Daten nur auf dem einen Gerät. Eine Sicherung ins Google-Konto ist abgeschaltet, weil sie den Schlüssel enthielte.

## Home Assistant

Die Integration zeigt jede Liste außer Merklisten als To-do-Liste, dazu einen Kalender für die ganze Familie und einen je Person. Automationen können Einträge und Termine lesen, anlegen, ändern, abhaken und löschen. Änderungen kommen in beide Richtungen sofort an.

**Installieren** (ab Home Assistant 2026.10):

1. Ab Home Assistant 2026.11 unter *Einstellungen → Marketplace*, davor in [HACS](https://hacs.xyz), `https://github.com/lotterfriends/tarno-link` als benutzerdefiniertes Repository vom Typ *Integration* hinzufügen.
2. *Tarno Link* suchen, herunterladen und Home Assistant neu starten.

Ohne beides den Ordner `custom_components/tarno_link` nach `config/custom_components` kopieren.

**Verbinden:**

1. In Tarno Link unter *Einstellungen → Home Assistant* einen Zugang einrichten und den Link kopieren. Das können nur Elternteile. Dabei legst du fest, ob Home Assistant auch Listen nur für Eltern sieht.
2. In Home Assistant unter *Einstellungen → Geräte & Dienste → Integration hinzufügen* Tarno Link wählen und den Link einfügen.

Zurückziehen lässt sich der Zugang jederzeit an derselben Stelle in Tarno Link. Er verfällt auch, wenn das Konto, das ihn eingerichtet hat, entfernt oder zum Kinderkonto wird; dann fragt Home Assistant nach einem neuen. Wer die Integration in Home Assistant löscht, gibt ihn damit zurück. Ein anderer Zugang, etwa mit Listen nur für Eltern, lässt sich über *Neu konfigurieren* an der Integration eintragen.

**Beispiel Waschmaschine**, erkannt an einer Steckdose mit Leistungsmessung:

```yaml
alias: Waschmaschine fertig
triggers:
  - trigger: numeric_state
    entity_id: sensor.waschmaschine_leistung
    below: 5
    for: "00:05:00"
actions:
  - action: todo.add_item
    target:
      entity_id: todo.tarno_link_haushalt
    data:
      item: Wäsche aufhängen
      due_date: "{{ now().date() }}"
```

**Beispiel Müll**, am Vorabend um 18 Uhr, wenn der Abfallkalender die Abholung als ganztägigen Termin führt:

```yaml
alias: Müll rausbringen
triggers:
  - trigger: calendar
    entity_id: calendar.abfall
    event: start
    offset: "-06:00:00"
mode: queued
actions:
  - action: todo.add_item
    target:
      entity_id: todo.tarno_link_haushalt
    data:
      item: "{{ trigger.calendar_event.summary }} rausbringen"
      due_datetime: "{{ now() + timedelta(hours=1) }}"
```

Termine legt `calendar.create_event` an, im Familienkalender oder in dem einer Person.

**Gut zu wissen:**

- Persönliche Listen sieht Home Assistant nie, Notizen, Tagebücher und Rezepte auch nicht. Pausierte Einträge blendet es aus. Listeneinträge mit Termin stehen dort nur in ihrer Liste, nicht im Kalender.
- Geburtstage der Personen stehen als ganztägige Termine im Kalender („Mia wird 5“). Ändern lassen sie sich nur in der App.
- Was Home Assistant abhakt, steht in der App als von „Home Assistant“ abgehakt. Wiederholte Einträge rücken dabei wie gewohnt zum nächsten Termin.
- Ist der Server nicht erreichbar, arbeitet Home Assistant mit dem letzten Stand weiter und schickt eigene Einträge später nach.
- Home Assistant speichert die Daten und den Schlüssel der Familie unverschlüsselt in seinem Ordner `.storage`, sie stehen also auch in seinen Backups. Wer Home Assistant bedient, sieht die Listen. Das Zurückziehen des Zugangs sperrt den Weg zum Server, löscht aber nicht, was Home Assistant schon hat.
- Wiederholte Termine kann es alle 1 bis 99 Tage, Wochen, Monate oder Jahre anlegen, jeweils am Tag des ersten Termins, bei Wochen auch an mehreren Wochentagen. Anderes lehnt es ab, weil Tarno Link es nicht kennt.
- Marketplace und HACS richten sich nach den Releases dieses Repositorys und melden deshalb bei jeder neuen Version der App ein Update, auch wenn sich an der Integration nichts geändert hat.

## Server starten

Mit Docker, samt Datenbank und Webapp auf http://localhost:8080:

```bash
cd server
docker compose up --build
```

Ohne Docker braucht der Server Node.js 26 und eine Datenbank. Das Schema legt er selbst an:

```bash
(cd app && flutter build web --release --no-web-resources-cdn)
cd server && npm ci && npm run build        # dist/tarno-link-server.cjs, eine Datei mit Webapp
DB_HOST=… DB_USER=… DB_PASSWORD=… DB_NAME=… node dist/tarno-link-server.cjs
```

**Datenbank:** Voreingestellt ist MySQL (ab 8.0.19). Mit `DB_TYPE=postgres` nimmt er PostgreSQL, mit `DB_TYPE=sqlite` eine einzelne Datei (`DB_FILE`) ganz ohne Datenbankserver, was für eine Familie genügt. Ein späterer Wechsel übernimmt die Daten nicht. Bei SQLite gehören zur Datei im laufenden Betrieb auch `….db-wal` und `….db-shm`; für eine Sicherung den Server anhalten und alle drei kopieren.

Der Server spricht nur HTTP. Öffentlich gehört ein Reverse-Proxy mit TLS davor, der WebSockets auf `/sync` durchreicht und den Header `Host` unverändert lässt.

**Passkeys** gibt es nur über HTTPS und unter einem Domainnamen, nicht unter einer IP-Adresse (Ausnahme: `localhost`). Sie gelten nur für diese Domain, nach einem Umzug müssen sie neu angelegt werden. Für die Android-App muss der Server zusätzlich ihr Signaturzertifikat kennen: den SHA-256-Fingerabdruck aus `apksigner verify --print-certs app-release.apk` in `ANDROID_FINGERPRINTS` eintragen. Der Server liefert dann `/.well-known/assetlinks.json` aus, das Google abruft; er muss dafür aus dem Internet erreichbar sein.

Die wichtigsten Einstellungen, alle weiteren stehen in [`server/src/config.ts`](server/src/config.ts):

| Variable | Standard | |
| --- | --- | --- |
| `PORT`, `HOST` | `8080`, `0.0.0.0` | |
| `DB_TYPE` | `mysql` | `mysql`, `postgres` oder `sqlite` |
| `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD`, `DB_NAME` | `localhost`, `3306` bzw. `5432`, `tarnolink`, –, `tarnolink` | für MySQL und PostgreSQL. `DB_HOST` darf den Port enthalten (`10.0.0.5:3306`), wie Plesk ihn anzeigt. |
| `DB_FILE` | `tarno-link.db` | für SQLite |
| `DATABASE_URL` | – | statt der `DB_…`-Einstellungen: `mysql://…`, `postgres://…` oder `sqlite:Pfad` |
| `SERVER_PRIVATE_KEY` | – | Nur Apps mit dem passenden Server-Schlüssel hereinlassen. Schlüsselpaar erzeugen: `npm run keygen` |
| `MAX_VAULTS` | `0` | Höchstzahl an Familien, `0` = unbegrenzt |
| `NEW_FAMILIES` | `on` | `off`: Niemand kann mehr eine neue Familie anlegen. Anmelden und Einladungen in bestehende Familien gehen weiter. Erst die eigene Familie anlegen, dann abschalten |
| `VAULT_TTL_DAYS` | `365` | Daten einer Familie, die so lange kein Gerät benutzt hat, werden gelöscht, `0` = nie |
| `ANDROID_FINGERPRINTS` | – | Für Passkeys in der Android-App: SHA-256 des Signaturzertifikats, mehrere mit Komma |
| `CLIENT_IP_HEADER` | – | Hinter einem Proxy: Header mit der Client-IP, z. B. `x-forwarded-for` |
| `LOG_FILE` | – | Meldungen zusätzlich in diese Datei schreiben |

### Plesk

Der Server ist eine einzige Datei, `tarno-link-server.cjs`, mit Webapp und allen Abhängigkeiten. `npm install` ist nicht nötig. Die Datei baut `npm run build`, und jeder CI-Lauf legt sie als Artefakt `server` ab.

1. Eine eigene (Sub-)Domain mit SSL-Zertifikat anlegen und die Datei in ihren Anwendungsstamm hochladen (`httpdocs`).
2. Entweder unter *Datenbanken* eine MySQL-Datenbank mit Benutzer anlegen oder SQLite verwenden.
3. Unter *Node.js* Version 26 wählen, als Startdatei `tarno-link-server.cjs` eintragen und als Dokumentenstamm einen leeren Unterordner, z. B. `httpdocs/public`. So liefert nginx keine Dateien aus dem Anwendungsstamm aus.
4. Die Umgebungsvariablen setzen und die App neu starten:

| Variable | Wert |
| --- | --- |
| `DB_USER`, `DB_PASSWORD`, `DB_NAME` | Zugang zur MySQL-Datenbank |
| oder `DB_TYPE`, `DB_FILE` | `sqlite` und `../tarno-data/tarno-link.db` |
| `LOG_FILE` | `../tarno-logs/server.log`, denn die Konsolenausgabe ist in Plesk nicht einsehbar |
| `CLIENT_IP_HEADER` | `!~passenger-client-address`, damit die Limits je Adresse greifen |
| `NEW_FAMILIES` | `off`, sobald die eigene Familie angelegt ist und niemand sonst den Server nutzen soll |
| `ANDROID_FINGERPRINTS` | nur für Passkeys in der Android-App, siehe oben |

Beide Pfade gelten ab dem Anwendungsstamm und liegen absichtlich außerhalb, damit niemand die Dateien abrufen kann. Ist der Anwendungsstamm ein Unterordner von `httpdocs`, zum Beispiel `httpdocs/example.org`, müssen sie mit `../../` beginnen. Ob alles läuft, zeigt `https://<Domain>/health`. Für ein Update die Datei ersetzen und die App neu starten.

**Updates per GitHub Actions:** Einmal eingerichtet, kommt jeder Stand von `main`, der die Tests besteht, per FTP auf den Server, und die App startet neu. *Actions → CI → Run workflow* macht dasselbe von Hand. Dafür in den Einstellungen des Repositorys eintragen, am besten in der Umgebung `production`, beschränkt auf den Branch `main`:

- Secrets `FTP_HOST`, `FTP_USER` und `FTP_PASSWORD`. Nicht als Variablen, denn die stehen in den öffentlichen Protokollen.
- Secret oder Variable `FTP_REMOTE_DIR`: der Anwendungsstamm, vom Startordner des FTP-Zugangs aus, z. B. `httpdocs`, oder `/` für den Startordner selbst
- Variable `APP_URL` (z. B. `https://example.org`), um danach zu prüfen, ob der Server antwortet
- bei Bedarf die Variablen `FTP_PORT`, `FTP_REMOTE_FILE` (andere Startdatei), `FTP_VERIFY_CERT=false` (selbst signiertes Zertifikat) und `FTP_INSECURE=true` (FTP ohne TLS)

Der vorige Server bleibt als `tarno-link-server.cjs.prev` daneben liegen.

## Entwicklung

```bash
cd server && STORE=memory WEB_DIR=../app/build/web npm run dev   # ohne Datenbank
cd app && flutter run -d chrome                                  # Server von Hand eintragen
```

Tests: `npm run typecheck && npm test` im Server, `flutter analyze && flutter test` in der App. Die Servertests laufen mit SQLite, mit `TEST_DATABASE_URLS="mysql://… postgres://…"` auch gegen andere Datenbanken. Der Test des Abgleichs braucht einen laufenden Server, siehe [`app/test/sync_integration_test.dart`](app/test/sync_integration_test.dart).

Die Tests der Integration verbinden Home Assistant mit dem echten Server (braucht Python 3.14 und `npm ci` im Server): `pip install -r home-assistant/requirements.txt`, dann `cd home-assistant && pytest`.

**Android:** `flutter build apk --release`. Ohne `app/android/key.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`) wird mit dem Debug-Schlüssel signiert. Eine so signierte App lässt sich später nicht durch eine richtig signierte aktualisieren.

## Neue Version veröffentlichen

`version` in `app/pubspec.yaml` und in `custom_components/tarno_link/manifest.json` erhöhen (die Tests achten darauf, dass beide gleich sind) und nach `main` übernehmen. Die CI legt dann ein GitHub-Release mit APK und Serverdatei an. Die Android-App sucht dort höchstens alle 12 Stunden oder von Hand (*Einstellungen → Über*), prüft das APK mit der SHA-256 von GitHub und installiert es nach Bestätigung. Die Webapp kommt mit dem Server.

Dafür braucht das Repository zwei Secrets (*Settings → Secrets and variables → Actions*), sonst entsteht kein Release:

| Secret | Inhalt |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Keystore (PKCS12, Alias `tarnolink`), Base64 |
| `ANDROID_KEYSTORE_PASSWORD` | sein Passwort |

Android nimmt ein Update nur an, wenn es mit demselben Schlüssel signiert ist. Geht er verloren, müssen alle die App neu installieren.
