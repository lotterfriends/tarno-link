import 'dates.dart';
import 'text_lists.dart';
import 'transfer.dart';

/// Zerlegt CSV (RFC 4180), auch mit Umbrüchen in Anführungszeichen.
List<List<String>> parseCsv(String text, String separator) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  void endCell() {
    row.add(cell.toString());
    cell.clear();
  }

  void endRow() {
    endCell();
    if (row.any((c) => c.trim().isNotEmpty)) rows.add(row);
    row = [];
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && cell.isEmpty) {
      quoted = true;
    } else if (c == separator) {
      endCell();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      endRow();
    } else {
      cell.write(c);
    }
  }
  endRow();
  return rows;
}

/// Spalten nach ihrer Bedeutung, mit den Namen aus Asana, Outlook und anderen
/// Apps, englisch und deutsch.
const _columns = {
  'title': [
    'title', 'name', 'task', 'task name', 'subject', 'summary', 'content', //
    'item', 'titel', 'betreff', 'aufgabe', 'eintrag', 'aufgabenname',
  ],
  'list': [
    'list', 'list name', 'projects', 'project', 'liste', 'projekt', //
    'projekte',
  ],
  'section': ['section/column', 'section', 'abschnitt', 'abschnitt/spalte'],
  'done': [
    'done', 'completed', 'complete', 'is completed', 'status', 'checked', //
    'erledigt', 'abgeschlossen',
  ],
  'doneAt': [
    'completed at', 'completed on', 'date completed', 'completed date', //
    'completion date', 'erledigt am', 'abgeschlossen am',
  ],
  'due': [
    'due date', 'due', 'deadline', 'fällig', 'fällig am', 'termin', //
    'fälligkeitsdatum', 'fälligkeit',
  ],
  'note': [
    'notes', 'note', 'description', 'details', 'notizen', 'notiz', //
    'beschreibung',
  ],
  'tags': ['tags', 'tag', 'labels', 'categories', 'kategorien', 'kategorie'],
  'important': ['important', 'wichtig', 'priority', 'priorität'],
  'links': ['link', 'links', 'url'],
  'parent': ['parent task', 'übergeordnete aufgabe'],
};

const _yes = {
  'yes', 'true', '1', 'x', 'ja', 'wahr', 'done', 'completed', 'complete', //
  'closed', 'erledigt', 'abgeschlossen', '100%',
};

/// Liest den CSV-Export einer Aufgaben-App; `null`, wenn es keiner ist.
///
/// [certain], wenn die Datei `.csv` heißt: Dann genügt eine bekannte Spalte.
ImportSource? readCsv(String text, String name, {bool certain = false}) {
  // Vor der Kopfzeile stehen bei TickTick noch einige andere.
  for (final separator in [',', ';', '\t']) {
    if (!text.contains(separator) && !(certain && separator == ',')) continue;
    // Erst nur den Anfang ansehen, damit nicht jeder Text zerlegt wird.
    final start = text.length > 5000 ? text.substring(0, 5000) : text;
    final head = parseCsv(start, separator);
    for (var at = 0; at < head.length && at < 15; at++) {
      final header = [for (final c in head[at]) c.trim().toLowerCase()];
      ImportSource source(ImportSource Function(List<Map<String, String>>) f) =>
          f([
            for (final row in parseCsv(text, separator).skip(at + 1))
              {
                for (final (i, h) in header.indexed)
                  h: i < row.length ? row[i] : '',
              },
          ]);

      if (header.contains('list name') && header.contains('title')) {
        return source(_readTickTick);
      }
      if (header.contains('type') &&
          header.contains('content') &&
          header.contains('indent')) {
        return source((rows) => _readTodoist(rows, name));
      }
      final known = header.where((h) => _columns.values.any((n) => n.contains(h)));
      if (at == 0 &&
          known.length >= (certain ? 1 : 2) &&
          header.any(_columns['title']!.contains)) {
        return source((rows) => _readTable(header, rows, name));
      }
    }
  }
  return null;
}

final _check = RegExp(r'^\s*([▫▪])\s*(.*)$');

