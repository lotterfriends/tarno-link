import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tarno_link/app_state.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/recipe_import/page_fetch.dart';
import 'package:tarno_link/recipe_import/page_images.dart';
import 'package:tarno_link/recipe_import/recipe_import.dart';
import 'package:tarno_link/recipe_import/recipe_page.dart';
import 'package:tarno_link/repository.dart';
import 'package:tarno_link/screens/list_screen.dart';
import 'package:tarno_link/screens/page_images_screen.dart';
import 'package:tarno_link/theme.dart';
import 'package:tarno_link/wall_time.dart';
import 'package:tarno_link/widgets/item_images.dart';
import 'package:tarno_link/widgets/item_links.dart';

final page = Uri.parse('https://shop.example/regale/billy');

List<String> found(String html) => [
      for (final u in pageImages(const [], imageTags(html), page)) '$u',
    ];

Uint8List png(int size, int color) => img.encodePng(
    img.Image(width: size, height: size)..clear(img.ColorRgb8(color, 0, 0)));

void main() {
  test('Links bleiben beim Speichern und beim Wiederholen erhalten', () {
    final item = ListItem(
        id: 'i',
        sort: 1,
        listId: 'l',
        text: 'Filter',
        due: parseWall('2027-01-05'),
        repeat: ItemRepeat(RepeatUnit.day),
        links: const ['https://a.example/x']);
    final read = ListItem.fromJson(
        jsonDecode(jsonEncode(item.toJson())) as Map<String, dynamic>);
    expect(read.links, ['https://a.example/x']);
    final d = AppData()
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Haus'))
      ..put(read)
      ..setDone('i', true, at: DateTime(2027, 1, 5));
    expect(d.items.map((i) => i.links.length), [1, 1]);
    expect(const ListItem(id: 'i', sort: 1, listId: 'l', text: 'x').toJson(),
        isNot(contains('links')));
  });

  test('Bilder einer Seite: wichtigste zuerst, ohne Symbole und Doppeltes', () {
    final images = pageImages([
      jsonEncode({
        '@graph': [
          {
            '@type': 'Product',
            'image': [
              'https://cdn.example/b.jpg',
              {'@type': 'ImageObject', 'contentUrl': '/c.jpg'},
            ],
          },
        ],
      }),
    ], imageTags('''
      <img src="/b2.jpg" width="40"><img src="//cdn.example/b.jpg">
      <IMG alt=x src=d.jpg><img src="logo.svg"><img src="data:image/gif;base64,R0">
      <img src="javascript:alert(1)">
      <meta name="twitter:card" content="summary_large_image">
      <meta content="/a.jpg?w=1&amp;h=2" property="og:image">
    '''), page);
    expect(images.map((u) => '$u'), [
      'https://shop.example/a.jpg?w=1&h=2',
      'https://cdn.example/b.jpg',
      'https://shop.example/c.jpg',
      'https://shop.example/regale/d.jpg',
    ]);
  });

  test('Nachgeladene Bilder und Größen zur Auswahl', () {
    expect(found('<img src="leer.gif" data-src="/echt.jpg">'),
        ['https://shop.example/echt.jpg']);
    expect(
        found('<img src="s.jpg" srcset="/a,w_320.jpg 320w, /a,w_1200.jpg 1200w, '
            '/a,w_4000.jpg 4000w">'),
        ['https://shop.example/a,w_1200.jpg']);
    expect(found('<img src="s.jpg" srcset="/1.jpg 1x, /2.jpg 2x">'),
        ['https://shop.example/2.jpg']);
    expect(found('<base href="https://cdn.example/x/"><img src="a.jpg">'),
        ['https://cdn.example/x/a.jpg']);
  });

  test('Größerzeichen im Text, leere Angaben und Platzhalter', () {
    expect(found('<img alt="Wohnen > Regale" src="/a.jpg">'),
        ['https://shop.example/a.jpg']);
    expect(found('<img data-src="" src="/a.jpg">'),
        ['https://shop.example/a.jpg']);
    expect(found('<img srcset="ph.gif 1w" data-src="/a.jpg">'),
        ['https://shop.example/a.jpg']);
    expect(found('<img srcset="/a.jpg 320w,/b.jpg 640w , /c.jpg 1x">'),
        ['https://shop.example/b.jpg']);
  });

  test('Umlaute im Namen der Seite', () {
    // Werte wie von `new URL` in Node.
    for (final (name, ascii) in [
      ('müller.de', 'xn--mller-kva.de'),
      ('www.bücher.example', 'www.xn--bcher-kva.example'),
      ('中华人民共和国', 'xn--fiq4mp3eqscr2bfxgex2c'),
      ('österreich-größe.at', 'xn--sterreich-gre-mdb64ama.at'),
      ('ελλάδα', 'xn--hxakic4aa'),
      ('ikea.com', 'ikea.com'),
    ]) {
      expect(asciiHost(Uri.parse('https://$name/').host), ascii);
    }
    expect(linkName('${webUrl('https://www.müller.de/x')}'), 'müller.de');
  });

  test('Kaputte Seiten halten die Suche nicht auf', () {
    final watch = Stopwatch()..start();
    imageTags('<img ' * 500000);
    imageTags('<img a="' * 500000);
    pageImages(const [], imageTags('<img ${'a' * 7900}>' * 1000), page);
    pageImages(const [], imageTags('<img srcset="${'a,' * 3900}">' * 1000), page);
    pageImages(const [], ['<img srcset="${'a' * 7900}">'], page);
    pageImages(const [], ['<img ${'a' * 7900}>'], page);
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  Future<void> settle(WidgetTester tester) async {
    // Bilder lesen läuft außerhalb der Zeit des Tests.
    for (var i = 0;
        i < 100 &&
            find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  /// Öffnet die Auswahl und wartet die Suche ab; liefert, was gewählt wird.
  Future<List<List<Uint8List>?>> openPicker(
      WidgetTester tester, PageFetch fetch) async {
    final results = <List<Uint8List>?>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () async => results.add(await Navigator.of(c).push(
              MaterialPageRoute(
                  builder: (_) => PageImagesScreen(page, fetch: fetch)))),
          child: const Text('los'),
        ),
      ),
    ));
    await tester.tap(find.text('los'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    return results;
  }

  testWidgets('Bilder der Seite auswählen', (tester) async {
    final files = {
      '/gross.png': png(200, 1),
      '/klein.png': png(50, 2),
      '/doppelt.png': png(200, 1),
      '/zweites.png': png(150, 3),
      '/kaputt.png': Uint8List.fromList([1, 2, 3]),
    };
    final picked = await openPicker(tester, (url, kind, {page}) async {
      if (kind == FetchKind.images) {
        return (
          url: url,
          blocks: const <String>[],
          tags: [
            for (final f in ['/weg.png', ...files.keys]) '<img src="$f">'
          ],
          bytes: null
        );
      }
      final bytes = files[url.path];
      if (bytes == null) throw const ImportException('fehlt');
      return (url: url, blocks: const <String>[], tags: const <String>[], bytes: bytes);
    });
    expect(find.byType(ImageThumb), findsNWidgets(2));
    await tester.tap(find.byType(ImageThumb).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Anhängen'));
    await tester.pumpAndSettle();
    expect(picked, [
      [files['/zweites.png']],
    ]);
  });

  testWidgets('Zu viele Abrufe steht da, statt „keine Bilder“', (tester) async {
    var fetched = 0;
    await openPicker(tester, (url, kind, {page}) async {
      if (kind == FetchKind.image) {
        fetched++;
        throw const ImportException('Zu viele Abrufe.', limited: true);
      }
      return (
        url: url,
        blocks: const <String>[],
        tags: [for (var i = 0; i < 20; i++) '<img src="$i.jpg">'],
        bytes: null
      );
    });
    expect(find.text('Zu viele Abrufe.'), findsOneWidget);
    expect(fetched, lessThanOrEqualTo(4));
  });

  testWidgets('Fehler beim Suchen steht auf der Seite', (tester) async {
    await openPicker(
        tester, (_, _, {page}) async => throw const ImportException('Gesperrt'));
    expect(find.text('Gesperrt'), findsOneWidget);
  });

  testWidgets('Link beim Anlegen und im Formular', (tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    tester.view
      ..physicalSize = const Size(400, 850)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState(Repository(), AppData(), localOnly: true);
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Haus'));
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
            theme: appTheme(Brightness.dark),
            home: const ListScreen(listId: 'l'))));
    await tester.tap(find.byTooltip('Eintrag hinzufügen'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Link'), 100,
        scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link'));
    await tester.pumpAndSettle();
    final field = find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(field, 'Regal');
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Bitte einen Link'), findsOneWidget);
    await tester.enterText(field, 'www.shop.example/billy');
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(find.text('1 Link'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Regal');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(state.data.items.single.links, ['https://www.shop.example/billy']);
    expect(find.text('1 Link'), findsNothing);
    expect(find.byTooltip('shop.example öffnen'), findsOneWidget);

    await tester.tap(find.text('Regal'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byTooltip('Link entfernen'), 100,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byTooltip('Link entfernen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.items.single.links, isEmpty);
  });
}
