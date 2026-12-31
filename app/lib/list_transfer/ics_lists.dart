import 'dates.dart';
import 'transfer.dart';

/// Aufgaben (VTODO) aus einer iCalendar-Datei, etwa von Apple Erinnerungen,
/// Nextcloud, Tasks.org oder Thunderbird.
ImportSource readIcs(String text, String name) {
  final lines = text
      // Lange Zeilen gehen eingerückt in der nächsten weiter.
      .replaceAll(RegExp(r'\r?\n[ \t]'), '')
      .split(RegExp(r'\r?\n'));
  final list = TransferList(name);
  final byId = <String, TransferItem>{};
  final children = <(String, TransferItem)>[];
  // Ein VALARM in einer Aufgabe hat eigene Angaben mit gleichen Namen.
  final blocks = <String>[];
  var fields = <String, (String, String)>{};
  var events = 0;
  for (final line in lines) {
    final m = RegExp(r'^([\w-]+)((?:;(?:"[^"]*"|[^:"])*)?):(.*)$')
        .firstMatch(line);
    if (m == null) continue;
    final key = m[1]!.toUpperCase();
    final value = m[3]!;
    if (key == 'BEGIN') {
      blocks.add(value.toUpperCase());
      if (blocks.last == 'VTODO') fields = {};
      if (blocks.last == 'VEVENT') events++;
    } else if (key == 'END') {
      if (blocks.isEmpty) continue;
      if (blocks.removeLast() != 'VTODO') continue;
      final (item, id, parent) = _item(fields);
      if (id.isNotEmpty) byId[id] = item;
      parent.isEmpty ? list.items.add(item) : children.add((parent, item));
    } else if (blocks.lastOrNull == 'VTODO') {
      // Mehrere CATEGORIES sind erlaubt.
      final old = key == 'CATEGORIES' ? fields[key]?.$2 : null;
      fields[key] = (m[2]!, old == null ? value : '$old,$value');
    } else if (key == 'X-WR-CALNAME' && blocks.lastOrNull == 'VCALENDAR') {
      list.name = _text(value);
    }
  }
  for (final (parent, item) in children) {
    final to = byId[parent];
    to == null || _under(item, to) ? list.items.add(item) : to.steps.add(item);
  }
  if (list.items.isEmpty && events > 0) {
    throw const ImportException('Diese Kalenderdatei enthält nur Termine, '
        'keine Aufgaben.');
  }
  return ImportSource('iCalendar', [list]);
}

bool _under(TransferItem item, TransferItem to) =>
    item == to || item.steps.any((s) => _under(s, to));

(TransferItem, String id, String parent) _item(
    Map<String, (String, String)> fields) {
  String of(String key) => _text(fields[key]?.$2 ?? '');
  final status = of('STATUS').toUpperCase();
  final item = TransferItem(of('SUMMARY'),
      done: status == 'COMPLETED' ||
          status == 'CANCELLED' ||
          fields.containsKey('COMPLETED'),
      doneAt: looseInstant(of('COMPLETED')),
      note: of('DESCRIPTION'),
      links: [if (of('URL').startsWith('http')) of('URL')],
      tags: [
        // Getrennt durch Kommas, außer hinter einem Schrägstrich.
        for (final m in RegExp(r'(?:[^\\,]|\\.)+')
            .allMatches(fields['CATEGORIES']?.$2 ?? ''))
          _text(m[0]!),
      ]);
  item.setDue(looseDate(of(fields.containsKey('DUE') ? 'DUE' : 'DTSTART')));
  final priority = int.tryParse(of('PRIORITY')) ?? 0;
  if (priority >= 1 && priority <= 4) item.tags.add(importantTag);
  final rule = fields['RRULE']?.$2;
  if (rule != null && item.due != null && !item.done) {
    item.repeat = repeatFromRule(rule, item.due!);
    if (item.repeat == null) item.addNote('Wiederholung: $rule');
  }
  final (params, parent) = fields['RELATED-TO'] ?? ('', '');
  final type = RegExp('RELTYPE=([^;]+)').firstMatch(params.toUpperCase())?[1];
  return (item, of('UID'), type == null || type == 'PARENT' ? parent : '');
}

String _text(String s) => s
    .replaceAllMapped(RegExp(r'\\([nN,;\\])'),
        (m) => m[1]!.toLowerCase() == 'n' ? '\n' : m[1]!)
    .trim();
