import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'format.dart';
import 'models.dart';

/// Schreibt [entries] eines Tagebuchs in ein PDF, in dieser Reihenfolge.
/// [person] ist der Name, [period] der gewählte Zeitraum.
Future<Uint8List> diaryPdf(Diary diary, List<DiaryEntry> entries,
    {String? person, required String period, required DateTime today}) async {
  final regular = await rootBundle.load('fonts/Roboto-Regular.ttf');
  final bold = await rootBundle.load('fonts/Roboto-Bold.ttf');
  final text = _TextBuilder(TtfParser(regular), TtfParser(bold));
  final doc = pw.Document(
    title: diary.name,
    theme: pw.ThemeData.withFont(base: pw.Font.ttf(regular), bold: pw.Font.ttf(bold)),
  );

  const grey = PdfColors.grey700;
  final content = <pw.Widget>[
    await text.build([(diary.name, true, null)], size: 22),
    pw.SizedBox(height: 4),
    await text.build([
      (
        [
          ?person,
          period,
          entries.length == 1 ? '1 Eintrag' : '${entries.length} Einträge',
          'Stand ${formatDateNumeric(today)}',
        ].join(' · '),
        false,
        grey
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
      ..add(await text.build([(when, true, null)], size: 12))
      ..add(pw.SizedBox(height: 2));
    for (final f in diary.fields) {
      if (e.values[f.id] case final value?) {
        content.add(await text.build([
          ('${f.name}: ', false, grey),
          (formatFieldValue(value), false, null),
        ]));
      }
    }
    if (e.note.isNotEmpty) {
      content.add(await text.build([(e.note, false, null)]));
    }
  }

  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(2 * PdfPageFormat.cm),
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    // Voreingestellt bräche es nach 20 Seiten ab.
    maxPages: 10000,
    footer: (c) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Text('Seite ${c.pageNumber} von ${c.pagesCount}',
          style: const pw.TextStyle(fontSize: 9, color: grey)),
    ),
    build: (_) => content,
  ));
  return doc.save();
}

/// Setzt Text. Was in der Schrift des PDF fehlt, vor allem Emojis, zeichnet
/// das Gerät mit seinen eigenen Schriften, und es kommt als Bild in die Zeile.
class _TextBuilder {
  _TextBuilder(this._regular, this._bold);

  final TtfParser _regular;
  final TtfParser _bold;
  final _images = <String, pw.ImageProvider>{};

  bool _has(String char, bool bold) => char.runes.every((r) =>
      (bold ? _bold : _regular).charToGlyphIndexMap.containsKey(r));

  /// Teile aus Text, fett und Farbe.
  Future<pw.Widget> build(List<(String, bool, PdfColor?)> parts,
      {double size = 11}) async {
    final spans = <pw.InlineSpan>[];
    for (final (text, bold, color) in parts) {
      final style = pw.TextStyle(
          fontSize: size,
          color: color,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal);
      final plain = StringBuffer();
      void flush() {
        if (plain.isEmpty) return;
        spans.add(pw.TextSpan(text: plain.toString(), style: style));
        plain.clear();
      }

      final clean = text.replaceAll('\r\n', '\n').replaceAll('\t', '    ');
      for (final char in clean.characters) {
        if (char == '\n' || _has(char, bold)) {
          plain.write(char);
          continue;
        }
        flush();
        final image = _images[char] ??= await _draw(char);
        spans.add(pw.WidgetSpan(
            baseline: -size * 0.2,
            child: pw.Image(image, height: size * 1.15)));
      }
      flush();
    }
    return pw.RichText(
      overflow: pw.TextOverflow.span,
      text: pw.TextSpan(
          style: const pw.TextStyle(lineSpacing: 2), children: spans),
    );
  }

  static Future<pw.ImageProvider> _draw(String char) async {
    final painter = TextPainter(
        text: TextSpan(
            text: char,
            style: const TextStyle(fontSize: 64, color: Colors.black)),
        textDirection: TextDirection.ltr)
      ..layout();
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), Offset.zero);
    final picture = recorder.endRecording();
    // Manche Zeichen haben keine Breite.
    final image = await picture.toImage(
        painter.width.ceil().clamp(1, 1024), painter.height.ceil().clamp(1, 1024));
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    painter.dispose();
    picture.dispose();
    image.dispose();
    return pw.MemoryImage(png!.buffer.asUint8List());
  }
}
