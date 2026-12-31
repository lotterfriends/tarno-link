import 'dart:convert';
import 'dart:math';

import 'item_repeat.dart';
import 'item_step.dart';
import 'wall_time.dart';

/// Arten von Einträgen. Der [prefix] steht im Namen des Datensatzes beim
/// Sync und im Speicher-Schlüssel – nicht mehr ändern.
enum Kind {
  child('k'),
  category('g'),
  list('l'),
  item('i'),
  event('e'),
  note('n'),
  member('m'),
  recipe('r'),
  meal('c'),
  past('p'),
  diary('d'),
  diaryEntry('t'),
  share('s'),
  image('b'),
  favorite('f'),
  tag('a'),
  module('o'),
  chore('h'),
  choreTurn('z'),
  choreLevels('w'),
  choreClaim('q'),

  /// Notiz, die nicht die ganze Familie sieht. Eine eigene Art, weil App-
  /// Versionen vor 0.37.0 [note] nur im gemeinsamen Teil kennen: Sie würden
  /// solche Notizen verwerfen und das als Löschung an alle Geräte verteilen.
  privateNote('v'),
  place('x'),
  itemPlace('y');

  const Kind(this.prefix);
  final String prefix;

  static Kind? ofPrefix(String p) =>
      values.where((k) => k.prefix == p).firstOrNull;

  Entity fromJson(Map<String, dynamic> j) => switch (this) {
        child => Child.fromJson(j),
        category => ListCategory.fromJson(j),
        list => PlannerList.fromJson(j),
        item => ListItem.fromJson(j),
        event => CalendarEvent.fromJson(j),
        note || privateNote => Note.fromJson(j),
        member => Member.fromJson(j),
        recipe => Recipe.fromJson(j),
        meal => Meal.fromJson(j),
        past => PastItem.fromJson(j),
        diary => Diary.fromJson(j),
        diaryEntry => DiaryEntry.fromJson(j),
        share => ListShare.fromJson(j),
        image => ItemImagePart.fromJson(j),
        favorite => Favorite.fromJson(j),
        tag => ListTag.fromJson(j),
        module => ModuleSwitch.fromJson(j),
        chore => Chore.fromJson(j),
        choreTurn => ChoreTurn.fromJson(j),
        choreLevels => ChoreLevels.fromJson(j),
        choreClaim => ChoreClaim.fromJson(j),
        place => Place.fromJson(j),
        itemPlace => ItemPlace.fromJson(j),
      };
}

final _rnd = Random.secure();

/// Wer eine Liste, ein Tagebuch oder eine Notiz sieht, vom weitesten zum
/// engsten Kreis.
///
/// Es steht in der ID der Liste, nicht in einem Feld: So ist es bei jedem
/// Eintrag für sich allein klar, auch wenn seine Liste noch fehlt, und eine
/// Liste kann nicht zugleich in zwei Bereichen sein. Für Tagebücher
/// und Notizen gilt dasselbe. [newId] enthält nie einen Bindestrich. Die Namen
/// und [prefix] stehen auch im Speicher und im Protokoll, nicht mehr ändern.
enum Audience {
  family(''),

  /// Alle Konten mit der Rolle Elternteil.
  parents('e-'),

  /// Nur das eigene Konto.
  personal('p-');

  const Audience(this.prefix);
  final String prefix;

  /// Arten, die es auch außerhalb des gemeinsamen Teils gibt.
  static const privateKinds = [
    Kind.list,
    Kind.item,
    Kind.past,
    Kind.diary,
    Kind.diaryEntry,
    Kind.share,
    Kind.image,
    Kind.tag,
    Kind.privateNote,
    Kind.place,
    Kind.itemPlace,
  ];

  static Audience of(String listId) =>
      const [parents, personal]
          .where((a) => listId.startsWith(a.prefix))
          .firstOrNull ??
      family;
}

/// ID für eine neue Liste, ein neues Tagebuch oder eine neue Notiz.
String newListId(Audience audience) => '${audience.prefix}${newId()}';

/// Neue zufällige ID (16 Zeichen, 80 Bit).
String newId() {
  const chars = '0123456789abcdefghjkmnpqrstvwxyz';
  return String.fromCharCodes(
      List.generate(16, (_) => chars.codeUnitAt(_rnd.nextInt(32))));
}

/// Ein einzeln gespeicherter und synchronisierter Eintrag.
sealed class Entity {
  const Entity({required this.id, required this.sort});

  final String id;

  /// Reihenfolge: Zeitpunkt des Anlegens in ms.
  final int sort;

  Kind get kind;

  /// Wer den Eintrag sieht: die Familie, außer er ist oder gehört zu etwas mit
  /// engerem Kreis.
  Audience get audience => Audience.family;
  Map<String, dynamic> toJson();
}

int newSort() => DateTime.now().millisecondsSinceEpoch;

int _sortOf(Map<String, dynamic> j) => (j['sort'] as num?)?.toInt() ?? 0;

/// Wer zur Familie gehört: ein Kind oder jemand mit eigenem Konto. Termine,
/// Listen und Notizen verweisen auf die ID.
sealed class Person extends Entity {
  const Person({
    required super.id,
    required super.sort,
    required this.name,
    this.photo,
    this.birthday,
  });

  final String name;

  /// Kleines JPEG, base64-kodiert (siehe photo.dart).
  final String? photo;

  /// Tag der Geburt. Steht jedes Jahr im Kalender, siehe `birthdays`.
  final DateTime? birthday;
}

DateTime? _birthdayOf(Map<String, dynamic> j) =>
    j['birthday'] == null ? null : dayOf(parseWall(j['birthday'] as String));

class Child extends Person {
  const Child({
    required super.id,
    required super.sort,
    required super.name,
    this.color = 0,
    super.photo,
    super.birthday,
  });

  /// Platz in der Palette (siehe `personColors`).
  final int color;

  @override
  Kind get kind => Kind.child;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'name': name,
        'color': color,
        if (photo != null) 'photo': photo,
        if (birthday != null) 'birthday': formatDay(birthday!),
      };

  factory Child.fromJson(Map<String, dynamic> j) => Child(
        id: j['id'] as String,
        sort: _sortOf(j),
        name: j['name'] as String,
        color: (j['color'] as num?)?.toInt() ?? 0,
        photo: j['photo'] as String?,
        birthday: _birthdayOf(j),
      );
}

/// Alphabetisch, ohne auf Groß- und Kleinschreibung zu achten.
List<String> sortedByName(Iterable<String> names) => names.toList()
  ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

/// Gruppe von Listen, z. B. „Einkaufen“.
class ListCategory extends Entity {
  const ListCategory({
    required super.id,
    required super.sort,
    required this.name,
    this.icon = 'folder',
  });

  final String name;
  final String icon;

  @override
  Kind get kind => Kind.category;

  @override
  Map<String, dynamic> toJson() =>
      {'id': id, 'sort': sort, 'name': name, 'icon': icon};

  factory ListCategory.fromJson(Map<String, dynamic> j) => ListCategory(
        id: j['id'] as String,
        sort: _sortOf(j),
        name: j['name'] as String,
        icon: j['icon'] as String? ?? 'folder',
      );
}

/// Gruppe der Listenübersicht: eine Person oder eine Kategorie der Familie,
/// ohne beides die Listen ohne Kategorie.
typedef ListGroupKey = ({String? personId, String? categoryId});

const ListGroupKey ungrouped = (personId: null, categoryId: null);

class PlannerList extends Entity {
  const PlannerList({
    required super.id,
    required super.sort,
    required this.name,
    this.icon = 'list',
    this.categoryId,
    this.personId,
    this.offers = false,
    this.showImages = false,
    this.memo = false,
    this.tagged = false,
  });

  final String name;
  final String icon;

  /// Kategorie, z. B. „Einkaufen“. Gibt es sie nicht (mehr), steht die Liste
  /// bei denen ohne Kategorie.
  final String? categoryId;

  /// [Person], zu der die Liste gehört; `null` = Familie. Heißt in den Daten
  /// `child`, weil das früher nur Kinder sein konnten: Ältere App-Versionen
  /// behalten den Verweis so auch bei Eltern.
  final String? personId;

  /// Angebotsliste: Einträge haben Markt, Preis und Gültigkeit.
  final bool offers;

  /// Bilder der Einträge schon in der Liste zeigen, nicht erst beim Öffnen.
  final bool showImages;

  /// Merkliste: Ihre Punkte lassen sich nicht abhaken. Hatten sie vorher einen
  /// Termin, ruht er, siehe [ListItem.asPoint].
  final bool memo;

  /// Einträge nach Tags gruppieren, siehe [ListTag]. In einer Angebotsliste
  /// ruht es, dort gruppiert der Markt, siehe [hasTags].
  final bool tagged;

  bool get hasTags => tagged && !offers;

  /// Bei einer Person bleibt die Kategorie erhalten, sie ruht nur.
  PlannerList _copy({String? id, ListGroupKey? group}) => PlannerList(
      id: id ?? this.id,
      sort: sort,
      name: name,
      icon: icon,
      categoryId: group == null || group.personId != null
          ? categoryId
          : group.categoryId,
      personId: group == null ? personId : group.personId,
      offers: offers,
      showImages: showImages,
      memo: memo,
      tagged: tagged);

  /// Was nicht alle sehen, wird getrennt gespeichert und abgeglichen, siehe
  /// [AppData.part]. Ändern mit [AppData.setAudience].
  @override
  Audience get audience => Audience.of(id);

  @override
  Kind get kind => Kind.list;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'name': name,
        'icon': icon,
        if (categoryId != null) 'category': categoryId,
        if (personId != null) 'child': personId,
        if (offers) 'offers': true,
        if (showImages) 'images': true,
        if (memo) 'memo': true,
        if (tagged) 'tagged': true,
      };

  factory PlannerList.fromJson(Map<String, dynamic> j) => PlannerList(
        id: j['id'] as String,
        sort: _sortOf(j),
        name: j['name'] as String,
        icon: j['icon'] as String? ?? 'list',
        categoryId: j['category'] as String?,
        personId: j['child'] as String?,
        offers: j['offers'] == true,
        showImages: j['images'] == true,
        memo: j['memo'] == true,
        tagged: j['tagged'] == true,
      );
}

class ListItem extends Entity {
  const ListItem({
    required super.id,
    required super.sort,
    required this.listId,
    required this.text,
    this.done = false,
    this.doneBy,
    this.guest,
    this.doneAt,
    this.due,
    this.dueHasTime = false,
    this.repeat,
    this.pause,
    this.next,
    this.note = '',
    this.links = const [],
    this.store,
    this.price,
    this.validUntil,
    this.tag,
    this.personIds = const [],
    this.steps = const [],
  });

  final String listId;
  final String text;
  final bool done;

  /// Wer abgehakt hat (ID des [Member]); `null` ohne Konto.
  final String? doneBy;

  /// Name eines Besuchers, der über einen Link abgehakt hat, statt [doneBy].
  final String? guest;

  /// Wann abgehakt wurde, in ms seit 1970.
  final int? doneAt;

  /// Termin des Eintrags (siehe wall_time.dart).
  final DateTime? due;

