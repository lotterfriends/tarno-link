import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

/// Formatierung von Notizen. Sie steht als Zeichen im Text, wie in Markdown:
/// `**fett**`, `*kursiv*`, `~~durchgestrichen~~`, `# Überschrift`,
/// `- Aufzählung`, `1. Nummerierung`. Jede Zeile steht für sich.
enum NoteStyle {
  bold('**'),
  italic('*'),
  strike('~~');

  const NoteStyle(this.marker);

  final String marker;
}

enum NoteLineType { text, heading, bullet, number }

/// Stück einer Zeile mit einheitlichem Aussehen.
class NoteSpan {
  const NoteSpan(this.text,
      {this.styles = const {}, this.link, this.marker = false});

  final String text;
  final Set<NoteStyle> styles;

  /// Vollständige Adresse.
  final String? link;

  /// Formatzeichen, das nur beim Bearbeiten zu sehen ist.
  final bool marker;
}

typedef _Pair = ({NoteStyle style, int start, int end});
typedef _Link = ({int start, int end, String url});

class NoteLine {
  NoteLine._(this.type, this.prefix, this.level, this.mark, this.content);

  factory NoteLine.parse(String line) {
    if (_heading.firstMatch(line) case final m?) {
      return NoteLine._(NoteLineType.heading, m[1]!, m[2]!.length, '', m[3]!);
    }
    if (_bullet.firstMatch(line) case final m?) {
      return NoteLine._(
          NoteLineType.bullet, m[1]!, _level(m[2]!), '•', m[3]!);
    }
    if (_number.firstMatch(line) case final m?) {
      return NoteLine._(
          NoteLineType.number, m[1]!, _level(m[2]!), m[3]!, m[4]!);
    }
    return NoteLine._(NoteLineType.text, '', 0, '', line);
  }

  static final _heading = RegExp(r'^((#{1,3}) +)(.*)$');
  static final _bullet = RegExp(r'^(([ \t]*)[-*•] +)(.*)$');
  static final _number = RegExp(r'^(([ \t]*)(\d{1,3}[.)]) +)(.*)$');

  static int _level(String indent) =>
      (indent.replaceAll('\t', '  ').length ~/ 2).clamp(0, 4);

  final NoteLineType type;

  /// Zeichen vor [content], etwa `- `.
  final String prefix;

  /// Überschrift: 1 bis 3, Listen: Einrückung ab 0.
  final int level;

  /// Was in Listen vor dem Text steht: `•` oder die Nummer.
  final String mark;
  final String content;

  bool get isList =>
      type == NoteLineType.bullet || type == NoteLineType.number;

  late final List<_Link> _links = _findLinks(content);
  late final List<_Pair> _pairs = _findPairs(content, _links);

  /// [content] samt Formatzeichen.
  late final List<NoteSpan> source = _spans();

  /// [content], wie es zu lesen ist.
  List<NoteSpan> get spans => [
        for (final s in source)
          if (!s.marker) s,
      ];

  String get plain => [
        if (isList) '$mark ',
        for (final s in spans) s.text,
      ].join();

  List<NoteSpan> _spans() {
    if (content.isEmpty) return const [];
    final cuts = <int>{
      0,
      content.length,
      for (final l in _links) ...[l.start, l.end],
      for (final p in _pairs) ...[
        p.start,
        p.start + p.style.marker.length,
        p.end - p.style.marker.length,
        p.end,
      ],
    }.toList()
      ..sort();
    return [
      for (var i = 0; i + 1 < cuts.length; i++)
        NoteSpan(
          content.substring(cuts[i], cuts[i + 1]),
          styles: {
            for (final p in _pairs)
              if (p.start <= cuts[i] && cuts[i + 1] <= p.end) p.style,
          },
          link: _links
              .where((l) => l.start <= cuts[i] && cuts[i] < l.end)
              .firstOrNull
              ?.url,
          marker: _pairs.any((p) =>
              cuts[i] >= p.start && cuts[i] < p.start + p.style.marker.length ||
              cuts[i] >= p.end - p.style.marker.length && cuts[i] < p.end),
        ),
    ];
  }
}

List<NoteLine> parseNote(String text) =>
    [for (final l in text.replaceAll('\r\n', '\n').split('\n')) NoteLine.parse(l)];

/// Text ohne Formatzeichen, für Vorschau und Suche.
String plainNote(String text) => parseNote(text).map((l) => l.plain).join('\n');

final _word = RegExp(r'[\p{L}\p{N}]', unicode: true);

bool _isWord(String s, int i) => i >= 0 && i < s.length && _word.hasMatch(s[i]);

