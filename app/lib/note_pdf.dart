import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'format.dart';
import 'models.dart';
import 'note_format.dart';
import 'pdf_text.dart';

/// Schreibt eine Notiz mit ihrer Formatierung in ein PDF. [about] ist der Name
/// der Person oder „Familie“.
Future<Uint8List> notePdf(Note note,
    {String? about, required DateTime today}) async {
  final text = await PdfText.load();
  await text.prepare([note.title, ?about, note.text]);
  final content = <pw.Widget>[
    if (note.title.isNotEmpty) ...[
      await text.build([PdfPart(note.title, bold: true)], size: 22),
      pw.SizedBox(height: 4),
    ],
    await text.build([
      PdfPart([?about, 'Stand ${formatDateNumeric(today)}'].join(' · '),
          color: PdfColors.grey700),
    ]),
    pw.SizedBox(height: 12),
  ];
  for (final line in parseNote(note.text)) {
    final heading = line.type == NoteLineType.heading;
    final parts = [
      for (final s in line.spans)
        PdfPart(s.text,
            bold: heading || s.styles.contains(NoteStyle.bold),
            italic: s.styles.contains(NoteStyle.italic),
            strike: s.styles.contains(NoteStyle.strike),
            link: s.link),
    ];
    if (line.plain.trim().isEmpty) {
      content.add(pw.SizedBox(height: 10));
    } else if (heading) {
      content
        // Eine Überschrift soll nicht allein unten auf der Seite stehen.
        ..add(pw.NewPage(freeSpace: 60))
        ..add(pw.SizedBox(height: 6))
        ..add(await text.build(parts, size: line.level == 1 ? 16 : 13))
        ..add(pw.SizedBox(height: 2));
    } else if (line.isList) {
      final mark = PdfPart(line.mark);
      final left = 14.0 * line.level;
      // Eine Zeile aus Spalten passt nur ganz auf eine Seite.
      content.add(pw.Padding(
        padding: pw.EdgeInsets.only(left: left, bottom: 2),
        child: line.content.length > 1500
            ? await text.build([mark, const PdfPart(' '), ...parts])
            : pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.SizedBox(
                      width: line.type == NoteLineType.bullet ? 12 : 22,
                      child: await text.build([mark])),
                  pw.Expanded(child: await text.build(parts)),
                ],
              ),
      ));
    } else {
      content.add(await text.build(parts));
    }
  }
  return text.save(note.title.isEmpty ? 'Notiz' : note.title, content);
}
