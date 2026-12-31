# Sync und Datenformat

Für weitere Clients. Einer davon ist die [Integration für Home Assistant](../custom_components/tarno_link). Das binäre Protokoll beschreibt [`server/src/protocol.ts`](../server/src/protocol.ts), die Anmeldung mit Server-Schlüssel [`server/src/auth.ts`](../server/src/auth.ts).

## Konten

Ein Client meldet sich mit einem Konto an und bekommt dabei den Sync-Code der Familie. Hat eine Familie Mitglieder, lässt der Server nur noch deren Konten an die Daten; der Sync-Code allein genügt dann nicht.

Befehle sind JSON in einer `ACCOUNT`-Nachricht (`0x06`), die Antwort kommt als `ACCOUNT_OK` (`0x88`) oder `ERROR`. Byte-Werte sind Base64. Alle Befehle stehen in [`server/src/accounts.ts`](../server/src/accounts.ts), für einen Client genügen diese:

| Befehl | Antwort |
| --- | --- |
| `{"op":"login","user","auth","code"?}` | `id`, `role`, `token`, `box`. Fehler 16: `code` (TOTP) fehlt |
| `{"op":"session","token"}` | `id`, `role`, `presence`. Vor jedem `HELLO` auf derselben Verbindung senden, ohne die Antwort abzuwarten. Fehler 11: neu anmelden |
| `{"op":"personal","vault","box"}` | `box`. Liefert den persönlichen Bereich des Kontos; gibt es noch keinen, wird er mit den mitgeschickten Werten angelegt |
| `{"op":"parents","vault","box"}` | `box`. Ebenso für den Bereich der Eltern. Fehler 15: kein Elternteil |
| `{"op":"shares","vault"}` | `shares`: Liste aus `id`, `rev`, `check` und `checks` (Vermerke von Besuchern mit `nr`, `box` und `at`), siehe [Freigaben per Link](#freigaben-per-link) |
| `{"op":"share-put","vault","id","rev","box","check?","applied?"}` | – Fehler 3: zu groß, 7: voll, 15: Kinderkonten legen keine neuen an |
| `{"op":"share-check","vault","id","check"}` | – stellt nur um, ob Besucher abhaken dürfen; `id` wie in der Antwort auf `shares`. Fehler 15: Kinderkonto |
| `{"op":"share-remove","vault","id"}` | – `id` wie in der Antwort auf `shares` |
| `{"op":"logout","token"}` | – |

`auth` und der Schlüssel für `box` entstehen aus dem Passwort: Argon2id (19456 KiB, 2 Durchläufe, Parallelität 1, 32 Byte) mit dem Salt `tarno-link-account-v1:<Benutzername>`, daraus HKDF-SHA256 mit dem Salt `tarno-link-account-v1` und den Infos `auth` und `box`, je 32 Byte. `box` ist Nonce (12 Byte), Chiffretext und Tag (16 Byte) von AES-256-GCM ohne AAD und enthält den Sync-Code.

Zum Prüfen: Benutzer `anna`, Passwort `geheimes Passwort` ergibt als `auth` (hex) `3d0d8a07d2f73379883e263518088bfb23b3a7a0086bf1fdab0a139c7bdba536`.

## Wer die App offen hat

Steht in der Antwort auf `session` `"presence": true`, kann der Client nach `SYNCED` mit `PRESENCE` (`0x07`, ein Byte: 1 oder 0) melden, ob gerade jemand die App vor sich hat. Mit 1 bekommt er sofort und bei jeder Änderung `PRESENT` (`0x8A`): eine JSON-Liste der IDs aller Konten der Familie, die sie offen haben, samt dem eigenen. Der Server merkt sich das nur, solange die Verbindung besteht. Antwortet ein Gerät nicht mehr, verschwindet es nach spätestens einer Minute. Ältere Server ohne `presence` trennen bei `PRESENCE` die Verbindung.

## Zugänge für Geräte

Ein Zugang ist für etwas gedacht, das kein Mitglied ist, etwa Home Assistant. Ein Elternteil richtet ihn ein und zieht ihn zurück. Er öffnet den Vault der Familie und auf Wunsch den der Eltern, nie persönliche, und kann keine Konten verwalten. Wird das Konto, das ihn eingerichtet hat, entfernt oder zum Kinderkonto, verfällt er.

Er besteht aus einem Code im Format des Sync-Codes. Daraus entstehen per HKDF-SHA256 mit dem Salt `tarno-link-access-v1` die ID (Info `id`, 16 Byte) und der Schlüssel der `box` (Info `box`, 32 Byte). `box` ist wie bei den Konten verschlüsselt und enthält JSON mit `code` (Sync-Code der Familie) und, wenn `parents` gesetzt ist, `parents` (Sync-Code des Bereichs der Eltern).

Weitergegeben wird er als Link: `<Adresse der Webapp>#zugang=<Code>`, mit Server-Schlüssel dahinter `&server=<Schlüssel>`.

| Befehl | Antwort |
| --- | --- |
| `{"op":"access-add","access","parents","box"}` | – Nur Elternteile, sonst Fehler 15. `access` ist die ID, `parents` ein Wahrheitswert. Fehler 7: Es gibt schon 20 Zugänge |
| `{"op":"accesses"}` | `accesses`: Liste aus `id`, `parents`, `creator` (ID des Kontos) und `createdAt` (ms). Nur Elternteile |
| `{"op":"access-remove","id"}` | – `id` wie in der Antwort auf `accesses`; trennt auch bestehende Verbindungen. Ohne `id` gibt sich der angemeldete Zugang selbst zurück |
| `{"op":"access","access"}` | `parents`, `box`. Meldet den Zugang an, statt `session` vor jedem `HELLO`. Fehler 11: zurückgezogen |

Zum Prüfen: Der Code `0123456789ABCDEFGHJKMNPQR` ergibt die ID `0c1e94e5c5e9660f4f2164cd3fdee8fe`.

## Bereiche für Eltern und einzelne Konten

Was hier über Listen steht, gilt genauso für Tagebücher und Notizen.

Persönliche Listen liegen in einem eigenen Vault mit eigenem Sync-Code, abgeglichen über eine zweite Verbindung wie der der Familie. Der Server lässt nur das Konto hinein, dem er gehört. `box` enthält den Sync-Code, verschlüsselt wie oben; der Schlüssel entsteht per HKDF-SHA256 aus dem Sync-Code der Familie mit dem Salt `tarno-link-personal-v1` und der Info `box`.

Listen nur für Eltern liegen genauso in einem weiteren Vault je Familie, mit eigener Verbindung und dem Salt `tarno-link-parents-v1`. Hinein kommen alle Konten mit der Rolle Elternteil. `DELETE_VAULT` lehnt der Server für beide Bereiche ab. Andere Konten der Familie bekommen auf `HELLO` den Fehler 15; er trennt auch bestehende Verbindungen eines Kontos, das zum Kinderkonto wird. Die App entfernt den Bereich dann vom Gerät.

In beiden gibt es nur die Arten `l`, `i`, `p`, `d`, `t`, `b`, `s`, `a`, `v` und `x`. Die IDs persönlicher Listen beginnen mit `p-`, die der Listen nur für Eltern mit `e-`, im Vault der Familie kommen sie nie vor. Wechselt eine Liste, wird sie mit neuen IDs im anderen Vault angelegt und im alten gelöscht. Ändert ein Gerät ohne Netz gerade die alte Notiz, taucht sie im alten Vault mit dieser Änderung wieder auf, neben der umgezogenen; verloren geht nichts.


## Freigaben per Link

Eine Liste ist freigegeben, solange es zu ihr einen Datensatz `s` gibt. Sein `code` hat dasselbe Format wie ein Sync-Code, ist aber nur für diese Freigabe. Der Link ist die Adresse der Webapp mit `#liste=<Code>`. Aus dem Code entstehen per HKDF-SHA256 mit dem Salt `tarno-link-share-v1` die ID (Info `id`, 16 Byte), der Schlüssel der `box` (Info `box`, 32 Byte) und der für `rev` (Info `rev`, 32 Byte).

`box` ist wie bei den Konten verschlüsselt und enthält JSON mit `name`, `icon`, `offers?`, `memo?`, `tagged?`, `tagIcons?` (je verwendetem Tag mit Icon dessen Icon), `check?` (Besucher dürfen abhaken, nie bei `memo`) und `items`: die Listeneinträge mit den Feldern `id`, `sort`, `text`, `done?`, `due?`, `repeat?`, `pause?`, `note?`, `store?`, `price?`, `until?`, `steps?` und `tag?`, mit `check` auch `guest?`. Als Base64 darf sie höchstens 350.000 Zeichen lang sein, je Vault gibt es höchstens 50 Freigaben. `rev` sind die ersten 16 Byte des HMAC-SHA256 über dieses JSON; gleicher Inhalt hat so immer dieselbe Kennung.

`GET /share/<ID>` (hex, klein) liefert ohne Anmeldung JSON mit `box` und `checks`, den offenen Vermerken von Besuchern (nur deren `box`), und einem ETag. 404 heißt, dass die Freigabe zurückgezogen ist. Bilder an Einträgen und wem sie zugeordnet sind gehören nicht zur Kopie. In der Übersicht (`shares`) steht statt der ID ihr SHA-256.

Jedes Gerät, das mit dem Vault der Liste verbunden ist, hält die Kopien aktuell: Weicht `rev` ab, sendet es sie neu. Nach Änderungen anderer Geräte wartet es ein paar Sekunden und fragt vorher nach, ob die Kopie schon da ist. Kopien, zu denen es keinen Datensatz `s` (mehr) gibt, löscht es; kennt es sie noch gar nicht, wartet es damit zehn Sekunden, weil der Datensatz noch unterwegs sein kann.

**Abhaken:** Steht im Datensatz `check`, dürfen Besucher abhaken. Das Gerät gibt `check` bei `share-put` mit, der Server übernimmt es nur von Elternteilen. Ein Besucher sendet mit `POST /share/<ID>` einen Vermerk: JSON mit `item` (ID des Eintrags), `done` und `name`, verschlüsselt wie die Liste, als Base64 höchstens 1000 Zeichen. 403 heißt, dass Abhaken nicht erlaubt ist, 507, dass schon 300 Vermerke warten. Der Server meldet den verbundenen Geräten des Vaults mit `SHARE_CHECKED` (`0x89`, ohne Inhalt), dass es Vermerke gibt.

Die Geräte holen sie mit `shares` und übertragen sie der Reihe nach in die Liste: Der Eintrag bekommt `done`, `guest` (den Namen) und als `doneAt` den Zeitpunkt des Servers, `doneBy` fehlt. Aufhaken gilt nur für Einträge mit `guest`. Der Name wird auf eine Zeile und 40 Zeichen gekürzt; Vermerke ohne Namen, zu fremden, gelöschten oder pausierten Einträgen entfallen. Im Datensatz `s` steht danach in `seen` der Zeitpunkt `at` des letzten Vermerks, je Freigabe streng aufsteigend: Was nicht später kam, wirkt auf keinem Gerät noch einmal. Mit der nächsten Kopie nennt das Gerät in `applied` die Nummern der erledigten Vermerke, der Server löscht sie im selben Schritt. Bis dahin rechnet die Ansicht sie selbst ein.

## Schlüssel

Der Sync-Code hat 25 Zeichen Crockford-Base32 (Großbuchstaben, ohne Bindestriche). Daraus leitet HKDF-SHA256 mit dem Salt `tarno-link-sync-v1` je 32 Byte ab:

| Info | Verwendung |
| --- | --- |
| `vault` | die ersten 16 Byte sind die Vault-ID für `HELLO` |
| `enc` | Schlüssel für AES-256-GCM |
| `mac` | Schlüssel für HMAC-SHA256: Die ersten 16 Byte des HMAC über den Namen eines Datensatzes sind sein Schlüssel auf dem Server |

Zum Prüfen: Der Code `0123456789ABCDEFGHJKMNPQR` ergibt die Vault-ID `eee360db3a90b4b384dc294ac7a6d255`, der Name `l:supermarkt` den Schlüssel `1fcd9343accddbae289cd6b0b1087bef`.

## Datensätze

Ein Datensatz ist Nonce (12 Byte), Chiffretext und Tag (16 Byte); der Schlüssel auf dem Server ist die AAD. Der Klartext ist JSON:

```json
{"k": "i:4f…", "m": 1798558340215, "v": {"id": "4f…", "…": "…"}}
```

- `k`: Name, `<Art>:<ID>`
- `m`: Zeitpunkt der Änderung in ms. Der neueste gewinnt, bei Gleichstand der größere JSON-Text. Ein Client verwendet nie einen kleineren Wert als den größten, den er gesehen hat.
- `v`: Inhalt, fehlt bei gelöschten Einträgen

Verschlüsselt darf ein Datensatz höchstens 48 KB groß sein.

| Art | Inhalt | Felder (optionale fehlen, wenn sie leer sind) |
| --- | --- | --- |
| `k` | Kind | `name`, `color` (Platz in der Palette), `photo?` (JPEG, base64), `birthday?` (Tag der Geburt; der Kalender zeigt ihn jedes Jahr, ohne eigenen Termin `e`; wer am 29. Februar geboren ist, hat sonst am 28. Geburtstag) |
| `g` | Kategorie | `name`, `icon` (Name aus `app/lib/icons.dart` oder ein Emoji) |
| `l` | Liste | `name`, `icon` (wie bei `g`), `category?`, `child?` (ID eines Kindes oder Mitglieds, zu dem die Liste gehört), `offers?` (Angebotsliste), `images?` (Bilder der Einträge schon in der Liste zeigen), `memo?` (Merkliste, siehe unten), `tagged?` (nach Tags gruppieren; ohne Wirkung mit `offers`) |
| `i` | Listeneintrag | `list`, `text`, `done?`, `doneBy?` (ID des Kontos, `home-assistant` für Home Assistant), `guest?` (statt `doneBy`: Name eines Besuchers, der über einen Link abgehakt hat), `doneAt?` (ms), `due?`, `repeat?`, `pause?` und `next?` (Wiederholung, siehe unten), `note?`, `links?` (Liste von Adressen, http oder https), bei Angeboten `store?`, `price?` (Cent), `until?`, dazu `tag?` (gilt nur, wenn die Liste `tagged` ist und es ihn dort als `a` gibt, ohne Groß- und Kleinschreibung zu unterscheiden), `people?` (IDs der Kinder oder Mitglieder, denen er zugeordnet ist; ohne sie gehört er im Kalender zu `child` der Liste), `steps?` (Unteraufgaben in ihrer Reihenfolge, je `id`, `text` und `done?`) |
| `e` | Termin | `title`, `start`, `end`, `children?` (IDs der Kinder), `parents?` (IDs der Mitglieder, auch von Kinderkonten; fehlt beides = Familie), `location?`, `note?`, `repeat?` (`daily`, `weekly`, `biweekly`, `monthly`, `yearly`) oder für alles andere `interval?` (siehe unten), `until?` (letzter Tag, an dem eine Wiederholung beginnen darf), `skip?` (gelöschte Tage), `by?` (wer ihn eingetragen hat: ID des Kontos oder `home-assistant`; wann, steht in `sort`) |
| `n` | Notiz | `child` (ID eines Kindes oder Mitglieds; leer = ganze Familie), `title`, `text`: je Zeile auf Wunsch mit `# ` (Überschrift, bis `###`), `- ` oder `1. ` (Listen) am Anfang, darin `**fett**`, `*kursiv*` und `~~durchgestrichen~~`. Die Zeichen zählen nur am Rand von Wörtern, siehe `app/lib/note_format.dart` |
| `v` | Notiz nur für Eltern oder persönlich | wie `n`. Eine eigene Art, weil App-Versionen vor 0.37.0 `n` nur im Vault der Familie kennen: Anderswo würden sie den Datensatz verwerfen und als gelöscht zurückmelden |
| `m` | Familienmitglied | `name`, `color?` (Platz in der Palette; fehlt = ergibt sich aus der Reihenfolge), `accent?` (selbst gewählte Akzentfarbe der App als Zahl 0xRRGGBB; fehlt = die übliche), `photo?` (JPEG, base64), `birthday?` (wie bei `k`), `child?` (verknüpftes Kind), `childRole?` (Konto mit der Rolle Kind), `removed?` (Konto entfernt). `id` ist die ID des Kontos. Zeigt `child` auf ein vorhandenes Kind, gilt alles, was dem Mitglied zugeordnet ist, als dem Kind zugeordnet |
| `r` | Rezept | `name`, `servings` (Portionen, für die die Mengen gelten), `minutes?`, `ingredients?` (Liste von Texten wie „500 g Mehl“; endet einer mit `:`, ist er eine Überschrift), `steps?` (ein Schritt je Zeile), `note?` (eigene Anmerkung), `categories?` (Namen der Kategorien, Groß- und Kleinschreibung egal), `source?` (Webseite), `photo?` (JPEG, base64) |
| `c` | Mahlzeit im Kochplan | `day?` (`yyyy-MM-dd`, fehlt = noch ohne Tag), `name`, `recipe?` (ID des Rezepts), `time?` (`breakfast`, `lunch`, `dinner`), `servings?` (fehlt = wie im Rezept), `shopped?` (Zutaten stehen auf einer Liste), `stocked?` (Zutaten sind zu Hause) |
| `p` | Frühere Einträge | `list`, `text`, `count` (wie oft gelöscht), `hidden?` (ms: was bis dahin angelegt wurde, wird nicht vorgeschlagen). Für die Vorschläge; `id` ist `<Liste>:<Text>`, der Text klein geschrieben und mit einfachen Leerzeichen, höchstens 100 Zeichen. `sort` ist der Zeitpunkt, zu dem der jüngste Eintrag angelegt wurde |
| `d` | Tagebuch | `person` (ID eines Kindes oder Mitglieds), `name`, `icon` (wie bei `g`), `fields?`: je Feld `id`, `name`, `type` (`text`, `number`, `yesNo`, `choice`), bei `choice` `options` (Liste von Texten), `help?` (Beschreibung zum Ausfüllen); `former?`: frühere IDs, siehe unten |
| `t` | Tagebucheintrag | `diary`, `at` (mit oder ohne Uhrzeit), `note?`, `values?`: je ID eines Felds ein Text, eine Zahl oder ein Wahrheitswert, bei `choice` der gewählte Text. Ganze Zahlen ohne Nachkommastellen (`3`, nicht `3.0`). Werte gelöschter Felder bleiben stehen und werden nicht angezeigt. Die Art eines Felds lässt sich ändern, ein Wert passt also nicht immer zu ihr |
| `s` | Freigabe per Link | `code`, `check?` (Besucher dürfen abhaken), `seen?` (ms, siehe [Freigaben per Link](#freigaben-per-link)). `id` ist die der Liste |
| `b` | Teil eines Bildes an einem Listeneintrag | `list`, `item` (ID des Eintrags ohne `~N`: gilt für alle Einträge einer Wiederholung), `count` (Teile des Bildes), `file` (Name, unter dem der Inhalt lokal liegt; bleibt beim Umzug der Liste gleich), `data` (Stück des JPEG, base64). `id` ist `<Bild>.<Teil>`, gezählt ab 0; die `data` aller Teile aneinandergehängt ergeben das JPEG. Der Inhalt ändert sich nie |
| `f` | Lieblingsrezept der Familie | nur `id` (dieselbe wie beim Rezept) und `sort`. Eigener Datensatz, damit ein Herz keine gleichzeitige Änderung am Rezept überschreibt |
| `a` | Tag einer Liste | `list`, `name` (höchstens 40 Zeichen), `icon?` (wie bei `g`). `id` ist `<Liste>:<Name>`, der Name klein geschrieben. Eigener Datensatz, damit gleichzeitig angelegte Tags erhalten bleiben |
| `o` | Schalter eines Moduls | `on` (Wahrheitswert). `id` ist der Name des Moduls, bisher `cooking` („Kochen“) und `chores` („Haushalt“). Fehlt der Datensatz, ist das Modul an. Ist es aus, zeigt der Client dessen Einträge (`r`, `c`, `f` bzw. `h`, `z`, `q`, `w`) nirgends an und findet sie nicht in der Suche, gleicht sie aber weiter ab |
| `h` | Haushaltsaufgabe | `title`, `points` (Wert, 0 bis 9999), `due` (Tag, an dem das Mal `turn` fällig ist), `turn?` (Nummer, fehlt = 0), `repeat?` (wie bei `i`; fehlt = einmalig), `fromDone?` (ab dem Tag des Erledigens zählen statt ab `due`), `people?` (IDs der Zuständigen, Kinder oder Mitglieder; fehlt = im Pool), `note?` |
| `z` | Erledigtes Mal einer Haushaltsaufgabe | `chore`, `turn` (Nummer), `title`, `points`, `due` (Stand der Aufgabe dabei), `doneAt` (ms), `doneBy?` (wer die Punkte bekommt), `next?` (nächste Fälligkeit). `id` ist `<Aufgabe>~<Nummer>` |
| `q` | Aus dem Pool übernommenes Mal | `chore`, `turn`, `person` (wer es übernommen hat). `id` wie bei `z`. Eigener Datensatz, damit ein Übernehmen ohne Netz das Erledigen nicht überschreibt; ohne Wirkung, sobald es `z` gibt oder `h` `people` hat |
| `w` | Level der Familie | `levels`: Liste aus `name` und `points`, aufsteigend, das erste mit 0. `id` ist `levels`. Fehlt der Datensatz, gelten die Vorgaben der App |
| `x` | Platz einer Notiz oder Liste | nur `id` (dieselbe wie bei `n`, `v` oder `l`, im selben Vault) und `sort`; erst da, wenn sie jemand verschoben hat, sonst gilt das `sort` der Notiz oder Liste. Eigener Datensatz, damit Verschieben keine gleichzeitige Änderung am Inhalt überschreibt. Zieht sie in einen anderen Bereich um, zieht er mit. App-Versionen vor 0.58.0 verwenden ihn nur für Notizen |
| `y` | Platz eines Listeneintrags | `list`, `id` (die des Eintrags ohne `~N`: gilt für alle Einträge einer Wiederholung; sind davon mehrere offen, hat jeder seinen eigenen mit der ganzen ID, der dann vorgeht) und `sort`; erst da, wenn ihn jemand verschoben hat. Eigener Datensatz aus demselben Grund wie `x`. Wechselt der Eintrag die Liste, zieht er mit |

Alle haben außerdem `id` und `sort` (Reihenfolge, Zeitpunkt des Anlegens in ms). Für verschobene Notizen und Listen gilt stattdessen das `sort` aus `x`, für verschobene Listeneinträge das aus `y`.

**Zeiten** sind Ortszeiten ohne Zeitzone: `yyyy-MM-ddTHH:mm`, ganztägig `yyyy-MM-dd`. Das Ende eines ganztägigen Termins ist sein letzter Tag. Fällt eine monatliche oder jährliche Wiederholung auf einen Tag, den es nicht gibt, gilt der letzte Tag des Monats.

**Verschieben:** Wechselt ein Eintrag die Liste, wird er samt seinen Bildern dort mit neuen IDs angelegt und der alte gelöscht, auch innerhalb eines Vaults. `file` der Bilder bleibt gleich. Die App verschiebt nur Offenes und zählt es nicht zu den früheren Einträgen.

**Merklisten** (`memo`) haben Punkte statt Aufgaben: Niemand hakt sie ab, auch kein Besucher über einen Link (`check` ist dann aus; Vermerke, die der Server schon vorher angenommen hat, gelten noch). Stehen an einem Eintrag noch `due`, `repeat` und `pause`, weil die Liste vorher keine Merkliste war, gelten sie nicht, solange `memo` gesetzt ist; Abgehaktes bleibt abgehakt. Eine Aufgabe aus einem Punkt ist ein eigener Eintrag in einer anderen Liste, ohne Verweis auf den Punkt.

**Wiederholte Listeneinträge** haben `due` und `repeat` mit `unit` (`day`, `week`, `month`, `year`), `every` (alle N, 1 bis 99), bei Wochen `days` (1 = Montag bis 7 = Sonntag) und bei Monaten und Jahren `day` (Tag des Monats). Wer einen abhakt, entfernt daran `repeat`, legt den nächsten Eintrag an und trägt dessen ID in `next` ein. Der nächste entsteht mit `repeat`, neuem `due`, ohne `until` und mit offenen `steps`. Neues `due` ist der erste Termin nach dem bisherigen, der nicht vor dem heutigen Tag liegt. Die IDs sind `<id>`, `<id>~1`, `<id>~2` usw.: So legen zwei Geräte, die denselben Eintrag ohne Netz abhaken, auch denselben nächsten an. Ist der nächste schon da und offen, bleibt er; ist er schon abgehakt, zählt die nächste freie Nummer. Ein so angelegter Eintrag wird zuerst mit Zeitstempel 0 gesendet, damit er keinen überschreibt, den ein anderes Gerät schon abgehakt hat. Wer wieder aufhakt, entfernt `next`; ist der Eintrag dahinter noch offen und unverändert, löscht er ihn und übernimmt dessen `repeat`.

**Wiederholte Termine** mit `interval` haben darin `unit` und `every` wie `repeat` bei Listeneinträgen, bei Wochen mit mehreren Wochentagen auch `days`. Gezählt wird ab `start`, Wochen ab dem Montag seiner Woche; ein einzelner Wochentag und der Tag im Monat folgen aus `start` und stehen nicht dabei. `start` gehört immer dazu, auch wenn sein Wochentag in `days` fehlt. Für Abstände, die es als Namen gibt, steht der Name in `repeat` und `interval` fehlt. Ein eigenes Feld ist es, weil App-Versionen vor 0.54.0 und die Integration in `repeat` nur die Namen erwarten; sie zeigen solche Termine nur einmal, am ersten Tag.

**Pausiert** ist ein wiederholter Eintrag, solange `pause` kein `until` hat oder `until` nach heute liegt. `from` ist der Tag von `due` beim Pausieren. Mit `until` steht `due` schon während der Pause auf dem ersten Termin ab diesem Tag; danach geht es weiter, ohne dass jemand den Eintrag ändert, `pause` bleibt dann bedeutungslos stehen. Wer von Hand fortsetzt, entfernt `pause` und setzt `due` auf den ersten Termin ab heute, gezählt von `from`. Beim Abhaken entfällt `pause`.

**Haushaltsaufgaben:** Erledigen ändert `h` nicht, sondern legt `z` für das anstehende Mal an. Welches das ist, ergibt sich aus dem erledigten `z` mit der höchsten Nummer ab `h.turn`: Es folgt die Nummer danach, fällig an dessen `next`; ohne `next` steht nichts mehr an. Gibt es kein solches `z`, gelten `turn` und `due` aus `h`. Wer die Aufgabe bearbeitet, schreibt die Nummer und Fälligkeit des anstehenden Mals hinein. `next` liegt immer nach dem Tag des Erledigens. Der Punktestand ist die Summe der `points` aller erledigten `z` je `doneBy`. Wer das Erledigen zurücknimmt, löscht `z`; steht in `h` schon die Nummer danach und ist sie offen, trägt er dort Nummer und Fälligkeit aus `z` wieder ein. Am Tag des Erledigens lässt sich das nächste Mal nicht vorziehen, außer es ist schon fällig.

**Tagebücher umziehen:** Wechselt ein Tagebuch den Bereich, stehen seine bisherigen IDs in `former`. Seine Einträge bekommen die ID `<neues Tagebuch>~<alte ID, nach dem letzten ~>`. Trifft später noch ein Eintrag für eine der früheren IDs ein, weil ein Gerät kein Netz hatte, zieht ihn der Client genauso um und löscht den alten.

**Löschen** kaskadiert im Client: Wer eine Liste löscht, löscht auch ihre Einträge, früheren Einträge, ihre Freigabe und ihr `x`, bei einem Tagebuch dessen Einträge, bei einem Rezept das Herz, bei einer Notiz ihr `x`, bei einer Haushaltsaufgabe ihre `q`: Die `z` bleiben wegen der Punkte. Wer einen einzelnen Eintrag löscht, zählt ihn bei den früheren Einträgen mit. Einträge, deren Liste fehlt, werden nicht angezeigt. Mahlzeiten bleiben stehen, wenn ihr Rezept gelöscht wird, und zeigen dann `name`.
