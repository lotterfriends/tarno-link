import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'format.dart';
import 'models.dart';
import 'pdf_text.dart';

/// Schreibt [entries] eines Tagebuchs in ein PDF, in dieser Reihenfolge.
/// [person] ist der Name, [period] der gewählte Zeitraum.
Future<Uint8List> diaryPdf(Diary diary, List<DiaryEntry> entries,
    {String? person, required String period, required DateTime today}) async {
  final text = await PdfText.load();
  await text.prepare([
    diary.name,
    ?person,
    for (final f in diary.fields) f.name,
    for (final e in entries) ...[
      e.note,
      for (final v in e.values.values)
        if (v is String) v,
    ],
  ]);
  const grey = PdfColors.grey700;
  final content = <pw.Widget>[
    await text.build([PdfPart(diary.name, bold: true)], size: 22),
    pw.SizedBox(height: 4),
    await text.build([
      PdfPart(
        [
          ?person,
          period,
          entries.length == 1 ? '1 Eintrag' : '${entries.length} Einträge',
          'Stand ${formatDateNumeric(today)}',
        ].join(' · '),
        color: grey,
      ),
    ]),
    pw.SizedBox(height: 8),
  ];
  // Jede Zeile einzeln: Nur so darf ein langer Eintrag über die Seite gehen.
  for (final e in entries) {
    final when = [
      formatDateNumeric(e.at),
      if (e.hasTime) formatTime(e.at),
    ].join(', ');
    content
      // Das Datum soll nicht allein unten auf der Seite stehen.
      ..add(pw.NewPage(freeSpace: 60))
      ..add(pw.Divider(height: 12, thickness: 0.5, color: PdfColors.grey400))
      ..add(await text.build([PdfPart(when, bold: true)], size: 12))
      ..add(pw.SizedBox(height: 2));
    for (final f in diary.fields) {
      if (e.values[f.id] case final value?) {
        content.add(await text.build([
          PdfPart('${f.name}: ', color: grey),
          PdfPart(formatFieldValue(value)),
        ]));
      }
    }
    if (e.note.isNotEmpty) {
      content.add(await text.build([PdfPart(e.note)]));
    }
  }

  return text.save(diary.name, content);
}
