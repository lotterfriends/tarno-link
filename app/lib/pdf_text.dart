import 'dart:math' as math;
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

  Future<pw.Widget> build(List<PdfPart> parts,
      {double size = 11, pw.TextAlign? align}) async {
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
      textAlign: align,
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

  /// Tabelle mit der Kopfzeile zuerst, die sich auf jeder Seite wiederholt.
  /// `null`, wenn sie zu breit oder eine Zeile zu hoch für eine Seite ist.
  Future<List<pw.Widget>?> table(
      List<List<List<PdfPart>>> rows, List<pw.TextAlign> aligns) async {
    const pad = 5.0;
    final width = PdfPageFormat.a4.width - 2 * _margin;
    // Mit etwas Platz für die Seitenzahl.
    final height = PdfPageFormat.a4.height - 2 * _margin - 30;
    final cells = [
      for (final row in rows)
        [
          for (final (i, parts) in row.indexed)
            pw.Padding(
                padding:
                    const pw.EdgeInsets.symmetric(horizontal: pad, vertical: 3),
                child: await build(parts, align: aligns[i])),
        ],
    ];

    final doc = PdfDocument();
    final page = PdfPage(doc);
    final context =
        pw.Context(document: doc, page: page, canvas: page.getGraphics())
            .inheritFromAll([_theme]);
    PdfPoint measure(pw.Widget w, [double max = double.infinity]) =>
        pw.Widget.measure(w,
            context: context, constraints: pw.BoxConstraints(maxWidth: max));

    // Schmale Spalten so breit wie ihr Inhalt, die anderen teilen den Rest.
    final widths = [
      for (var i = 0; i < aligns.length; i++)
        cells.map((r) => measure(r[i]).x).reduce(math.max) + 0.5,
    ];
    final order = [for (var i = 0; i < widths.length; i++) i]
      ..sort((a, b) => widths[a].compareTo(widths[b]));
    var rest = width;
    for (final (n, i) in order.indexed) {
      final share = rest / (order.length - n);
      if (widths[i] > share) {
        if (share < 45) return null;
        widths[i] = share;
      }
      rest -= widths[i];
    }

    final heights = [
      for (final r in cells)
        [for (final (i, c) in r.indexed) measure(c, widths[i]).y]
            .reduce(math.max),
    ];
    final body = heights.skip(1).fold(0.0, math.max);
    if (heights.first + body > height) return null;
    return [
      // Die Kopfzeile soll nicht allein unten auf der Seite stehen.
      pw.NewPage(freeSpace: heights.take(2).reduce((a, b) => a + b) + 10),
      pw.SizedBox(height: 4),
      pw.Table(
        tableWidth: pw.TableWidth.min,
        border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.5),
        columnWidths: {
          for (final (i, w) in widths.indexed) i: pw.FixedColumnWidth(w),
        },
        children: [
          for (final (i, r) in cells.indexed)
            pw.TableRow(
              repeat: i == 0,
              decoration: i == 0
                  ? const pw.BoxDecoration(color: PdfColors.grey200)
                  : null,
              children: r,
            ),
        ],
      ),
      pw.SizedBox(height: 6),
    ];
  }

  static const _margin = 2 * PdfPageFormat.cm;

  late final _theme = () {
    final [regular, bold, italic, boldItalic] = [
      for (final f in _fonts) pw.Font.ttf(f),
    ];
    return pw.ThemeData.withFont(
        base: regular, bold: bold, italic: italic, boldItalic: boldItalic);
  }();

  /// Schreibt [content] auf A4-Seiten mit Seitenzahlen.
  Future<Uint8List> save(String title, List<pw.Widget> content) {
    final doc = pw.Document(title: title, theme: _theme);
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(_margin),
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