  /// Hat [due] eine Uhrzeit oder gilt der Termin für den ganzen Tag?
  final bool dueHasTime;

  /// Nur mit [due]. Beim Abhaken geht die Wiederholung auf den nächsten
  /// Eintrag über, siehe [AppData.setDone].
  final ItemRepeat? repeat;

  /// Nur mit [repeat]. Bleibt nach ihrem Ende stehen, siehe [pausedOn].
  final ItemPause? pause;

  /// Abgehakt und wiederholt: ID des Eintrags, der dabei folgte.
  final String? next;
  final String note;

  /// Webseiten (http/https), höchstens [maxLinks].
  final List<String> links;

  /// Damit der Eintrag in einen Datensatz passt.
  static const maxLinks = 10;

  /// Nur Angebote: Markt, Preis in Cent, letzter Tag.
  final String? store;
  final int? price;
  final DateTime? validUntil;

  /// Gilt nur, solange die Liste diesen Tag hat, siehe [AppData.tagOf].
  /// Beim Verschieben bleibt er stehen, damit es sich zurücknehmen lässt.
  final String? tag;

  /// Wem der Eintrag zugeordnet ist ([Person]en); leer = niemandem. Siehe
  /// [AppData.assignedTo].
  final List<String> personIds;

  /// Unteraufgaben in ihrer Reihenfolge. Sie haken den Eintrag nicht ab, und
  /// er nicht sie; der nächste einer Wiederholung beginnt mit offenen.
  final List<ItemStep> steps;

  bool pausedOn(DateTime today) => pause?.activeOn(today) ?? false;

  /// Offen, nicht pausiert, und der Tag des Termins ist vorbei.
  bool overdueOn(DateTime today) =>
      !done &&
      !pausedOn(today) &&
      due != null &&
      dayOf(due!).isBefore(today);

  bool expiredOn(DateTime today) =>
      validUntil != null && validUntil!.isBefore(today);

  /// Die IDs der Einträge, die durch Wiederholung auseinander entstehen, sind
  /// `<Reihe>`, `<Reihe>~1`, `<Reihe>~2` usw. So legen zwei Geräte, die
  /// denselben Eintrag ohne Netz abhaken, auch denselben nächsten an.
  /// [newId] enthält nie eine Tilde.
  String get series => id.split('~').first;

  String _nextId([int skip = 0]) {
    final at = id.indexOf('~');
    final n = at < 0 ? 0 : int.tryParse(id.substring(at + 1)) ?? 0;
    return '$series~${n + 1 + skip}';
  }

  /// Ist [id] die eines durch Wiederholung entstandenen Eintrags?
  static bool isFollowUp(String id) => id.contains('~');

  /// Abgehakt von [by] bzw. wieder offen. Abgehaktes wiederholt sich nicht.
  ListItem withDone(bool done, {String? by, String? guest, DateTime? at}) =>
      _copy(
        done: done,
        doneBy: () => done ? by : null,
        guest: () => done ? guest : null,
        doneAt: () => done ? at?.millisecondsSinceEpoch : null,
        repeat: done ? () => null : null,
        pause: () => null,
        next: () => null,
      );

  ListItem withText(String text) => _copy(text: text);

  ListItem withTag(String? tag) => _copy(tag: () => tag);

  /// So, wie eine Merkliste ihn zeigt: ohne Termin und Wiederholung.
  ListItem get asPoint => due == null
      ? this
      : _copy(due: () => null, repeat: () => null, pause: () => null);

  /// Kopie für eine andere Liste, mit neuer Reihe [series].
  ListItem copyTo(String listId, {required String series}) => _copy(
      id: series + id.substring(this.series.length),
      listId: listId,
      next: () =>
          next == null ? null : series + next!.substring(this.series.length));

  ListItem _copy({
    String? id,
    String? listId,
    String? text,
    bool? done,
    String? Function()? doneBy,
    String? Function()? guest,
    int? Function()? doneAt,
    DateTime? Function()? due,
    ItemRepeat? Function()? repeat,
    ItemPause? Function()? pause,
    String? Function()? next,
    DateTime? Function()? validUntil,
    String? Function()? tag,
    List<String>? personIds,
    List<ItemStep>? steps,
  }) =>
      ListItem(
        id: id ?? this.id,
        sort: sort,
        listId: listId ?? this.listId,
        text: text ?? this.text,
        done: done ?? this.done,
        doneBy: doneBy == null ? this.doneBy : doneBy(),
        guest: guest == null ? this.guest : guest(),
        doneAt: doneAt == null ? this.doneAt : doneAt(),
        due: due == null ? this.due : due(),
        dueHasTime: dueHasTime,
        repeat: repeat == null ? this.repeat : repeat(),
        pause: pause == null ? this.pause : pause(),
        next: next == null ? this.next : next(),
        note: note,
        links: links,
        store: store,
        price: price,
        validUntil: validUntil == null ? this.validUntil : validUntil(),
        tag: tag == null ? this.tag : tag(),
        personIds: personIds ?? this.personIds,
        steps: steps ?? this.steps,
      );

  @override
  Audience get audience => Audience.of(listId);

  @override
  Kind get kind => Kind.item;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'list': listId,
        'text': text,
        if (done) 'done': true,
        if (doneBy != null) 'doneBy': doneBy,
        if (guest != null) 'guest': guest,
        if (doneAt != null) 'doneAt': doneAt,
        if (due != null) 'due': dueHasTime ? formatWall(due!) : formatDay(due!),
        if (repeat != null) 'repeat': repeat!.toJson(),
        if (pause != null) 'pause': pause!.toJson(),
        if (next != null) 'next': next,
        if (note.isNotEmpty) 'note': note,
        if (links.isNotEmpty) 'links': links,
        if (store != null) 'store': store,
        if (price != null) 'price': price,
        if (validUntil != null) 'until': formatDay(validUntil!),
        if (tag != null) 'tag': tag,
        if (personIds.isNotEmpty) 'people': personIds,
        if (steps.isNotEmpty) 'steps': [for (final s in steps) s.toJson()],
      };

  factory ListItem.fromJson(Map<String, dynamic> j) {
    final due = j['due'] as String?;
    final until = j['until'] as String?;
    final repeat = due == null ? null : ItemRepeat.fromJson(j['repeat']);
    return ListItem(
      id: j['id'] as String,
      sort: _sortOf(j),
      listId: j['list'] as String,
      text: j['text'] as String,
      done: j['done'] == true,
      doneBy: j['doneBy'] as String?,
      guest: j['guest'] as String?,
      doneAt: (j['doneAt'] as num?)?.toInt(),
      due: due == null ? null : parseWall(due),
      dueHasTime: due != null && due.contains('T'),
      repeat: repeat,
      pause: repeat == null ? null : ItemPause.fromJson(j['pause']),
      next: j['next'] as String?,
      note: j['note'] as String? ?? '',
      links: [...?(j['links'] as List?)?.whereType<String>()],
      store: j['store'] as String?,
      price: (j['price'] as num?)?.toInt(),
      validUntil: until == null ? null : parseWall(until),
      tag: j['tag'] as String?,
      personIds: [...?(j['people'] as List?)?.whereType<String>()],
      steps: ItemStep.listFromJson(j['steps']),
    );
  }
}

/// Wiederholungen von Terminen, die einen Namen haben. So stehen sie auch in den
/// Daten, damit ältere App-Versionen sie verstehen.
final _namedRepeats = {
  'daily': ItemRepeat(RepeatUnit.day),
  'weekly': ItemRepeat(RepeatUnit.week),
  'biweekly': ItemRepeat(RepeatUnit.week, every: 2),
  'monthly': ItemRepeat(RepeatUnit.month),
  'yearly': ItemRepeat(RepeatUnit.year),
};

class CalendarEvent extends Entity {
  const CalendarEvent({
    required super.id,
    required super.sort,
    required this.title,
    required this.start,
    required this.end,
    this.allDay = false,
    this.childIds = const [],
    this.parentIds = const [],
    this.location = '',
    this.note = '',
    this.repeat,
    this.repeatUntil,
    this.skip = const [],
    this.by,
  });

  final String title;

  /// Beginn und Ende als Ortszeit (siehe wall_time.dart). Ganztägig: erster
  /// und letzter Tag, jeweils 0 Uhr.
  final DateTime start;
  final DateTime end;
  final bool allDay;

  /// Beteiligte Kinder und Konten (IDs der [Member]); beides leer =
  /// Termin der ganzen Familie.
  final List<String> childIds;
  final List<String> parentIds;
  final String location;
  final String note;

  /// Gezählt ab [start], siehe [ItemRepeat.forEvent]; `null` = einmalig.
  final ItemRepeat? repeat;

  /// Letzter Tag, an dem eine Wiederholung beginnen darf.
  final DateTime? repeatUntil;

  /// Einzeln gelöschte Wiederholungen (Tag des Beginns, `yyyy-MM-dd`).
  final List<String> skip;

  /// Wer den Termin eingetragen hat: ID des Kontos oder `home-assistant`;
  /// `null` = ohne Konto oder von einer älteren App-Version. Wann, sagt [sort].
  final String? by;

  CalendarEvent copyWith(
          {List<String>? childIds,
          List<String>? parentIds,
          List<String>? skip}) =>
      CalendarEvent(
        id: id,
        sort: sort,
        title: title,
        start: start,
        end: end,
        allDay: allDay,
        childIds: childIds ?? this.childIds,
        parentIds: parentIds ?? this.parentIds,
        location: location,
        note: note,
        repeat: repeat,
        repeatUntil: repeatUntil,
        skip: skip ?? this.skip,
        by: by,
      );

  /// Name der Wiederholung in den Daten, wenn sie einen hat.
  String? get _repeatName => _namedRepeats.entries
      .where((n) => n.value.label == repeat?.label)
      .firstOrNull
      ?.key;

  @override
  Kind get kind => Kind.event;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'title': title,
        'start': allDay ? formatDay(start) : formatWall(start),
        'end': allDay ? formatDay(end) : formatWall(end),
        if (childIds.isNotEmpty) 'children': childIds,
        if (parentIds.isNotEmpty) 'parents': parentIds,
        if (location.isNotEmpty) 'location': location,
        if (note.isNotEmpty) 'note': note,
        // Ein eigenes Feld: Ältere Versionen erwarten in `repeat` einen Namen.
        if (_repeatName case final name?)
          'repeat': name
        else if (repeat != null)
          'interval': repeat!.toJson(),
        if (repeatUntil != null) 'until': formatDay(repeatUntil!),
        if (skip.isNotEmpty) 'skip': skip,
        if (by != null) 'by': by,
      };

  factory CalendarEvent.fromJson(Map<String, dynamic> j) {
    final start = parseWall(j['start'] as String);
    final end = parseWall(j['end'] as String);
    if (end.isBefore(start)) throw const FormatException('Ende vor Beginn');
    final until = j['until'] as String?;
    return CalendarEvent(
      id: j['id'] as String,
      sort: _sortOf(j),
      title: j['title'] as String,
      start: start,
      end: end,
      allDay: !(j['start'] as String).contains('T'),
      childIds: (j['children'] as List?)?.cast<String>().toList() ?? const [],
      parentIds: (j['parents'] as List?)?.cast<String>().toList() ?? const [],
      location: j['location'] as String? ?? '',
      note: j['note'] as String? ?? '',
      repeat: _namedRepeats[j['repeat']] ??
          ItemRepeat.fromJson(j['interval'])?.forEvent,
      repeatUntil: until == null ? null : parseWall(until),
      skip: (j['skip'] as List?)?.cast<String>().toList() ?? const [],
      by: j['by'] as String?,
    );
  }
}