bool _isSpace(String s, int i) =>
    i < 0 || i >= s.length || s[i].trim().isEmpty;

final _url = RegExp(r'(?<![\p{L}\p{N}])(?:https?://|www\.)[^\s<>"„“”»«]+',
    caseSensitive: false, unicode: true);

List<_Link> _findLinks(String s) {
  final found = <_Link>[];
  for (final m in _url.allMatches(s)) {
    var url = m[0]!;
    // Satzzeichen und Formatzeichen am Ende gehören nicht dazu, eine Klammer
    // nur, wenn sie in der Adresse aufgeht.
    while (url.isNotEmpty) {
      final last = url[url.length - 1];
      final unopened =
          last == ')' && ')'.allMatches(url).length > '('.allMatches(url).length;
      if (!unopened && !".,;:!?'*~]}…’".contains(last)) break;
      url = url.substring(0, url.length - 1);
    }
    final full = url.toLowerCase().startsWith('www.') ? 'https://$url' : url;
    final host = Uri.tryParse(full)?.host ?? '';
    if (host.isEmpty || host.toLowerCase() == 'www') continue;
    found.add((start: m.start, end: m.start + url.length, url: full));
  }
  return found;
}

/// Zusammengehörige Formatzeichen. Sie zählen nur am Rand von Wörtern, damit
/// `2*3*4` oder ein Passwort wie `a*b*c` bleibt, wie es ist.
List<_Pair> _findPairs(String s, List<_Link> links) {
  bool inLink(int i) => links.any((l) => l.start <= i && i < l.end);

  /// Länge der Folge gleicher Zeichen ab [i].
  int run(int i, int end) {
    var j = i;
    while (j < end && s[j] == s[i]) {
      j++;
    }
    return j - i;
  }

  /// Ende des Paars, das bei [start] beginnt.
  int? close(NoteStyle style, int start, int end) {
    final size = style.marker.length;
    final open = start + size;
    if (_isWord(s, start - 1) || open >= end || _isSpace(s, open)) return null;
    for (var i = open; i < end;) {
      if (s[i] != style.marker[0] || inLink(i)) {
        i++;
        continue;
      }
      final n = run(i, end);
      // Bei drei Sternen schließen die letzten das äußere Paar.
      final fits = n == size || style != NoteStyle.strike && n == 3;
      if (fits && i > open && !_isSpace(s, i - 1) && !_isWord(s, i + n)) {
        return i + n;
      }
      i += n;
    }
    return null;
  }

  final pairs = <_Pair>[];
  void scan(int from, int end) {
    for (var i = from; i < end;) {
      if (s[i] != '*' && s[i] != '~' || inLink(i)) {
        i++;
        continue;
      }
      final n = run(i, end);
      _Pair? best;
      for (final style in NoteStyle.values) {
        if (style.marker[0] != s[i]) continue;
        if (n != style.marker.length && !(style != NoteStyle.strike && n == 3)) {
          continue;
        }
        final e = close(style, i, end);
        if (e != null && (best == null || e > best.end)) {
          best = (style: style, start: i, end: e);
        }
      }
      if (best == null) {
        i += n;
        continue;
      }
      pairs.add(best);
      final size = best.style.marker.length;
      scan(i + size, best.end - size);
      i = best.end;
    }
  }

  scan(0, s.length);
  return pairs;
}

/// Anfang und Ende der Zeilen, die [selection] berührt.
(int, int) _lines(String text, TextSelection selection) {
  final start =
      selection.start == 0 ? 0 : text.lastIndexOf('\n', selection.start - 1) + 1;
  // Endet die Auswahl am Anfang einer Zeile, gehört diese nicht dazu.
  final last = !selection.isCollapsed && text[selection.end - 1] == '\n'
      ? selection.end - 1
      : selection.end;
  final end = text.indexOf('\n', last);
  return (start, end < 0 ? text.length : end);
}

TextEditingValue _normal(TextEditingValue v) => TextEditingValue(
    text: v.text,
    selection: v.selection.isValid
        ? TextSelection(
            baseOffset: v.selection.start, extentOffset: v.selection.end)
        : TextSelection.collapsed(offset: v.text.length));

