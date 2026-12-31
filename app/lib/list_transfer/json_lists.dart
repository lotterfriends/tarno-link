import '../item_repeat.dart';
import '../models.dart';
import '../wall_time.dart';
import 'dates.dart';
import 'transfer.dart';

typedef _Json = Map<String, dynamic>;

/// Fremde Dateien halten sich nicht immer an ihr Format: Was nicht passt, fehlt
/// dann eben, statt den ganzen Import zu verhindern.
String _s(Object? v) => v is String ? v : '';
List<_Json> _maps(Object? v) => v is List ? v.whereType<_Json>().toList() : [];
List<String> _strings(Object? v) =>
    v is List ? v.whereType<String>().toList() : [];

/// Listen aus den bekannten JSON-Formaten; `null` = keines davon.
ImportSource? readJson(Object? json) {
  if (json is List) {
    final maps = _maps(json);
    return maps.any((m) => m['tasks'] is List) || _isMicrosoft(maps)
        ? _readMicrosoft(maps)
        : null;
  }
  if (json is! _Json) return null;
  if (json['format'] == formatName) return _readOwn(json);
  if (json['listContent'] is List) return _readKeep(json);
  if (_s(json['kind']).startsWith('tasks#')) return _readGoogleTasks(json);
  if (json['cards'] is List && json['lists'] is List) return _readTrello(json);
  final value = _maps(json['value'] ?? json['lists']);
  if (_isMicrosoft(value) || value.any((m) => m['tasks'] is List)) {
    return _readMicrosoft(value);
  }
  return null;
}

ImportSource _readOwn(_Json json) {
  final version = json['version'];
  if (version is! num || version > formatVersion) {
    throw const ImportException('Die Datei stammt aus einer neueren Version '
        'von Tarno Link. Bitte aktualisiere die App.');
  }
  DateTime? wall(Object? v) {
    try {
      return v is String ? parseWall(v) : null;
    } on FormatException {
      return null;
    }
  }

  TransferItem item(_Json j) {
    ItemPause? pause;
    try {
      pause = ItemPause.fromJson(j['pause']);
    } catch (_) {
      // Dann eben ohne.
    }
    ItemRepeat? repeat;
    try {
      repeat = ItemRepeat.fromJson(j['repeat']);
    } catch (_) {
      // Dann eben ohne.
    }
    final price = j['price'];
    final series = j['series'];
    final until = wall(j['validUntil']);
    return TransferItem(
      _s(j['text']),
      done: j['done'] == true,
      doneAt: DateTime.tryParse(_s(j['doneAt']))?.millisecondsSinceEpoch,
      due: wall(j['due']),
      dueHasTime: _s(j['due']).contains('T'),
      repeat: repeat,
      pause: pause,
      note: _s(j['note']),
      links: _strings(j['links']),
      store: _s(j['store']).isEmpty ? null : _s(j['store']),
      price: price is num && price >= 0 && price < 1e6
          ? (price * 100).round()
          : null,
      validUntil: until == null ? null : dayOf(until),
      tags: [if (_s(j['tag']).isNotEmpty) _s(j['tag'])],
      people: _strings(j['people']),
      images: _strings(j['images']),
      series: series is num ? series.toInt() : null,
    )..steps.addAll([
        for (final s in _maps(j['steps']))
          TransferItem(_s(s['text']), done: s['done'] == true),
      ]);
  }

  return ImportSource('Tarno Link', [
    for (final l in _maps(json['lists']))
      TransferList(
        _s(l['name']),
        icon: _s(l['icon']).isEmpty ? null : _s(l['icon']),
        category: l['category'] is _Json ? _s(l['category']['name']) : null,
        categoryIcon: l['category'] is _Json ? _s(l['category']['icon']) : null,
        person: _s(l['person']),
        audience: Audience.values.asNameMap()[l['visibility']],
        offers: l['offers'] == true,
        memo: l['memo'] == true,
        tagged: l['tagged'] == true,
        showImages: l['showImages'] == true,
        tags: {
          for (final t in _maps(l['tags']))
            if (_s(t['name']).trim().isNotEmpty)
              _s(t['name']): t['icon'] is String ? _s(t['icon']) : null,
        },
        items: _maps(l['items']).map(item).toList(),
      ),
  ], own: true);
}

