import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;

import '../icons.dart';
import '../item_images.dart';
import '../item_repeat.dart';
import '../item_step.dart';
import '../models.dart';
import '../recipe_import/recipe_page.dart';
import '../sync/sync_service.dart';
import '../wall_time.dart';
import 'dates.dart';

/// Tag für Einträge, die in der anderen App als wichtig markiert waren.
const importantTag = 'Wichtig';

/// Eintrag einer Liste außerhalb der App, ohne IDs: Personen, Kategorien und
/// Tags stehen mit Namen da.
class TransferItem {
  TransferItem(
    this.text, {
    this.done = false,
    this.doneAt,
    this.due,
    this.dueHasTime = false,
    this.repeat,
    this.pause,
    this.note = '',
    List<String>? links,
    this.store,
    this.price,
    this.validUntil,
    List<String>? tags,
    List<String>? people,
    List<String>? images,
    this.series,
  })  : links = _filled(links),
        tags = _filled(tags),
        people = people ?? [],
        images = images ?? [];

  static List<String> _filled(List<String>? all) =>
      [...?all?.where((s) => s.trim().isNotEmpty)];

  String text;
  bool done;

  /// In ms seit 1970.
  int? doneAt;
  DateTime? due;
  bool dueHasTime;
  ItemRepeat? repeat;
  ItemPause? pause;
  String note;
  final List<String> links;
  String? store;

  /// In Cent.
  int? price;
  DateTime? validUntil;

  /// Die App kennt je Eintrag nur einen, die übrigen kommen in die Notiz.
  final List<String> tags;
  final List<String> people;

  /// JPEGs, base64-kodiert.
  final List<String> images;

  /// Gleich bei Einträgen, die durch Wiederholung auseinander entstanden sind
  /// und sich deshalb die Bilder teilen.
  int? series;

  /// Unteraufgaben, siehe [flatten].
  final List<TransferItem> steps = [];

  void addNote(String line) => note = note.isEmpty ? line : '$note\n$line';

  void setDue((DateTime, bool)? at) {
    due = at?.$1;
    dueHasTime = at?.$2 ?? false;
  }

  bool get _plain =>
      due == null &&
      note.isEmpty &&
      links.isEmpty &&
      tags.isEmpty &&
      images.isEmpty;

  /// Übernimmt eine RRULE; kennt die App sie nicht, steht sie in der Notiz.
  void setRule(String rule) {
    if (rule.isEmpty || due == null || done) return;
    repeat = repeatFromRule(rule, due!);
    if (repeat == null) addNote('Wiederholung: $rule');
  }

  /// Bringt die Unteraufgaben auf eine Ebene, die App kennt nur eine. Was mehr
  /// als Text hat, etwa einen eigenen Termin, wird ein eigener Eintrag dahinter:
  /// So geht nichts verloren.
  List<TransferItem> flatten() {
    final all = [this];
    final flat = <TransferItem>[];
    void walk(TransferItem step) {
      if (!step._plain) {
        all.addAll(step.flatten());
        return;
      }
      final text = _oneLine(step.text);
      if (text.isNotEmpty) {
        // Was nicht mehr passt, bleibt in der Notiz.
        flat.length < ItemStep.maxCount && text.length <= ItemStep.maxText
            ? flat.add(TransferItem(text, done: step.done))
            : addNote('${step.done ? '☑' : '☐'} $text');
      }
      step.steps.forEach(walk);
    }

    steps.forEach(walk);
    steps
      ..clear()
      ..addAll(flat);
    return all;
  }
}

class TransferList {
  TransferList(
    this.name, {
    this.icon,
    this.category,
    this.categoryIcon,
    this.person,
    this.audience,
    this.offers = false,
    this.memo = false,
    this.tagged = false,
    this.showImages = false,
    Map<String, String?>? tags,
    List<TransferItem>? items,
  })  : tags = tags ?? {},
        items = items ?? [];