class Note extends Entity {
  const Note({
    required super.id,
    required super.sort,
    this.personId,
    this.title = '',
    this.text = '',
  });

  /// [Person], zu der die Notiz gehört; `null` = Familie. In den Daten
  /// `child`, siehe [PlannerList.personId], und bei der Familie leer statt
  /// weggelassen: Ohne das Feld können ältere App-Versionen nichts anfangen.
  final String? personId;
  final String title;
  final String text;

  /// Wie bei [PlannerList.audience]. Ändern mit [AppData.setNoteAudience].
  @override
  Audience get audience => Audience.of(id);

  @override
  Kind get kind =>
      audience == Audience.family ? Kind.note : Kind.privateNote;

  @override
  Map<String, dynamic> toJson() =>
      {
        'id': id,
        'sort': sort,
        'child': personId ?? '',
        'title': title,
        'text': text,
      };

  Note withId(String id) => Note(
        id: id,
        sort: sort,
        personId: personId,
        title: title,
        text: text,
      );

  factory Note.fromJson(Map<String, dynamic> j) => Note(
        id: j['id'] as String,
        sort: _sortOf(j),
        personId: switch (j['child']) {
          final String id when id.isNotEmpty => id,
          _ => null,
        },
        title: j['title'] as String? ?? '',
        text: j['text'] as String? ?? '',
      );
}

/// Mitglied der Familie mit eigenem Konto. Die ID ist die des Kontos auf dem
/// Server. Bleibt nach dem Entfernen des Kontos stehen, damit an abgehakten
/// Einträgen weiter der Name steht.
class Member extends Person {
  const Member({
    required super.id,
    required super.sort,
    required super.name,
    super.photo,
    super.birthday,
    this.color,
    this.accent,
    this.childId,
    this.childRole = false,
    this.removed = false,
  });

  /// Platz in der Palette; `null` = ergibt sich aus der Reihenfolge, siehe
  /// `personColorIndex`.
  final int? color;

  /// Selbst gewählte Akzentfarbe der App (0xRRGGBB), auf allen Geräten dieses
  /// Kontos; `null` = die übliche.
  final int? accent;

  /// Kind, dem das Konto gehört.
  final String? childId;

  /// Kopie dessen, was der Server über das Konto weiß: ob es die Rolle Kind
  /// hat und ob es entfernt wurde. Für Rechte zählt nur der Server.
  final bool childRole;
  final bool removed;

  bool get isParent => !childRole && childId == null && !removed;

  Member copyWith(
          {String? name,
          int? color,
          int? Function()? accent,
          String? Function()? photo,
          DateTime? Function()? birthday,
          String? Function()? childId,
          bool? childRole,
          bool? removed}) =>
      Member(
        id: id,
        sort: sort,
        name: name ?? this.name,
        color: color ?? this.color,
        accent: accent == null ? this.accent : accent(),
        photo: photo == null ? this.photo : photo(),
        birthday: birthday == null ? this.birthday : birthday(),
        childId: childId == null ? this.childId : childId(),
        childRole: childRole ?? this.childRole,
        removed: removed ?? this.removed,
      );

  @override
  Kind get kind => Kind.member;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'name': name,
        if (color != null) 'color': color,
        if (accent != null) 'accent': accent,
        if (photo != null) 'photo': photo,
        if (birthday != null) 'birthday': formatDay(birthday!),
        if (childId != null) 'child': childId,
        if (childRole) 'childRole': true,
        if (removed) 'removed': true,
      };

  factory Member.fromJson(Map<String, dynamic> j) => Member(
        id: j['id'] as String,
        sort: _sortOf(j),
        name: j['name'] as String,
        color: (j['color'] as num?)?.toInt(),
        accent: (j['accent'] as num?)?.toInt(),
        photo: j['photo'] as String?,
        birthday: _birthdayOf(j),
        childId: j['child'] as String?,
        childRole: j['childRole'] == true,
        removed: j['removed'] == true,
      );
}

class Recipe extends Entity {
  const Recipe({
    required super.id,
    required super.sort,
    required this.name,
    this.servings = defaultServings,
    this.minutes,
    this.ingredients = const [],
    this.steps = '',
    this.note = '',
    this.categories = const [],
    this.source,
    this.photo,
  });

  static const defaultServings = 4;

  final String name;

  /// Portionen, für die die Mengen in [ingredients] gelten.
  final int servings;

  /// Dauer der Zubereitung.
  final int? minutes;

  /// Je Zeile eine Zutat, z. B. „500 g Mehl“. Endet eine Zeile mit einem
  /// Doppelpunkt („Für den Teig:“), ist sie eine Überschrift. Gelesen werden
  /// die Mengen erst beim Umrechnen, siehe ingredients.dart.
  final List<String> ingredients;

  /// Zubereitung, je Zeile ein Schritt.
  final String steps;

  /// Eigene Anmerkung, z. B. „weniger Salz“.
  final String note;

  /// Namen der Kategorien, z. B. „Suppen“. Eine Kategorie gibt es, solange ein
  /// Rezept sie hat; Groß- und Kleinschreibung unterscheidet sie nicht.
  final List<String> categories;

  bool inCategory(String name) =>
      categories.any((c) => c.toLowerCase() == name.toLowerCase());

  /// Webseite, von der das Rezept stammt.
  final String? source;

  /// JPEG, base64-kodiert (siehe photo.dart).
  final String? photo;

  @override
  Kind get kind => Kind.recipe;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'name': name,
        'servings': servings,
        if (minutes != null) 'minutes': minutes,
        if (ingredients.isNotEmpty) 'ingredients': ingredients,
        if (steps.isNotEmpty) 'steps': steps,
        if (note.isNotEmpty) 'note': note,
        if (categories.isNotEmpty) 'categories': categories,
        if (source != null) 'source': source,
        if (photo != null) 'photo': photo,
      };

  factory Recipe.fromJson(Map<String, dynamic> j) => Recipe(
        id: j['id'] as String,
        sort: _sortOf(j),
        name: j['name'] as String,
        // Durch die Portionen wird geteilt.
        servings:
            max(1, (j['servings'] as num?)?.toInt() ?? defaultServings),
        minutes: (j['minutes'] as num?)?.toInt(),
        ingredients:
            (j['ingredients'] as List?)?.cast<String>().toList() ?? const [],
        steps: j['steps'] as String? ?? '',
        note: j['note'] as String? ?? '',
        categories:
            (j['categories'] as List?)?.cast<String>().toList() ?? const [],
        source: j['source'] as String?,
        photo: j['photo'] as String?,
      );
}

/// Platz der Notiz oder Liste mit derselben [id], sobald sie jemand verschoben
/// hat: [sort] gilt dann statt dem dortigen. Ein eigener Datensatz wie
/// [Favorite]: Wer nur verschiebt, soll nichts überschreiben, was jemand
/// gerade ändert.
class Place extends Entity {
  const Place({required super.id, required super.sort});

  @override
  Audience get audience => Audience.of(id);

  @override
  Kind get kind => Kind.place;

  @override
  Map<String, dynamic> toJson() => {'id': id, 'sort': sort};

  factory Place.fromJson(Map<String, dynamic> j) =>
      Place(id: j['id'] as String, sort: _sortOf(j));
}

/// Platz eines Listeneintrags, sobald ihn jemand verschoben hat, wie
/// [Place]. [ListItem.sort] bleibt der Zeitpunkt des Anlegens. [id] ist
/// [ListItem.series]: Der nächste einer Wiederholung steht so am selben Platz.
/// Sind mehrere derselben Reihe offen, hat jeder seinen eigenen mit der ID des
/// Eintrags; er geht vor.
class ItemPlace extends Entity {
  const ItemPlace(
      {required super.id, required super.sort, required this.listId});

  final String listId;

  @override
  Audience get audience => Audience.of(listId);

  @override
  Kind get kind => Kind.itemPlace;

  @override
  Map<String, dynamic> toJson() => {'id': id, 'sort': sort, 'list': listId};

  factory ItemPlace.fromJson(Map<String, dynamic> j) => ItemPlace(
      id: j['id'] as String, sort: _sortOf(j), listId: j['list'] as String);
}

/// Macht das Rezept mit derselben [id] zum Lieblingsrezept der Familie.
///
/// Ein eigener Datensatz, weil beim Abgleich je Datensatz der neueste gewinnt:
/// Ein Herz soll nicht überschreiben, was jemand anderes gerade am Rezept
/// geändert hat.
class Favorite extends Entity {
  const Favorite({required super.id, required super.sort});

  @override
  Kind get kind => Kind.favorite;

  @override
  Map<String, dynamic> toJson() => {'id': id, 'sort': sort};

  factory Favorite.fromJson(Map<String, dynamic> j) =>
      Favorite(id: j['id'] as String, sort: _sortOf(j));
}

/// Bereiche der App, die sich für die ganze Familie abschalten lassen. Die Daten
/// bleiben dabei erhalten und werden weiter abgeglichen, sind aber nirgends zu
/// sehen. Der Name steht im Datensatz, nicht mehr ändern.
///
/// Ein neues Modul braucht seinen Reiter in main.dart, und was es zur Suche
/// beiträgt, hängt dort an [AppData.isOn].
enum AppModule {
  cooking('Kochen', 'Rezepte und Kochplan'),
  chores('Haushalt', 'Aufgaben verteilen, Punkte und Level sammeln');

  const AppModule(this.label, this.description);
  final String label;
  final String description;
}

/// Schalter eines [AppModule]; die ID ist dessen Name.
class ModuleSwitch extends Entity {
  ModuleSwitch(AppModule module, {required super.sort, required this.on})
      : super(id: module.name);

  const ModuleSwitch._(
      {required super.id, required super.sort, required this.on});

  final bool on;

  @override
  Kind get kind => Kind.module;

  @override
  Map<String, dynamic> toJson() => {'id': id, 'sort': sort, 'on': on};

  factory ModuleSwitch.fromJson(Map<String, dynamic> j) => ModuleSwitch._(
      id: j['id'] as String, sort: _sortOf(j), on: j['on'] as bool);
}

/// Aufgabe im Haushalt, z. B. „Haus EG saugen“.
///
/// Erledigen und Übernehmen ändern sie nicht, das steht je Mal in einem
/// [ChoreTurn] bzw. [ChoreClaim]: So überschreibt beides keine gleichzeitige Änderung an der
/// Aufgabe. Was gerade ansteht, sagt `Chores.openChores` in chores.dart.
class Chore extends Entity {
  const Chore({
    required super.id,
    required super.sort,
    required this.title,
    required this.points,
    required this.due,
    this.turn = 0,
    this.repeat,
    this.fromDone = false,
    this.personIds = const [],
    this.note = '',
  });

