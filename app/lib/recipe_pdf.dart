import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'format.dart';
import 'ingredients.dart';
import 'models.dart';
import 'pdf_text.dart';

/// Schreibt ein Rezept in ein PDF, die Mengen umgerechnet auf [servings].
Future<Uint8List> recipePdf(Recipe recipe, {required int servings}) async {
  final factor = servings / recipe.servings;
  final details = recipeDetails(recipe);
  final ingredients = [
    for (final i in recipe.ingredients) scaleIngredient(i, factor),
  ];
  final steps = [
    for (final s in recipe.steps.split('\n'))
      if (s.trim().isNotEmpty) s.trim(),
  ];
  final text = await PdfText.load();
  await text.prepare(
      [recipe.name, details, ...ingredients, ...steps, recipe.note]);

  final content = <pw.Widget>[
    await text.build([PdfPart(recipe.name, bold: true)], size: 22),
    if (details.isNotEmpty) ...[
      pw.SizedBox(height: 4),
      await text.build([PdfPart(details, color: PdfColors.grey700)]),
    ],
    if (_photo(recipe) case final photo?)
      pw.Padding(
          padding: const pw.EdgeInsets.only(top: 12),
          child: pw.Image(photo, height: 7 * PdfPageFormat.cm)),
  ];
  Future<void> heading(String title, {double size = 16}) async => content
    // Eine Überschrift soll nicht allein unten auf der Seite stehen.
    ..add(pw.NewPage(freeSpace: 60))
    ..add(pw.SizedBox(height: size))
    ..add(await text.build([PdfPart(title, bold: true)], size: size))
    ..add(pw.SizedBox(height: 4));

  if (ingredients.isNotEmpty) {
    await heading(
        'Zutaten für ${servings == 1 ? '1 Portion' : '$servings Portionen'}');
    for (final i in ingredients) {
      isHeading(i)
          ? await heading(i, size: 11)
          : content.add(await text.marked('•', [PdfPart(i)]));
    }
  }
  if (steps.isNotEmpty) await heading('Zubereitung');
  var number = 0;
  for (final s in steps) {
    if (isHeading(s)) {
      await heading(s, size: 11);
    } else {
      content
        ..add(steps.length == 1
            ? await text.build([PdfPart(s)])
            : await text.marked('${++number}.', [PdfPart(s)], width: 22))
        ..add(pw.SizedBox(height: 4));
    }
  }
  if (recipe.note.isNotEmpty) {
    await heading('Notizen');
    content.add(await text.build([PdfPart(recipe.note)]));
  }
  if (recipe.source case final source?) {
    final url = Uri.tryParse(source);
    final web = url != null &&
        (url.isScheme('http') || url.isScheme('https')) &&
        url.host.isNotEmpty;
    content
      ..add(pw.SizedBox(height: 16))
      ..add(await text.build([
        const PdfPart('Quelle: ', color: PdfColors.grey700),
        PdfPart(source, link: web ? source : null),
      ], size: 9));
  }
  return text.save(recipe.name, content);
}

/// `null` = kein Bild, oder eines, das sich nicht lesen lässt.
pw.ImageProvider? _photo(Recipe recipe) {
  if (recipe.photo == null) return null;
  try {
    return pw.MemoryImage(base64Decode(recipe.photo!));
  } catch (_) {
    return null;
  }
}
