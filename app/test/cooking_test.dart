import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/ingredients.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/recipe_import/page_fetch.dart';
import 'package:tarno_link/recipe_import/recipe_import.dart';
import 'package:tarno_link/recipe_import/recipe_page.dart';
import 'package:tarno_link/wall_time.dart';

final page = Uri.parse('https://rezepte.example/kuchen/1');

Recipe? read(Object json) =>
    readRecipe([json is String ? json : jsonEncode(json)], page)?.recipe;

void main() {
  test('Mengen umrechnen', () {
    for (final (line, factor, expected) in [
      ('500 g Mehl', 2.0, '1000 g Mehl'),
      ('400g Mehl', .5, '200 g Mehl'),
      ('1 kg Kartoffeln', .5, '0,5 kg Kartoffeln'),
      ('1.000 ml Brühe', .5, '500 ml Brühe'),
      ('1,5 l Wasser', 2.0, '3 l Wasser'),
      ('1/2 TL Salz', 2.0, '1 TL Salz'),
      ('1 1/2 Tassen Reis', 2.0, '3 Tassen Reis'),
      ('1½ EL Öl', 2.0, '3 EL Öl'),
      ('½ Bund Petersilie', 1.5, '0,75 Bund Petersilie'),
      ('1 Dose Tomaten', 2.0, '2 Dosen Tomaten'),
      ('2-3 Zehen Knoblauch', 2.0, '4–6 Zehen Knoblauch'),
      ('ca. 200 g Käse', 2.0, 'ca. 400 g Käse'),
      ('1 Ei', 3.0, '3 Ei'),
      ('4 Eier', .33333, '1,33 Eier'),
      ('Salz und Pfeffer', 2.0, 'Salz und Pfeffer'),
      ('3er-Pack Hefe', 2.0, '3er-Pack Hefe'),
      ('100% Kakao', 2.0, '100% Kakao'),
      ('Für 2 Bleche:', 2.0, 'Für 2 Bleche:'),
      ('500 g Mehl', 1.0, '500 g Mehl'),
    ]) {
      expect(scaleIngredient(line, factor), expected, reason: line);
    }
  });

  test('Zutaten mehrerer Gerichte zusammenfassen und auf die Liste setzen', () {
    const a = Recipe(id: 'a', sort: 1, name: 'Kuchen', servings: 4, //
        ingredients: ['Teig:', '500 g Mehl', '200 ml Milch', 'Salz', '2 Eier']);
    const b = Recipe(id: 'b', sort: 2, name: 'Brot', servings: 2, //
        ingredients: ['1 kg mehl', 'Salz', '1 EL Milch']);
    final lines = shoppingLines([(a, 8), (b, 2)]);
    expect(lines.map((l) => l.text),
        ['2000 g Mehl', '400 ml Milch', 'Salz', '4 Eier', '1 EL Milch']);
    expect(lines.first.recipes, {'Kuchen', 'Brot'});

    final d = AppData()
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Supermarkt'))
      ..put(const ListItem(id: '1', sort: 1, listId: 'l', text: '250 g Mehl'))
      ..put(const ListItem(id: '2', sort: 2, listId: 'l', text: 'Salz'))
      ..put(const ListItem(
          id: '3', sort: 3, listId: 'l', text: '9 Eier', done: true));
    addToList(d, 'l', lines);
    expect(d.itemsOf('l').map((i) => i.text), [
      '2250 g Mehl', 'Salz', '9 Eier', //
      '400 ml Milch', '4 Eier', '1 EL Milch',
    ]);
    expect(d.itemsOf('l').last.note, 'Für Brot');
  });

  test('Mahlzeiten stehen in der Reihenfolge des Tages', () {
    final day = DateTime.utc(2027, 1, 4);
    Meal meal(String id, MealTime? t) =>
        Meal(id: id, sort: 1, day: day, name: id, time: t);
    final d = AppData()
      ..put(meal('ohne', null))
      ..put(meal('abends', MealTime.dinner))
      ..put(meal('mittags', MealTime.lunch));
    expect(d.mealsOn(day).map((m) => m.id), ['mittags', 'abends', 'ohne']);
    expect(d.mealsOn(addDays(day, 1)), isEmpty);
    d.put(const Meal(id: 'vorrat', sort: 9, name: 'Suppe', stocked: true));
    expect(d.mealsOn(day), hasLength(3));
    final stock = Meal.fromJson(d.mealsWithoutDay.single.toJson());
    expect((stock.day, stock.stocked), (null, true));
    final planned = Meal.fromJson(stock.onDay(day).toJson());
    expect((planned.day, planned.stocked), (day, true));
    expect(mondayOf(DateTime.utc(2027, 1, 3)), DateTime.utc(2026, 12, 28));
    expect(mondayOf(day), day);
  });

  test('Rezept aus JSON-LD lesen', () {
    final found = readRecipe([
      '{"@type":"WebSite"}',
      'kaputt',
      jsonEncode({
        '@context': 'https://schema.org',
        '@graph': [
          {'@type': 'BreadcrumbList', 'itemListElement': <Object>[]},
          {
            '@type': ['Thing', 'Recipe'],
            'name': 'K&auml;se&shy;kuchen &#8211; <b>einfach</b>',
            'recipeYield': ['12', '12 Stücke'],
            'prepTime': 'PT30M',
            'cookTime': 'PT1H',
            'recipeIngredient': ['500 g  Quark', ' ', '&frac12; TL Salz'],
            'recipeInstructions': [
              {
                '@type': 'HowToSection',
                'name': 'Teig',
                'itemListElement': [
                  {'@type': 'HowToStep', 'text': '<p>Kneten.</p><p>Ruhen.</p>'}
                ]
              },
              {'@type': 'HowToStep', 'name': 'Backen.'},
            ],
            'image': [
              {'@type': 'ImageObject', 'url': '/bild.jpg'}
            ],
          },
        ],
      }),
    ], page)!;
    final r = found.recipe;
    expect(r.name, 'Käsekuchen – einfach');
    expect((r.servings, r.minutes), (12, 90));
    expect(r.ingredients, ['500 g Quark', '½ TL Salz']);
    expect(r.steps, 'Teig:\nKneten.\nRuhen.\nBacken.');
    expect(found.image, Uri.parse('https://rezepte.example/bild.jpg'));
    expect(r.source, '$page');
  });

  test('Verweise auf andere Rezepte überspringen, tiefe Schritte lesen', () {
    final r = read({
      '@graph': [
        {
          '@type': 'ItemList',
          'itemListElement': [
            {'@type': 'Recipe', 'name': 'Anderes', 'url': '/2'}
          ]
        },
        {
          '@type': 'Recipe',
          'name': 'Brot',
          'recipeInstructions': [
            {
              '@type': 'HowToSection',
              'name': 'Teig',
              'itemListElement': [
                {
                  '@type': 'HowToStep',
                  'itemListElement': [
                    {'@type': 'HowToDirection', 'text': 'Mehl sieben.'}
                  ]
                },
                {
                  '@type': 'HowToStep',
                  'text': 'Kneten.',
                  'itemListElement': <Object>[]
                },
              ]
            }
          ]
        },
      ]
    })!;
    expect(r.name, 'Brot');
    expect(r.steps, 'Teig:\nMehl sieben.\nKneten.');
  });

  test('Unvollständiges und Ungewöhnliches', () {
    expect(read({'@type': 'Recipe', 'name': 'Leer'}), isNull);
    expect(read({'@type': 'Article', 'name': 'Text'}), isNull);
    final r = read('{"@type":"http://schema.org/Recipe","name":"Suppe",'
        '"recipeYield":0,"totalTime":"bald",\n'
        '"recipeInstructions":"Kochen.\nEssen."}')!;
    expect((r.servings, r.minutes), (1, null));
    expect(r.steps, 'Kochen. Essen.');
  });

  test('Link aus geteiltem Text', () {
    expect(webUrl('Schau mal: https://a.example/x?y=1 lecker'),
        Uri.parse('https://a.example/x?y=1'));
    expect(webUrl('rezepte.example/suppe'),
        Uri.parse('https://rezepte.example/suppe'));
    expect(webUrl('Apfelkuchen'), isNull);
    expect(webUrl('file:///etc/passwd'), isNull);
  });

  test('Seite direkt abrufen', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) {
      if (r.uri.path == '/weg') {
        r.response.statusCode = 404;
      } else {
        r.response.headers.contentType = ContentType.html;
        r.response.write('<script type="application/ld+json">{"ü":1}</script>');
      }
      r.response.close();
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/');
    expect((await fetchDirect(url, FetchKind.recipe)).blocks, ['{"ü":1}']);
    await expectLater(fetchDirect(url.resolve('weg'), FetchKind.recipe),
        throwsA(isA<ImportException>()));
  });

  test('Direkt abrufen: Seite nach Weiterleitung oder gleich ein Bild',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) {
      switch (r.uri.path) {
        case '/kurz':
          r.response.redirect(Uri.parse('/shop/seite'));
          return;
        case '/bild':
          r.response.headers.contentType = ContentType('image', 'png');
          r.response.add([1, 2]);
        default:
          r.response.headers.contentType = ContentType.html;
          r.response.write('<img src="a.jpg">');
      }
      r.response.close();
    });
    final base = Uri.parse('http://127.0.0.1:${server.port}/');
    final found = await fetchDirect(base.resolve('kurz'), FetchKind.images);
    expect(found.url, base.resolve('shop/seite'));
    expect(found.tags, ['<img src="a.jpg">']);
    expect((await fetchDirect(base.resolve('bild'), FetchKind.images)).bytes,
        [1, 2]);
    // Eine Seite aus dem Internet erreicht damit nichts im eigenen Netz.
    await expectLater(
        fetchDirect(base.resolve('bild'), FetchKind.image,
            page: Uri.parse('https://93.184.216.34/')),
        throwsA(isA<ImportException>()));
    expect(
        (await fetchDirect(base.resolve('bild'), FetchKind.image, page: base))
            .bytes,
        [1, 2]);
  });

  test('Adressen im eigenen Netz', () {
    for (final a in ['10.1.2.3', '172.31.0.1', '192.168.1.1', '127.0.0.1',
        '169.254.1.1', '100.64.0.1', '0.0.0.0', '::1', 'fe80::1', 'fd00::1',
        '::ffff:192.168.1.1']) {
      expect(isLocalAddress(InternetAddress(a)), isTrue, reason: a);
    }
    for (final a in ['93.184.216.34', '172.32.0.1', '100.128.0.1', '2606:4700::1111']) {
      expect(isLocalAddress(InternetAddress(a)), isFalse, reason: a);
    }
  });
}
