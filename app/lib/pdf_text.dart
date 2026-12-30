import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb, listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'recipe_import/recipe_page.dart';

/// Text mit einheitlichem Aussehen.
class PdfPart {
  const PdfPart(this.text,
      {this.bold = false,
      this.italic = false,
      this.strike = false,
      this.color,
      this.link});

  final String text;
  final bool bold;
  final bool italic;
  final bool strike;
  final PdfColor? color;
  final String? link;
}

/// Adresse, wie sie im PDF stehen muss: nur ASCII.
String pdfUrl(String link) {
  final url = Uri.parse(link);
  return url.replace(host: asciiHost(url.host)).toString();
}

/// Setzt Text. Was in der Schrift des PDF fehlt, vor allem Emojis, zeichnet
/// das Gerät mit seinen eigenen Schriften, und es kommt als Bild in die Zeile.
class PdfText {
  PdfText._(this._fonts);

  static Future<PdfText> load() async => PdfText._([
        for (final f in ['Regular', 'Bold', 'Italic', 'BoldItalic'])
          await rootBundle.load('fonts/Roboto-$f.ttf'),
      ]);

  /// Normal, fett, kursiv, beides.
  final List<ByteData> _fonts;
  late final _parsers = [for (final f in _fonts) TtfParser(f)];
  final _images = <String, pw.ImageProvider>{};

  bool _has(String char, [PdfPart part = const PdfPart('')]) {
    final font = _parsers[(part.bold ? 1 : 0) + (part.italic ? 2 : 0)];
    return char.runes.every(font.charToGlyphIndexMap.containsKey);
  }

  /// Zeichnet, was in [texts] fehlt. Der Browser lädt Schriften dafür erst,
  /// wenn ein Zeichen zum ersten Mal vorkommt; bis dahin zeigt er überall
  /// dasselbe Ersatzbild wie für [_unknown].
  Future<void> prepare(Iterable<String> texts,
      {Duration timeout = const Duration(seconds: 8)}) async {
    var missing = {
      for (final t in texts)
        for (final c in _clean(t).characters)
          if (c != '\n' && !_has(c)) c,
    };
    final watch = Stopwatch()..start();
    while (missing.isNotEmpty) {
      final placeholder = kIsWeb ? await _draw(_unknown) : null;
      final waiting = <String>{};
      for (final c in missing) {
        final png = await _draw(c);
        _images[c] = pw.MemoryImage(png);
        if (placeholder != null && listEquals(png, placeholder)) waiting.add(c);
      }
      if (watch.elapsed > timeout) return;
      missing = waiting;
      if (missing.isNotEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  }

  /// Für private Zwecke reserviert, dafür gibt es keine Schrift.
  static const _unknown = '\u{F8F0}';

  static String _clean(String text) =>
      text.replaceAll('\r\n', '\n').replaceAll('\t', '    ');

  Future<pw.Widget> build(List<PdfPart> parts, {double size = 11}) async {
    final spans = <pw.InlineSpan>[];
    for (final part in parts) {
      final style = pw.TextStyle(
          fontSize: size,
          color: part.link == null ? part.color : PdfColors.blue800,
          fontWeight: part.bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          fontStyle: part.italic ? pw.FontStyle.italic : pw.FontStyle.normal,
          decoration: pw.TextDecoration.combine([
            if (part.strike) pw.TextDecoration.lineThrough,
            if (part.link != null) pw.TextDecoration.underline,
          ]));
      final link = part.link == null ? null : pw.AnnotationUrl(pdfUrl(part.link!));
      final plain = StringBuffer();
      void flush() {
        if (plain.isEmpty) return;
        spans.add(pw.TextSpan(
            text: plain.toString(), style: style, annotation: link));
        plain.clear();
      }

      for (final char in _clean(part.text).characters) {
        if (char == '\n' || _has(char, part)) {
          plain.write(char);
          continue;
        }
        flush();
        final image = _images[char] ??= pw.MemoryImage(await _draw(char));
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

  /// Eintrag einer Liste: [mark] in einer Spalte von [width], daneben [parts].
  Future<pw.Widget> marked(String mark, List<PdfPart> parts,
      {double width = 12, double left = 0}) async {
    final length = parts.fold(0, (sum, p) => sum + p.text.length);
    return pw.Padding(
      padding: pw.EdgeInsets.only(left: left, bottom: 2),
      // Eine Zeile aus Spalten passt nur ganz auf eine Seite.
      child: length > 1500
          ? await build([PdfPart('$mark '), ...parts])
          : pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.SizedBox(width: width, child: await build([PdfPart(mark)])),
                pw.Expanded(child: await build(parts)),
              ],
            ),
    );
  }

  /// Schreibt [content] auf A4-Seiten mit Seitenzahlen.
  Future<Uint8List> save(String title, List<pw.Widget> content) {
    final [regular, bold, italic, boldItalic] = [
      for (final f in _fonts) pw.Font.ttf(f),
    ];
    final doc = pw.Document(
      title: title,
      theme: pw.ThemeData.withFont(
          base: regular, bold: bold, italic: italic, boldItalic: boldItalic),
    );
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(2 * PdfPageFormat.cm),
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      // Voreingestellt bräche es nach 20 Seiten ab.
      maxPages: 10000,
      footer: (c) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Seite ${c.pageNumber} von ${c.pagesCount}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
      ),
      build: (_) => content,
    ));
    return doc.save();
  }

  static Future<Uint8List> _draw(String char) async {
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
    return png!.buffer.asUint8List();
  }
}