  static const defaultPoints = 10;
  static const maxPoints = 9999;

  final String title;

  /// Was es beim Erledigen gibt.
  final int points;

  /// Tag, an dem das Mal mit der Nummer [turn] fällig ist. Die danach ergeben
  /// sich aus [ChoreTurn.next].
  final DateTime due;
  final int turn;

  /// `null` = einmalig.
  final ItemRepeat? repeat;

  /// Zählt [repeat] ab dem Tag des Erledigens statt ab der Fälligkeit?
  final bool fromDone;

  /// Fest zugeordnete [Person]en; leer = im Pool, jeder kann sie übernehmen.
  final List<String> personIds;
  final String note;

  Chore at(int turn, DateTime due) => Chore(
      id: id,
      sort: sort,
      title: title,
      points: points,
      due: due,
      turn: turn,
      repeat: repeat,
      fromDone: fromDone,
      personIds: personIds,
      note: note);

  /// Nächste Fälligkeit, wenn das am Tag [due] fällige Mal am Tag [doneOn]
  /// erledigt wird. Immer nach [doneOn]: Dieselbe Aufgabe steht nicht zweimal
  /// am Tag an.
  DateTime? nextAfter(DateTime due, DateTime doneOn) {
    final repeat = this.repeat;
    if (repeat == null) return null;
    return fromDone
        ? ItemRepeat(repeat.unit, every: repeat.every).next(doneOn, doneOn)
        : repeat.next(due, addDays(doneOn, 1));
  }

  @override
  Kind get kind => Kind.chore;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'title': title,
        'points': points,
        'due': formatDay(due),
        if (turn > 0) 'turn': turn,
        if (repeat != null) 'repeat': repeat!.toJson(),
        if (fromDone) 'fromDone': true,
        if (personIds.isNotEmpty) 'people': personIds,
        if (note.isNotEmpty) 'note': note,
      };

  factory Chore.fromJson(Map<String, dynamic> j) => Chore(
        id: j['id'] as String,
        sort: _sortOf(j),
        title: j['title'] as String,
        points: (j['points'] as num).toInt(),
        due: dayOf(parseWall(j['due'] as String)),
        turn: (j['turn'] as num?)?.toInt() ?? 0,
        repeat: ItemRepeat.fromJson(j['repeat']),
        fromDone: j['fromDone'] == true,
        personIds: (j['people'] as List?)?.cast<String>().toList() ?? const [],
        note: j['note'] as String? ?? '',
      );
}

/// Das [number]-te Mal einer [Chore], erledigt.
///
/// Die ID ergibt sich aus beidem. Erledigen zwei Geräte ohne Netz dasselbe
/// Mal, zählt es so nur einmal. Die Punkte bleiben auch dann, wenn die Aufgabe
/// geändert oder gelöscht wird; Titel und Wert stehen deshalb hier noch einmal.
class ChoreTurn extends Entity {
  ChoreTurn({
    required super.sort,
    required this.choreId,
    required this.number,
    required this.title,
    required this.points,
    required this.due,
    required this.doneAt,
    this.doneBy,
    this.next,
  }) : super(id: idOf(choreId, number));

  static String idOf(String choreId, int number) => '$choreId~$number';

  final String choreId;
  final int number;
  final String title;
  final int points;
  final DateTime due;

  /// In ms seit 1970.
  final int doneAt;

  /// Wer die Punkte bekommt; `null` = niemand.
  final String? doneBy;

  /// Nächste Fälligkeit; `null` = keine.
  final DateTime? next;

  @override
  Kind get kind => Kind.choreTurn;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'chore': choreId,
        'turn': number,
        'title': title,
        'points': points,
        'due': formatDay(due),
        'doneAt': doneAt,
        if (doneBy != null) 'doneBy': doneBy,
        if (next != null) 'next': formatDay(next!),
      };

  factory ChoreTurn.fromJson(Map<String, dynamic> j) {
    final next = j['next'] as String?;
    return ChoreTurn(
      sort: _sortOf(j),
      choreId: j['chore'] as String,
      number: (j['turn'] as num).toInt(),
      title: j['title'] as String,
      points: (j['points'] as num).toInt(),
      due: dayOf(parseWall(j['due'] as String)),
      doneAt: (j['doneAt'] as num).toInt(),
      doneBy: j['doneBy'] as String?,
      next: next == null ? null : dayOf(parseWall(next)),
    );
  }
}

/// Wer das [number]-te Mal einer [Chore] aus dem Pool übernommen hat.
///
/// Getrennt von [ChoreTurn], damit ein Gerät ohne Netz mit dem Übernehmen nicht
/// überschreibt, dass sie längst erledigt ist.
class ChoreClaim extends Entity {
  ChoreClaim({
    required super.sort,
    required this.choreId,
    required this.number,
    required this.personId,
  }) : super(id: ChoreTurn.idOf(choreId, number));

  final String choreId;
  final int number;
  final String personId;

  @override
  Kind get kind => Kind.choreClaim;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'chore': choreId,
        'turn': number,
        'person': personId,
      };

  factory ChoreClaim.fromJson(Map<String, dynamic> j) => ChoreClaim(
        sort: _sortOf(j),
        choreId: j['chore'] as String,
        number: (j['turn'] as num).toInt(),
        personId: j['person'] as String,
      );
}

/// Stufe, die man mit [points] Punkten erreicht.
class ChoreLevel {
  const ChoreLevel(this.name, this.points);

  final String name;
  final int points;
}

/// Eigene Level der Familie; ohne diesen Datensatz gelten [standard].
class ChoreLevels extends Entity {
  const ChoreLevels({required super.sort, required this.levels})
      : super(id: theId);

  static const theId = 'levels';

  static const standard = [
    ChoreLevel('Anfänger', 0),
    ChoreLevel('Helferlein', 50),
    ChoreLevel('Staubjäger', 150),
    ChoreLevel('Putzprofi', 300),
    ChoreLevel('Ordnungsheld', 600),
    ChoreLevel('Haushaltsmeister', 1000),
    ChoreLevel('Legende', 2000),
  ];

  /// Aufsteigend, das erste ab 0 Punkten.
  final List<ChoreLevel> levels;

  @override
  Kind get kind => Kind.choreLevels;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'levels': [
          for (final l in levels) {'name': l.name, 'points': l.points},
        ],
      };

  factory ChoreLevels.fromJson(Map<String, dynamic> j) {
    final levels = [
      for (final l in j['levels'] as List)
        ChoreLevel((l as Map<String, dynamic>)['name'] as String,
            (l['points'] as num).toInt()),
    ]..sort((a, b) => a.points.compareTo(b.points));
    if (levels.isEmpty || levels.first.points != 0) {
      throw const FormatException('Level ohne Anfang');
    }
    return ChoreLevels(sort: _sortOf(j), levels: levels);
  }
}

enum MealTime {
  breakfast('Frühstück'),
  lunch('Mittagessen'),
  dinner('Abendessen');

  const MealTime(this.label);
  final String label;
}

/// Eine Mahlzeit im Kochplan: ein Rezept oder nur ein Name („Reste“).
class Meal extends Entity {
  const Meal({
    required super.id,
    required super.sort,
    this.day,
    required this.name,
    this.recipeId,
    this.time,
    this.servings,
    this.shopped = false,
    this.stocked = false,
  });

  /// `null` = noch ohne Tag.
  final DateTime? day;

  /// Bei einem Rezept dessen Name beim Planen. Er bleibt stehen, wenn das
  /// Rezept gelöscht wird.
  final String name;
  final String? recipeId;
  final MealTime? time;

  /// `null` = wie im Rezept.
  final int? servings;

  /// Zutaten stehen schon auf einer Einkaufsliste.
  final bool shopped;

  /// Zutaten sind schon zu Hause. Bleibt stehen, wenn das Gericht einen Tag
  /// bekommt, damit der Wocheneinkauf sie nicht noch einmal aufschreibt.
  final bool stocked;

  Meal withShopped() => Meal(
        id: id,
        sort: sort,
        day: day,
        name: name,
        recipeId: recipeId,
        time: time,
        servings: servings,
        shopped: true,
      );

  Meal onDay(DateTime day) => Meal(
        id: id,
        sort: sort,
        day: day,
        name: name,
        recipeId: recipeId,
        time: time,
        servings: servings,
        shopped: shopped,
        stocked: stocked,
      );

  @override
  Kind get kind => Kind.meal;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        if (day != null) 'day': formatDay(day!),
        'name': name,
        if (recipeId != null) 'recipe': recipeId,
        if (time != null) 'time': time!.name,
        if (servings != null) 'servings': servings,
        if (shopped) 'shopped': true,
        if (stocked) 'stocked': true,
      };

  factory Meal.fromJson(Map<String, dynamic> j) => Meal(
        id: j['id'] as String,
        sort: _sortOf(j),
        day: switch (j['day']) {
          final String d => dayOf(parseWall(d)),
          _ => null,
        },
        name: j['name'] as String,
        recipeId: j['recipe'] as String?,
        time: MealTime.values.asNameMap()[j['time']],
        servings: (j['servings'] as num?)?.toInt(),
        shopped: j['shopped'] == true,
        stocked: j['stocked'] == true,
      );
}

/// Tag, den es in einer Liste gibt, auch wenn ihn gerade kein Eintrag hat.
/// Groß- und Kleinschreibung unterscheidet Tags nicht.
///
/// Ein eigener Datensatz aus demselben Grund wie [Favorite]: Legen zwei Geräte
/// ohne Netz je einen an, bleiben beide.
class ListTag extends Entity {
  ListTag({
    String? id,
    required super.sort,
    required this.listId,
    required this.name,
    this.icon,
  }) : super(id: id ?? idOf(listId, name));

  static const maxLength = 40;

  /// Aus dem Inhalt, damit alle Geräte denselben Datensatz verwenden.
  static String idOf(String listId, String name) =>
      '$listId:${name.toLowerCase()}';

  final String listId;
  final String name;

  /// Symbol oder Emoji wie bei [PlannerList.icon]; `null` = keins gewählt.
  final String? icon;

  @override
  Audience get audience => Audience.of(listId);

  @override
  Kind get kind => Kind.tag;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'list': listId,
        'name': name,
        if (icon != null) 'icon': icon,
      };

  factory ListTag.fromJson(Map<String, dynamic> j) => ListTag(
        id: j['id'] as String,
        sort: _sortOf(j),
        listId: j['list'] as String,
        name: j['name'] as String,
        icon: j['icon'] as String?,
      );
}

/// Merkt sich gelöschte Einträge einer Liste für die Vorschläge (siehe
/// suggestions.dart), gleiche Texte zusammen. [sort] ist hier der Zeitpunkt,
/// zu dem der jüngste davon angelegt wurde.
class PastItem extends Entity {
  PastItem({
    String? id,
    required super.sort,
    required this.listId,
    required this.text,
    this.count = 1,
    this.hidden = 0,
  }) : super(id: id ?? idOf(listId, text));

