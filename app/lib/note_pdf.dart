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
  for (final block in parseNote(note.text)) {
    final NoteLine line;
    switch (block) {
      case NoteTable():
        content.addAll(await _table(text, block));
        continue;
      case NoteLine():
        line = block;
    }
    final heading = line.type == NoteLineType.heading;
    final parts = _parts(line, bold: heading);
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
      content.add(await text.marked(line.mark, parts,
          width: line.type == NoteLineType.bullet ? 12 : 22,
          left: 14.0 * line.level));
    } else {
      content.add(await text.build(parts));
    }
  }
  return text.save(note.title.isEmpty ? 'Notiz' : note.title, content);
}

List<PdfPart> _parts(NoteLine line, {bool bold = false}) => [
      for (final s in line.spans)
        PdfPart(s.text,
            bold: bold || s.styles.contains(NoteStyle.bold),
            italic: s.styles.contains(NoteStyle.italic),
            strike: s.styles.contains(NoteStyle.strike),
            link: s.link),
    ];

Future<List<pw.Widget>> _table(PdfText text, NoteTable table) async {
  final widgets = await text.table([
    for (final (i, row) in table.rows.indexed)
      [for (final cell in row) _parts(cell, bold: i == 0)],
  ], [
    for (final c in table.columns)
      switch (c) {
        NoteAlign.left => pw.TextAlign.left,
        NoteAlign.center => pw.TextAlign.center,
        NoteAlign.right => pw.TextAlign.right,
      },
  ]);
  if (widgets != null) return widgets;
  // Sie passt nicht auf die Seite: jede Zelle für sich, mit ihrer Überschrift.
  final [head, ...rows] = table.rows;
  return [
    if (rows.isEmpty)
      for (final h in head)
        if (h.plain.isNotEmpty) await text.build(_parts(h, bold: true)),
    for (final row in rows) ...[
      for (final (i, cell) in row.indexed)
        if (cell.plain.isNotEmpty)
          await text.build([
            if (head[i].plain.isNotEmpty) ...[
              ..._parts(head[i], bold: true),
              const PdfPart(': ', bold: true),
            ],
            ..._parts(cell),
          ]),
      pw.SizedBox(height: 8),
    ],
  ];
}
