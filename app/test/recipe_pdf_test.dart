import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/recipe_pdf.dart';

/// Kleines JPEG.
const photo = '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABsSFBcUERsXFhceHBsgKEIrKCUlKFE6PTBCYFVlZF9VXVtqeJmBanGQc1tdhbWGkJ6jq62rZ4C8ybqmx5moq6T/2wBDARweHigjKE4rK06kbl1upKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKT/wAARCAAUAB4DASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwCarcdplQXJBPYVVBwQfStNGDqGU5BrhOlspT2xiG5Tlf5VBV+6cLCQercAVQoBBSqzL91iPoaKKCgJJOSST70lFFAH/9k=';

void main() {
  Recipe recipe({String? photo, String? source}) => Recipe(
      id: 'r',
      sort: 1,
      name: 'Pfannkuchen 🥞',
      minutes: 95,
      categories: const ['Süßes', 'Schnell'],
      ingredients: const ['Für den Teig:', '400 g Mehl', '4 Eier', 'Salz'],
      steps: 'Alles verrühren.\n\nRuhen lassen.\n${'Backen. ' * 1500}',
      note: 'Weniger Salz.\nMit Apfelmus.',
      photo: photo,
      source: source);

  testWidgets('Rezept als PDF mit Bild, Link und langem Text', (tester) async {
    final pdf = (await tester.runAsync(() => recipePdf(
        recipe(
            photo: Platform.environment['PDF_PHOTO'] ?? photo,
            source: 'https://example.org/pfannkuchen'),
        servings: 6)))!;
    final raw = latin1.decode(pdf);
    expect(raw.substring(0, 5), '%PDF-');
    expect(raw, contains('https://example.org/pfannkuchen)'));
    expect(raw, contains('/DCTDecode'));
    if (Platform.environment['PDF_OUT'] case final path?) {
      File(path).writeAsBytesSync(pdf);
    }
  });

  testWidgets('Defektes Bild und unlesbare Quelle verhindern kein PDF',
      (tester) async {
    for (final source in ['Omas Kochbuch', 'http://[kaputt', null]) {
      final pdf = (await tester.runAsync(() =>
          recipePdf(recipe(photo: 'AAAA', source: source), servings: 1)))!;
      expect(latin1.decode(pdf), isNot(contains('/DCTDecode')));
    }
  });
}
