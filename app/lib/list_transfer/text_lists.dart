import '../recipe_import/recipe_page.dart';
import 'dates.dart';
import 'transfer.dart';

/// Namen der Formate, an denen ZIP-Dateien Beifang erkennen.
const markdown = 'Markdown';
const plainText = 'Text';

final _rule = RegExp(r'^\s*(?:([-*_=])\s*)(?:\1\s*){2,}$');
final _heading = RegExp(r'^\s{0,3}(#{1,6})\s+(.*?)\s*#*$');
final _bullet = RegExp(r'^(?:[-*+•◦‣▪▫·–●○]|\d{1,3}[.)])\s+(.*)$');

/// „2. Januar“ ist kein Punkt einer Aufzählung.
final _date = RegExp(
    r'^\d{1,2}\.\s+(?:jan(?:uar)?|feb(?:ruar)?|märz|apr(?:il)?|mai|juni?|juli?|'
    r'aug(?:ust)?|sept?(?:ember)?|okt(?:ober)?|nov(?:ember)?|dez(?:ember)?)'
    r'(?=[\s.,:]|$)',
    caseSensitive: false);

final _bracket = RegExp(r'^\[([ xX\-]?)\](?=\s|$)\s*(.*)$');

/// Kästchen als Zeichen: ❏ schreibt Microsoft To Do.
final _openBox = RegExp('^[❏❐❑❒☐□▢◻◯⬜]\uFE0F?\\s*(.*)\$');
final _doneBox = RegExp('^[☑✓✔✅☒■▣◼]\uFE0F?\\s*(.*)\$');

/// Wichtiges bei Microsoft To Do.
final _star = RegExp('\\s*[✭★⭐]\uFE0F?\\s*\$');

class _Line {
  _Line(this.indent, this.text, this.done,
      {required this.symbol, this.box = false, this.number});
  final int indent;
  final String text;
  final bool done;

  /// Kästchen als einzelnes Zeichen, nicht aus Markdown.
  final bool symbol;
  final bool box;

  /// Bei „2. Milch“ die 2.
  final int? number;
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
    return _Line(indent, m[2]!, m[1]!.toLowerCase() == 'x',
        symbol: false, box: true);
  }
  if (_openBox.firstMatch(text) case final m?) {
    return _Line(indent, m[1]!, false, symbol: true, box: true);
  }
  if (_doneBox.firstMatch(text) case final m?) {
    return _Line(indent, m[1]!, true, symbol: true, box: true);
  }
  if (bullet == null || _date.hasMatch(body)) return null;
  return _Line(indent, text, false,
      symbol: false,
      number: int.tryParse(body.split(RegExp('[.)]')).first));
}

/// Listen aus reinem Text oder Markdown, auch der Text, den Microsoft To Do
/// verschickt.
///
/// Überschriften der obersten Ebene sind Listen, die darunter Tags. Ohne
/// Überschriften ist eine Liste, was unter einer Zeile ohne Punkt steht. Hat
/// gar nichts einen Punkt, ist jede Zeile ein Eintrag.
///
/// Vereinzelte Striche oder Zahlen machen aus einfachem Text keine Aufzählung.
ImportSource readText(String text) {
  final lines = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n')
      .map((l) => l.trimRight())
      .toList();
  if (lines.length > 1 &&
      lines.first == '---' &&
      RegExp(r'^[\w-]+:(\s|$)').hasMatch(lines[1])) {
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
  // Eine Zahl allein gehört zum Text, erst mehrere zählen auf.
  final numbers = [for (final l in parsed) ?l?.number];
  if (numbers.length == 1 && parsed.nonNulls.length == 1 && levels.isEmpty) {
    parsed[parsed.indexWhere((l) => l?.number != null)] = null;
  }
  final symbols = parsed.any((l) => l?.symbol ?? false);
  // Zeilen, die weder Punkt sind noch zu einem gehören.
  final loose = [
    for (final (at, l) in parsed.indexed)
      if (l == null &&
          !lines[at].startsWith(RegExp(r'\s')) &&
          (at + 1 >= lines.length || parsed[at + 1] == null))
        at,
  ].length;
  final points = parsed.nonNulls.length;
  final bullets = points > 0 &&
      (levels.isNotEmpty ||
          parsed.any((l) => l?.box ?? false) ||
          points >= loose);
  // Nur dort sind Sternchen Auszeichnung, sonst stehen sie für sich: „4*40“.
  final marked = levels.isNotEmpty || bullets && !symbols;
  String clean(String text, List<String> links) =>
      marked ? _clean(text, links) : text.trim();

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
    item.text = clean(item.text, item.links);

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
              ? markdown
              : plainText,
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
  // Adressen dürfen selbst Klammern enthalten: …/wiki/Tee_(Getränk).
  final linked = RegExp(
      r'!?\[([^\]]*)\]\(((?:[^\s()]|\([^\s()]*\))+)(?:\s+"[^"]*")?\)');
  text = text.replaceAllMapped(linked, (m) {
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
        // Nur um ganze Wörter: Maße wie 20*30*2 bleiben.
        RegExp('(^|[^\\p{L}\\p{N}])$mark(\\S(?:.*?\\S)?)$mark(?![\\p{L}\\p{N}])',
            unicode: true),
        (m) => '${m[1]}${m[2]}');
  }
  return text
      .replaceAllMapped(RegExp(r'\\([\\`*_{}\[\]()#+\-.!~])'), (m) => m[1]!)
      .trim();
}
