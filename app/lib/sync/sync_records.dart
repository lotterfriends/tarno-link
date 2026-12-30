import 'dart:convert';
import 'dart:math';

import '../models.dart';

/// Abbildung der App-Daten auf einzeln synchronisierte Datensätze, je Eintrag
/// einer: `<art>:<id>` (Arten siehe [Kind]). So überschreiben sich zwei
/// Geräte nur, wenn sie denselben Eintrag ändern.
///
/// Inhalt ist jeweils der JSON-Text, wie ihn dieses Gerät erzeugt
/// („kanonisch“). Verglichen wird immer mit dem eigenen kanonischen Text.
Map<String, String> recordsOf(AppData data) => {
      for (final kind in Kind.values)
        for (final e in data.table(kind).values)
          '${kind.prefix}:${e.id}': jsonEncode(e.toJson()),
    };

/// Art und ID eines Datensatzes; `null` = unbekannte Art (z. B. von einer
/// neueren App-Version).
(Kind, String)? _split(String name) {
  final at = name.indexOf(':');
  if (at < 0) return null;
  final kind = Kind.ofPrefix(name.substring(0, at));
  return kind == null ? null : (kind, name.substring(at + 1));
}

/// Kanonischer Inhalt eines einzelnen Datensatzes (`null` = nicht vorhanden).
String? contentOf(AppData data, String name) {
  final key = _split(name);
  if (key == null) return null;
  final e = data.table(key.$1)[key.$2];
  return e == null ? null : jsonEncode(e.toJson());
}

/// Übernimmt einen Datensatz in [data]. [value] ist der dekodierte JSON-Wert,
/// `deleted` = Datensatz wurde gelöscht. Unbekannte Arten werden ignoriert.
///
/// Ungültige Inhalte werfen eine Ausnahme, bevor [data] verändert wird –
/// sonst würde der bisherige Eintrag entfernt und die Löschung an alle
/// Geräte verteilt.
void applyRecord(AppData data, String name, Object? value,
    {bool deleted = false}) {
  final key = _split(name);
  if (key == null) return;
  final (kind, id) = key;
  if (deleted) {
    data.table(kind).remove(id);
    return;
  }
  final e = kind.fromJson(value as Map<String, dynamic>);
  if (e.id != id) throw const FormatException('ID passt nicht');
  data.put(e);
}

/// Datensätze von Bildern tragen auf dem Server zusätzlich den Inhalt. Hier
/// steht er nicht in den Daten, sondern im Bildspeicher.
const _imageData = 'data';

/// Nimmt den Inhalt eines Bildes aus dem empfangenen Datensatz [name] heraus.
/// Liefert `null`, wenn es kein Bild ist, sonst Datei und Inhalt.
({String file, String data})? takeImage(String name, Object? value) {
  if (_split(name)?.$1 != Kind.image) return null;
  final j = value as Map<String, dynamic>;
  return (
    file: ItemImagePart.fromJson(j).file,
    data: j.remove(_imageData) as String
  );
}

/// Stand eines Datensatzes, wie er zuletzt synchronisiert wurde.
class SyncEntry {
  SyncEntry(this.content, this.modified, {this.pending = false});

  /// Kanonischer Inhalt; `null` = gelöscht.
  String? content;

  /// Zeitstempel der Änderung (Hybrid-Uhr, ms) – neuester gewinnt.
  int modified;

  /// Lokale Änderung, die der Server noch nicht bestätigt hat.
  bool pending;

  List<Object?> toJson() => [
        content,
        modified,
        if (pending) 1,
      ];

  factory SyncEntry.fromJson(List<dynamic> j) => SyncEntry(
      j[0] as String?, (j[1] as num).toInt(),
      pending: j.length > 2);
}

enum Role {
  parent('Elternteil'),
  child('Kind');

  const Role(this.label);
  final String label;

  static Role of(Object? name) => name == 'child' ? child : parent;
}

/// Konto, mit dem dieses Gerät angemeldet ist (siehe account_client.dart).
class SyncAccount {
  const SyncAccount({
    required this.id,
    required this.user,
    required this.token,
    required this.since,
    this.role = Role.parent,
  });

  final String id;

  /// Benutzername.
  final String user;

  /// Sitzung auf dem Server (base64).
  final String token;

  /// Seit wann dieses Gerät angemeldet ist, in ms seit 1970.
  final int since;

  /// Vom Server vergeben; wird bei jeder Verbindung aufgefrischt.
  final Role role;

  SyncAccount withRole(Role role) =>
      SyncAccount(id: id, user: user, token: token, since: since, role: role);