  /// Längeres wird nicht vorgeschlagen.
  static const maxLength = 100;

  /// Text ohne Unterschiede in Großschreibung und Leerzeichen.
  static String keyOf(String text) =>
      text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Aus dem Inhalt, damit alle Geräte denselben Datensatz verwenden.
  static String idOf(String listId, String text) => '$listId:${keyOf(text)}';

  final String listId;
  final String text;

  /// Wie oft der Eintrag gelöscht wurde.
  final int count;

  /// „Nicht mehr vorschlagen“: Was bis dahin (ms) angelegt wurde, zählt nicht.
  final int hidden;

  @override
  Audience get audience => Audience.of(listId);

  @override
  Kind get kind => Kind.past;

  @override
  Map<String, dynamic> toJson() =>
      {'id': id, 'sort': sort, 'list': listId, 'text': text, 'count': count,
        if (hidden > 0) 'hidden': hidden};

  factory PastItem.fromJson(Map<String, dynamic> j) => PastItem(
        id: j['id'] as String,
        sort: _sortOf(j),
        listId: j['list'] as String,
        text: j['text'] as String,
        count: (j['count'] as num?)?.toInt() ?? 1,
        hidden: (j['hidden'] as num?)?.toInt() ?? 0,
      );
}

/// Was sich in ein Feld eines Tagebuchs eintragen lässt. Die Namen stehen in
/// den Daten, nicht ändern.
enum FieldType {
  text('Text'),
  number('Zahl'),
  yesNo('Ja/Nein'),
  choice('Auswahl');

  const FieldType(this.label);
  final String label;
}

/// Zusätzliches Feld eines Tagebuchs, z. B. „Stärke“.
class DiaryField {
  const DiaryField({
    required this.id,
    required this.name,
    this.type = FieldType.text,
    this.options = const [],
    this.help = '',
  });

  final String id;
  final String name;
  final FieldType type;

  /// Nur [FieldType.choice]. Einträge speichern den Text, nicht den Platz:
  /// Wird die Auswahl geändert, bleibt Altes lesbar.
  final List<String> options;

  /// Beschreibung, die beim Ausfüllen am Feld steht.
  final String help;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type.name,
        if (options.isNotEmpty) 'options': options,
        if (help.isNotEmpty) 'help': help,
      };

  factory DiaryField.fromJson(Map<String, dynamic> j) => DiaryField(
        id: j['id'] as String,
        name: j['name'] as String,
        type: FieldType.values.asNameMap()[j['type']] ?? FieldType.text,
        options: (j['options'] as List?)?.cast<String>().toList() ?? const [],
        help: j['help'] as String? ?? '',
      );
}

/// Tagebuch einer Person, z. B. „Bauchschmerzen“.
class Diary extends Entity {
  const Diary({
    required super.id,
    required super.sort,
    required this.personId,
    required this.name,
    this.icon = defaultIcon,
    this.fields = const [],
    this.former = const [],
  });

  static const defaultIcon = 'diary';

  /// [Person], um die es geht.
  final String personId;
  final String name;
  final String icon;
  final List<DiaryField> fields;

  /// Frühere IDs aus der Zeit, als es andere sahen. Einträge, die ein Gerät
  /// ohne Netz noch dort geschrieben hat, finden so hierher, siehe
  /// [AppData.adoptLateEntries].
  final List<String> former;

  /// Wie bei [PlannerList.audience]. Ändern mit [AppData.setDiaryAudience].
  @override
  Audience get audience => Audience.of(id);

  @override
  Kind get kind => Kind.diary;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'person': personId,
        'name': name,
        'icon': icon,
        if (fields.isNotEmpty) 'fields': [for (final f in fields) f.toJson()],
        if (former.isNotEmpty) 'former': former,
      };

  factory Diary.fromJson(Map<String, dynamic> j) => Diary(
        id: j['id'] as String,
        sort: _sortOf(j),
        personId: j['person'] as String,
        name: j['name'] as String,
        icon: j['icon'] as String? ?? defaultIcon,
        fields: [
          for (final f in j['fields'] as List? ?? const [])
            DiaryField.fromJson(f as Map<String, dynamic>),
        ],
        former: (j['former'] as List?)?.cast<String>().toList() ?? const [],
      );
}

class DiaryEntry extends Entity {
  const DiaryEntry({
    required super.id,
    required super.sort,
    required this.diaryId,
    required this.at,
    this.hasTime = false,
    this.note = '',
    this.values = const {},
  });

  final String diaryId;

  /// Tag und, mit [hasTime], Uhrzeit (siehe wall_time.dart).
  final DateTime at;
  final bool hasTime;
  final String note;

  /// Werte der Felder nach deren ID, je nach [FieldType] Text, Zahl oder
  /// Wahrheitswert. Werte gelöschter Felder bleiben stehen.
  final Map<String, Object> values;

  /// Kopie für ein umgezogenes Tagebuch. Die ID ergibt sich aus beiden: So
  /// legen zwei Geräte dieselbe an, und eine Änderung, die ohne Netz noch am
  /// alten Eintrag geschah, trifft auch die Kopie.
  DiaryEntry movedTo(String diaryId) => DiaryEntry(
      id: '$diaryId~${id.split('~').last}',
      sort: sort,
      diaryId: diaryId,
      at: at,
      hasTime: hasTime,
      note: note,
      values: values);

  /// Ganze Zahlen immer als `int`: Sonst schreibt Android „3.0“ und der
  /// Browser „3“, und der Abgleich hielte das für verschieden.
  static Object? _value(Object? v) => switch (v) {
        double() when v.isFinite && v == v.truncateToDouble() => v.toInt(),
        num() || bool() || String() => v,
        _ => null,
      };

  @override
  Audience get audience => Audience.of(diaryId);

  @override
  Kind get kind => Kind.diaryEntry;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'diary': diaryId,
        'at': hasTime ? formatWall(at) : formatDay(at),
        if (note.isNotEmpty) 'note': note,
        if (values.isNotEmpty)
          'values': {
            for (final MapEntry(:key, :value) in values.entries)
              key: _value(value),
          },
      };

  factory DiaryEntry.fromJson(Map<String, dynamic> j) {
    final at = j['at'] as String;
    return DiaryEntry(
      id: j['id'] as String,
      sort: _sortOf(j),
      diaryId: j['diary'] as String,
      at: parseWall(at),
      hasTime: at.contains('T'),
      note: j['note'] as String? ?? '',
      values: {
        for (final MapEntry(:key, :value)
            in (j['values'] as Map<String, dynamic>? ?? const {}).entries)
          key: ?_value(value),
      },
    );
  }
}

/// Freigabe einer Liste per Link (siehe shares.dart). Je Liste gibt es höchstens
/// eine, ihre ID ist die der Liste. Verschwindet der Eintrag, gilt der Link nicht
/// mehr.
class ListShare extends Entity {
  const ListShare(
      {required String listId,
      required super.sort,
      required this.code,
      this.check = false,
      this.seen = 0})
      : super(id: listId);

  /// Geheimnis im Link; öffnet nur diese eine Liste.
  final String code;

  /// Dürfen Besucher abhaken?
  final bool check;

  /// Bis zu diesem Zeitpunkt (ms, Uhr des Servers) ist übertragen, was Besucher
  /// abgehakt haben. Hakt danach jemand wieder auf, wirkt derselbe Vermerk auf
  /// keinem Gerät noch einmal.
  final int seen;

  String get listId => id;

  ListShare withCheck(bool check) =>
      ListShare(listId: id, sort: sort, code: code, check: check, seen: seen);

  ListShare withSeen(int seen) =>
      ListShare(listId: id, sort: sort, code: code, check: check, seen: seen);

  @override
  Audience get audience => Audience.of(id);

  @override
  Kind get kind => Kind.share;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'code': code,
        if (check) 'check': true,
        if (seen > 0) 'seen': seen,
      };

  factory ListShare.fromJson(Map<String, dynamic> j) => ListShare(
      listId: j['id'] as String,
      sort: _sortOf(j),
      code: j['code'] as String,
      check: j['check'] == true,
      seen: (j['seen'] as num?)?.toInt() ?? 0);
}

/// Vermerk eines Besuchers: Eintrag [itemId] ist erledigt oder wieder offen.
class GuestCheck {
  GuestCheck(this.itemId, this.done, String name) : name = cleanName(name) {
    if (this.name.isEmpty) throw const FormatException('Name fehlt');
  }

  final String itemId;
  final bool done;
  final String name;

  static const maxName = 40;

  /// Einzeilig, ohne Steuerzeichen und nicht zu lang: Der Name kommt von
  /// außerhalb der Familie.
  static String cleanName(String name) {
    final s = name
        .replaceAll(RegExp(r'[\s\p{Cc}\p{Zl}\p{Zp}]+', unicode: true), ' ')
        .replaceAll(RegExp('[\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]'), '')
        .trim();
    return String.fromCharCodes(s.runes.take(maxName)).trim();
  }

  Map<String, dynamic> toJson() => {'item': itemId, 'done': done, 'name': name};

  factory GuestCheck.fromJson(Map<String, dynamic> j) =>
      GuestCheck(j['item'] as String, j['done'] == true, j['name'] as String);
}

/// Teil eines Bildes an einem Listeneintrag.
///
/// Ein Datensatz darf auf dem Server höchstens 48 KB groß sein, ein Bild
/// braucht deshalb mehrere. Der Inhalt liegt nicht hier, sondern unter [file]
/// im Bildspeicher (siehe image_store.dart); er ändert sich nie.
class ItemImagePart extends Entity {
  const ItemImagePart({
    required super.id,
    required super.sort,
    required this.listId,
    required this.series,
    required this.count,
    required this.file,
  });

  static String idOf(String imageId, int index) => '$imageId.$index';

  /// Steht auch in Dateinamen.
  static final _valid = RegExp(r'^[0-9a-z]{1,40}\.\d{1,2}$');

  final String listId;

  /// [ListItem.series] des Eintrags: Ein wiederholter Eintrag behält so seine
  /// Bilder, ohne dass sie beim Abhaken kopiert werden.
  final String series;

  /// Teile des ganzen Bildes.
  final int count;

  /// Bleibt beim Umzug der Liste gleich, anders als [id].
  final String file;

  String get imageId => id.split('.').first;
  int get index => int.parse(id.split('.').last);

  @override
  Audience get audience => Audience.of(listId);

  @override
  Kind get kind => Kind.image;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'sort': sort,
        'list': listId,
        'item': series,
        'count': count,
        'file': file,
      };

  factory ItemImagePart.fromJson(Map<String, dynamic> j) {
    final id = j['id'] as String;
    final file = j['file'] as String;
    if (!_valid.hasMatch(id) || !_valid.hasMatch(file)) {
      throw const FormatException('Ungültige ID eines Bildes');
    }
    return ItemImagePart(
      id: id,
      sort: _sortOf(j),
      listId: j['list'] as String,
      series: j['item'] as String,
      count: (j['count'] as num).toInt(),
      file: file,
    );
  }
}

/// Vollständiges Bild an einem Listeneintrag.
class ItemImage {
  ItemImage(this.parts);

