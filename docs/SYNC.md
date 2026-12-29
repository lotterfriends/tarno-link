# Sync und Datenformat

Für weitere Clients, etwa die geplante Integration für Home Assistant. Das binäre Protokoll beschreibt [`server/src/protocol.ts`](../server/src/protocol.ts), die Anmeldung mit Server-Schlüssel [`server/src/auth.ts`](../server/src/auth.ts).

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
| `k` | Kind | `name`, `color` (Platz in der Palette), `photo?` (JPEG, base64) |
| `g` | Kategorie | `name`, `icon` |
| `l` | Liste | `name`, `icon`, `category?`, `child?`, `offers?` (Angebotsliste) |
| `i` | Listeneintrag | `list`, `text`, `done?`, `due?`, `note?`, bei Angeboten `store?`, `price?` (Cent), `until?` |
| `e` | Termin | `title`, `start`, `end`, `children?` (IDs, fehlt = Familie), `location?`, `note?`, `repeat?` (`daily`, `weekly`, `biweekly`, `monthly`, `yearly`), `until?`, `skip?` (gelöschte Tage) |
| `n` | Notiz | `child`, `title`, `text` |

Alle haben außerdem `id` und `sort` (Reihenfolge, Zeitpunkt des Anlegens in ms).

**Zeiten** sind Ortszeiten ohne Zeitzone: `yyyy-MM-ddTHH:mm`, ganztägig `yyyy-MM-dd`. Das Ende eines ganztägigen Termins ist sein letzter Tag. Fällt eine monatliche oder jährliche Wiederholung auf einen Tag, den es nicht gibt, gilt der letzte Tag des Monats.

**Löschen** kaskadiert im Client: Wer eine Liste löscht, löscht auch ihre Einträge. Einträge, deren Liste fehlt, werden nicht angezeigt.