  Map<String, dynamic> toJson() =>
      {
        'id': id,
        'user': user,
        'token': token,
        'since': since,
        'role': role.name,
      };

  factory SyncAccount.fromJson(Map<String, dynamic> j) => SyncAccount(
        id: j['id'] as String,
        user: j['user'] as String,
        token: j['token'] as String,
        since: (j['since'] as num).toInt(),
        role: Role.of(j['role']),
      );
}

/// Lokaler Sync-Zustand (Code, Server, letzter Stand, Snapshot je Datensatz).
class SyncState {
  SyncState({
    required this.url,
    required this.code,
    this.seq = 0,
    this.clock = 0,
    this.epoch,
    this.serverKey,
    this.account,
    Map<String, SyncEntry>? records,
  }) : records = records ?? {};

  final String url;
  final String code;

  /// Stand der Datensatz-Arten, die diese App-Version versteht. Erhöhen,
  /// wenn eine Version neue Arten oder Felder synchronisiert – siehe
  /// [SyncState.fromJson].
  static const schema = 25;

  /// Server-Schlüssel, wenn der Server eine Anmeldung verlangt (siehe
  /// `ServerKey`); sonst `null`.
  String? serverKey;

  /// Angemeldetes Konto; `null` nur bei Sync von vor den Konten.
  SyncAccount? account;

  /// Höchste Sequenznummer des Servers, die vollständig übernommen ist.
  int seq;

  /// Epoche des Vaults beim letzten Abgleich (siehe SyncedMessage.epoch).
  int? epoch;

  /// Hybrid-Uhr: nie kleiner als ein bereits gesehener Zeitstempel.
  int clock;

  final Map<String, SyncEntry> records;

  int tick([DateTime? now]) =>
      clock = max((now ?? DateTime.now()).millisecondsSinceEpoch, clock + 1);

  /// Erkennt lokale Änderungen gegenüber dem Snapshot und markiert sie als
  /// ausstehend. Gibt die Anzahl der Änderungen zurück.
  int diffLocal(Map<String, String> current, [DateTime? now]) {
    var changed = 0;
    current.forEach((name, content) {
      final old = records[name];
      if (old?.content != content) {
        // Durch Wiederholung Entstandenes gilt zuerst als „uralt“: Auf einem
        // anderen Gerät ist es womöglich längst abgehakt.
        final fresh = old == null &&
            name.startsWith('${Kind.item.prefix}:') &&
            ListItem.isFollowUp(name);
        records[name] =
            SyncEntry(content, fresh ? 0 : tick(now), pending: true);
        changed++;
      }
    });
    records.forEach((name, e) {
      // Unbekannte Arten stammen aus einem Tab mit neuerer App-Version: Dass
      // sie hier fehlen, heißt nicht, dass sie jemand gelöscht hat.
      if (e.content != null &&
          !current.containsKey(name) &&
          _split(name) != null) {
        e
          ..content = null
          ..modified = tick(now)
          ..pending = true;
        changed++;
      }
    });
    return changed;
  }

  /// Beim Beitreten zu einem bestehenden Code: Lokale Daten gelten als
  /// „uralt“ (Zeitstempel 0). Was auf dem Server liegt, gewinnt; was nur auf
  /// diesem Gerät existiert, wird hochgeladen.
  void seedForJoin(Map<String, String> current) {
    records.clear();
    current.forEach((name, content) {
      records[name] = SyncEntry(content, 0, pending: true);
    });
  }

  /// Übernimmt einen Datensatz vom Server (Last-Writer-Wins nach Zeitstempel).
  /// Gibt `true` zurück, wenn [data] geändert wurde.
  bool applyRemote(AppData data, String name, int modified, Object? value,
      {required bool deleted}) {
    clock = max(clock, modified);
    final local = records[name];
    if (local != null && local.modified > modified) {
      // Unser Stand ist neuer. Falls er schon hochgeladen war, hat der Server
      // ihn gerade mit einem älteren überschrieben → erneut senden.
      local.pending = true;
      return false;
    }
    if (local != null && local.modified == modified) {
      final remote = deleted ? '' : jsonEncode(value);
      final mine = local.content ?? '';
      if (remote == mine) {
        // Derselbe Stand (z. B. eigenes Echo nach einem Verbindungsabbruch).
        local.pending = false;
        return false;
      }
      // Gleicher Zeitstempel, anderer Inhalt (z. B. zwei Geräte sind
      // gleichzeitig einem leeren Code beigetreten – alles mit Zeitstempel
      // 0): Der Inhalt entscheidet, damit alle Geräte denselben Stand
      // behalten statt jedes seinen eigenen.
      if (remote.compareTo(mine) < 0) {
        local.pending = true;
        return false;
      }
    }
    final before = contentOf(data, name);
    applyRecord(data, name, value, deleted: deleted);
    final after = contentOf(data, name);
    records[name] = SyncEntry(after, modified);
    return before != after;
  }

