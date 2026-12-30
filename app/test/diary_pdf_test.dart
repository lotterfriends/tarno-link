import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tarno_link/diary_pdf.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/wall_time.dart';

void main() {
  setUpAll(() => initializeDateFormatting('de_DE'));

  testWidgets('PDF: Emojis, lange Notizen und viele Einträge', (tester) async {
    const diary = Diary(
        id: 'd',
        sort: 1,
        personId: 'k',
        name: 'Bauchschmerzen 💩',
        fields: [
          DiaryField(
              id: 'a',
              name: 'Stärke',
              type: FieldType.choice,
              options: ['leicht', 'stark']),
          DiaryField(id: 'b', name: 'Dauer in Minuten', type: FieldType.number),
          DiaryField(id: 'c', name: 'Nach dem Essen', type: FieldType.yesNo),
        ]);
    final entries = [
      DiaryEntry(
          id: '0',
          sort: 0,
          diaryId: 'd',
          at: parseWall('2027-01-05T09:30'),
          hasTime: true,
          note: 'Nach der Pizza 🍕 schlecht, Wärmflasche hat geholfen ❤️.\n'
              'Später „besser“ – 38,5 °C, 5 € Tee.',
          values: const {'a': 'stark', 'b': 45.5, 'c': true}),
      // Länger als eine Seite.
      DiaryEntry(
          id: '1',
          sort: 1,
          diaryId: 'd',
          at: parseWall('2027-01-04'),
          note: List.filled(120, 'Zeile einer sehr langen Notiz').join('\n')),
      for (var i = 0; i < 700; i++)
        DiaryEntry(
            id: 'x$i',
            sort: i,
            diaryId: 'd',
            at: addDays(parseWall('2027-01-03T08:00'), -i),
            hasTime: true,
            note: 'Kurz',
            values: const {'a': 'leicht'}),
    ];
    final pdf = await tester.runAsync(() => diaryPdf(diary, entries,
        person: 'Mia', period: 'Alle Einträge', today: parseWall('2027-01-05')));
    expect(latin1.decode(pdf!.sublist(0, 5)), '%PDF-');
    // Mehr als die 20 Seiten, nach denen das Paket sonst abbricht.
    final pages = RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(pdf));
    expect(pages.length, greaterThan(20));
    if (Platform.environment['PDF_OUT'] case final path?) {
      File(path).writeAsBytesSync(pdf);
    }
  });
}