  /// Leer, wenn die Datei keinen nennt.
  String name;
  String? icon;
  String? category;
  String? categoryIcon;
  String? person;
  Audience? audience;
  bool offers;
  bool memo;
  bool tagged;
  bool showImages;

  /// Alle Tags mit ihrem Icon, auch ohne Eintrag.
  final Map<String, String?> tags;
  final List<TransferItem> items;

  int get done => items.where((i) => i.done).length;
}

/// Was in einer Datei oder einem Text steckt.
class ImportSource {
  ImportSource(this.format, this.lists, {this.skipped = 0, this.own = false});

  /// Name des Formats zur Anzeige.
  final String format;
  final List<TransferList> lists;

  /// Zeilen, die sich keinem Eintrag zuordnen ließen.
  final int skipped;

  /// Aus Tarno Link selbst: Leere Listen und ausgeschaltete Tags sind gewollt.
  final bool own;
}

/// Die Datei lässt sich nicht einlesen; [message] ist für die Anzeige.
class ImportException implements Exception {
  const ImportException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Bringt Listen aus fremden Quellen in eine Form, die die App speichern kann.
/// Leere Listen entfallen, außer aus Tarno Link ([own]).
List<TransferList> tidy(List<TransferList> lists, {bool own = false}) {
  for (final l in lists) {
    var name = _oneLine(l.name);
    final first = name.characters.firstOrNull;
    if (l.icon == null && first != null && isEmoji(first)) {
      // Microsoft To Do schreibt das Emoji einer Liste vor ihren Namen.
      final rest = name.substring(first.length).trim();
      if (rest.isNotEmpty) {
        l.icon = first;
        name = rest;
      }
    }
    l.name = _cut(name, 200);
    if (l.icon case final i?
        when !listIcons.containsKey(i) && !isEmoji(i)) {
      l.icon = null;
    }
    final items = [for (final i in l.items) ...i.flatten()];
    l.items.clear();
    for (final i in items) {
      _tidyItem(i);
      if (i.text.isEmpty) continue;
      if (i.tags.firstOrNull case final tag?) {
        if (!own && !l.offers) l.tagged = true;
        if (!l.tags.keys.any((t) => t.toLowerCase() == tag.toLowerCase())) {
          l.tags[tag] = tag == importantTag ? 'star' : null;
        }
      }
      l.items.add(i);
    }
  }
  return own ? lists : lists.where((l) => l.items.isNotEmpty).toList();
}

String _oneLine(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

String _cut(String s, int length) {
  if (s.length <= length) return s;
  // Emojis nicht zerschneiden.
  final b = StringBuffer();
  for (final c in s.characters) {
    if (b.length + c.length >= length) break;
    b.write(c);
  }
  return '$b…';
}

const _maxText = 500;

void _tidyItem(TransferItem i) {
  i.note = i.note.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  var text = _oneLine(i.text);
  if (text.isEmpty && i.note.isNotEmpty) {
    final lines = i.note.split('\n');
    text = _oneLine(lines.first);
    i.note = lines.skip(1).join('\n').trim();
  }
  if (text.length > _maxText) {
    i.note = i.note.isEmpty ? text : '$text\n${i.note}';
    text = _cut(text, _maxText);
  }
  i.text = text;

  final tags = {
    for (final t in i.tags.map(_oneLine))
      if (t.isNotEmpty) t,
  }.toList();
  i.tags
    ..clear()
    ..addAll(tags.take(1).map((t) => _cut(t, ListTag.maxLength)));
  if (tags.length > 1) i.addNote('Tags: ${tags.skip(1).join(', ')}');

  final links = <String>{};
  for (final l in i.links) {
    final url = webUrl(l)?.toString();
    // Andere kann die App nicht öffnen oder abrufen.
    url != null && url.length <= 2000 ? links.add(url) : i.addNote(l);
  }
  i.links
    ..clear()
    ..addAll(links.take(ListItem.maxLinks));
  links.skip(ListItem.maxLinks).forEach(i.addNote);

  if (i.done || i.due == null) i.repeat = null;
  if (i.repeat == null) i.pause = null;
  if (!i.done) i.doneAt = null;
}

/// Was [addLists] angelegt hat, um es zurückzunehmen.
class ImportResult {
  final lists = <PlannerList>[];
  final items = <ListItem>[];
  final _categories = <ListCategory>[];
  final _tags = <(String, String)>[];

  /// Bestehende Liste, in der dafür Tags eingeschaltet wurden.
  String? _tagged;

  /// Kategorien und Personen, bei denen jetzt neue Listen stehen.
  final groups = <String>{};

  /// Einträge, die für die Übertragung zu lang waren.
  int shortened = 0;

  /// Namen an Listen und Einträgen, zu denen es hier keine Person gibt.
  final unknownPeople = <String>{};

  void undo(AppData d) {
    // Auch, was inzwischen durch Abhaken darauf folgte.
    final series = {for (final i in items) (i.listId, i.series)};
    d.table(Kind.image).removeWhere((_, e) =>
        series.contains(((e as ItemImagePart).listId, e.series)));
    d.table(Kind.item).removeWhere(
        (_, e) => series.contains(((e as ListItem).listId, e.series)));
    if (d.list(_tagged) case final list?) d.put(_withTags(list, false));
    for (final (list, tag) in _tags) {
      d.removeTag(list, tag);
    }
    lists.forEach(d.delete);
    for (final c in _categories) {
      if (!d.lists.any((l) => l.categoryId == c.id)) d.delete(c);
    }
  }
}

PlannerList _withTags(PlannerList l, bool on) =>
    PlannerList.fromJson({...l.toJson(), 'tagged': on});

/// Der Eintrag, der die Bilder von [item] bekommt. Bleibt Erledigtes weg, ist es
/// der erste offene derselben Wiederholung; `null` = keiner.
TransferItem? imageOwner(TransferList list, TransferItem item,
        {required bool withDone}) =>
    withDone || !item.done
        ? item
        : item.series == null
            ? null
            : list.items
                .where((i) => !i.done && i.series == item.series)
                .firstOrNull;

/// Schaltet das Einfügen von [lists] in [target] dort Tags ein? Sonst wären die
/// der Einträge nicht zu sehen.
bool needsTags(PlannerList target, List<TransferList> lists,
        {required bool withDone}) =>
    !target.offers &&
    !target.tagged &&
    lists.any((l) =>
        l.tagged &&
        l.items.any((i) => i.tags.isNotEmpty && (withDone || !i.done)));

/// Legt [lists] an, oder ihre Einträge in der Liste [into].
///
/// Mit [fileCategories] kommt jede Liste in die Kategorie, die in der Datei
/// steht, sonst alle in [categoryId]. [images] sind die Bilder je Eintrag, ihre
/// Inhalte gehören dazu in `AppState.update`.
ImportResult addLists(
  AppData d,
  List<TransferList> lists, {
  String? into,
  Audience audience = Audience.family,
  bool fileCategories = true,
  String? categoryId,
  bool withDone = true,
  Map<TransferItem, List<NewItemImage>> images = const {},
}) {
  final result = ImportResult();
  final count = lists.fold(0, (n, l) => n + l.items.length);
  // Die Reihenfolge der Datei, ohne in der Zukunft zu liegen.
  var sort = newSort() - count - lists.length;

  final people = {for (final p in d.people) p.name.trim().toLowerCase(): p.id};
  String? person(String? name) => people[name?.trim().toLowerCase()];

  String? category(TransferList l) {
    if (!fileCategories) return categoryId;
    final name = _oneLine(l.category ?? '');
    if (name.isEmpty) return null;
    final old = d.categories
        .where((c) => c.name.trim().toLowerCase() == name.toLowerCase())
        .firstOrNull;
    if (old != null) return old.id;
    final icon = l.categoryIcon;
    final c = ListCategory(
        id: newId(),
        sort: sort,
        name: _cut(name, 200),
        icon: icon != null && (listIcons.containsKey(icon) || isEmoji(icon))
            ? icon
            : 'folder');
    d.put(c);
    result._categories.add(c);
    return c.id;
  }

  if (d.list(into) case final target?
      when needsTags(target, lists, withDone: withDone)) {
    d.put(_withTags(target, true));
    result._tagged = target.id;
  }
  for (final l in lists) {
    var target = d.list(into);
    if (into != null && target == null) return result;
    if (target == null) {
      target = PlannerList(
        id: newListId(audience),
        sort: sort++,
        name: l.name.isEmpty ? 'Importierte Liste' : l.name,
        icon: l.icon ?? (l.offers ? 'offer' : l.memo ? 'idea' : 'list'),
        categoryId: category(l),
        personId: person(l.person),
        offers: l.offers,
        memo: l.memo,
        tagged: l.tagged,
        showImages: l.showImages,
      );
      if (l.person?.trim() case final name?
          when name.isNotEmpty && target.personId == null) {
        result.unknownPeople.add(name);
      }
      d.put(target);
      result.lists.add(target);
      result.groups.addAll([?target.personId ?? target.categoryId]);
    }
    if (!target.offers) {
      final used = {for (final i in l.items) ...i.tags.map(_lower)};
      l.tags.forEach((tag, icon) {
        final name = _cut(_oneLine(tag), ListTag.maxLength);
        if (name.isEmpty || d.tagNamed(target!.id, name) != null) return;
        // Eine bestehende Liste bekommt nur, was sie jetzt braucht.
        if (into != null && !used.contains(_lower(name))) return;
        d.addTag(target.id, name);
        if (icon != null && (listIcons.containsKey(icon) || isEmoji(icon))) {
          d.setTagIcon(target.id, name, icon);
        }
        result._tags.add((target.id, name));
      });
    }

    final series = <int, String>{};
    final followUps = <int, int>{};
    // Der offene Eintrag einer Reihe zuletzt: Beim Abhaken zählt seine ID
    // weiter und darf dann keinen anderen treffen.
    final items = [
      for (final (at, i) in l.items.indexed)
        if (withDone || !i.done) (sort + at, i),
    ]..sort((a, b) {
        final c = (a.$2.done ? 0 : 1).compareTo(b.$2.done ? 0 : 1);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    sort += l.items.length;
    for (final (at, i) in items) {
      result.unknownPeople.addAll([
        for (final p in i.people)
          if (p.trim().isNotEmpty && person(p) == null) p.trim(),
      ]);
      var id = newId();
      if (i.series case final s?) {
        id = series.putIfAbsent(s, () => id);
        final n = followUps[s] = (followUps[s] ?? -1) + 1;
        if (n > 0) id = '$id~$n';
      }
      ListItem make(String note, List<ItemStep> steps) => ListItem(
            id: id,
            sort: at,
            listId: target!.id,
            text: i.text,
            done: i.done,
            doneAt: i.doneAt,
            due: i.due,
            dueHasTime: i.dueHasTime,
            repeat: i.repeat,
            pause: i.pause,
            note: note,
            links: i.links,
            store: i.store,
            price: i.price,
            validUntil: i.validUntil,
            tag: i.tags.firstOrNull,
            personIds: {for (final p in i.people) ?person(p)}.toList(),
            steps: steps,
          );
      final steps = [
        for (final s in i.steps)
          ItemStep(id: newId(), text: s.text, done: s.done),
      ];
      // Angebotslisten zeigen keine Tags.
      final tag = target.offers && !l.offers ? i.tags.firstOrNull : null;
      final note = tag == null
          ? i.note
          : ['Tag: $tag', if (i.note.isNotEmpty) i.note].join('\n');
      var item = make(note, steps);
      if (!SyncService.fits(item)) {
        result.shortened++;
        var length = note.length;
        while (!SyncService.fits(item) && length > 0) {
          length ~/= 2;
          item = make(length == 0 ? '' : _cut(note, length), steps);
        }
        while (!SyncService.fits(item) && steps.isNotEmpty) {
          steps.removeLast();
          item = make('', [...steps]);
        }
      }
      d.put(item);
      result.items.add(item);
      for (final image in images[i] ?? const <NewItemImage>[]) {
        image.addTo(d, item);
      }
    }
  }
  return result;
}

String _lower(String s) => s.toLowerCase();

/// Eigenes Format, beschrieben in docs/LISTS.md. Neue Felder sind möglich,
/// ohne [formatVersion] zu erhöhen: Unbekanntes überliest die App.
const formatName = 'tarno-link/lists';
const formatVersion = 1;

/// Die Listen [ids] als JSON. [loadImage] liefert die JPEGs eines Eintrags;
/// `null` = ohne Bilder.
Future<String> exportLists(AppData d, List<String> ids,
    {required DateTime now,
    Future<List<String>> Function(ListItem item)? loadImages}) async {
  final lists = <Map<String, dynamic>>[];
  for (final id in ids) {
    final l = d.list(id);
    if (l == null) continue;
    final items = d.itemsOf(id);
    final bySeries = <String, int>{};
    for (final i in items) {
      bySeries.update(i.series, (n) => n + 1, ifAbsent: () => 1);
    }
    final series = <String, int>{};
    final category = d.category(l.categoryId);
    lists.add({
      'name': l.name,
      'icon': l.icon,
      if (category != null)
        'category': {'name': category.name, 'icon': category.icon},
      'person': ?d.person(l.personId)?.name,
      if (l.audience != Audience.family) 'visibility': l.audience.name,
      if (l.offers) 'offers': true,
      if (l.memo) 'memo': true,
      if (l.showImages) 'showImages': true,
      if (l.tagged) 'tagged': true,
      if (d.tagsOf(id) case final tags when tags.isNotEmpty)
        'tags': [
          for (final t in tags) {'name': t, 'icon': ?d.tagIcon(id, t)},
        ],
      'items': [
        for (final i in items)
          {
            'text': i.text,
            if (i.done) 'done': true,
            if (i.done && i.doneAt != null)
              'doneAt': DateTime.fromMillisecondsSinceEpoch(i.doneAt!,
                      isUtc: true)
                  .toIso8601String(),
            if (i.due != null)
              'due': i.dueHasTime ? formatWall(i.due!) : formatDay(i.due!),
            'repeat': ?i.repeat?.toJson(),
            'pause': ?i.pause?.toJson(),
            if (i.note.isNotEmpty) 'note': i.note,
            if (i.steps.isNotEmpty)
              'steps': [
                for (final s in i.steps)
                  {'text': s.text, if (s.done) 'done': true},
              ],
            if (i.links.isNotEmpty) 'links': i.links,
            'tag': ?d.tagNamed(id, i.tag),
            'store': ?i.store,
            if (i.price != null) 'price': i.price! / 100,
            if (i.validUntil != null) 'validUntil': formatDay(i.validUntil!),
            if (d.assignedTo(i) case final people when people.isNotEmpty)
              'people': [for (final p in people) p.name],
            if (bySeries[i.series]! > 1)
              'series': series.putIfAbsent(i.series, () => series.length + 1),
            // Bei Wiederholtem nur einmal: Alle Einträge teilen sie sich.
            if (loadImages != null &&
                items.firstWhere((o) => o.series == i.series) == i)
              if (await loadImages(i) case final images
                  when images.isNotEmpty)
                'images': images,
          },
      ],
    });
  }
  return const JsonEncoder.withIndent('  ').convert({
    'format': formatName,
    'version': formatVersion,
    'exported': formatWall(now),
    'lists': lists,
  });
}