  /// In der richtigen Reihenfolge.
  final List<ItemImagePart> parts;

  String get id => parts.first.imageId;
}

/// Alle Daten der App.
class AppData {
  AppData();

  final _tables = {for (final k in Kind.values) k: <String, Entity>{}};

  Map<String, Entity> table(Kind kind) => _tables[kind]!;

  void put(Entity e) => table(e.kind)[e.id] = e;

  /// Nur, was [audience] gehört.
  AppData part(Audience audience) => AppData().._addPart(audience, this);

  /// Dasselbe, nur mit [audience] aus [next]. Was dort nicht hingehört,
  /// entfällt.
  AppData withPart(Audience audience, AppData next) => AppData.join({
        for (final a in Audience.values) a: a == audience ? next : this,
      });

  /// Alle Teile zusammen. Was nicht in seinen Teil gehört, entfällt.
  factory AppData.join(Map<Audience, AppData> parts) {
    final all = AppData();
    parts.forEach(all._addPart);
    return all;
  }

  void _addPart(Audience audience, AppData from) {
    for (final t in from._tables.values) {
      t.values.where((e) => e.audience == audience).forEach(put);
    }
  }

  List<T> _sorted<T extends Entity>(Kind kind, [Kind? other]) =>
      [...table(kind).values, if (other != null) ...table(other).values]
          .cast<T>()
          .toList()
        ..sort((a, b) {
          final c = a.sort.compareTo(b.sort);
          return c != 0 ? c : a.id.compareTo(b.id);
        });

  /// Wie angelegt oder zuletzt verschoben, siehe [Place].
  List<T> _placed<T extends Entity>(Kind kind, [Kind? other]) =>
      _sorted<T>(kind, other)
        ..sort((a, b) {
          final c = _placeOf(a).compareTo(_placeOf(b));
          return c != 0 ? c : a.id.compareTo(b.id);
        });

  int _placeOf(Entity e) => table(Kind.place)[e.id]?.sort ?? e.sort;

  List<Child> get children => _sorted(Kind.child);
  List<ListCategory> get categories => _sorted(Kind.category);
  List<PlannerList> get lists => _placed(Kind.list);
  List<ListItem> get items => _sorted(Kind.item);
  List<CalendarEvent> get events => _sorted(Kind.event);
  List<Note> get notes => _placed(Kind.note, Kind.privateNote);
  List<Member> get members => _sorted(Kind.member);

  /// Rezepte nach Name.
  List<Recipe> get recipes => _sorted<Recipe>(Kind.recipe)
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// Alle vergebenen Kategorien, alphabetisch.
  List<String> get recipeCategories => ({
        for (final r in recipes)
          for (final c in r.categories) c.toLowerCase(): c,
      }.entries.toList()
            ..sort((a, b) => a.key.compareTo(b.key)))
          .map((e) => e.value)
          .toList();

  /// Ohne Schalter sind Module eingeschaltet.
  bool isOn(AppModule m) =>
      (table(Kind.module)[m.name] as ModuleSwitch?)?.on ?? true;

  bool isFavorite(Recipe r) => table(Kind.favorite).containsKey(r.id);

  void setFavorite(String recipeId, bool on) {
    if (!on) {
      table(Kind.favorite).remove(recipeId);
    } else if (recipe(recipeId) != null) {
      put(Favorite(id: recipeId, sort: newSort()));
    }
  }

  /// Mahlzeiten eines Tages, in der Reihenfolge des Tages.
  List<Meal> mealsOn(DateTime day) {
    final meals = _sorted<Meal>(Kind.meal).where((m) => m.day == day);
    return [
      for (final time in [...MealTime.values, null])
        ...meals.where((m) => m.time == time),
    ];
  }

  /// Gerichte, die noch keinen Tag haben.
  List<Meal> get mealsWithoutDay =>
      _sorted<Meal>(Kind.meal).where((m) => m.day == null).toList();

  List<Member> get parents => members.where((m) => m.isParent).toList();

  /// Alle, denen sich Termine, Listen, Notizen und Tagebücher zuordnen lassen:
  /// Eltern, Kinder und jedes weitere Konto, das zu keinem Kind gehört.
  /// Entfernte Konten nur, solange sie davon noch etwas haben: Es wäre sonst
  /// nirgends mehr zu finden.
  List<Person> get people {
    final owners = {
      for (final l in lists) l.personId,
      for (final n in notes) n.personId,
      for (final d in diaries) d.personId,
    };
    final others =
        members.where((m) => !m.isParent && child(m.childId) == null).toList();
    return [
      ...parents,
      ...children,
      ...others.where((m) => !m.removed),
      ...others.where((m) => m.removed && owners.contains(m.id)),
    ];
  }

  /// Die Person mit der ID [id]. Gehört ein Konto zu einem Kind, ist es das
  /// Kind: Was vor dem Verknüpfen dem Konto zugeordnet war, steht so bei ihm.
  Person? person(String? id) {
    final m = member(id);
    return child(m?.childId) ?? child(id) ?? m;
  }

  /// Wem [item] zugeordnet ist, ohne Personen, die es nicht mehr gibt.
  Set<Person> assignedTo(ListItem item) =>
      {for (final id in item.personIds) ?person(id)};

  /// Offene Einträge der Person [personId], die in keinem Kalender stehen,
  /// weil sie keinen festen Termin haben.
  List<ListItem> undatedItemsOf(String personId) => [
        for (final i in items)
          if (!i.done && assignedTo(i).any((p) => p.id == personId))
            if (list(i.listId) case final l?
                when l.memo ||
                    i.due == null ||
                    (i.pause != null && i.pause!.until == null))
              i,
      ];

  /// Konten, die zum Kind [childId] gehören.
  List<Member> accountsOf(String childId) =>
      members.where((m) => !m.removed && m.childId == childId).toList();

  /// Darf das Konto [m] zum Kind [childId] gehören? Nur Kinderkonten, die es
  /// noch gibt und die zu keinem anderen Kind gehören.
  bool canLink(Member m, String? childId) =>
      m.childRole &&
      !m.removed &&
      (m.childId == childId || child(m.childId) == null);

  /// Verknüpft das Kind [childId] mit dem Konto [to] statt [from]. Was sich
  /// inzwischen anderswo geändert hat, bleibt unberührt.
  void relink(String childId, {String? from, String? to}) {
    final old = member(from);
    if (old != null && old.childId == childId) {
      put(old.copyWith(childId: () => null));
    }
    final next = member(to);
    if (next != null && canLink(next, childId)) {
      put(next.copyWith(childId: () => childId));
      // Ab jetzt zählt nur noch der Geburtstag des Kindes.
      final kid = child(childId);
      if (kid != null && kid.birthday == null && next.birthday != null) {
        put(Child(
          id: kid.id,
          sort: kid.sort,
          name: kid.name,
          color: kid.color,
          photo: kid.photo,
          birthday: next.birthday,
        ));
      }
    }
  }

  Child? child(String? id) => table(Kind.child)[id] as Child?;
  ListCategory? category(String? id) =>
      table(Kind.category)[id] as ListCategory?;
  PlannerList? list(String? id) => table(Kind.list)[id] as PlannerList?;
  CalendarEvent? event(String? id) => table(Kind.event)[id] as CalendarEvent?;
  Note? note(String? id) =>
      (table(Kind.note)[id] ?? table(Kind.privateNote)[id]) as Note?;
  Member? member(String? id) => table(Kind.member)[id] as Member?;

  Recipe? recipe(String? id) => table(Kind.recipe)[id] as Recipe?;
  Meal? meal(String? id) => table(Kind.meal)[id] as Meal?;

  ListShare? share(String listId) => table(Kind.share)[listId] as ListShare?;

  /// Einträge der Liste, wie angelegt oder zuletzt verschoben, siehe
  /// [ItemPlace].
  List<ListItem> itemsOf(String listId) => [
        for (final i in table(Kind.item).values.cast<ListItem>())
          if (i.listId == listId) i,
      ]..sort((a, b) {
          final c = _itemPlaceOf(a).compareTo(_itemPlaceOf(b));
          return c != 0 ? c : a.id.compareTo(b.id);
        });

  ItemPlace? _itemPlace(ListItem i) =>
      (table(Kind.itemPlace)[i.id] ?? table(Kind.itemPlace)[i.series])
          as ItemPlace?;

  int _itemPlaceOf(ListItem i) => _itemPlace(i)?.sort ?? i.sort;

  void _putItemPlace(ListItem i, int sort) => put(ItemPlace(
      id: table(Kind.itemPlace).containsKey(i.id) ? i.id : i.series,
      sort: sort,
      listId: i.listId));

  /// Gibt offenen Einträgen derselben Reihe unter [open] je einen eigenen Platz.
  void _splitItemPlaces(List<ListItem> open) {
    final count = <String, int>{};
    for (final i in open) {
      count.update(i.series, (n) => n + 1, ifAbsent: () => 1);
    }
    final own = [
      for (final i in open)
        if (count[i.series]! > 1)
          ItemPlace(id: i.id, sort: _itemPlaceOf(i), listId: i.listId),
    ];
    own.forEach(put);
  }

  /// Stellt den offenen Eintrag [id] in seiner Liste hinter [after] (`null` =
  /// ganz nach oben).
  ///
  /// Ändert wie [moveNote] möglichst nur seinen Platz. Ohne Lücke rücken aber
  /// die davor weiter nach vorn, nicht die danach nach hinten: Sonst lägen
  /// Plätze in der Zukunft, und Neues stünde nicht mehr am Ende.
  void moveItem(String id, {String? after}) {
    const step = 1000;
    final moved = _item(id);
    if (moved == null || moved.done || id == after) return;
    final open = itemsOf(moved.listId)..removeWhere((i) => i.done);
    final others = open.where((i) => i.id != id).toList();
    final at =
        after == null ? 0 : others.indexWhere((i) => i.id == after) + 1;
    if (others.isEmpty || after != null && at == 0) return;
    _splitItemPlaces(open);
    if (at == others.length) {
      _putItemPlace(moved, max(newSort(), _itemPlaceOf(others.last) + 1));
      return;
    }
    final next = _itemPlaceOf(others[at]);
    final gap = at == 0 ? 2 * step : next - _itemPlaceOf(others[at - 1]);
    var first = next - (gap < 2 ? step : gap ~/ 2);
    _putItemPlace(moved, first);
    for (final i in others.take(at).toList().reversed) {
      if (_itemPlaceOf(i) < first) break;
      _putItemPlace(i, first -= step);
    }
  }

  /// Alle Tags der Liste, alphabetisch.
  List<String> tagsOf(String listId) => sortedByName([
        for (final t in table(Kind.tag).values.cast<ListTag>())
          if (t.listId == listId) t.name,
      ]);

  /// Der Tag [name] in der Schreibweise der Liste; `null` = gibt es dort nicht.
  String? tagNamed(String listId, String? name) =>
      name == null ? null : _tag(listId, name)?.name;

  ListTag? _tag(String listId, String name) =>
      table(Kind.tag)[ListTag.idOf(listId, name)] as ListTag?;