ImportSource _readTickTick(List<Map<String, String>> rows) {
  final lists = <(String, String), TransferList>{};
  final byId = <String, TransferItem>{};
  final children = <(String, TransferItem, TransferList)>[];
  for (final r in rows) {
    String of(String column) => r[column]?.trim() ?? '';
    final status = of('status');
    final item = TransferItem(of('title'),
        done: status.isNotEmpty && status != '0',
        doneAt: looseInstant(of('completed time')),
        tags: of('tags').split(',').toList(),
        note: of('content')
            .replaceAll('\r\n', '\n')
            .replaceAll('\r', '\n')
            .split('\n')
            .where((l) => !_check.hasMatch(l))
            .join('\n'));
    // Checklisten stehen dort im Inhalt.
    for (final line in of('content').split(RegExp('[\r\n]+'))) {
      if (_check.firstMatch(line) case final m?) {
        item.steps.add(TransferItem(m[2]!, done: m[1] == '▪'));
      }
    }
    final due = looseDate(
        of('due date').isEmpty ? of('start date') : of('due date'));
    if (due != null) {
      final allDay = of('is all day').toLowerCase() == 'true';
      final (at, hasTime) = due;
      item.setDue((
        allDay ? DateTime.utc(at.year, at.month, at.day) : at,
        hasTime && !allDay
      ));
    }
    item.setRule(of('repeat'));
    if (of('priority') == '5') item.tags.add(importantTag);
    final folder = of('folder name');
    final name = of('list name');
    final list = lists[(folder, name)] ??= TransferList(name,
        category: folder.isEmpty ? null : folder);
    if (of('taskid') case final id when id.isNotEmpty) byId[id] = item;
    final parent = of('parentid');
    parent.isEmpty
        ? list.items.add(item)
        : children.add((parent, item, list));
  }
  for (final (parent, item, list) in children) {
    final to = byId[parent];
    to == null || _under(item, to) ? list.items.add(item) : to.steps.add(item);
  }
  return ImportSource('TickTick', lists.values.toList());
}

/// Steht [to] schon unter [item]? Dann liefe das Zusammenfassen im Kreis.
bool _under(TransferItem item, TransferItem to) =>
    item == to || item.steps.any((s) => _under(s, to));

ImportSource _readTodoist(List<Map<String, String>> rows, String name) {
  // „Einkaufen [2203306141].csv“ in einer Sicherung.
  final list = TransferList(name.replaceFirst(RegExp(r'\s*\[\w+\]$'), ''));
  String? section;
  final open = <(int, TransferItem)>[];
  for (final r in rows) {
    String of(String column) => r[column]?.trim() ?? '';
    switch (of('type').toLowerCase()) {
      case 'section':
        section = of('content');
        open.clear();
      case 'note':
        if (open.isNotEmpty) open.last.$2.addNote(of('content'));
      case 'task':
        final item = TransferItem('', note: of('description'));
        item.text = cleanMarkdown(of('content'), item.links)
            // Mit Stern beginnt, was in Todoist kein Kästchen hat.
            .replaceFirst(RegExp(r'^\*\s+'), '');
        final date = of('date');
        item.setDue(looseDate(date));
        if (item.due == null && date.isNotEmpty) item.addNote('Termin: $date');
        final indent = int.tryParse(of('indent')) ?? 1;
        while (open.isNotEmpty && open.last.$1 >= indent) {
          open.removeLast();
        }
        if (open.isEmpty && section != null) item.tags.add(section);
        if (of('priority') == '1') item.tags.add(importantTag);
        (open.isEmpty ? list.items : open.last.$2.steps).add(item);
        open.add((indent, item));
    }
  }
  return ImportSource('Todoist', [list]);
}

ImportSource _readTable(
    List<String> header, List<Map<String, String>> rows, String name) {
  final column = {
    for (final MapEntry(:key, :value) in _columns.entries)
      key: value.where(header.contains).firstOrNull,
  };
  // Sonst wäre 13/02 der 13. Februar und 05/02 daneben der 2. Mai.
  final dayFirst = rows.any((r) => ['due', 'doneAt'].any((c) =>
      (int.tryParse((r[column[c]] ?? '').trim().split('/').first) ?? 0) > 12));
  final lists = <String, TransferList>{};
  final byTitle = <String, TransferItem>{};
  for (final r in rows) {
    String of(String meaning) => r[column[meaning]]?.trim() ?? '';
    final doneAt = looseInstant(of('doneAt'), dayFirst: dayFirst);
    final item = TransferItem(of('title'),
        done: of('doneAt').isNotEmpty || _yes.contains(of('done').toLowerCase()),
        doneAt: doneAt,
        note: of('note'),
        links: RegExp(r'https?://\S+')
            .allMatches(of('links'))
            .map((m) => m[0]!)
            .toList(),
        tags: [of('section'), ...of('tags').split(RegExp('[,;]'))]);
    if (doneAt == null && of('doneAt').isNotEmpty) {
      item.addNote('Erledigt: ${of('doneAt')}');
    }
    final due = of('due');
    item.setDue(looseDate(due, dayFirst: dayFirst));
    if (item.due == null && due.isNotEmpty) item.addNote('Termin: $due');
    if (const {'yes', 'true', 'ja', 'wahr', 'high', 'hoch', 'urgent'}
        .contains(of('important').toLowerCase())) {
      item.tags.add(importantTag);
    }
    final parent = byTitle[of('parent')];
    if (parent != null && of('parent').isNotEmpty) {
      parent.steps.add(item..tags.remove(of('section')));
    } else {
      final list = of('list').isEmpty ? name : of('list');
      (lists[list] ??= TransferList(list)).items.add(item);
    }
    byTitle[item.text] = item;
  }
  return ImportSource(
      header.contains('task id') && header.contains('section/column')
          ? 'Asana'
          : 'CSV-Tabelle',
      lists.values.toList());
}
