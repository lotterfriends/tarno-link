import '../recipe_import/recipe_page.dart';
import 'dates.dart';
import 'transfer.dart';

final _rule = RegExp(r'^\s*(?:([-*_=])\s*)(?:\1\s*){2,}$');
final _heading = RegExp(r'^\s{0,3}(#{1,6})\s+(.*?)\s*#*$');
final _bullet = RegExp(r'^(?:[-*+•◦‣▪▫·–●○]|\d{1,3}[.)])\s+(.*)$');
final _bracket = RegExp(r'^\[([ xX\-]?)\](?=\s|$)\s*(.*)$');

/// Kästchen als Zeichen: ❏ schreibt Microsoft To Do.
final _openBox = RegExp('^[❏❐❑❒☐□▢◻◯⬜]\uFE0F?\\s*(.*)\$');
final _doneBox = RegExp('^[☑✓✔✅☒■▣◼]\uFE0F?\\s*(.*)\$');

/// Wichtiges bei Microsoft To Do.
final _star = RegExp('\\s*[✭★⭐]\uFE0F?\\s*\$');

class _Line {
  _Line(this.indent, this.text, this.done, {required this.symbol});
  final int indent;
  final String text;
  final bool done;

  /// Kästchen als einzelnes Zeichen, nicht aus Markdown.
  final bool symbol;
}

_Line? _itemOf(String line) {
  final body = line.trimLeft();
  var indent = 0;
  for (final c in line.substring(0, line.length - body.length).split('')) {
    indent += c == '\t' ? 4 : 1;
  }
  final bullet = _bullet.firstMatch(body);
  final text = bullet?[1] ?? body;
  if (_bracket.firstMatch(text) case final m?) {
    return _Line(indent, m[2]!, m[1]!.toLowerCase() == 'x', symbol: false);
  }
  if (_openBox.firstMatch(text) case final m?) {
    return _Line(indent, m[1]!, false, symbol: true);
  }
  if (_doneBox.firstMatch(text) case final m?) {
    return _Line(indent, m[1]!, true, symbol: true);
  }
  return bullet == null ? null : _Line(indent, text, false, symbol: false);
}

/// Listen aus reinem Text oder Markdown, auch der Text, den Microsoft To Do
/// verschickt.
///
/// Überschriften der obersten Ebene sind Listen, die darunter Tags. Ohne
/// Überschriften ist eine Liste, was unter einer Zeile ohne Punkt steht. Hat
/// gar nichts einen Punkt, ist jede Zeile ein Eintrag.
ImportSource readText(String text) {
  final lines = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n')
      .map((l) => l.trimRight())
      .toList();
  if (lines.firstOrNull == '---') {
    // Angaben am Anfang einer Markdown-Datei.
    final end = lines.indexOf('---', 1);
    if (end > 0) lines.removeRange(0, end + 1);
  }
  lines.removeWhere((l) => l.isEmpty || _rule.hasMatch(l));

  final levels = [
    for (final l in lines)
      if (_heading.firstMatch(l) case final m?) m[1]!.length,
  ]..sort();
  final parsed = [for (final l in lines) _itemOf(l)];
  final bullets = parsed.any((l) => l != null);
  final symbols = parsed.any((l) => l?.symbol ?? false);

  final lists = <TransferList>[];
  var skipped = 0;
  String? tag;
  TransferList list() {
    if (lists.isEmpty) lists.add(TransferList(''));
    return lists.last;
  }

  // Einträge, unter denen noch etwas eingerückt stehen kann.
  final open = <(int, TransferItem)>[];
  for (final (at, line) in lines.indexed) {
    if (_heading.firstMatch(line) case final m?) {
      open.clear();
      final name = _clean(m[2]!, []);
      if (m[1]!.length == levels.first) {
        lists.add(TransferList(name));
        tag = null;
      } else {
        list();
        tag = name;
      }
      continue;
    }
    final l = parsed[at];
    if (l == null && bullets) {
      final indented = line.startsWith(RegExp(r'\s'));
      if (indented && open.isNotEmpty) {
        open.last.$2.addNote(line.trim());
      } else if (levels.isEmpty &&
          at + 1 < lines.length &&
          parsed[at + 1] != null) {
        open.clear();
        lists.add(TransferList(_title(line)));
      } else {
        skipped++;
      }
      continue;
    }
    if (l == null && at == 0 && line.endsWith(':') && lines.length > 1) {
      lists.add(TransferList(_title(line)));
      continue;
    }
    final item = TransferItem('', done: l?.done ?? false);
    var content = l?.text ?? line.trim();
    if (l?.symbol ?? false) {
      final plain = content.replaceFirst(_star, '');
      if (plain != content) item.tags.add(importantTag);
      content = plain;
    }
    _readDates(content, item);
    item.text = _clean(item.text, item.links);

    final indent = l?.indent ?? 0;
    while (open.isNotEmpty && indent < open.last.$1 + 2) {
      open.removeLast();
    }
    if (open.isEmpty) {
      if (tag != null) item.tags.insert(0, tag);
      list().items.add(item);
    } else {
      open.last.$2.steps.add(item);
    }
    open.add((indent, item));
  }
  return ImportSource(
      symbols && levels.isEmpty
          ? 'Microsoft To Do'
          : bullets || levels.isNotEmpty
              ? 'Markdown'
              : 'Text',
      lists,
      skipped: skipped);
}

String _title(String line) =>
    _clean(line.trim(), []).replaceFirst(RegExp(r'\s*:$'), '');

/// Termin und Tag des Abhakens, wie Obsidian sie in Aufgaben schreibt.
void _readDates(String text, TransferItem item) {
  item.text = text.replaceAllMapped(
      RegExp('\\s*(📅|✅)\uFE0F?\\s*(\\d{4}-\\d\\d-\\d\\d)', unicode: true),
      (m) {
    if (m[1] == '📅') {
      item.setDue(looseDate(m[2]));
    } else {
      item.doneAt = looseInstant(m[2]);
    }
    return '';
  });
}

/// [text] ohne Auszeichnung; Ziele von Links kommen in [links].
String cleanMarkdown(String text, List<String> links) => _clean(text, links);

String _clean(String text, List<String> links) {
  text = text.replaceAllMapped(
      RegExp(r'!?\[([^\]]*)\]\((\S+?)(?:\s+"[^"]*")?\)'), (m) {
    final link = m[2]!;
    if (!link.startsWith(RegExp('https?://', caseSensitive: false)) ||
        webUrl(link) == null) {
      return m[1]!.isEmpty ? link : m[1]!;
    }
    links.add(link);
    return m[1]!.isEmpty ? link : m[1]!;
  });
  for (final mark in [r'\*\*', '__', '~~', '`', r'\*']) {
    text = text.replaceAllMapped(
        RegExp('$mark(\\S(?:.*?\\S)?)$mark'), (m) => m[1]!);
  }
  return text
      .replaceAllMapped(RegExp(r'\\([\\`*_{}\[\]()#+\-.!~])'), (m) => m[1]!)
      .trim();
}