  String? tagIcon(String listId, String name) => _tag(listId, name)?.icon;

  void setTagIcon(String listId, String name, String? icon) {
    final old = _tag(listId, name);
    if (old == null || old.icon == icon) return;
    put(ListTag(sort: old.sort, listId: listId, name: old.name, icon: icon));
  }

  /// Der Tag von [item], sofern er in seiner Liste gilt.
  String? tagOf(ListItem item) => (list(item.listId)?.hasTags ?? false)
      ? tagNamed(item.listId, item.tag)
      : null;

  void addTag(String listId, String name) {
    if (list(listId) == null || tagNamed(listId, name) != null) return;
    put(ListTag(sort: newSort(), listId: listId, name: name));
  }

  void removeTag(String listId, String name) =>
      table(Kind.tag).remove(ListTag.idOf(listId, name));

  Iterable<ItemImagePart> get imageParts =>
      table(Kind.image).values.cast<ItemImagePart>();

  /// Alle Teile der Bilder von [item], auch unvollständiger.
  List<ItemImagePart> imagePartsOf(ListItem item) => imageParts
      .where((p) => p.series == item.series && p.listId == item.listId)
      .toList();

  /// Was mit [item] gelöscht wird und [restore] zurückbringt: Bilder und Platz.
  List<Entity> belongingsOf(ListItem item) =>
      [
        ...imagePartsOf(item),
        ...{
          ?table(Kind.itemPlace)[item.id],
          ?table(Kind.itemPlace)[item.series],
        },
      ];

  /// Entfernt Bilder von vor [before], deren Eintrag es nicht mehr gibt, etwa
  /// weil ihn jemand löschte, während ein anderer ohne Netz ein Bild anhängte.
  bool dropOrphanImages(DateTime before) {
    final entries = {for (final i in items) (i.listId, i.series)};
    final all = table(Kind.image);
    final count = all.length;
    all.removeWhere((_, e) =>
        e.sort < before.millisecondsSinceEpoch &&
        !entries.contains(((e as ItemImagePart).listId, e.series)));
    return all.length < count;
  }