/// Google Notizen (Keep) aus Google Takeout: eine Datei je Notiz.
ImportSource _readKeep(_Json json) => ImportSource('Google Notizen', [
      if (json['isTrashed'] != true)
        TransferList(_s(json['title']), items: [
          for (final i in _maps(json['listContent']))
            TransferItem(_s(i['text']), done: i['isChecked'] == true),
        ]),
    ]);

/// Google Tasks aus Google Takeout: alle Listen in einer `Tasks.json`.
ImportSource _readGoogleTasks(_Json json) {
  final all = _maps(json['items']);
  // Auch eine einzelne Liste, wie sie die Schnittstelle liefert.
  final lists = _s(json['kind']) == 'tasks#taskLists' ? all : [json];
  return ImportSource('Google Tasks', [
    for (final l in lists)
      TransferList(_s(l['title']), items: _tree([
        for (final t in _maps(l['items']))
          if (t['deleted'] != true)
            (
              _s(t['id']),
              _s(t['parent']),
              TransferItem(_s(t['title']),
                  done: t['status'] == 'completed',
                  doneAt: looseInstant(_s(t['completed'])),
                  note: _s(t['notes']),
                  links: [for (final u in _maps(t['links'])) _s(u['link'])])
                // Immer Mitternacht UTC, gemeint ist der Tag.
                ..setDue(looseDay(_s(t['due']))),
            ),
      ])),
  ]);
}

/// Ordnet Einträge aus (ID, ID des übergeordneten, Eintrag) einander zu.
List<TransferItem> _tree(List<(String, String, TransferItem)> all) {
  final byId = {for (final (id, _, item) in all) id: item};
  bool under(TransferItem item, TransferItem to) =>
      item == to || item.steps.any((s) => under(s, to));
  final roots = <TransferItem>[];
  for (final (_, parent, item) in all) {
    final to = parent.isEmpty ? null : byId[parent];
    to == null || under(item, to) ? roots.add(item) : to.steps.add(item);
  }
  return roots;
}

/// Ein Trello-Board: Seine Listen werden Listen in einer Kategorie.
ImportSource _readTrello(_Json json) {
  int byPos(_Json a, _Json b) {
    num pos(_Json j) => j['pos'] is num ? j['pos'] as num : 0;
    return pos(a).compareTo(pos(b));
  }

  final cards = _maps(json['cards'])..sort(byPos);
  final checklists = _maps(json['checklists'])..sort(byPos);
  TransferItem card(_Json c) {
    final item = TransferItem(_s(c['name']),
        done: c['dueComplete'] == true,
        note: _s(c['desc']),
        tags: [
          for (final l in _maps(c['labels']))
            _s(l['name']).isEmpty ? _s(l['color']) : _s(l['name']),
        ],
        links: [for (final a in _maps(c['attachments'])) _s(a['url'])])
      ..setDue(looseDate(_s(c['due'])));
    for (final l in checklists.where((l) => l['idCard'] == c['id'])) {
      for (final i in _maps(l['checkItems'])..sort(byPos)) {
        item.steps.add(
            TransferItem(_s(i['name']), done: i['state'] == 'complete'));
      }
    }
    return item;
  }

  return ImportSource('Trello', [
    for (final l in _maps(json['lists'])..sort(byPos))
      if (l['closed'] != true)
        TransferList(_s(l['name']),
            category: _s(json['name']),
            items: [
              for (final c in cards)
                if (c['idList'] == l['id'] && c['closed'] != true) card(c),
            ]),
  ]);
}

bool _isMicrosoft(List<_Json> tasks) => tasks.any((t) =>
    t['title'] is String && t.containsKey('importance') && t['status'] is String);