/// Formatiert die Auswahl oder das Wort am Cursor, oder nimmt die Formatierung
/// zurück. Ohne Wort entsteht ein leeres Paar, in dem es weitergeht.
TextEditingValue toggleStyle(TextEditingValue value, NoteStyle style) {
  value = _normal(value);
  final text = value.text;
  final selection = value.selection;
  final marker = style.marker;
  final size = marker.length;

  if (selection.isCollapsed) {
    var at = selection.start;
    final (lineStart, lineEnd) = _lines(text, selection);
    final line = NoteLine.parse(text.substring(lineStart, lineEnd));
    final base = lineStart + line.prefix.length;
    // Mitten in einem Formatzeichen: so tun, als stünde der Cursor im Text.
    for (final p in line._pairs) {
      final n = p.style.marker.length;
      final (start, end) = (base + p.start, base + p.end);
      if (at > start && at < start + n) at = start + n;
      if (at > end - n && at < end) at = end - n;
    }
    // Ein eben eingefügtes, noch leeres Paar wieder entfernen.
    if (at - size >= base &&
        at + size <= lineEnd &&
        text.substring(at - size, at + size) == marker + marker &&
        (at - size == base || text[at - size - 1] != marker[0]) &&
        (at + size == lineEnd || text[at + size] != marker[0])) {
      return TextEditingValue(
          text: text.replaceRange(at - size, at + size, ''),
          selection: TextSelection.collapsed(offset: at - size));
    }
    // Am Ende des formatierten Texts: normal weiterschreiben.
    for (final p in line._pairs) {
      if (p.style == style && base + p.end - size == at) {
        return value.copyWith(
            selection: TextSelection.collapsed(offset: base + p.end));
      }
    }
    if (at < base || !_isWord(text, at - 1) && !_isWord(text, at)) {
      final to = at < base ? base : at;
      return TextEditingValue(
          text: text.replaceRange(to, to, marker + marker),
          selection: TextSelection.collapsed(offset: to + size));
    }
    value = value.copyWith(selection: TextSelection.collapsed(offset: at));
  }

  return _toggleRange(value, style);
}

TextEditingValue _toggleRange(TextEditingValue value, NoteStyle style) {
  final TextEditingValue(:text, :selection) = value;
  final marker = style.marker;
  final size = marker.length;
  final (from, to) = _lines(text, selection);
  final lines = <({NoteLine line, int start, int a, int b})>[];
  var offset = from;
  for (final raw in text.substring(from, to).split('\n')) {
    final line = NoteLine.parse(raw);
    final s = line.content;
    final base = offset + line.prefix.length;
    var a = (selection.start - base).clamp(0, s.length);
    var b = (selection.end - base).clamp(0, s.length);
    offset += raw.length + 1;
    if (!selection.isCollapsed) {
      while (a < b && _isSpace(s, a)) {
        a++;
      }
      while (b > a && _isSpace(s, b - 1)) {
        b--;
      }
    }
    if (a < b || selection.isCollapsed) {
      // Ganze Wörter, Links und Paare; teilweise lassen sie sich nicht
      // auszeichnen.
      for (var again = true; again;) {
        again = false;
        while (_isWord(s, a - 1)) {
          a--;
        }
        while (_isWord(s, b)) {
          b++;
        }
        for (final (start, end, size) in [
          for (final l in line._links) (l.start, l.end, 0),
          for (final p in line._pairs) (p.start, p.end, p.style.marker.length),
        ]) {
          final inside = start + size <= a && b <= end - size;
          final apart = b <= start || end <= a;
          final around = a <= start && end <= b;
          if (size == 0 ? !apart && !around : !inside && !apart && !around) {
            a = a < start ? a : start;
            b = b > end ? b : end;
            again = true;
          }
        }
      }
    }
    lines.add((line: line, start: base, a: a, b: b));
  }

  bool covers(_Pair p, int a, int b) =>
      p.style == style && p.start <= a && b <= p.end;
  final active = [for (final l in lines) if (l.a < l.b) l];
  if (active.isEmpty) return value;
  final off =
      active.every((l) => l.line._pairs.any((p) => covers(p, l.a, l.b)));

  // Von hinten nach vorn, damit die Stellen davor gültig bleiben.
  final edits = <(int, int, String)>[];
  for (final l in active) {
    final covering = l.line._pairs.where((p) => covers(p, l.a, l.b));
    if (!off && covering.isNotEmpty) continue;
    for (final p in l.line._pairs) {
      final remove = off
          ? covering.contains(p)
          : p.style == style && l.a <= p.start && p.end <= l.b;
      if (!remove) continue;
      edits
        ..add((l.start + p.start, l.start + p.start + size, ''))
        ..add((l.start + p.end - size, l.start + p.end, ''));
    }
    if (!off) {
      edits
        ..add((l.start + l.a, l.start + l.a, marker))
        ..add((l.start + l.b, l.start + l.b, marker));
    }
  }
  final result = _apply(value, edits);
  // Geht es an dieser Stelle nicht, etwa neben einem einzelnen `*`, stünden
  // die Formatzeichen sonst sichtbar im Text.
  return plainNote(result.text) == plainNote(text) ? result : value;
}