  Iterable<String> get pending =>
      records.entries.where((e) => e.value.pending).map((e) => e.key);

  /// Was der nächste PUSH enthält: Löschungen zuerst und für sich. Ein voller
  /// Speicher lehnt sonst auch sie ab, wenn im selben PUSH Neues steht. Ebenso
  /// Bilder zuletzt, damit sie nichts anderes aufhalten.
  Iterable<String> get toPush {
    final deleted = pending.where((n) => records[n]!.content == null);
    if (deleted.isNotEmpty) return deleted;
    final small = pending.where((n) => !isImage(n));
    return small.isEmpty ? pending : small;
  }

  static bool isImage(String name) => _split(name)?.$1 == Kind.image;

  /// Server hat [sent] (Name, Zeitstempel) gespeichert.
  void acked(Iterable<(String, int)> sent) {
    for (final (name, modified) in sent) {
      final e = records[name];
      if (e != null && e.modified == modified) e.pending = false;
    }
  }

  /// Nach Datenverlust auf dem Server: alles erneut hochladen.
  void resetRemote() {
    seq = 0;
    for (final e in records.values) {
      e.pending = true;
    }
  }

  /// Datei des Bildes, dessen Inhalt [payload] für [name] braucht.
  String? imageFile(String name) {
    final content = records[name]!.content;
    if (content == null || !isImage(name)) return null;
    return (jsonDecode(content) as Map<String, dynamic>)['file'] as String;
  }

  /// Inhalt für den Server (wird anschließend verschlüsselt), bei einem Bild
  /// mit dessen Inhalt [image].
  String payload(String name, {String? image}) {
    final e = records[name]!;
    final head = '{"k":${jsonEncode(name)},"m":${e.modified}';
    var content = e.content;
    if (content == null) return '$head}';
    if (image != null) {
      content = '${content.substring(0, content.length - 1)}'
          ',"$_imageData":${jsonEncode(image)}}';
    }
    return '$head,"v":$content}';
  }

  Map<String, dynamic> toJson() => {
        'url': url,
        'code': code,
        'seq': seq,
        'clock': clock,
        'schema': schema,
        if (epoch != null) 'epoch': epoch,
        if (serverKey != null) 'serverKey': serverKey,
        if (account != null) 'account': account!.toJson(),
        'records': records.map((k, v) => MapEntry(k, v.toJson())),
      };

  /// Liest den gespeicherten Zustand.
  ///
  /// Stammt er von einer älteren App-Version ([schema]), hat diese manche
  /// Datensätze nicht oder nur teilweise verstanden, sie aber als
  /// übernommen vermerkt. Damit sie
  /// jetzt ankommen, wird einmal alles neu vom Server geholt:
  ///
  ///  * [seq] beginnt wieder bei 0,
  ///  * unverstandene Datensätze (ohne Inhalt) werden vergessen,
  ///  * bestätigte gelten als einen Tick älter, damit der Stand des Servers
  ///    mit demselben Zeitstempel gewinnt (dem lokalen fehlen ggf. Felder).
  ///
  /// Noch nicht hochgeladene eigene Änderungen bleiben unberührt.
  factory SyncState.fromJson(Map<String, dynamic> j) {
    final st = SyncState(
      url: j['url'] as String,
      code: j['code'] as String,
      seq: (j['seq'] as num?)?.toInt() ?? 0,
      clock: (j['clock'] as num?)?.toInt() ?? 0,
      epoch: (j['epoch'] as num?)?.toInt(),
      serverKey: j['serverKey'] as String?,
      account: j['account'] == null
          ? null
          : SyncAccount.fromJson(j['account'] as Map<String, dynamic>),
      records: (j['records'] as Map<String, dynamic>? ?? const {}).map(
          (k, v) => MapEntry(k, SyncEntry.fromJson(v as List<dynamic>))),
    );
    if (((j['schema'] as num?)?.toInt() ?? 1) < schema) {
      st.seq = 0;
      st.records.removeWhere((_, e) => !e.pending && e.content == null);
      for (final e in st.records.values) {
        if (!e.pending && e.modified > 0) e.modified--;
      }
    }
    return st;
  }
}