/// Microsoft To Do über Werkzeuge, die Microsoft Graph auslesen: Listen mit
/// `tasks` oder die Aufgaben einer Liste.
ImportSource _readMicrosoft(List<_Json> maps) {
  (DateTime, bool)? time(Object? v) {
    if (v is! _Json) return null;
    final at = _s(v['dateTime']);
    final utc = _s(v['timeZone']).toUpperCase() == 'UTC' && !at.endsWith('Z');
    return looseDate(utc ? '${at}Z' : at);
  }

  TransferItem task(_Json t) {
    final body = t['body'];
    final item = TransferItem(_s(t['title']),
        done: t['status'] == 'completed',
        note: body is _Json
            ? body['contentType'] == 'html'
                ? _plain(_s(body['content']))
                : _s(body['content'])
            : '',
        tags: [
          ..._strings(t['categories']),
          if (t['importance'] == 'high') importantTag,
        ],
        links: [
          for (final r in _maps(t['linkedResources'])) _s(r['webUrl']),
        ]);
    // Aufgaben haben dort nur einen Tag: Mitternacht der eigenen Zeitzone, meist
    // in UTC angegeben.
    if (time(t['dueDateTime']) case (final at, _)?) {
      item.setDue((dayOf(at), false));
    }
    if (time(t['completedDateTime']) case (final at, _)?) {
      item.doneAt = looseInstant(formatWall(at));
    }
    item.setRule(_rule(t['recurrence']));
    for (final s in _maps(t['checklistItems'])) {
      item.steps
          .add(TransferItem(_s(s['displayName']), done: s['isChecked'] == true));
    }
    return item;
  }

  return ImportSource('Microsoft To Do', [
    if (maps.any((m) => m['tasks'] is List))
      for (final l in maps)
        TransferList(
            _s(l['displayName']).isEmpty ? _s(l['name']) : _s(l['displayName']),
            items: _maps(l['tasks']).map(task).toList())
    else
      TransferList('', items: maps.map(task).toList()),
  ]);
}

/// Wiederholung aus Microsoft Graph als RRULE; leer = keine.
String _rule(Object? recurrence) {
  if (recurrence is! _Json || recurrence['pattern'] is! _Json) return '';
  final pattern = recurrence['pattern'] as _Json;
  final range = recurrence['range'];
  final type = _s(pattern['type']);
  final relative = type.startsWith('relative');
  final days = [
    for (final d in _strings(pattern['daysOfWeek']))
      if (d.length > 1) d.substring(0, 2).toUpperCase(),
  ];
  final nth = const {
    'first': '1', 'second': '2', 'third': '3', 'fourth': '4', 'last': '-1', //
  }[pattern['index']];
  return [
    'FREQ=${switch (type) {
      'daily' => 'DAILY',
      'weekly' => 'WEEKLY',
      'absoluteMonthly' || 'relativeMonthly' => 'MONTHLY',
      'absoluteYearly' || 'relativeYearly' => 'YEARLY',
      _ => type,
    }}',
    if (pattern['interval'] case final num n when n > 1) 'INTERVAL=${n.toInt()}',
    if (type == 'weekly' && days.isNotEmpty) 'BYDAY=${days.join(',')}',
    if (relative) 'BYDAY=${[for (final d in days) '${nth ?? ''}$d'].join(',')}',
    if (type.startsWith('absolute'))
      if (pattern['dayOfMonth'] case final num d when d > 0)
        'BYMONTHDAY=${d.toInt()}',
    if (type.endsWith('Yearly'))
      if (pattern['month'] case final num m when m > 0) 'BYMONTH=${m.toInt()}',
    if (range is _Json && range['type'] == 'endDate')
      'UNTIL=${_s(range['endDate'])}',
    if (range is _Json && range['type'] == 'numbered')
      'COUNT=${range['numberOfOccurrences']}',
  ].join(';');
}

String _plain(String html) => html
    .replaceAll(RegExp(r'<(style|head)\b.*?</\1>', dotAll: true), '')
    .replaceAll(RegExp(r'<br\s*/?>|</(p|div|li)>', caseSensitive: false), '\n')
    .replaceAll(RegExp('<[^>]*>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&')
    .replaceAll(RegExp(r'\n\s*\n+'), '\n')
    .trim();