/// Führt [edits] (Anfang, Ende, Ersatz) aus und lässt die Auswahl auf
/// demselben Text stehen.
TextEditingValue _apply(
    TextEditingValue value, List<(int, int, String)> edits) {
  final order = [for (final (i, e) in edits.indexed) (i, e)]..sort((x, y) {
      final byStart = x.$2.$1.compareTo(y.$2.$1);
      if (byStart != 0) return byStart;
      // An derselben Stelle erst einfügen, dann entfernen.
      final byEnd = x.$2.$2.compareTo(y.$2.$2);
      return byEnd != 0 ? byEnd : x.$1.compareTo(y.$1);
    });
  final out = StringBuffer();
  final collapsed = value.selection.isCollapsed;
  var start = value.selection.start;
  var end = value.selection.end;
  var done = 0;
  for (final (_, (from, to, insert)) in order) {
    out
      ..write(value.text.substring(done, from))
      ..write(insert);
    done = to;
    int moved(int at, int now, {required bool after}) => at > from ||
            at == from && after
        ? now + insert.length - ((at < to ? at : to) - from)
        : now;
    // Eingefügte Zeichen am Rand liegen außerhalb der Auswahl.
    final opening = insert.isNotEmpty && from <= value.selection.start;
    start = moved(value.selection.start, start, after: opening);
    end = moved(value.selection.end, end, after: collapsed && opening);
  }
  out.write(value.text.substring(done));
  if (collapsed) end = start;
  final text = out.toString();
  return TextEditingValue(
      text: text,
      selection: TextSelection(
          baseOffset: start.clamp(0, text.length),
          extentOffset: end.clamp(0, text.length)));
}

/// Macht die gewählten Zeilen zu Überschriften oder Listen oder nimmt es
/// zurück.
TextEditingValue toggleLines(TextEditingValue value, NoteLineType type) {
  value = _normal(value);
  final (from, to) = _lines(value.text, value.selection);
  final raws = value.text.substring(from, to).split('\n');
  final lines = [for (final r in raws) NoteLine.parse(r)];
  bool skip(int i) => raws.length > 1 && raws[i].trim().isEmpty;
  final off = [
    for (final (i, l) in lines.indexed)
      if (!skip(i)) l,
  ].every((l) => l.type == type);
  final edits = <(int, int, String)>[];
  var offset = from;
  var number = 1;
  for (final (i, l) in lines.indexed) {
    if (!skip(i)) {
      final indent =
          l.isList ? l.prefix.substring(0, l.prefix.length - l.prefix.trimLeft().length) : '';
      final prefix = off
          ? ''
          : switch (type) {
              NoteLineType.text => '',
              NoteLineType.heading => '# ',
              NoteLineType.bullet => '$indent- ',
              NoteLineType.number => '$indent${number++}. ',
            };
      edits.add((offset, offset + l.prefix.length, prefix));
    }
    offset += raws[i].length + 1;
  }
  return _apply(value, edits);
}

/// Setzt Listen mit der Eingabetaste fort und beendet sie in einer leeren
/// Zeile.
class NoteListFormatter extends TextInputFormatter {
  const NoteListFormatter({this.maxLength});

  /// Wie im Textfeld: Was darüber hinausgeht, schnitte es am Ende ab.
  final int? maxLength;

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final at = newValue.selection.start;
    if (!newValue.selection.isCollapsed ||
        at < 1 ||
        newValue.text.length != oldValue.text.length + 1 ||
        newValue.text[at - 1] != '\n' ||
        newValue.text.replaceRange(at - 1, at, '') != oldValue.text) {
      return newValue;
    }
    final start =
        at < 2 ? 0 : newValue.text.lastIndexOf('\n', at - 2) + 1;
    final line = NoteLine.parse(newValue.text.substring(start, at - 1));
    if (!line.isList) return newValue;
    final next = newValue.text.indexOf('\n', at);
    final rest = newValue.text.substring(at, next < 0 ? null : next);
    if (line.content.trim().isEmpty && rest.trim().isEmpty) {
      return TextEditingValue(
          text: newValue.text.replaceRange(start, at, ''),
          selection: TextSelection.collapsed(offset: start));
    }
    var prefix = line.prefix;
    if (line.type == NoteLineType.number) {
      final digits = RegExp(r'\d+').firstMatch(prefix)![0]!;
      prefix = prefix.replaceFirst(digits, '${int.parse(digits) + 1}');
    }
    final text = newValue.text.replaceRange(at, at, prefix);
    if (maxLength case final max? when text.characters.length > max) {
      return newValue;
    }
    return TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: at + prefix.length));
  }
}
