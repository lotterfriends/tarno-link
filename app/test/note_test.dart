import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/note_format.dart';
import 'package:tarno_link/note_pdf.dart';
import 'package:tarno_link/pdf_text.dart';
import 'package:tarno_link/wall_time.dart';

/// Lesbare Kurzform: `[b:fett]`, `[link:…]`.
String show(String line) => NoteLine.parse(line).spans.map((s) {
      final how = [
        for (final st in s.styles) st.name[0],
        if (s.link != null) s.link!,
      ];
      return how.isEmpty ? s.text : '[${how.join(',')}:${s.text}]';
    }).join();

/// `|` steht für Cursor oder Ränder der Auswahl.
TextEditingValue val(String s) {
  final a = s.indexOf('|');
  final b = s.lastIndexOf('|');
  return TextEditingValue(
      text: s.replaceAll('|', ''),
      selection: TextSelection(
          baseOffset: a, extentOffset: a == b ? a : b - 1));
}

String str(TextEditingValue v) {
  final s = v.selection;
  final t = v.text;
  return s.isCollapsed
      ? '${t.substring(0, s.start)}|${t.substring(s.start)}'
      : '${t.substring(0, s.start)}|${t.substring(s.start, s.end)}|${t.substring(s.end)}';
}

void main() {
  setUpAll(() => initializeDateFormatting('de_DE'));

  test('Formatzeichen', () {
    for (final (source, shown) in [
      ('**fett** und *kursiv*, ~~weg~~.',
          '[b:fett] und [i:kursiv], [s:weg].'),
      ('***beides***', '[b,i:beides]'),
      ('***a* b**', '[b,i:a][b: b]'),
      ('***a** b*', '[i,b:a][i: b]'),
      ('*a **b***', '[i:a ][i,b:b]'),
      // Kein Text geht verloren.
      ('2*3*4 a**b**c 5 * 3 * 2', '2*3*4 a**b**c 5 * 3 * 2'),
      ('**offen', '**offen'),
      ('** leer **', '** leer **'),
      ('****', '****'),
      ('snake_case_x', 'snake_case_x'),
    ]) {
      expect(show(source), shown, reason: source);
      expect(NoteLine.parse(source).source.map((s) => s.text).join(), source);
    }
  });

  test('Links', () {
    for (final (source, shown) in [
      ('Siehe https://a.de/x?y=1.', 'Siehe [https://a.de/x?y=1:https://a.de/x?y=1].'),
      ('(www.a.de)', '([https://www.a.de:www.a.de])'),
      ('https://de.wikipedia.org/wiki/Tee_(Pflanze)',
          '[https://de.wikipedia.org/wiki/Tee_(Pflanze):https://de.wikipedia.org/wiki/Tee_(Pflanze)]'),
      ('**https://a.de/*x**', '[b,https://a.de/*x:https://a.de/*x]'),
      ('javascript:alert(1) xhttp://a.de www. http://', 'javascript:alert(1) xhttp://a.de www. http://'),
    ]) {
      expect(show(source), shown, reason: source);
    }
  });

  test('Zeilen', () {
    expect(plainNote('# Titel\r\n- **a**\n  - b\n2. c\n#kein\n-5 Grad'),
        'Titel\n• a\n• b\n2. c\n#kein\n-5 Grad');
  });

  test('Knöpfe für Fett und Kursiv', () {
    for (final (before, style, after) in [
      ('Ein |Wort| hier', NoteStyle.bold, 'Ein **|Wort|** hier'),
      ('Ein **|Wort|** hier', NoteStyle.bold, 'Ein |Wort| hier'),
      ('Ein W|or|t', NoteStyle.bold, 'Ein **W|or|t**'),
      ('Ein| Wort |hier', NoteStyle.bold, 'Ein|** Wort **|hier'),
      ('Ein Wo|rt', NoteStyle.italic, 'Ein *Wo|rt*'),
      ('Ein Wort|', NoteStyle.bold, 'Ein **Wort**|'),
      ('Ein |Wort', NoteStyle.bold, 'Ein **|Wort**'),
      ('Ein |', NoteStyle.bold, 'Ein **|**'),
      ('Ein **|**', NoteStyle.bold, 'Ein |'),
      ('**Wort|**', NoteStyle.bold, '**Wort**|'),
      ('**|Wort|**', NoteStyle.italic, '***|Wort|***'),
      ('***|Wort|***', NoteStyle.bold, '*|Wort|*'),
      ('- |eins\n- zwei|', NoteStyle.bold, '- **|eins**\n- **zwei|**'),
      ('|a **b** c|', NoteStyle.bold, '**|a b c|**'),
      // Auswahl ragt aus einem Paar heraus oder in eines hinein.
      ('eins **zwei |drei** vier|', NoteStyle.bold,
          'eins **zwei |drei vier|**'),
      ('|~~a b~~ c|', NoteStyle.strike, '~~|a b c|~~'),
      ('|eins **zwei| drei**', NoteStyle.bold, '**|eins zwei| drei**'),
      // Satzzeichen am Rand eines Worts.
      ('Wort|, und|', NoteStyle.bold, '**Wort|, und|**'),
      ('|E-|Mail', NoteStyle.bold, '**|E-|Mail**'),
      // Mitten im Formatzeichen.
      ('eins *|*zwei drei** vier', NoteStyle.italic,
          'eins ***|zwei* drei** vier'),
      ('**zwei*|*', NoteStyle.bold, '**zwei**|'),
      // Hier geht es nicht, der Text bleibt.
      ('a *|b|', NoteStyle.italic, 'a *|b|'),
      ('|', NoteStyle.strike, '~~|~~'),
    ]) {
      final result = toggleStyle(val(before), style);
      if (before == 'Ein| Wort |hier') {
        expect(result.text, 'Ein **Wort** hier');
      } else {
        expect(str(result), after, reason: before);
      }
    }
  });

  test('Knöpfe für Überschrift und Listen', () {
    for (final (before, type, after) in [
      ('Mil|ch', NoteLineType.bullet, '- Mil|ch'),
      ('- Mil|ch', NoteLineType.bullet, 'Mil|ch'),
      ('|', NoteLineType.heading, '# |'),
      ('|a\n\n- b|\nc', NoteLineType.number, '1. |a\n\n2. b|\nc'),
      ('# Ti|tel', NoteLineType.bullet, '- Ti|tel'),
    ]) {
      expect(str(toggleLines(val(before), type)), after, reason: before);
    }
  });

  test('Eingabetaste in Listen', () {
    String enter(String s) {
      final old = val(s);
      final at = old.selection.start;
      return str(const NoteListFormatter().formatEditUpdate(
          old,
          TextEditingValue(
              text: old.text.replaceRange(at, at, '\n'),
              selection: TextSelection.collapsed(offset: at + 1))));
    }

    expect(enter('- a|'), '- a\n- |');
    expect(enter('9. a|\nb'), '9. a\n10. |\nb');
    expect(enter('- a\n- |'), '- a\n|');
    expect(enter('a|'), 'a\n|');
    expect(enter('|'), '\n|');
    // Vor einem vorhandenen Punkt entsteht ein neuer.
    expect(enter('- |Milch'), '- \n- |Milch');
    // Am Ende der Notiz geht nichts verloren, wenn es knapp wird.
    const full = NoteListFormatter(maxLength: 9);
    expect(
        full
            .formatEditUpdate(
                val('- a|\nENDE'),
                const TextEditingValue(
                    text: '- a\n\nENDE',
                    selection: TextSelection.collapsed(offset: 4)))
            .text,
        '- a\n\nENDE');
  });

  test('Links im PDF sind ASCII', () {
    expect(pdfUrl('https://müller.de/Käse?q=日&x=%20'),
        'https://xn--mller-kva.de/K%C3%A4se?q=%E6%97%A5&x=%20');
  });

  testWidgets('PDF mit Formatierung, Link und langem Text', (tester) async {
    final note = Note(id: 'n', sort: 1, title: 'Urlaub 🏖️', text: '''
# Packliste
Für **alle**, *vor allem* für ***Mia*** und ~~Ben~~ 🎒.

- Reisepässe, eine Zeile, die so lang ist, dass sie im PDF umbrechen und eingerückt weitergehen muss
  - Kopien
1. Buchung: https://example.org/buchung?id=7.
2. **Tür** abschließen

- ${'lang ' * 1500}
Ende''');
    final pdf = (await tester.runAsync(() => notePdf(note,
        about: 'Familie', today: parseWall('2027-01-05'))))!;
    final raw = latin1.decode(pdf);
    expect(raw.substring(0, 5), '%PDF-');
    expect(raw, contains('https://example.org/buchung?id=7)'));
    if (Platform.environment['PDF_OUT'] case final path?) {
      File(path).writeAsBytesSync(pdf);
    }
  });
}
