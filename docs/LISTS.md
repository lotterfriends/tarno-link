# Listen importieren und exportieren

Der Code dazu steht in [`app/lib/list_transfer`](../app/lib/list_transfer). Gelesen und geschrieben wird auf dem Gerät, der Server erfährt nichts davon.

## Eigenes Format

Eine JSON-Datei in UTF-8. Die Datei ist nicht verschlüsselt.

```json
{
  "format": "tarno-link/lists",
  "version": 1,
  "exported": "2027-01-04T18:30",
  "lists": [
    {
      "name": "Supermarkt",
      "icon": "basket",
      "category": { "name": "Einkaufen", "icon": "cart" },
      "tagged": true,
      "tags": [{ "name": "Obst", "icon": "🍎" }],
      "items": [
        {
          "text": "Äpfel",
          "due": "2027-01-05",
          "repeat": { "unit": "week", "every": 1, "days": [2] },
          "note": "die roten",
          "steps": [{ "text": "wiegen" }, { "text": "waschen", "done": true }],
          "links": ["https://example.org/"],
          "tag": "Obst",
          "people": ["Mia"]
        },
        { "text": "Butter", "done": true, "doneAt": "2027-01-04T17:05:00.000Z" }
      ]
    }
  ]
}
```

Pflicht sind `format`, `version`, `lists`, je Liste `items` und je Eintrag `text`. Alles andere fehlt, wenn es leer oder `false` ist. IDs kommen nicht vor: Personen, Kategorien und Tags stehen mit Namen da.

`version` steigt nur, wenn ältere Apps die Datei falsch verstehen würden; sie lehnen sie dann ab. Unbekannte Felder überliest die App, neue brauchen also keine neue Version.

**Liste**

| Feld | Inhalt |
| --- | --- |
| `name` | Name |
| `icon` | Name eines Symbols aus [`icons.dart`](../app/lib/icons.dart) oder ein Emoji |
| `category` | `name` und `icon` der Kategorie. Fehlt sie beim Import, wird sie angelegt |
| `person` | Name der Person, zu der die Liste gehört. Gibt es sie nicht, gehört die Liste der Familie |
| `visibility` | `parents` oder `personal`, sonst sieht die Familie die Liste. Beim Import nur die Vorauswahl |
| `offers`, `memo`, `tagged`, `showImages` | `true` für Angebotsliste, Merkliste, Tags, Bilder in der Liste |
| `tags` | Tags der Liste, je `name` und `icon` |
| `items` | Einträge in ihrer Reihenfolge |

**Eintrag**

| Feld | Inhalt |
| --- | --- |
| `text`, `note` | Text und Notiz |
| `done`, `doneAt` | Abgehakt, und wann (ISO 8601 mit Zeitzone). Von wem, steht nicht in der Datei |
| `due` | Termin als Ortszeit: `2027-01-05` oder `2027-01-05T15:00` |
| `repeat` | `unit` (`day`, `week`, `month`, `year`), `every` (1 bis 99), bei Wochen `days` (1 = Montag), bei Monaten und Jahren `day` (Tag des Monats) |
| `pause` | Pause der Wiederholung: `from` und, wenn sie endet, `until` |
| `steps` | Unteraufgaben in ihrer Reihenfolge, je `text` und `done`, höchstens 100 |
| `links` | Webadressen, höchstens 10 |
| `tag` | Tag |
| `people` | Namen der zugeordneten Personen; unbekannte entfallen beim Import |
| `store`, `price`, `validUntil` | Bei Angeboten: Markt, Preis in Euro, letzter Tag |
| `images` | JPEGs, base64-kodiert |
| `series` | Gleiche Zahl bei Einträgen, die durch Wiederholung auseinander entstanden sind. Sie teilen sich Bilder, die nur beim ersten stehen |

## Fremde Formate

**Unteraufgaben** übernimmt die App aus allen Quellen, die welche haben: Checklisten in Trello und TickTick, Schritte in Microsoft To Do, untergeordnete Aufgaben in Todoist, Asana, Google Tasks und iCalendar, eingerückte Punkte in Text und Markdown. Die App kennt nur eine Ebene, tiefere kommen in dieselbe. Hat eine Unteraufgabe selbst einen Termin, eine Notiz oder Ähnliches, wird sie ein eigener Eintrag.

Die App erkennt das Format am Inhalt. ZIP-Dateien durchsucht sie nach allem, was sie kennt; Text ohne Punkte oder Kästchen und Tabellen ohne passende Spalten lässt sie dort aus.

| Quelle | Datei | Besonderheiten |
| --- | --- | --- |
| Microsoft To Do | Text aus „Kopie senden“, JSON aus Microsoft Graph | Emoji vor dem Namen wird das Icon der Liste, `✭` der Tag „Wichtig“, `✔` heißt erledigt |
| Todoist | CSV eines Projekts, ZIP der Sicherung | Abschnitte werden Tags. Termine in Worten („jeden Montag“) stehen in der Notiz |
| TickTick | CSV der Sicherung | Ordner werden Kategorien |
| Google Tasks | `Tasks.json` oder ZIP aus Google Takeout | |
| Google Notizen (Keep) | JSON oder ZIP aus Google Takeout | nur Notizen mit Kästchen |
| Trello | JSON eines Boards | Das Board wird eine Kategorie, Archiviertes entfällt |
| Asana | CSV eines Projekts | Abschnitte werden Tags |
| iCalendar | `.ics` mit Aufgaben (VTODO), z. B. aus Nextcloud, Tasks.org, Thunderbird, Apple Erinnerungen | Kalendertermine werden nicht eingelesen |
| Markdown | Listen mit `-`, `*`, `+`, Zahlen, `[ ]` und `[x]` | Überschriften der obersten Ebene werden Listen, die darunter Tags |
| Tabelle | CSV mit einer Spalte wie `Title`, `Name` oder `Aufgabe` | auch deutsche Spaltennamen, z. B. aus Outlook |
| Text | eine Zeile je Eintrag | auch dann, wenn nur vereinzelte Zeilen mit einem Strich oder einer Zahl beginnen |

Was die App nicht kennt, landet nach Möglichkeit in der Notiz:

- **Weitere Tags** neben dem ersten, denn ein Eintrag hat höchstens einen.
- **Unteraufgaben** über die hundertste hinaus.
- **Links**, die keine Webadressen oder zu lang sind.
- **Tags** in einer Angebotsliste. Andere bestehende Listen zeigen nach dem Import Tags, wenn die Einträge welche haben.
- **Erledigt-Daten** in Tabellen, die sich nicht lesen lassen; der Eintrag gilt trotzdem als erledigt.
- **Wiederholungen**, die sich nicht abbilden lassen, etwa „jeden zweiten Dienstag im Monat“.