  /// Bilder eines Eintrags, das älteste zuerst. Fehlen von einem noch Teile,
  /// weil der Abgleich läuft, ist es nicht dabei.
  List<ItemImage> imagesOf(ListItem item) {
    final images = <String, List<ItemImagePart>>{};
    for (final p in imagePartsOf(item)) {
      (images[p.imageId] ??= []).add(p);
    }
    return [
      for (final parts in images.values)
        if (parts.length == parts.first.count)
          ItemImage(parts..sort((a, b) => a.index.compareTo(b.index))),
    ]..sort((a, b) {
        final c = a.parts.first.sort.compareTo(b.parts.first.sort);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
  }

  /// Listen einer Person bzw. (mit `null`) der Familie.
  List<PlannerList> listsOf(String? personId) =>
      lists.where((l) => person(l.personId)?.id == personId).toList();

  /// Wo [list] in der Übersicht steht.
  ListGroupKey groupOf(PlannerList list) => switch (person(list.personId)) {
        final p? => (personId: p.id, categoryId: null),
        null => (
            personId: null,
            categoryId: category(list.categoryId)?.id,
          ),
      };

  List<PlannerList> listsIn(ListGroupKey group) =>
      lists.where((l) => groupOf(l) == group).toList();

  /// Notizen einer Person bzw. (mit `null`) der Familie.
  List<Note> notesOf(String? personId) => notes
      .where((n) => personId == null
          ? n.personId == null
          : person(n.personId)?.id == personId)
      .toList();

  /// Notizen von Personen, die es nicht (mehr) gibt, etwa ohne Netz angelegt,
  /// während jemand das Kind gelöscht hat.
  List<Note> get orphanNotes => notes
      .where((n) => n.personId != null && person(n.personId) == null)
      .toList();

  List<Diary> get diaries => _sorted(Kind.diary);
  Diary? diary(String? id) => table(Kind.diary)[id] as Diary?;

  List<Diary> diariesOf(String personId) =>
      diaries.where((d) => person(d.personId)?.id == personId).toList();

  /// Letzter Eintrag, der nicht in der Zukunft liegt.
  DiaryEntry? lastDiaryEntry(String diaryId, DateTime now) =>
      diaryEntriesOf(diaryId).where((e) => !e.at.isAfter(now)).firstOrNull;

  /// Tagebücher von Personen, die es nicht mehr gibt: Wer ein Kind löscht,
  /// kennt die persönlichen Tagebücher der anderen nicht.
  List<Diary> get orphanDiaries =>
      diaries.where((d) => person(d.personId) == null).toList();

  /// Einträge eines Tagebuchs, der neueste zuerst.
  List<DiaryEntry> diaryEntriesOf(String diaryId) =>
      table(Kind.diaryEntry)
          .values
          .cast<DiaryEntry>()
          .where((e) => e.diaryId == diaryId)
          .toList()
        ..sort((a, b) {
          final c = b.at.compareTo(a.at);
          return c != 0 ? c : b.sort.compareTo(a.sort);
        });

  /// Hakt den Eintrag [id] am Tag von [at] ab bzw. wieder auf.
  ///
  /// Wiederholt er sich, entsteht beim Abhaken der nächste mit neuem Termin.
  /// Beim Aufhaken verschwindet dieser wieder und gibt die Wiederholung
  /// zurück, solange er offen und unverändert ist. In einer Merkliste lässt
  /// sich nichts abhaken. Ausnahme sind Vermerke von Besuchern: Der Server
  /// nimmt sie nur an, solange er von der Umstellung nichts weiß.
  void setDone(String id, bool done,
      {String? by, String? guest, required DateTime at}) {
    final item = _item(id);
    // Gelöscht oder schon auf einem anderen Gerät abgehakt.
    if (item == null || item.done == done) return;
    if (done && guest == null && _inMemo(item)) return;
    final changed = item.withDone(done, by: by, guest: guest, at: at);
    if (!done) {
      final next = _item(item.next);
      final undo = next != null && _untouched(item, next);
      if (undo) table(Kind.item).remove(next.id);
      put(undo ? changed._copy(repeat: () => next.repeat) : changed);
      return;
    }
    if (item.repeat == null) {
      put(changed);
      return;
    }
    var skip = 0;
    while (_item(item._nextId(skip))?.done ?? false) {
      skip++;
    }
    final nextId = item._nextId(skip);
    put(changed._copy(next: () => nextId));
    // Schon da: Ein anderes Gerät war beim Abhaken schneller.
    if (_item(nextId) == null) put(_following(item, nextId, at));
  }

  /// Hakt die Unteraufgabe [stepId] des offenen Eintrags [id] ab bzw. wieder
  /// auf. In einer Merkliste geht das wie bei Einträgen nicht.
  void setStepDone(String id, String stepId, bool done) {
    final item = _item(id);
    if (item == null || item.done || _inMemo(item)) return;
    put(item._copy(steps: [
      for (final s in item.steps) s.id == stepId ? s.withDone(done) : s,
    ]));
  }

  /// Überträgt, was ein Besucher über den Link der Liste [listId] abgehakt hat.
  /// Zurücknehmen kann er nur, was über den Link abgehakt wurde, und Pausiertes
  /// kann die Familie nach seinem letzten Abruf pausiert haben. `true`, wenn
  /// sich etwas geändert hat.
  bool applyGuestCheck(String listId, GuestCheck check, DateTime at) {
    final item = _item(check.itemId);
    if (item == null || item.listId != listId || item.done == check.done) {
      return false;
    }
    if (!check.done && item.guest == null) return false;
    if (item.pausedOn(dayOf(at))) return false;
    setDone(item.id, check.done, guest: check.name, at: at);
    return true;
  }

  /// Pausiert die Wiederholung des offenen Eintrags [id].
  void pause(String? id, DateTime? until) {
    final item = _item(id);
    if (item == null || item.done || item.repeat == null) return;
    final pause = ItemPause(from: item.due!, until: until);
    put(item._copy(
        due: () => pause.dueIn(item.repeat!, item.due!), pause: () => pause));
  }

  /// Setzt die pausierte Wiederholung des Eintrags [id] von Hand fort.
  void resume(String id, DateTime today) {
    final item = _item(id);
    if (item == null || !item.pausedOn(today)) return;
    put(item._copy(
        due: () => item.pause!.dueAfter(item.repeat!, item.due!, today),
        pause: () => null));
  }

  bool _inMemo(ListItem item) => list(item.listId)?.memo ?? false;

  /// Listen, in denen Aufgaben stehen können.
  List<PlannerList> get taskLists => lists.where((l) => !l.memo).toList();

  ListItem? _item(String? id) => table(Kind.item)[id] as ListItem?;

  /// Der Eintrag, der auf [item] folgt, wenn es am Tag von [at] abgehakt wird.
  ListItem _following(ListItem item, String id, DateTime at) => item._copy(
        id: id,
        due: () => item.repeat!.next(item.due!, dayOf(at)),
        pause: () => null,
        // Galt nur für das bisherige Angebot.
        validUntil: () => null,
        steps: [for (final s in item.steps) s.withDone(false)],
      );

  /// Ist [next] noch so, wie es beim Abhaken von [item] entstanden ist?
  bool _untouched(ListItem item, ListItem next) {
    if (next.done || next.repeat == null) return false;
    if (item.due == null || item.doneAt == null) return false;
    final before = item.withDone(false)._copy(repeat: () => next.repeat);
    final fresh = _following(before, next.id,
        DateTime.fromMillisecondsSinceEpoch(item.doneAt!));
    return jsonEncode(fresh.toJson()) == jsonEncode(next.toJson());
  }

  PastItem? past(String listId, String text) =>
      table(Kind.past)[PastItem.idOf(listId, text)] as PastItem?;

  void _remember(ListItem i) {
    // Womöglich schon auf einem anderen Gerät gelöscht und dort gezählt.
    if (!table(Kind.item).containsKey(i.id) ||
        PastItem.keyOf(i.text).length > PastItem.maxLength) {
      return;
    }
    final old = past(i.listId, i.text);
    if (old != null && i.sort <= old.hidden) return;
    final newer = old == null || i.sort >= old.sort;
    put(PastItem(
      sort: newer ? i.sort : old.sort,
      listId: i.listId,
      text: newer ? i.text : old.text,
      count: (old?.count ?? 0) + 1,
      hidden: old?.hidden ?? 0,
    ));
  }

  /// Nimmt das Löschen von [i] zurück, samt [belongings], siehe
  /// [belongingsOf].
  void restore(ListItem i, [List<Entity> belongings = const []]) {
    if (table(Kind.item).containsKey(i.id)) return;
    put(i);
    belongings.forEach(put);
    final old = past(i.listId, i.text);
    if (old == null || old.count == 0 || i.sort <= old.hidden) return;
    old.count > 1 || old.hidden > 0
        ? put(PastItem(
            sort: old.sort,
            listId: old.listId,
            text: old.text,
            count: old.count - 1,
            hidden: old.hidden))
        : table(Kind.past).remove(old.id);
  }

  /// Ändert, wer die Liste [old] sieht.
  ///
  /// Sie zieht dafür samt Inhalt in eine neue um, und die alte wird gelöscht:
  /// Bei den anderen verschwindet sie so ganz normal, auch in älteren
  /// App-Versionen, und deren spätere Änderungen treffen nur die alte. Eine
  /// Freigabe per Link endet damit auch. Liefert die ID der neuen Liste.
  String setAudience(PlannerList old, Audience audience) {
    if (old.audience == audience) return old.id;
    final id = newListId(audience);
    put(old._copy(id: id));
    if (table(Kind.place)[old.id] case final place?) {
      put(Place(id: id, sort: place.sort));
    }
    for (final t in tagsOf(old.id)) {
      addTag(id, t);
      setTagIcon(id, t, tagIcon(old.id, t));
    }
    final series = <String, String>{};
    for (final i in itemsOf(old.id)) {
      put(i.copyTo(id, series: series.putIfAbsent(i.series, newId)));
    }
    for (final p in table(Kind.itemPlace).values.cast<ItemPlace>().toList()) {
      final [of, ...number] = p.id.split('~');
      final item = series[of];
      if (p.listId != old.id || item == null) continue;
      put(ItemPlace(id: [item, ...number].join('~'), sort: p.sort, listId: id));
    }
    final images = <String, String>{};
    for (final p in imageParts.toList()) {
      final item = series[p.series];
      if (p.listId != old.id || item == null) continue;
      put(ItemImagePart(
          id: ItemImagePart.idOf(
              images.putIfAbsent(p.imageId, newId), p.index),
          sort: p.sort,
          listId: id,
          series: item,
          count: p.count,
          file: p.file));
    }
    for (final p in table(Kind.past).values.cast<PastItem>().toList()) {
      if (p.listId != old.id) continue;
      put(PastItem(
          sort: p.sort,
          listId: id,
          text: p.text,
          count: p.count,
          hidden: p.hidden));
    }
    delete(old);
    return id;
  }

  /// Verschiebt die Einträge [ids] in die Liste [to] und liefert ihre neuen IDs.
  ///
  /// Wie bei [setAudience] entstehen sie dort neu, und die alten werden
  /// gelöscht: Ändert ein Gerät ohne Netz gerade den alten, ist er höchstens
  /// doppelt da, nie ohne seine Bilder. Abgehaktes bleibt, wo es ist; andere
  /// bekämen sonst gemeldet, es sei gerade abgehakt worden. Für die Vorschläge
  /// der bisherigen Liste zählt Verschobenes nicht.
  List<String> moveItems(Iterable<String> ids, String to) {
    if (list(to) == null) return [];
    final moved = <String>[];
    for (final id in ids) {
      final old = _item(id);
      if (old == null || old.done || old.listId == to) continue;
      final item = old._copy(id: newId(), listId: to);
      put(item);
      // Mehrere behalten so ihre Reihenfolge, und beim Zurückholen stimmt sie.
      if (_itemPlace(old) case final place?) _putItemPlace(item, place.sort);
      final images = <String, String>{};
      for (final p in imagePartsOf(old)) {
        put(ItemImagePart(
            id: ItemImagePart.idOf(
                images.putIfAbsent(p.imageId, newId), p.index),
            sort: p.sort,
            listId: to,
            series: item.series,
            count: p.count,
            file: p.file));
      }
      _drop(old);
      // Kommt er zurück, lässt sich das Abhaken davor weiter zurücknehmen.
      for (final i in items.where((i) => i.next == id)) {
        put(i._copy(next: () => item.id));
      }
      moved.add(item.id);
    }
    return moved;
  }

  void tagItems(Iterable<String> ids, String? tag) {
    for (final id in ids) {
      if (_item(id) case final item?) put(item.withTag(tag));
    }
  }

  /// Entfernt [item] und, wenn sie kein anderer Eintrag derselben Wiederholung
  /// mehr zeigt, seine Bilder und seinen Platz.
  void _drop(ListItem item) {
    table(Kind.item).remove(item.id);
    if (item.id != item.series) table(Kind.itemPlace).remove(item.id);
    if (itemsOf(item.listId).any((i) => i.series == item.series)) return;
    table(Kind.itemPlace).remove(item.series);
    for (final p in imagePartsOf(item)) {
      table(Kind.image).remove(p.id);
    }
  }

  /// Ändert, wer das Tagebuch [old] sieht, wie [setAudience].
  String setDiaryAudience(Diary old, Audience audience) {
    if (old.audience == audience) return old.id;
    final id = newListId(audience);
    put(Diary(
        id: id,
        sort: old.sort,
        personId: old.personId,
        name: old.name,
        icon: old.icon,
        fields: old.fields,
        former: [...old.former, old.id]));
    for (final e in diaryEntriesOf(old.id)) {
      put(e.movedTo(id));
    }
    delete(old);
    return id;
  }

  /// Ändert, wer die Notiz [old] sieht, wie [setAudience].
  String setNoteAudience(Note old, Audience audience) {
    if (old.audience == audience) return old.id;
    final id = newListId(audience);
    put(old.withId(id));
    if (table(Kind.place)[old.id] case final place?) {
      put(Place(id: id, sort: place.sort));
    }
    delete(old);
    return id;
  }

  /// Stellt die Notiz [id] hinter [after] (`null` = ganz nach oben), unter den
  /// Notizen derselben Person bzw. der Familie.
  void moveNote(String id, {String? after}) {
    final moved = note(id);
    if (moved == null || id == after) return;
    final others = notesOf(person(moved.personId)?.id)
      ..removeWhere((n) => n.id == id);
    final at =
        after == null ? 0 : others.indexWhere((n) => n.id == after) + 1;
    if (after != null && at == 0) return;
    _placeAt(id, others, at);
  }

  /// Stellt die Liste [id] in [group] vor die Liste [before], ohne sie oder
  /// wenn sie dort nicht (mehr) steht ans Ende. Liefert, ob das ging: Die
  /// Liste oder [group] kann inzwischen gelöscht sein.
  bool moveList(String id, ListGroupKey group, {String? before}) {
    final old = list(id);
    if (old == null ||
        group.personId != null && person(group.personId)?.id != group.personId ||
        group.categoryId != null && category(group.categoryId) == null) {
      return false;
    }
    final now = listsIn(group);
    final others = [...now]..removeWhere((l) => l.id == id);
    var at = others.indexWhere((l) => l.id == before);
    if (at < 0) at = others.length;
    if (groupOf(old) != group) {
      put(old._copy(group: group));
    } else if (id == before || now[at].id == id) {
      return true;
    }
    _placeAt(id, others, at);
    return true;
  }

  /// Gibt [id] den Platz [at] unter [others].
  ///
  /// Ändert möglichst nur diesen: Verschieben zwei Geräte gleichzeitig
  /// Verschiedenes, soll beides gelten.
  void _placeAt(String id, List<Entity> others, int at) {
    const step = 1000;
    if (others.isEmpty) return;
    if (at == 0) {
      put(Place(id: id, sort: _placeOf(others.first) - step));
      return;
    }
    final before = _placeOf(others[at - 1]);
    final gap =
        at < others.length ? _placeOf(others[at]) - before : 2 * step;
    var last = before + (gap < 2 ? step : gap ~/ 2);
    put(Place(id: id, sort: last));
    // Ohne Lücke rücken die nächsten nach, bis es wieder passt.
    for (final e in others.skip(at)) {
      if (_placeOf(e) > last) break;
      put(Place(id: e.id, sort: last += step));
    }
  }

  Iterable<(DiaryEntry, Diary)> get _lateEntries {
    final now = {
      for (final d in diaries)
        for (final id in d.former) id: d,
    };
    if (now.isEmpty) return const [];
    return [
      for (final e in table(Kind.diaryEntry).values.cast<DiaryEntry>())
        if (now[e.diaryId] case final d? when diary(e.diaryId) == null) (e, d),
    ];
  }

  /// Gibt es Einträge in einem Tagebuch, das inzwischen andere sehen und
  /// deshalb umgezogen ist?
  bool get hasLateEntries => _lateEntries.isNotEmpty;

  /// Holt sie in das Tagebuch, wie es jetzt heißt.
  void adoptLateEntries() {
    for (final (e, d) in _lateEntries) {
      put(e.movedTo(d.id));
      table(Kind.diaryEntry).remove(e.id);
    }
  }

  /// Löscht [e] samt allem, was nur dazu gehört.
  void delete(Entity e) {
    switch (e) {
      case Child():
        // Auch, was über ein verknüpftes Konto bei diesem Kind steht.
        final ids = {
          e.id,
          for (final m in members)
            if (m.childId == e.id) m.id,
        };
        for (final l in lists.where((l) => ids.contains(l.personId))) {
          delete(l);
        }
        notes.where((n) => ids.contains(n.personId)).forEach(delete);
        diaries.where((d) => ids.contains(d.personId)).forEach(delete);
        List<String> without(List<String> all) =>
            all.where((id) => !ids.contains(id)).toList();
        for (final ev in events) {
          final kids = without(ev.childIds);
          final parents = without(ev.parentIds);
          if (kids.length == ev.childIds.length &&
              parents.length == ev.parentIds.length) {
            continue;
          }
          // Nicht zum Familientermin machen, was nur dieses Kind betraf.
          kids.isEmpty && parents.isEmpty
              ? delete(ev)
              : put(ev.copyWith(childIds: kids, parentIds: parents));
        }
        // Der Eintrag gehört zur Liste und bleibt.
        for (final i in items.where((i) => i.personIds.any(ids.contains))) {
          put(i._copy(personIds: without(i.personIds)));
        }
      case PlannerList():
        table(Kind.item).removeWhere((_, i) => (i as ListItem).listId == e.id);
        table(Kind.past).removeWhere((_, p) => (p as PastItem).listId == e.id);
        table(Kind.tag).removeWhere((_, t) => (t as ListTag).listId == e.id);
        table(Kind.share).remove(e.id);
        table(Kind.place).remove(e.id);
        table(Kind.itemPlace)
            .removeWhere((_, p) => (p as ItemPlace).listId == e.id);
        table(Kind.image)
            .removeWhere((_, p) => (p as ItemImagePart).listId == e.id);
      case Recipe():
        table(Kind.favorite).remove(e.id);
      case Note():
        table(Kind.place).remove(e.id);
      case Chore():
        // Erledigtes bleibt, es zählt für die Punkte.
        table(Kind.choreClaim)
            .removeWhere((_, c) => (c as ChoreClaim).choreId == e.id);
      case Diary():
        table(Kind.diaryEntry)
            .removeWhere((_, t) => (t as DiaryEntry).diaryId == e.id);
      case ListItem():
        _remember(e);
        _drop(e);
      case ListCategory() ||
            CalendarEvent() ||
            Place() ||
            ItemPlace() ||
            Member() ||
            Meal() ||
            PastItem() ||
            DiaryEntry() ||
            ListShare() ||
            ItemImagePart() ||
            Favorite() ||
            ListTag() ||
            ModuleSwitch() ||
            ChoreTurn() ||
            ChoreClaim() ||
            ChoreLevels():
        break;
    }
    table(e.kind).remove(e.id);
  }
}
