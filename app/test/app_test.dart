import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tarno_link/app_state.dart';
import 'package:tarno_link/calendar.dart';
import 'package:tarno_link/icons.dart';
import 'package:tarno_link/item_images.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/item_step.dart';
import 'package:tarno_link/main.dart';
import 'package:tarno_link/format.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/notifier.dart';
import 'package:tarno_link/pling.dart';
import 'package:tarno_link/repository.dart';
import 'package:tarno_link/screens/event_editor.dart';
import 'package:tarno_link/screens/list_editors.dart';
import 'package:tarno_link/screens/lists_screen.dart';
import 'package:tarno_link/theme.dart';
import 'package:tarno_link/wall_time.dart';
import 'package:tarno_link/widgets/account_tiles.dart';
import 'package:tarno_link/widgets/common.dart';
import 'package:tarno_link/widgets/entry_tile.dart';
import 'package:tarno_link/widgets/item_images.dart';
import 'package:tarno_link/widgets/reappear.dart';

import 'memory_images.dart';

class _Permission extends Notifier {
  bool granted = false;

  @override
  Future<bool> request() async => granted;
}

class _Pling extends Pling {
  int count = 0;

  @override
  void play() => count++;
}

void main() {
  late AppState state;

  setUpAll(() => initializeDateFormatting('de_DE'));

  /// Erst im Test aufrufen: Der Speicher muss zu dessen Zeitzone (FakeAsync)
  /// gehören, sonst warten Änderungen ewig.
  void init() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    state = AppState(Repository(), AppData(), localOnly: true);
  }

  Future<void> start(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(400, 850)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(TarnoLinkApp(state: state));
    await tester.pumpAndSettle();
  }

  testWidgets('Einträge sortieren und neu anordnen', (tester) async {
    init();
    await state.update((d) {
      d.put(const PlannerList(id: 'l', sort: 1, name: 'Gucken'));
      for (final (i, t) in ['Milde', 'Zebra', 'Anfang'].indexed) {
        d.put(ListItem(id: '$i', sort: 1000 * i, listId: 'l', text: t));
      }
    });
    await start(tester);
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    List<String> shown() {
      final texts = ['Milde', 'Zebra', 'Anfang'];
      double top(String t) => tester.getTopLeft(find.text(t)).dy;
      return texts..sort((a, b) => top(a).compareTo(top(b)));
    }

    await tap(find.text('Listen').last);
    await tap(find.text('Gucken'));
    await tap(find.byTooltip('Mehr'));
    await tap(find.text('Sortieren nach'));
    await tap(find.text('Alphabetisch'));
    expect(shown(), ['Anfang', 'Milde', 'Zebra']);
    await tap(find.text('Alphabetisch sortiert'));
    expect(shown(), ['Zebra', 'Milde', 'Anfang']);
    expect(await Repository().loadItemSorts(), state.itemSorts);

    await tap(find.byTooltip('Mehr'));
    await tap(find.text('Einträge neu anordnen'));
    // Die eigene Reihenfolge, nicht die Sortierung.
    expect(shown(), ['Milde', 'Zebra', 'Anfang']);
    await tap(find.byTooltip('„Milde“ nach oben'));
    expect(shown(), ['Milde', 'Zebra', 'Anfang']);
    await tap(find.byTooltip('„Milde“ nach unten'));
    expect(shown(), ['Zebra', 'Milde', 'Anfang']);
    expect(state.itemSorts, isEmpty);

    final drag = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.drag_handle).last));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(shown(), ['Anfang', 'Zebra', 'Milde']);

    await tap(find.byTooltip('Schließen'));
    expect(shown(), ['Anfang', 'Zebra', 'Milde']);
    expect(find.byTooltip('Sortierung entfernen'), findsNothing);
    expect((await Repository().load()).itemsOf('l').map((i) => i.id),
        ['2', '1', '0']);

    await tap(find.byTooltip('Mehr'));
    await tap(find.text('Sortieren nach'));
    await tap(find.text('Erstellungsdatum'));
    expect(shown(), ['Anfang', 'Zebra', 'Milde']);
    await tap(find.byTooltip('Sortierung entfernen'));
    expect(state.itemSorts, isEmpty);
  });

  testWidgets('Gruppen der Listenübersicht zuklappen', (tester) async {
    init();
    await state.update((d) {
      ListsScreen.addExamples(d);
      d
        ..put(const PlannerList(id: 'o', sort: 9, name: 'Ohne Gruppe'))
        ..put(const ListItem(id: 'i', sort: 1, listId: 'o', text: 'Eins'))
        ..put(const Child(id: 'k', sort: 1, name: 'Mia', color: 0))
        ..put(const PlannerList(
            id: 'm', sort: 1, name: 'Schulsachen', personId: 'k'));
    });
    await start(tester);
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Listen').last);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Ohne Gruppe'), lessThan(top('Einkaufen')));
    // Die Anzahl steht am rechten Rand.
    expect(tester.getTopRight(find.text('1')).dx, 380);
    expect(find.text('Nichts offen'), findsNothing);

    await tap(find.text('Einkaufen'));
    expect(find.text('Supermarkt'), findsNothing);
    expect(find.text('Schulsachen'), findsOneWidget);
    await tap(find.text('Mia'));
    expect(find.text('Schulsachen'), findsNothing);
    expect(await Repository().loadCollapsed(), {'einkaufen', 'k'});

    await tap(find.byIcon(Icons.keyboard_arrow_right).last);
    expect(find.text('Schulsachen'), findsOneWidget);

    // Eine neue Liste soll danach zu sehen sein.
    await tap(find.byTooltip('Mehr zu Einkaufen'));
    await tap(find.text('Liste anlegen'));
    await tester.enterText(find.byType(TextField).first, 'Baumarkt');
    await tap(find.text('Speichern'));
    expect(find.byType(ListEditor), findsNothing);
    expect(find.text('Baumarkt'), findsOneWidget);
    expect(await Repository().loadCollapsed(), isEmpty);

    // Bleibt sie in ihrer Gruppe, bleibt auch die zugeklappt.
    await state.setCollapsed('einkaufen', true);
    await tester.pumpAndSettle();
    await tap(find.text('Ohne Gruppe'));
    await tap(find.byTooltip('Liste bearbeiten'));
    await tap(find.text('Speichern'));
    expect(state.collapsed, {'einkaufen'});
  });

  for (final cards in [false, true]) {
    testWidgets('Listen ziehen, ${cards ? 'mit Karten' : 'kompakt'}',
        (tester) async {
      init();
      state.listCards = cards;
      await state.update((d) {
        ListsScreen.addExamples(d);
        d
          ..put(const ListCategory(id: 'x', sort: 2, name: 'Schule'))
          ..put(const Child(id: 'k', sort: 1, name: 'Mia'));
      });
      await state.setCollapsed('x', true);
      await start(tester);
      await tester.tap(find.text('Listen').last);
      await tester.pumpAndSettle();
      List<String> names(ListGroupKey g) =>
          [for (final l in state.data.listsIn(g)) l.name];
      const shop = (personId: null, categoryId: 'einkaufen');
      const school = (personId: null, categoryId: 'x');
      const mia = (personId: 'k', categoryId: null);

      /// Zieht [name] auf [onto], das erst beim Ziehen erscheinen kann.
      Future<void> drag(String name, String onto, {double dy = 0}) async {
        final g = await tester.startGesture(tester.getCenter(find.text(name)));
        await tester.pump(const Duration(milliseconds: 600));
        await g.moveBy(const Offset(0, 30));
        await tester.pump();
        await g.moveTo(tester.getCenter(find.text(onto).first) + Offset(0, dy));
        await tester.pump();
        await g.up();
        await tester.pumpAndSettle();
      }

      expect(find.text('Mia'), findsNothing);
      await drag('Angebote', 'Supermarkt', dy: -15);
      expect(names(shop), ['Angebote', 'Supermarkt', 'Drogeriemarkt']);
      await drag('Angebote', 'Supermarkt', dy: 15);
      expect(names(shop), ['Supermarkt', 'Angebote', 'Drogeriemarkt']);

      // Eine zugeklappte Gruppe geht dabei auf.
      await drag('Supermarkt', 'Schule');
      expect(names(school), ['Supermarkt']);
      expect(state.collapsed, isEmpty);
      expect(find.text('Supermarkt'), findsOneWidget);

      // Wer noch keine Liste hat, erscheint nur beim Ziehen.
      await drag('Angebote', 'Mia');
      expect(names(mia), ['Angebote']);
      await drag('Angebote', 'Ohne Kategorie');
      expect(names(ungrouped), ['Angebote']);
      expect(find.text('Mia'), findsNothing);
      final saved = await Repository().load();
      expect(saved.list('angebote')!.categoryId, isNull);

      // Verschwindet die Liste beim Ziehen, passiert nichts.
      final g = await tester
          .startGesture(tester.getCenter(find.text('Drogeriemarkt')));
      await tester.pump(const Duration(milliseconds: 600));
      await g.moveBy(const Offset(0, 30));
      await tester.pump();
      await state.update((d) => d.delete(d.list('drogeriemarkt')!));
      await tester.pump();
      await g.moveTo(tester.getCenter(find.text('Supermarkt')));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(names(school), ['Supermarkt']);
    });
  }

  testWidgets('Beim Ziehen am Rand rollt die Übersicht mit', (tester) async {
    init();
    await state.update((d) {
      for (var i = 10; i < 60; i++) {
        d.put(PlannerList(id: '$i', sort: i, name: 'Liste $i'));
      }
    });
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    final scroll = tester
        .state<ScrollableState>(find.ancestor(
            of: find.text('Liste 10'), matching: find.byType(Scrollable)))
        .position;
    final g = await tester.startGesture(tester.getCenter(find.text('Liste 10')));
    await tester.pump(const Duration(milliseconds: 600));
    final edge = tester.getRect(find.byType(ListsScreen)).bottom - 5;
    // Auch wenn der Finger dort stillhält und die Liste aus dem Bild ist.
    await g.moveTo(Offset(200, edge));
    for (var i = 0; i < 400; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(scroll.pixels, scroll.maxScrollExtent);
    final row = tester.getRect(find.text('Liste 55')).center;
    await g.moveTo(row);
    await tester.pump();
    // Rollt es unter dem ruhenden Finger weiter, gilt, was jetzt dort ist.
    scroll.jumpTo(scroll.pixels - 48 * 5);
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    final stopped = scroll.pixels;
    await tester.pump(const Duration(seconds: 1));
    expect(scroll.pixels, stopped);
    final ids = [for (final l in state.data.lists) l.id];
    expect(ids.first, '11');
    expect(ids.indexOf('10'), closeTo(ids.indexOf('50'), 1));
  });

  testWidgets('Listen lange drücken: zweiter Finger, kleines Zittern',
      (tester) async {
    init();
    await state.update(ListsScreen.addExamples);
    await state.update(
        (d) => d.put(const Child(id: 'k', sort: 1, name: 'Mia', color: 0)));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    List<String> order() => [for (final l in state.data.lists) l.id];

    // Ein zweiter Finger beendet das Ziehen nicht und hält es nicht fest.
    final a = await tester.startGesture(tester.getCenter(find.text('Angebote')),
        pointer: 71);
    await tester.pump(const Duration(milliseconds: 200));
    final b = await tester
        .startGesture(tester.getCenter(find.text('Einkaufen')), pointer: 72);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Mia'), findsOneWidget);
    await b.cancel();
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsNothing);
    await a.moveTo(
        tester.getCenter(find.text('Supermarkt')) - const Offset(0, 15));
    await tester.pump();
    await a.up();
    await tester.pumpAndSettle();
    expect(find.text('Mia'), findsNothing);
    expect(order(), ['angebote', 'supermarkt', 'drogeriemarkt']);

    // Knapp auf die nächste Zeile gerutscht: nur die Auswahl, kein Verschieben.
    final g = await tester.startGesture(
        tester.getCenter(find.text('Angebote')) + const Offset(0, 19));
    await tester.pump(const Duration(milliseconds: 600));
    await g.moveBy(const Offset(0, 10));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsOneWidget);
    expect(order(), ['angebote', 'supermarkt', 'drogeriemarkt']);
  });

  testWidgets('Listen ohne Ziehen verschieben', (tester) async {
    init();
    await state.update((d) {
      ListsScreen.addExamples(d);
      d.put(const Child(id: 'k', sort: 1, name: 'Mia'));
    });
    await start(tester);
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    List<String> shop() => [
          for (final l
              in state.data.listsIn((personId: null, categoryId: 'einkaufen')))
            l.id,
        ];
    await tap(find.text('Listen').last);
    // Lange drücken, ohne zu ziehen.
    await tester.longPress(find.text('Angebote'));
    await tester.pumpAndSettle();
    expect(find.text('Platz 3 von 3'), findsOneWidget);
    await tap(find.byTooltip('Nach oben'));
    expect(find.text('Platz 2 von 3'), findsOneWidget);
    await tap(find.byTooltip('Nach oben'));
    expect(shop(), ['angebote', 'supermarkt', 'drogeriemarkt']);
    await tap(find.byTooltip('Nach unten'));
    expect(shop(), ['supermarkt', 'angebote', 'drogeriemarkt']);
    await tap(find.text('Mia'));
    expect(find.text('„Angebote“ nach „Mia“ verschoben'), findsOneWidget);
    expect(state.data.list('angebote')!.personId, 'k');

    await tap(find.text('Supermarkt'));
    await tap(find.byTooltip('Mehr'));
    await tap(find.text('Liste verschieben'));
    await tap(find.widgetWithText(ListTile, 'Mia'));
    expect(state.data.listsOf('k').map((l) => l.id),
        ['angebote', 'supermarkt']);

    // Auf der Seite der Person lassen sie sich auch ziehen.
    await tap(find.byType(BackButton));
    await tap(find.text('Familie').last);
    await tap(find.widgetWithText(ListTile, 'Mia'));
    await tester.ensureVisible(find.text('Supermarkt'));
    await tester.pumpAndSettle();
    final to = tester.getCenter(find.text('Angebote')) - const Offset(0, 20);
    final g =
        await tester.startGesture(tester.getCenter(find.text('Supermarkt')));
    await tester.pump(const Duration(milliseconds: 600));
    await g.moveTo(to);
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(state.data.listsOf('k').map((l) => l.id),
        ['supermarkt', 'angebote']);
  });

  testWidgets('Listenübersicht wieder mit Karten', (tester) async {
    init();
    await state.update((d) {
      ListsScreen.addExamples(d);
      d.put(const PlannerList(id: 'o', sort: 9, name: 'Ohne Gruppe'));
    });
    await start(tester);
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Einstellungen').last);
    await tester.scrollUntilVisible(find.text('Kompakte Listenübersicht'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tap(find.text('Kompakte Listenübersicht'));
    expect(await Repository().loadFlag(Repository.kListCards), isTrue);

    await tap(find.text('Listen').last);
    expect(find.text('Nichts offen'), findsNWidgets(4));
    expect(find.text('Ohne Kategorie'), findsOneWidget);
    await tap(find.byTooltip('Einkaufen zuklappen'));
    expect(find.text('Supermarkt'), findsNothing);
    await tap(find.byTooltip('Einkaufen aufklappen'));
    expect(find.text('Supermarkt'), findsOneWidget);
  });

  testWidgets('Einkaufslisten anlegen, Eintrag hinzufügen, abhaken, löschen',
      (tester) async {
    init();
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einkaufslisten anlegen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supermarkt'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Eintrag hinzufügen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Milch');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(state.data.items.single.done, isTrue);
    // Erledigtes ist eingeklappt, bis man es antippt.
    expect(find.byType(Checkbox), findsNothing);
    expect(find.text('Alle löschen'), findsNothing);
    await tester.tap(find.text('Erledigt'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsOneWidget);
    await tester.tap(find.text('Alle löschen'));
    await tester.pumpAndSettle();
    expect(state.data.items, isEmpty);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(state.data.items.single.text, 'Milch');
    // Übersteht einen Neustart.
    expect((await Repository().load()).items.single.text, 'Milch');
  });

  testWidgets('Pling beim Abhaken, abschaltbar', (tester) async {
    init();
    final pling = _Pling();
    state = AppState(Repository(), AppData(), localOnly: true, pling: pling);
    await state.update((d) => d
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Heute'))
      ..put(ListItem(id: 'a', sort: 1, listId: 'l', text: 'Müll', due: today()))
      ..put(Chore(id: 'c', sort: 1, title: 'Saugen', points: 5, due: today())));
    await start(tester);
    Finder box(String label) => find.byWidgetPredicate(
        (w) => w is Checkbox && w.semanticLabel == '$label erledigt');
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(box('Müll'));
    expect(pling.count, 1);
    // Zurücknehmen bleibt still.
    await tap(box('Müll'));
    expect(state.data.items.single.done, isFalse);
    expect(pling.count, 1);
    await tap(box('Saugen'));
    expect(pling.count, 2);

    await tap(find.text('Einstellungen').last);
    final toggle = find.text('Pling beim Abhaken');
    await tester.scrollUntilVisible(toggle, 200,
        scrollable: find.byType(Scrollable).last);
    await tap(toggle);
    expect(state.plingOn, isFalse);
    // Übersteht einen Neustart.
    expect(await Repository().loadFlag(Repository.kPling, orElse: true),
        isFalse);
    await state.setDone(state.data.items.single, true);
    expect(pling.count, 2);
    // Beim Einschalten zur Probe.
    await tap(toggle);
    expect(pling.count, 3);
  });

  testWidgets('Akzentfarbe wählen', (tester) async {
    init();
    await start(tester);
    await tester.tap(find.text('Einstellungen').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Akzentfarbe'), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    ColorScheme scheme() =>
        Theme.of(tester.element(find.text('Akzentfarbe'))).colorScheme;
    final usual = scheme().primary;

    Future<void> pick(String name) async {
      await tester.ensureVisible(find.byTooltip(name));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(name));
      await tester.pumpAndSettle();
    }

    await pick('Rot');
    expect(state.accent, 0xE5575F);
    expect(scheme().primary, accentColor(Brightness.light, 0xE5575F));
    // Übersteht einen Neustart.
    expect(await Repository().loadAccent(), 0xE5575F);

    await pick('Eigene Farbe');
    await tester.drag(find.byType(Slider), const Offset(60, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.accent, isNotNull);
    expect(accentColors.map((c) => c.$2), isNot(contains(state.accent)));

    await pick('Blauviolett');
    expect(state.accent, isNull);
    expect(scheme().primary, usual);
    expect(await Repository().loadAccent(), isNull);
  });

  test('Jede Akzentfarbe bleibt lesbar', () {
    double contrast(Color a, Color b) {
      final l = [a.computeLuminance(), b.computeLuminance()]..sort();
      return (l[1] + 0.05) / (l[0] + 0.05);
    }

    for (final accent in [
      0x000000,
      0xFFFFFF,
      0xFFFF00,
      0x0000FF,
      for (final c in accentColors) c.$2,
    ]) {
      for (final b in Brightness.values) {
        final s = appTheme(b, accent).colorScheme;
        for (final (x, y) in [
          (s.primary, s.surface),
          (s.primary, s.surfaceContainerLow),
          (s.onPrimary, s.primary),
          (s.onSecondaryContainer, s.secondaryContainer),
        ]) {
          expect(contrast(x, y), greaterThanOrEqualTo(4.5),
              reason: '$accent $b $x $y');
        }
      }
    }
  });

  test('Emojis werden erkannt', () {
    for (final e in [...suggestedEmojis, '🇩🇪', '👍🏽', '1️⃣']) {
      expect(isEmoji(e), isTrue, reason: e);
    }
    for (final t in ['', 'a', '1', 'ä', '🍎🍎', 'burger', ...listIcons.keys]) {
      expect(isEmoji(t), isFalse, reason: t);
    }
  });

  testWidgets('Emoji als Icon einer Liste, eingegeben oder angetippt',
      (tester) async {
    init();
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Haushalt'));
    await start(tester);
    showEditor(tester.element(find.byType(Scaffold).first),
        ListEditor(list: state.data.list('l')));
    await tester.pumpAndSettle();
    Future<void> open() async {
      await tester.dragUntilVisible(find.byTooltip('Emoji wählen'),
          find.byType(ListView).last, const Offset(0, -100));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Emoji wählen'));
      await tester.pumpAndSettle();
    }

    await open();
    final field = find.widgetWithText(TextField, 'Anderes Emoji');
    await tester.enterText(field, 'abc');
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    expect(find.text('Bitte genau ein Emoji eingeben'), findsOneWidget);
    await tester.enterText(field, '🦥');
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    // Im Namensfeld so groß wie ein Symbol, obwohl dort mehr Platz ist.
    expect(
        tester
            .getSize(find
                .ancestor(
                    of: find.text('🦥').first, matching: find.byType(FittedBox))
                .first)
            .width,
        24);
    expect(find.text('🦥'), findsWidgets);
    await open();
    await tester.tap(find.text('🍔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.list('l')!.icon, '🍔');
    expect((await Repository().load()).list('l')!.icon, '🍔');
  });

  testWidgets('Früheres wird vorgeschlagen und mit einem Tippen eingetragen',
      (tester) async {
    init();
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Supermarkt'));
    for (final (i, t) in ['Brot', 'Milch', 'Hafermilch'].indexed) {
      final item = ListItem(id: t, sort: i, listId: 'l', text: t);
      await state.put(item);
      await state.delete(item);
    }
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supermarkt'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Eintrag hinzufügen'));
    await tester.pumpAndSettle();
    expect(find.byType(ActionChip), findsNWidgets(3));
    await tester.longPress(find.widgetWithText(ActionChip, 'Hafermilch'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ActionChip, 'Hafermilch'), findsNothing);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(find.byType(ActionChip), findsNWidgets(3));
    await tester.enterText(find.byType(TextField), 'mil');
    await tester.pumpAndSettle();
    expect(find.byType(ActionChip), findsNWidgets(2));
    // Doppelt getippt trägt nur einmal ein.
    final chip =
        tester.widget<ActionChip>(find.widgetWithText(ActionChip, 'Milch'));
    chip.onPressed!();
    chip.onPressed!();
    await tester.pumpAndSettle();
    expect(state.data.items.single.text, 'Milch');
    expect(find.widgetWithText(ActionChip, 'Milch'), findsNothing);
    expect(find.widgetWithText(ActionChip, 'Brot'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('Wiederholten Eintrag anlegen, ändern und abhaken',
      (tester) async {
    init();
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Haushalt'));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Haushalt').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Eintrag hinzufügen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wiederholen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Täglich'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Heute'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Müll');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    // Gilt nur für diesen einen Eintrag.
    expect(find.widgetWithText(InputChip, 'Wiederholen'), findsOneWidget);
    expect(state.data.items.single.repeat!.label, 'Täglich');

    await tester.tap(find.text('Müll'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Täglich').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Benutzerdefiniert'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tage'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wochen').last);
    await tester.pumpAndSettle();
    final other = today().weekday % 7 + 1;
    await tester.tap(find.text(ItemRepeat.dayNames[other - 1]));
    await tester.enterText(find.widgetWithText(TextField, 'Anzahl'), '');
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Fertig'))
            .onPressed,
        isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Anzahl'), '2');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fertig'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final repeat = state.data.items.single.repeat!;
    expect((repeat.unit, repeat.every), (RepeatUnit.week, 2));
    expect(repeat.weekdays, {today().weekday, other});

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(find.text('Müll'), findsOneWidget);
    await tester.tap(find.text('Erledigt'));
    await tester.pumpAndSettle();
    expect(find.text('Müll'), findsNWidgets(2));
    expect(state.data.items.where((i) => !i.done).single.due!.isAfter(today()),
        isTrue);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(state.data.items.single.done, isFalse);
  });

  testWidgets('Pause im Editor: verworfen oder inzwischen abgehakt',
      (tester) async {
    init();
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Haushalt'));
    final overdue = addDays(today(), -2);
    await state.put(ListItem(
        id: 'i',
        sort: 1,
        listId: 'l',
        text: 'Müll',
        due: overdue,
        repeat: ItemRepeat(RepeatUnit.week).startingAt(overdue)));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Haushalt').first);
    await tester.pumpAndSettle();
    Future<void> pause() async {
      await tester.tap(find.text('Müll'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bis zu einem Datum'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    await pause();
    await tester.tap(find.byTooltip('Pause entfernen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.items.single.due, overdue);
    expect(state.data.items.single.pause, isNull);

    await pause();
    await state.setDone(state.data.items.single, true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final done = state.data.items.firstWhere((i) => i.done);
    final next = state.data.items.firstWhere((i) => !i.done);
    expect((done.due, done.pause), (overdue, null));
    expect(next.pausedOn(today()), isTrue);
    expect(next.due, addDays(overdue, 7));
    // Auch im Kalender kein Haken, solange die Pause gilt.
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
            home: Scaffold(
                body: EntryTile(
                    entry: CalendarEntry.item(next, state.data.lists.single),
                    day: next.due!)))));
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byTooltip('Müll fortsetzen'), findsOneWidget);
  });

  testWidgets('Tägliches verschwindet beim Abhaken kurz', (tester) async {
    init();
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Haushalt'));
    await state.put(ListItem(
        id: 'i',
        sort: 1,
        listId: 'l',
        text: 'Müll',
        due: today(),
        repeat: ItemRepeat(RepeatUnit.day)));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Haushalt').first);
    await tester.pumpAndSettle();
    double height() => tester.getSize(find.byType(Reappear)).height;
    final usual = height();
    expect(usual, greaterThan(40));

    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(state.data.items.where((i) => !i.done).single.due,
        addDays(today(), 1));
    // Ohne Höhe zählt er für den Test als nicht sichtbar.
    expect(find.text('Müll'), findsNothing);
    await tester.pumpAndSettle();
    expect(height(), usual);

    // Zurückgenommen steht der alte sofort wieder da.
    await tester.tap(find.text('Rückgängig'));
    await tester.pump();
    await tester.pump();
    expect(state.data.items.single.due, today());
    expect(height(), usual);
  });

  testWidgets('Wiederholung pausieren und fortsetzen', (tester) async {
    init();
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Haushalt'));
    await state.put(ListItem(
        id: 'i',
        sort: 1,
        listId: 'l',
        text: 'Müll',
        due: today(),
        repeat: ItemRepeat(RepeatUnit.day)));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Haushalt').first);
    await tester.pumpAndSettle();
    for (final withDate in [true, false]) {
      await tester.tap(find.text('Müll'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(
          withDate ? 'Bis zu einem Datum' : 'Bis ich sie fortsetze'));
      await tester.pumpAndSettle();
      if (withDate) {
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(state.data.items.single.due,
          withDate ? addDays(today(), 1) : today());
      expect(find.byType(Checkbox), findsNothing);
      await tester.tap(find.byTooltip('Müll fortsetzen'));
      await tester.pumpAndSettle();
      expect(state.data.items.single.pause, isNull);
      expect(state.data.items.single.due, today());
      expect(find.byType(Checkbox), findsOneWidget);
    }
  });

  testWidgets('Persönliche Liste: Schloss, erst nach Rückfrage für alle',
      (tester) async {
    init();
    final list =
        PlannerList(id: newListId(Audience.personal), sort: 1, name: 'Geschenke');
    await state.put(list);
    await state.put(
        ListItem(id: 'i', sort: 1, listId: list.id, text: 'Halskette'));
    await state.put(ListItem(
        id: 'j', sort: 2, listId: list.id, text: 'Weg', done: true));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    await tester.tap(find.text('Geschenke'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Erledigt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alle löschen'));
    await tester.pumpAndSettle();
    expect(find.text('Rückgängig'), findsOneWidget);
    await tester.tap(find.byTooltip('Liste bearbeiten'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Familie').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abbrechen').last);
    await tester.pumpAndSettle();
    expect(state.data.lists.single.audience, Audience.personal);
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sichtbar machen'));
    await tester.pumpAndSettle();
    expect(state.data.lists.single.audience, Audience.family);
    // Es bezöge sich noch auf die alte Liste.
    expect(find.text('Rückgängig'), findsNothing);
    // Die Liste bleibt offen, obwohl sie umgezogen ist.
    expect(find.text('Halskette'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
  });

  testWidgets('„Zuletzt abgehakt“ und Suche öffnen die Liste aufgeklappt',
      (tester) async {
    init();
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Einkauf'));
    await state.put(const ListItem(
        id: 'i', sort: 1, listId: 'l', text: 'Milch', done: true, doneAt: 1));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Zuletzt abgehakt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Milch'));
    await tester.pumpAndSettle();
    expect(find.byType(DoneCheckbox), findsOneWidget);
    expect(find.text('Alle löschen'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Alles durchsuchen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'milch');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Liste „Einkauf“ öffnen'));
    await tester.pumpAndSettle();
    expect(find.text('Alle löschen'), findsOneWidget);
  });

  testWidgets('Die Suche in der Liste zeigt auch eingeklapptes Erledigtes',
      (tester) async {
    init();
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Einkauf'));
    await state.put(const ListItem(
        id: 'i', sort: 1, listId: 'l', text: 'Milch', done: true));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    expect(find.text('Milch'), findsNothing);
    await tester.tap(find.byTooltip('Liste durchsuchen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'mil');
    await tester.pumpAndSettle();
    expect(find.text('Milch'), findsOneWidget);
  });

  testWidgets('Der Hinweis nach dem Löschen verschwindet von selbst',
      (tester) async {
    init();
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Einkauf'));
    await state.put(const ListItem(
        id: 'i', sort: 1, listId: 'l', text: 'Milch', done: true));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Erledigt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alle löschen'));
    await tester.pumpAndSettle();
    expect(find.text('Rückgängig'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Rückgängig'), findsNothing);
  });

  testWidgets('Bilder am Eintrag: Vorschau, groß ansehen, entfernen',
      (tester) async {
    init();
    final images = MemoryImages();
    final item =
        const ListItem(id: 'i', sort: 1, listId: 'l', text: 'Milch');
    state = AppState(Repository(images: images), AppData(), localOnly: true);
    await state.update((d) {
      d
        ..put(const PlannerList(id: 'l', sort: 1, name: 'Supermarkt'))
        ..put(item);
      for (final color in [10, 200]) {
        final jpeg = img.encodeJpg(img.Image(width: 40, height: 30)
          ..clear(img.ColorRgb8(color, 0, 0)));
        final image = NewItemImage(base64Encode(jpeg))..addTo(d, item);
        images.contents.addAll(image.contents);
      }
    });
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supermarkt'));
    await tester.pumpAndSettle();
    // Bilder zeigt die Liste erst, wenn man es einschaltet.
    expect(find.textContaining('2 Bilder', findRichText: true), findsOneWidget);
    expect(find.byType(ImageThumb), findsNothing);
    await tester.tap(find.byTooltip('Liste bearbeiten'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
        find.text('Bilder in der Liste zeigen'), 100,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Bilder in der Liste zeigen'));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageThumb), findsNWidgets(2));

    await tester.tap(find.byType(ImageThumb).first);
    await tester.pumpAndSettle();
    expect(find.text('1 von 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Nächstes Bild'));
    await tester.pumpAndSettle();
    expect(find.text('2 von 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Schließen'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Milch'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byTooltip('Bild hinzufügen'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byTooltip('Bild entfernen').first);
    await tester.pumpAndSettle();
    expect(state.data.imagesOf(item), hasLength(2));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.imagesOf(item), hasLength(1));

    // Löschen und zurücknehmen bringt auch das Bild wieder.
    await tester.drag(find.text('Milch'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(state.data.imageParts, isEmpty);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(state.data.imagesOf(item), hasLength(1));
  });

  testWidgets('Merkliste: kein Haken, aus einem Punkt mehrere Aufgaben',
      (tester) async {
    init();
    final images = MemoryImages();
    const point = ListItem(
        id: 'i',
        sort: 1,
        listId: 'm',
        text: 'Regal',
        note: 'Eiche',
        links: ['https://example.org/regal']);
    state = AppState(Repository(images: images), AppData(), localOnly: true);
    await state.update((d) {
      d
        ..put(const PlannerList(id: 'm', sort: 1, name: 'Ideen'))
        ..put(const PlannerList(id: 'h', sort: 2, name: 'Haushalt'))
        ..put(const PlannerList(id: 'b', sort: 3, name: 'Baumarkt'))
        ..put(point);
      final jpeg = img.encodeJpg(img.Image(width: 40, height: 30));
      images.contents
          .addAll((NewItemImage(base64Encode(jpeg))..addTo(d, point)).contents);
    });
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ideen'));
    await tester.pumpAndSettle();
    expect(find.byType(DoneCheckbox), findsOneWidget);
    await tester.tap(find.byTooltip('Liste bearbeiten'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Merkliste'), 100,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Merkliste'));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.list('m')!.memo, isTrue);
    expect(find.byType(DoneCheckbox), findsNothing);
    expect(find.byType(PointMark), findsOneWidget);

    Future<void> openTask() async {
      await tester.tap(find.byTooltip('Aufgabe aus „Regal“ erstellen'));
      await tester.pumpAndSettle();
    }

    await openTask();
    // Die Merkliste selbst steht nicht zur Wahl.
    expect(find.widgetWithText(ChoiceChip, 'Ideen'), findsNothing);
    await tester.tap(find.text('Erstellen'));
    await tester.pumpAndSettle();
    expect(find.text('Bitte eine Liste wählen'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Haushalt'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Regal'), 'Regal ausmessen');
    await tester.tap(find.text('Erstellen'));
    await tester.pumpAndSettle();
    expect(find.text('Aufgabe steht auf „Haushalt“'), findsOneWidget);
    // Die zuletzt gewählte Liste ist vorgegeben, eine andere geht auch.
    await openTask();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Baumarkt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Erstellen'));
    await tester.pumpAndSettle();

    // Verschwindet die gewählte Liste, landet nichts still in einer anderen.
    await openTask();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Haushalt'));
    await tester.pumpAndSettle();
    final chosen = state.data.list('h')!;
    await state.put(
        const PlannerList(id: 'h', sort: 2, name: 'Haushalt', memo: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Erstellen'));
    await tester.pumpAndSettle();
    expect(find.text('Bitte eine Liste wählen'), findsOneWidget);
    await state.put(chosen);
    await tester.tap(find.byTooltip('Abbrechen'));
    await tester.pumpAndSettle();

    final first = state.data.itemsOf('h').single;
    final second = state.data.itemsOf('b').single;
    expect(first.text, 'Regal ausmessen');
    expect(second.text, 'Regal');
    for (final task in [first, second]) {
      expect(task.note, 'Eiche');
      expect(task.links, point.links);
      expect(state.data.imagesOf(task), hasLength(1));
    }
    expect(state.data.itemsOf('m').single.toJson(), point.toJson());
    // Die Bilder gehören der Aufgabe, nicht dem Punkt.
    await state.delete(point);
    // Früher Erledigtes steht fest.
    await state.put(const ListItem(
        id: 'x', sort: 9, listId: 'm', text: 'Alt', done: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Erledigt'));
    await tester.pumpAndSettle();
    expect(find.byType(DoneCheckbox), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Erledigt\nAlt')), findsOneWidget);
    expect(
        await state.loadImage(state.data.imagesOf(first).single), isNotNull);
  });

  testWidgets('Angebote eines Supermarkts auf die Einkaufsliste verschieben',
      (tester) async {
    init();
    await state.update((d) {
      d
        ..put(const PlannerList(id: 'a', sort: 1, name: 'Angebote', offers: true))
        ..put(const PlannerList(id: 'e', sort: 2, name: 'Einkaufen'));
      for (final (i, (text, store, until)) in [
        ('Butter', 'ALDI', null),
        ('Käse', 'ALDI', addDays(today(), 1)),
        ('Kaffee', 'ALDI', addDays(today(), -1)),
        ('Nudeln', 'Lidl', null),
      ].indexed) {
        d.put(ListItem(
            id: '$i',
            sort: i,
            listId: 'a',
            text: text,
            store: store,
            price: 199,
            validUntil: until));
      }
    });
    List<String> texts(String list) =>
        [for (final i in state.data.itemsOf(list)) i.text];
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Angebote'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byTooltip('Alle Angebote von ALDI verschieben'),
        matching: find.text('Verschieben')));
    await tester.pumpAndSettle();
    expect(find.text('2 Einträge verschieben nach'), findsOneWidget);
    await tester.tap(find.text('Einkaufen'));
    await tester.pumpAndSettle();
    expect(find.text('2 Einträge nach „Einkaufen“ verschoben'), findsOneWidget);
    expect(texts('e'), ['Butter', 'Käse']);
    expect(state.data.itemsOf('e').first.store, 'ALDI');
    // Abgelaufenes und andere Märkte bleiben.
    expect(texts('a'), ['Kaffee', 'Nudeln']);
    expect(find.byTooltip('Alle Angebote von ALDI verschieben'), findsNothing);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(texts('e'), isEmpty);
    expect(texts('a'), ['Butter', 'Käse', 'Kaffee', 'Nudeln']);
  });

  testWidgets('Preis hinter dem Angebot kommt ins Preisfeld', (tester) async {
    init();
    await state.update((d) => d
      ..put(const PlannerList(id: 'a', sort: 1, name: 'Angebote', offers: true))
      ..put(const PlannerList(id: 'e', sort: 2, name: 'Einkaufen'))
      ..put(const ListItem(
          id: 'k', sort: 1, listId: 'a', text: 'Kaffee', done: true))
      ..put(const ListItem(
          id: 'c', sort: 2, listId: 'a', text: 'Cola 1,5 l', done: true))
      ..put(const ListItem(
          id: 'm', sort: 3, listId: 'a', text: 'Milch 0,99', done: true)));
    List<(String, int?)> items(String list) => [
          for (final i in state.data.itemsOf(list))
            if (!i.done) (i.text, i.price)
        ];
    Future<void> open(String list) async {
      await tester.tap(find.text(list));
      await tester.pumpAndSettle();
      if (find.byTooltip('Hinzufügen').evaluate().isEmpty) {
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
      }
    }

    Future<void> type(String text) async {
      await tester.enterText(find.byType(TextField).last, text);
      await tester.pumpAndSettle();
    }

    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await open('Angebote');
    await type('Butter 1.99');
    await tester.tap(find.byTooltip('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(items('a'), [('Butter', 199)]);
    // Der Vorschlag bleibt trotz Preis stehen und übernimmt ihn.
    await type('Kaf 4,49');
    await tester.tap(find.widgetWithText(ActionChip, 'Kaffee'));
    await tester.pumpAndSettle();
    expect(items('a'), unorderedEquals([('Butter', 199), ('Kaffee', 449)]));

    // Die Größe ist kein Preis, und der alte Preis bleibt nicht im Text.
    await type('Cola 1,5');
    await tester.tap(find.widgetWithText(ActionChip, 'Cola 1,5 l'));
    await tester.pumpAndSettle();
    expect(items('a'), contains(('Cola 1,5 l', null)));
    await type('Milch 1,19');
    await tester.tap(find.widgetWithText(ActionChip, 'Milch 0,99'));
    await tester.pumpAndSettle();
    expect(items('a'), contains(('Milch', 119)));

    Future<void> edit(String from, String text, {String? price}) async {
      await tester.tap(find.text(from));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, from), text);
      if (price != null) {
        final field = find.widgetWithText(TextField, 'Preis');
        await tester.ensureVisible(field);
        await tester.enterText(field, price);
      }
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
    }

    await edit('Butter', 'Butter 2,49 €');
    expect(items('a'), contains(('Butter', 249)));
    // Preisfeld selbst geleert: Der Text bleibt, wie er ist.
    await edit('Butter', 'Butter 1,5', price: '');
    expect(items('a'), contains(('Butter 1,5', null)));
    await edit('Butter 1,5', 'Gute Butter 1,5');
    expect(items('a'), contains(('Gute Butter 1,5', null)));

    await tester.tap(find.byTooltip('Eingabe schließen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await open('Einkaufen');
    await type('Butter 1,99');
    await tester.tap(find.byTooltip('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(items('e'), [('Butter 1,99', null)]);
  });

  testWidgets('Tags einschalten, vergeben, gruppieren, entfernen',
      (tester) async {
    init();
    await state.update((d) => d
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Supermarkt'))
      ..put(const PlannerList(
          id: 'z', sort: 2, name: 'Haus', tagged: true))
      ..addTag('z', 'Bad')
      ..put(const ListItem(id: 'm', sort: 1, listId: 'l', text: 'Milch')));
    ListItem item(String text) =>
        state.data.items.singleWhere((i) => i.text == text);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> newTag(String name) async {
      await tap(find.widgetWithText(ActionChip, 'Neuer Tag'));
      await tester.enterText(find.widgetWithText(TextField, 'Name').last, name);
      await tester.tap(find.text('Übernehmen'));
      await tester.pumpAndSettle();
    }

    await start(tester);
    await tap(find.text('Listen').last);
    await tap(find.text('Supermarkt'));
    await tap(find.byTooltip('Liste bearbeiten'));
    await tap(find.widgetWithText(SwitchListTile, 'Tags'));
    await newTag('Obst');
    // Legt inzwischen jemand anderes einen an, bleibt er.
    await state.update((d) => d.addTag('l', 'Brot'));
    await tap(find.text('Speichern'));
    expect(state.data.tagsOf('l'), ['Brot', 'Obst']);
    // Ohne vergebene Tags keine Überschrift.
    expect(find.text('Ohne Tag'), findsNothing);

    await tap(find.byTooltip('Eintrag hinzufügen'));
    expect(find.widgetWithText(ChoiceChip, 'Bad'), findsNothing);
    await tap(find.widgetWithText(ChoiceChip, 'Obst'));
    await tester.enterText(
        find.widgetWithText(TextField, 'Eintrag mit „Obst“ hinzufügen'),
        'Äpfel');
    await tap(find.byTooltip('Hinzufügen'));
    expect(item('Äpfel').tag, 'Obst');
    expect(find.text('Ohne Tag'), findsOneWidget);
    await newTag('  Tief  kühl ');
    expect(state.data.tagsOf('l'), ['Brot', 'Obst', 'Tief kühl']);
    expect(find.text('Eintrag mit „Tief kühl“ hinzufügen'), findsOneWidget);
    await tap(find.byTooltip('Eingabe schließen'));

    // Neuer Tag beim Bearbeiten.
    await tap(find.text('Milch'));
    await newTag('Kühlregal');
    expect(state.data.tagNamed('l', 'Kühlregal'), isNull);
    await tap(find.text('Speichern'));
    expect(item('Milch').tag, 'Kühlregal');
    expect(state.data.tagsOf('l'), contains('Kühlregal'));

    // Alle eines Tags verschieben; er gilt dort nicht.
    await tap(find.descendant(
        of: find.byTooltip('Alle Einträge mit „Obst“ verschieben'),
        matching: find.text('Verschieben')));
    await tap(find.text('Haus'));
    expect(item('Äpfel').listId, 'z');
    expect(state.data.tagsOf('z'), ['Bad']);
    await tap(find.text('Rückgängig'));
    expect(find.byTooltip('Alle Einträge mit „Obst“ verschieben'),
        findsOneWidget);

    // Icon geben, ändern lassen und wieder entfernen.
    await tap(find.byTooltip('Liste bearbeiten'));
    await tap(find.byTooltip('Icon für „Obst“ wählen'));
    await tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.byTooltip('Essen')));
    await tap(find.byTooltip('Icon für „Brot“ wählen'));
    await tap(find.text('Abbrechen').last);
    await tap(find.text('Speichern'));
    expect(state.data.tagIcon('l', 'Obst'), 'food');
    expect(state.data.tagIcon('l', 'Brot'), isNull);
    expect(find.byIcon(listIcons['food']!.$1), findsOneWidget);
    await tap(find.byTooltip('Liste bearbeiten'));
    await tap(find.byTooltip('Icon für „Obst“ wählen'));
    await tap(find.text('Ohne Icon'));
    await tap(find.text('Speichern'));
    expect(state.data.tagIcon('l', 'Obst'), isNull);

    // Entfernen und ausschalten lassen die Einträge stehen.
    await tap(find.byTooltip('Liste bearbeiten'));
    await tap(find.byTooltip('Tag „Obst“ entfernen'));
    await tap(find.text('Speichern'));
    expect(state.data.tagsOf('l'), isNot(contains('Obst')));
    expect(find.text('Äpfel'), findsOneWidget);
    expect(find.text('Obst'), findsNothing);
    await tap(find.byTooltip('Liste bearbeiten'));
    await tap(find.widgetWithText(SwitchListTile, 'Tags'));
    await tap(find.text('Speichern'));
    expect(find.text('Kühlregal'), findsNothing);
    expect(find.text('Milch'), findsOneWidget);
  });

  testWidgets('Beim Verschieben stehen die Tags der neuen Liste zur Wahl',
      (tester) async {
    init();
    await state.update((d) => d
      ..put(const PlannerList(
          id: 'l', sort: 1, name: 'Markt', tagged: true))
      ..addTag('l', 'Obst')
      ..put(const PlannerList(
          id: 'z', sort: 2, name: 'Haus', tagged: true))
      ..addTag('z', 'Bad')
      ..put(const ListItem(
          id: 'i', sort: 1, listId: 'l', text: 'Seife', tag: 'Obst')));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Markt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Seife'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PickerField, 'Markt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Haus'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Obst'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Bad'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final item = state.data.items.single;
    expect((item.listId, item.tag), ('z', 'Bad'));
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    final back = state.data.items.single;
    expect((back.listId, back.tag), ('l', 'Obst'));

    // Neuer Tag hier, danach die andere Liste: Er gilt nach „Rückgängig“.
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.tap(find.text('Seife'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, 'Neuer Tag'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Neu');
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PickerField, 'Markt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Haus'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Neu'), findsNothing);
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.tagsOf('z'), ['Bad']);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(state.data.tagOf(state.data.items.single), 'Neu');
    expect(state.data.tagsOf('l'), ['Neu', 'Obst']);
  });

  testWidgets('Eintrag verschieben: lange drücken oder beim Bearbeiten',
      (tester) async {
    init();
    final personal = newListId(Audience.personal);
    await state.update((d) => d
      ..put(PlannerList(id: personal, sort: 1, name: 'Meins'))
      ..put(const PlannerList(id: 'l', sort: 2, name: 'Haushalt'))
      ..put(ListItem(id: 'i', sort: 1, listId: personal, text: 'Lampe')));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Meins'));
    await tester.pumpAndSettle();
    // Erst nach Rückfrage, wenn es dann mehr Leute sehen.
    await tester.longPress(find.text('Lampe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Haushalt').first);
    await tester.pumpAndSettle();
    expect(find.text('Die ganze Familie sieht dann „Lampe“.'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(state.data.items.single.listId, personal);

    // Beim Bearbeiten, zusammen mit einer Änderung, in eine neue Liste.
    await tester.tap(find.text('Lampe'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Lampe'), 'Stehlampe');
    await tester.tap(find.widgetWithText(PickerField, 'Meins'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Neue Liste'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Name'), 'Wohnzimmer');
    await tester.tap(find.text('Speichern').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(PickerField, 'Wohnzimmer'), findsOneWidget);
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sichtbar machen'));
    await tester.pumpAndSettle();
    final item = state.data.items.single;
    expect(item.text, 'Stehlampe');
    expect(state.data.list(item.listId)!.name, 'Wohnzimmer');
    expect(find.text('„Stehlampe“ nach „Wohnzimmer“ verschoben'),
        findsOneWidget);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();

    // Erst ein Teil des Bildes ist angekommen: noch nicht verschieben.
    final back = state.data.items.single;
    await state.put(ItemImagePart(
        id: 'b.0',
        sort: 1,
        listId: personal,
        series: back.series,
        count: 2,
        file: 'b.0'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Stehlampe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Haushalt').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sichtbar machen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Einige Bilder fehlen'), findsOneWidget);
    expect(state.data.items.single.listId, personal);

    // Verschiebt ihn jemand, während er hier offen ist, entsteht kein zweiter.
    await tester.tap(find.text('Stehlampe'));
    await tester.pumpAndSettle();
    await state.update((d) => d.moveItems([back.id], 'l'));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.items.single.listId, 'l');
    expect(find.textContaining('inzwischen jemand verschoben'), findsWidgets);
  });

  testWidgets('Lässt sich ein Bild nicht speichern, bleibt die Eingabe',
      (tester) async {
    init();
    state = AppState(Repository(images: BrokenImages()), AppData(),
        localOnly: true);
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Supermarkt'));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supermarkt'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Eintrag hinzufügen'));
    await tester.pumpAndSettle();
    FilePickerPlatform.instance = FakePicker(
        img.encodePng(img.Image(width: 4, height: 4)));
    await tester.ensureVisible(find.text('Bild'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bild'));
    // Das Verkleinern läuft außerhalb der Zeit des Tests.
    for (var i = 0; i < 50 && find.text('1 Bild').evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(find.text('1 Bild'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Milch');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(state.data.items, isEmpty);
    expect(find.textContaining('Speicher voll'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Milch'), findsOneWidget);
    expect(find.text('1 Bild'), findsOneWidget);
  });

  testWidgets('Unteraufgaben anlegen, abhaken und ändern', (tester) async {
    init();
    await state.update((d) => d
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Haus'))
      ..put(ListItem(
          id: 'i', sort: 1, listId: 'l', text: 'Kuchen', due: today(),
          repeat: ItemRepeat(RepeatUnit.week, weekdays: [today().weekday]))));
    await start(tester);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    List<(String, bool)> steps([String id = 'i']) => [
          for (final s in (state.data.table(Kind.item)[id] as ListItem).steps)
            (s.text, s.done),
        ];
    await tap(find.text('Listen').last);
    await tap(find.text('Haus'));
    await tap(find.text('Kuchen'));
    final field = find.widgetWithText(TextField, 'Unteraufgabe hinzufügen');
    await tester.enterText(field, 'Eier');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    // Noch in der Eingabe, zählt aber mit.
    await tester.enterText(field, 'Mehl');
    await tap(find.text('Speichern'));
    expect(steps(), [('Eier', false), ('Mehl', false)]);

    await tap(find.text('0 von 2'));
    await tap(find.text('Mehl'));
    expect(steps(), [('Eier', false), ('Mehl', true)]);
    expect(find.text('1 von 2'), findsOneWidget);

    // Während des Bearbeitens hakt jemand anderes ab.
    await tap(find.text('Kuchen'));
    final eggs = (state.data.items.single).steps.first.id;
    await state.update((d) => d.setStepDone('i', eggs, true));
    await tester.enterText(find.widgetWithText(TextField, 'Mehl'), 'Zucker');
    await tap(find.text('Speichern'));
    expect(steps(), [('Eier', true), ('Zucker', true)]);

    await state.setDone(state.data.items.single, true);
    expect(steps(), [('Eier', true), ('Zucker', true)]);
    expect(steps('i~1'), [('Eier', false), ('Zucker', false)]);
    await state.setDone(state.data.items.first, false);
    expect(state.data.items, hasLength(1));
    await tester.pumpAndSettle(const Duration(seconds: 2));

    await tap(find.text('Kuchen'));
    await tap(find.byTooltip('Unteraufgabe entfernen').first);
    await tap(find.text('Speichern'));
    expect(steps(), [('Zucker', true)]);
  });

  testWidgets('Zu lange Einträge mit Unteraufgaben werden nicht gespeichert',
      (tester) async {
    init();
    await state.update((d) => d
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Haus'))
      ..put(ListItem(id: 'i', sort: 1, listId: 'l', text: 'Kuchen', steps: [
        for (var n = 0; n < 98; n++) ItemStep(id: 's$n', text: 'x' * 500),
      ])));
    await start(tester);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Haus'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kuchen'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Kuchen').last, 'Torte');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Der Eintrag ist zu lang'), findsWidgets);
    expect(state.data.items.single.text, 'Kuchen');
  });

  testWidgets('Listen importieren und exportieren', (tester) async {
    init();
    await state.update(ListsScreen.addExamples);
    final picker = FakePicker(
        utf8.encode('🎒Schule\n\n  ❏ Hefte\n  ❏ Kleber ✭\n  ✔ Stifte\n'),
        name: 'Data.txt');
    FilePickerPlatform.instance = picker;
    await start(tester);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Listen').last);
    await tap(find.byTooltip('Mehr'));
    await tap(find.text('Listen importieren'));
    // Der gewählte Name bleibt, wenn sich der Text darunter ändert.
    final paste = find.byType(TextField).last;
    await tester.enterText(paste, '- Lineal');
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Büro');
    await tester.enterText(
        find.widgetWithText(TextField, '- Lineal'), '- Locher');
    await tester.pumpAndSettle();
    expect(find.text('Büro'), findsOneWidget);
    await tap(find.text('Datei wählen'));
    expect(find.text('Büro'), findsNothing);
    expect(find.text('Erkannt: Microsoft To Do'), findsOneWidget);
    expect(find.text('3 Einträge, 1 erledigt'), findsOneWidget);
    await tap(find.text('Einkaufen').last);
    await tap(find.widgetWithText(FilledButton, 'Importieren'));
    expect(find.text('3 Einträge importiert'), findsOneWidget);
    expect(find.text('Einkaufen · 3 Einträge'), findsOneWidget);
    final list = state.data.lists.last;
    expect((list.name, list.icon, list.categoryId),
        ('Schule', '🎒', 'einkaufen'));
    expect(state.data.itemsOf(list.id).map((i) => (i.text, i.done, i.tag)),
        [('Hefte', false, null), ('Kleber', false, 'Wichtig'),
          ('Stifte', true, null)]);

    // Von dort geht es gleich in die Liste.
    await tap(find.text('Schule').last);
    await tap(find.byTooltip('Mehr'));
    await tap(find.text('Liste exportieren'));
    await tap(find.text('Speichern'));
    expect(find.text('Datei gespeichert'), findsOneWidget);
    final file = picker.saved.entries.single;
    expect(file.key, 'Schule ${formatDay(today())}.json');
    expect(utf8.decode(file.value), contains('"text": "Kleber"'));

    // Eingefügter Text in die geöffnete Liste, dann doch nicht.
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).last))
        .removeCurrentSnackBar();
    await tap(find.byTooltip('Mehr'));
    await tap(find.text('Einträge importieren'));
    await tap(find.widgetWithText(FilledButton, 'Importieren'));
    expect(find.textContaining('Bitte eine Datei wählen'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '- Lineal');
    await tester.pumpAndSettle();
    expect(find.text('1 Eintrag kommt in „Schule“ (Einkaufen).'),
        findsOneWidget);
    await tap(find.widgetWithText(FilledButton, 'Importieren'));
    expect(state.data.itemsOf(list.id), hasLength(4));
    await tap(find.text('Import rückgängig machen'));
    expect(state.data.itemsOf(list.id), hasLength(3));
    expect(find.text('Import zurückgenommen'), findsOneWidget);
  });

  testWidgets('Ziel des Imports: Gruppe und Person, danach was wegfiel',
      (tester) async {
    init();
    await state.update((d) => d
      ..put(const ListCategory(id: 'k', sort: 1, name: 'Schule'))
      ..put(const Child(id: 'mia', sort: 1, name: 'Mia'))
      ..put(const Child(id: 'tom', sort: 2, name: 'Tom'))
      ..put(const PlannerList(id: 'a', sort: 1, name: 'Packen'))
      ..put(const PlannerList(
          id: 'b', sort: 2, name: 'Packen', categoryId: 'k'))
      ..put(const PlannerList(
          id: 'c', sort: 3, name: 'Packen', personId: 'mia')));
    FilePickerPlatform.instance = FakePicker(
        utf8.encode(jsonEncode({
          'format': 'tarno-link/lists',
          'version': 1,
          'lists': [
            {
              'name': 'Neu',
              'items': [
                {'text': 'Hefte', 'due': '2027-01-05', 'people': ['Lea']},
                {'text': 'Stifte', 'done': true},
              ],
            },
          ],
        })),
        name: 'a.json');
    await start(tester);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Listen').last);
    await tap(find.byTooltip('Mehr'));
    await tap(find.text('Listen importieren'));
    await tap(find.text('Datei wählen'));
    expect(find.text('1 Termin'), findsOneWidget);
    expect(find.text('Neue Liste „Neu“ mit 2 Einträgen.'), findsOneWidget);

    await tap(find.text('Wohin?'));
    final dialog = find.byType(SimpleDialog);
    Finder inDialog(String text) =>
        find.descendant(of: dialog, matching: find.text(text));
    expect(inDialog('Packen'), findsNWidgets(3));
    for (final group in ['Ohne Kategorie', 'Schule', 'Mia']) {
      expect(inDialog(group), findsOneWidget);
    }
    // Ohne Listen auch keine Überschrift.
    expect(inDialog('Tom'), findsNothing);
    await tap(inDialog('Packen').last);
    expect(find.text('Packen · Mia'), findsOneWidget);
    await tap(find.text('Erledigte mitnehmen'));
    expect(find.text('1 Eintrag kommt in „Packen“ (Mia).'), findsOneWidget);

    await tap(find.widgetWithText(FilledButton, 'Importieren'));
    expect(find.text('1 Eintrag importiert'), findsOneWidget);
    expect(find.text('Mia · 1 Eintrag'), findsOneWidget);
    expect(find.text('1 erledigter Eintrag blieb weg.'), findsOneWidget);
    expect(find.textContaining('keine Person mit dem Namen Lea'),
        findsOneWidget);
    await tap(find.text('Fertig'));
    expect(state.data.itemsOf('c').single.text, 'Hefte');

    // Zweimal getippt schließt trotzdem nur den Import.
    await tap(find.byTooltip('Mehr'));
    await tap(find.text('Listen importieren'));
    await tap(find.text('Datei wählen'));
    await tap(find.widgetWithText(FilledButton, 'Importieren'));
    expect(state.data.lists, hasLength(4));
    final undo = find.text('Import rückgängig machen');
    await tester.tap(undo);
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(state.data.lists, hasLength(3));
    expect(find.byTooltip('Neue Liste'), findsOneWidget);

    // Geschlossen, während er noch läuft: Der Hinweis steht dann unten.
    await tap(find.byTooltip('Mehr'));
    await tap(find.text('Listen importieren'));
    await tap(find.text('Datei wählen'));
    await tester.tap(find.widgetWithText(FilledButton, 'Importieren'));
    await tester.tap(find.byTooltip('Abbrechen'));
    await tester.pumpAndSettle();
    expect(state.data.lists, hasLength(4));
    expect(find.textContaining('2 Einträge importiert. Hier gibt es keine'),
        findsOneWidget);
    expect(find.text('Rückgängig'), findsOneWidget);
  });

  testWidgets('Ohne Konto erst die Anmeldung, Eingaben werden geprüft',
      (tester) async {
    init();
    state = AppState(Repository(), AppData());
    await start(tester);
    expect(find.text('Kalender'), findsNothing);
    await tester.tap(find.text('Einladung annehmen'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Einladungslink oder Code'), 'kaputt');
    await tester.scrollUntilVisible(find.text('Familie beitreten'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Familie beitreten'));
    await tester.pumpAndSettle();
    expect(find.text('Bitte die Adresse des Servers angeben'), findsOneWidget);
    await tester.scrollUntilVisible(
        find.text('Das ist keine gültige Einladung'), -200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ohne Konto auf diesem Gerät nutzen'));
    await tester.pumpAndSettle();
    expect(find.text('Kalender'), findsOneWidget);
  });

  testWidgets('Kalender zeigt Überfälliges, bis es abgehakt ist',
      (tester) async {
    init();
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Haushalt'));
    await state.put(ListItem(
        id: 'i',
        sort: 1,
        listId: 'l',
        text: 'Müll rausbringen',
        due: addDays(today(), -40)));
    await start(tester);
    expect(find.text('Überfällig (1)'), findsOneWidget);
    expect(find.text('Müll rausbringen'), findsOneWidget);
    await tester.tap(find.text('Überfällig (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Müll rausbringen'), findsNothing);
    await tester.tap(find.text('Überfällig (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(state.data.items.single.done, isTrue);
    expect(find.textContaining('Überfällig'), findsNothing);
  });

  testWidgets('Von viel Überfälligem erst nur das Älteste', (tester) async {
    init();
    await state.put(const PlannerList(id: 'l', sort: 1, name: 'Haushalt'));
    for (var n = 1; n <= 5; n++) {
      await state.put(ListItem(
          id: 'i$n',
          sort: n,
          listId: 'l',
          text: 'Alt $n',
          due: addDays(today(), -40 - n)));
    }
    await start(tester);
    expect(find.text('Alt 3'), findsOneWidget);
    expect(find.text('Alt 2'), findsNothing);
    await tester.scrollUntilVisible(find.text('Alle 5 anzeigen'), 100,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('Alle 5 anzeigen'));
    await tester.pumpAndSettle();
    expect(find.text('Alt 2'), findsOneWidget);
  });

  testWidgets('Termin in eigenem Abstand wiederholen', (tester) async {
    init();
    final day = today();
    await start(tester);
    showEditor(tester.element(find.byType(NavigationBar)), EventEditor(day: day));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Titel'), 'Putzhilfe');
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Einmalig'));
    await tap(find.text('Benutzerdefiniert'));
    await tester.enterText(find.widgetWithText(TextField, 'Anzahl'), '5');
    await tester.pumpAndSettle();
    await tap(find.text('Fertig'));
    expect(find.text('Alle 5 Wochen'), findsOneWidget);
    await tap(find.text('Speichern'));
    final event = state.data.events.single;
    expect([
      for (final o in occurrences(event, day, addDays(day, 70))) o.firstDay,
    ], [day, addDays(day, 35), addDays(day, 70)]);

    // Ein anderer Wochentag verschiebt den Beginn.
    showEditor(
        tester.element(find.byType(NavigationBar)), EventEditor(event: event));
    await tester.pumpAndSettle();
    await tap(find.text('Alle 5 Wochen').last);
    await tap(find.text('Benutzerdefiniert'));
    final next = addDays(day, 1);
    Finder weekday(DateTime d) => find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(ItemRepeat.dayNames[d.weekday - 1]));
    await tap(weekday(day));
    await tap(weekday(next));
    await tap(find.text('Fertig'));
    await tap(find.text('Speichern'));
    expect(dayOf(state.data.events.single.start), next);
    expect(state.data.events.single.repeat!.label, 'Alle 5 Wochen');
  });

  testWidgets('Einzelne Wiederholung löschen lässt die anderen stehen',
      (tester) async {
    init();
    final day = today();
    final event = CalendarEvent(
        id: 'e',
        sort: 1,
        title: 'Turnen',
        start: day,
        end: day,
        allDay: true,
        repeat: ItemRepeat(RepeatUnit.day));
    await state.put(event);
    await start(tester);
    expect(find.text('Turnen'), findsOneWidget);
    showEditor(
        tester.element(find.text('Turnen')),
        EventEditor(
            event: event, occurrence: occurrences(event, day, day).single));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Nur am'));
    await tester.pumpAndSettle();
    expect(entriesBetween(state.data, day, day), isEmpty);
    expect(entriesBetween(state.data, addDays(day, 1), addDays(day, 2)),
        hasLength(2));
  });

  testWidgets('Neue Termine melden: eigener Schalter, nur mit Erlaubnis',
      (tester) async {
    init();
    final notifier = _Permission();
    final state = AppState(Repository(images: MemoryImages()), AppData(),
        notifier: notifier);
    addTearDown(state.dispose);
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: state,
        child: const MaterialApp(home: Scaffold(body: NotifyTiles()))));
    final events = find.text('Wenn jemand einen Termin einträgt');
    await tester.tap(events);
    await tester.pumpAndSettle();
    expect(state.notifyEvents, isFalse);
    expect(find.textContaining('nicht erlaubt'), findsOneWidget);
    notifier.granted = true;
    await tester.tap(events);
    await tester.pumpAndSettle();
    expect((state.notifyEvents, state.notify), (true, false));
    // In einem anderen Tab eingeschaltet, bleibt das andere an.
    final repo = Repository(images: MemoryImages());
    await repo.saveFlag(Repository.kNotify, true);
    await tester.tap(events);
    await tester.pumpAndSettle();
    expect(await repo.loadFlag(Repository.kNotify), isTrue);
    await tester.tap(events);
    await tester.pumpAndSettle();
    expect(await Repository(images: MemoryImages())
        .loadFlag(Repository.kNotifyEvents), isTrue);
  });

  testWidgets('Termin ändern: Wer ihn eingetragen hat, bleibt stehen',
      (tester) async {
    init();
    final event = CalendarEvent(
        id: 'e',
        sort: 1,
        title: 'Turnen',
        start: today(),
        end: today(),
        allDay: true,
        by: 'anna');
    await state.put(event);
    await start(tester);
    showEditor(tester.element(find.text('Turnen')), EventEditor(event: event));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Titel'), 'Schwimmen');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final saved = state.data.event('e')!;
    expect((saved.title, saved.by), ('Schwimmen', 'anna'));
  });

  testWidgets('Einträge Personen zuordnen, beim Anlegen und danach',
      (tester) async {
    init();
    await state.update((d) => d
      ..put(const Child(id: 'k', sort: 1, name: 'Mia'))
      ..put(const Member(id: 'a', sort: 1, name: 'Anna'))
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Aufgaben')));
    await start(tester);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Listen').last);
    await tap(find.text('Aufgaben'));
    await tap(find.byTooltip('Eintrag hinzufügen'));
    await tester.scrollUntilVisible(
        find.widgetWithText(InputChip, 'Person'), 100,
        scrollable: find
            .ancestor(
                of: find.widgetWithText(InputChip, 'Termin'),
                matching: find.byType(Scrollable))
            .first);
    await tap(find.widgetWithText(InputChip, 'Person'));
    await tap(find.widgetWithText(FilterChip, 'Mia'));
    await tap(find.text('Übernehmen'));
    expect(find.widgetWithText(InputChip, 'Mia'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Müll rausbringen');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(state.data.items.single.personIds, ['k']);
    expect(find.byTooltip('Für Mia'), findsOneWidget);
    // Gilt nur für diesen einen Eintrag.
    expect(find.widgetWithText(InputChip, 'Mia'), findsNothing);

    await tap(find.text('Müll rausbringen'));
    await tap(find.widgetWithText(FilterChip, 'Anna'));
    await tap(find.text('Speichern'));
    expect(state.data.items.single.personIds, ['k', 'a']);
    expect(find.byTooltip('Für Mia, Anna'), findsOneWidget);

    // Schließt erst die Eingabe, dann die Liste.
    for (var i = 0; i < 2; i++) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    await tap(find.text('Familie').last);
    await tap(find.text('Anna'));
    expect(find.text('Einträge ohne Termin'), findsOneWidget);
    await tap(find.byType(Checkbox));
    expect(state.data.items.single.done, isTrue);
    expect(find.text('Einträge ohne Termin'), findsNothing);
  });

  testWidgets('Zugeordnete Einträge auf schmalen Bildschirmen, Unbekannte bleiben',
      (tester) async {
    init();
    await state.update((d) {
      for (final (i, id) in ['a', 'b', 'c', 'e'].indexed) {
        d.put(Member(id: id, sort: i, name: 'Name $id'));
      }
      d
        ..put(const PlannerList(
            id: 'l', sort: 1, name: 'Angebote', offers: true))
        ..put(const ListItem(
            id: 'i',
            sort: 1,
            listId: 'l',
            text: 'Tee',
            price: 1299,
            links: ['https://example.org'],
            personIds: ['a', 'b', 'c', 'e', 'fehlt']));
    });
    await start(tester);
    tester.view.physicalSize = const Size(340, 850);
    await tester.tap(find.text('Listen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Angebote'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text('Tee')).height, lessThan(30));
    expect(tester.takeException(), isNull);

    // Die Person ist noch nicht abgeglichen.
    await tester.tap(find.text('Tee'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.items.single.personIds, ['a', 'b', 'c', 'e', 'fehlt']);
  });

  testWidgets('Termin für ein Elternteil anlegen und danach filtern',
      (tester) async {
    init();
    await state.update((d) => d
      ..put(const Child(id: 'k', sort: 1, name: 'Mia'))
      ..put(const Member(id: 'a', sort: 1, name: 'Anna'))
      ..put(const Member(id: 'b', sort: 2, name: 'Ben'))
      ..put(const Member(id: 'm', sort: 3, name: 'Mias Konto', childId: 'k'))
      ..put(const Member(id: 'o', sort: 4, name: 'Oskar', childRole: true))
      ..put(const Member(id: 'w', sort: 5, name: 'Weg', removed: true)));
    await start(tester);
    // Gefiltert nach Anna ist sie im neuen Termin schon gewählt.
    await tester.tap(find.widgetWithText(ChoiceChip, 'Anna'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Neuer Termin'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilterChip, 'Ben'), findsOneWidget);
    // Konten ohne Kind stehen von selbst zur Wahl, auch Kinderkonten.
    expect(find.widgetWithText(FilterChip, 'Oskar'), findsOneWidget);
    for (final other in ['Mias Konto', 'Weg']) {
      expect(find.text(other), findsNothing);
    }
    await tester.enterText(find.widgetWithText(TextField, 'Titel'), 'Zahnarzt');
    await tester.tap(find.widgetWithText(FilterChip, 'Mia'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.events.single.parentIds, ['a']);
    expect(state.data.events.single.childIds, ['k']);
    expect(find.byTooltip('Anna'), findsOneWidget);
    for (final (chip, shown) in [('Familie', 0), ('Ben', 0), ('Mia', 1)]) {
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, chip));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, chip));
      await tester.pumpAndSettle();
      expect(find.text('Zahnarzt'), findsNWidgets(shown), reason: chip);
    }
  });

  testWidgets('Termin: Dauer per Schnellauswahl', (tester) async {
    init();
    await start(tester);
    // Kurz vor Mitternacht reicht der Termin in den nächsten Tag.
    final begin = today().add(const Duration(hours: 23, minutes: 50));
    await state.put(CalendarEvent(
        id: 'e',
        sort: 1,
        title: 'Turnen',
        start: begin,
        end: begin.add(const Duration(minutes: 45))));
    showEditor(tester.element(find.byType(Scaffold).first),
        EventEditor(event: state.data.event('e')));
    await tester.pumpAndSettle();
    Finder chip(int minutes) =>
        find.widgetWithText(ChoiceChip, '$minutes Min.');
    bool selected(int minutes) =>
        tester.widget<ChoiceChip>(chip(minutes)).selected;
    expect([15, 20, 30, 60].where(selected), isEmpty);
    for (final minutes in [15, 60, 30, 20]) {
      await tester.ensureVisible(chip(minutes));
      await tester.tap(chip(minutes));
      await tester.pumpAndSettle();
      expect([15, 20, 30, 60].where(selected), [minutes]);
    }
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.events.single.start, begin);
    expect(state.data.events.single.end,
        begin.add(const Duration(minutes: 20)));

    // Ganztägige Termine haben keine Dauer in Minuten.
    showEditor(
        tester.element(find.byType(Scaffold).first), const EventEditor());
    await tester.pumpAndSettle();
    expect(selected(60), isTrue);
    await tester.tap(find.text('Ganztägig'));
    await tester.pumpAndSettle();
    expect(chip(60), findsNothing);
  });

  testWidgets('Elternteile haben im Reiter Familie dasselbe wie Kinder',
      (tester) async {
    init();
    await state.update((d) => d
      ..put(const Child(id: 'k', sort: 1, name: 'Mia'))
      ..put(const Member(id: 'a', sort: 1, name: 'Anna'))
      ..put(const Member(id: 'm', sort: 2, name: 'Mias Konto', childId: 'k')));
    await start(tester);
    await tester.tap(find.text('Familie').last);
    await tester.pumpAndSettle();
    expect(find.text('Eltern'), findsOneWidget);
    expect(find.text('Mia'), findsOneWidget);
    expect(find.text('Mias Konto'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'Anna'));
    await tester.pumpAndSettle();
    for (final (add, field, text) in [
      ('Termin anlegen', 'Titel', 'Zahnarzt'),
      ('Liste anlegen', 'Name', 'Bücher'),
      ('Notiz anlegen', 'Titel', 'Schuhgröße'),
    ]) {
      await tester.tap(find.byTooltip(add));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, field), text);
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(find.textContaining(text), findsOneWidget);
    }
    expect(state.data.events.single.parentIds, ['a']);
    expect(state.data.lists.single.personId, 'a');
    expect(state.data.notes.single.personId, 'a');

    // Notiz für die ganze Familie: nur in der Übersicht, bei niemandem.
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Familiennotiz anlegen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Titel'), 'WLAN');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('WLAN'), findsOneWidget);
    expect(find.text('Schuhgröße'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'Anna'));
    await tester.pumpAndSettle();
    expect(find.text('WLAN'), findsNothing);
    final saved = (await Repository().load()).notesOf(null).single;
    expect((saved.title, saved.personId, saved.toJson()['child']),
        ('WLAN', null, ''));

    await tester.tap(find.byTooltip('Anna bearbeiten'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Löschen'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Mama');
    await tester.tap(find.text('Grün'));
    // Inzwischen ändert sich die Rolle: Das darf Speichern nicht zurücknehmen.
    await state.put(state.data.member('a')!.copyWith(childRole: true));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final a = state.data.member('a')!;
    expect((a.name, a.color, a.childRole), ('Mama', 1, true));
  });

  testWidgets('Grüner Kreis am Bild, wenn jemand die App offen hat',
      (tester) async {
    init();
    final now = today();
    await state.update((d) => d
      ..put(Child(
          id: 'k', sort: 1, name: 'Mia', birthday: DateTime.utc(now.year - 5)))
      ..put(const Child(id: 'b', sort: 2, name: 'Ben'))
      ..put(const Member(id: 'a', sort: 1, name: 'Anna'))
      ..put(const Member(
          id: 'm', sort: 2, name: 'mia', childId: 'k', childRole: true)));
    await start(tester);
    await tester.tap(find.text('Familie').last);
    await tester.pumpAndSettle();
    final open = find.bySemanticsLabel(RegExp('Hat die App gerade offen'));
    expect(open, findsNothing);

    state.sync
      ..present = {'m'}
      ..clearNotice();
    await tester.pumpAndSettle();
    expect(open, findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, 'Mia'));
    await tester.pumpAndSettle();
    expect(open, findsOneWidget);

    state.sync
      ..present = const {}
      ..clearNotice();
    await tester.pumpAndSettle();
    expect(open, findsNothing);
  });

  testWidgets('Geburtstag: Alter am Bild, im Kalender, wieder entfernen',
      (tester) async {
    init();
    final now = today();
    await state.update((d) => d
      ..put(Child(
          id: 'k',
          sort: 1,
          name: 'Mia',
          birthday: DateTime.utc(now.year - 5, now.month)))
      ..put(Child(id: 'b', sort: 2, name: 'Ben', birthday: addDays(now, -3)))
      ..put(const Member(id: 'a', sort: 1, name: 'Anna')));
    await start(tester);
    await tester.tap(find.text('Familie').last);
    await tester.pumpAndSettle();
    expect(find.text('5J'), findsOneWidget);
    expect(find.text('0M'), findsOneWidget);

    // Heute geboren, über die Oberfläche eingetragen.
    await tester.tap(find.widgetWithText(ListTile, 'Anna'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Anna bearbeiten'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Geburtstag'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('${now.year}').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text(formatBirthday(now)), findsOneWidget);
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.member('a')!.birthday, now);
    expect(find.text('Anna ist geboren'), findsOneWidget);
    expect(find.text('${formatBirthday(now)} · Unter 1 Monat'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kalender'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Anna ist geboren'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Geburtstag entfernen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Anna ist geboren'), findsNothing);
    expect((await Repository().load()).member('a')!.birthday, null);
  });

  testWidgets('Alter am Bild und Geburtstage im Kalender abschaltbar',
      (tester) async {
    init();
    final now = today();
    await state.put(Child(id: 'k', sort: 1, name: 'Mia', birthday: now));
    await start(tester);
    Future<void> open(String tab) async {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
    }

    Future<void> toggle(String label) async {
      await open('Einstellungen');
      await tester.scrollUntilVisible(find.text(label), 200,
          scrollable: find.byType(Scrollable).last);
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    expect(find.text('Mia ist geboren'), findsOneWidget);
    await toggle('Geburtstage im Kalender');
    await open('Kalender');
    expect(find.text('Mia ist geboren'), findsNothing);
    await open('Familie');
    expect(find.text('Keine Termine in nächster Zeit'), findsOneWidget);
    expect(find.text('0M'), findsOneWidget);
    await tester.tap(find.byTooltip('Alles durchsuchen').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Geburtstag');
    await tester.pumpAndSettle();
    expect(find.text('Nichts gefunden.'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await toggle('Alter am Bild');
    await open('Familie');
    expect(find.text('0M'), findsNothing);
    // Übersteht einen Neustart, der Geburtstag selbst bleibt.
    for (final key in [Repository.kShowAge, Repository.kShowBirthdays]) {
      expect(await Repository().loadFlag(key, orElse: true), isFalse);
    }
    expect(state.data.child('k')!.birthday, now);
    await toggle('Geburtstage im Kalender');
    await open('Kalender');
    expect(find.text('Mia ist geboren'), findsOneWidget);
  });

  testWidgets('Persönliche Notiz: Schloss, erst nach Rückfrage für alle',
      (tester) async {
    init();
    await state.put(Note(
        id: newListId(Audience.personal), sort: 1, title: 'Geschenke', text: 'Ring'));
    expect((await Repository().load()).notes.single.text, 'Ring');
    await start(tester);
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Familie').last);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    await tap(find.text('Geschenke'));
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    await tap(find.byTooltip('Notiz bearbeiten'));
    expect(find.text('Wer sieht die Notiz?'), findsOneWidget);
    await tap(find.widgetWithText(ChoiceChip, 'Familie'));
    await tap(find.text('Speichern'));
    await tap(find.text('Abbrechen').last);
    expect(state.data.notes.single.audience, Audience.personal);
    await tap(find.text('Speichern'));
    await tap(find.text('Sichtbar machen'));
    expect(state.data.notes.single.audience, Audience.family);
    // Die Notiz bleibt offen, obwohl sie umgezogen ist.
    expect(find.text('Ring'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
    final saved = (await Repository().load()).notes.single;
    expect((saved.title, saved.audience), ('Geschenke', Audience.family));
  });

  testWidgets('Notizen durch langes Drücken verschieben', (tester) async {
    init();
    await state.update((d) {
      d.put(const Member(id: 'a', sort: 1, name: 'Anna'));
      for (final (i, t) in ['Eins', 'Zwei', 'Drei'].indexed) {
        d
          ..put(Note(id: 'f$i', sort: i, title: t))
          ..put(Note(
              id: i == 1 ? newListId(Audience.personal) : 'a$i',
              sort: i,
              personId: 'a',
              title: t));
      }
    });
    await start(tester);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    List<String> shown() => ['Eins', 'Zwei', 'Drei']
      ..sort((a, b) => top(a).compareTo(top(b)));
    Future<void> drag(String text, String onto, {bool hold = true}) async {
      final to = tester.getCenter(find.text(onto));
      final g = await tester.startGesture(tester.getCenter(find.text(text)));
      if (hold) await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < 10; i++) {
        await g.moveTo(Offset.lerp(
            tester.getCenter(find.text(text).last), to, (i + 1) / 10)!);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await g.up();
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Familie').last);
    await tester.pumpAndSettle();
    // Ändert sich die Reihenfolge beim Ziehen, bewegt sich keine falsche.
    final g = await tester.startGesture(tester.getCenter(find.text('Drei')));
    await tester.pump(const Duration(milliseconds: 600));
    await g.moveBy(const Offset(0, -20));
    await tester.pump();
    await state.update((d) => d.moveNote('f2'));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await g.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(shown(), ['Drei', 'Eins', 'Zwei']);
    await state.update((d) => d.moveNote('f2', after: 'f1'));
    await tester.pumpAndSettle();
    // Ohne langes Drücken bleibt alles, wie es ist.
    await drag('Drei', 'Eins', hold: false);
    expect(shown(), ['Eins', 'Zwei', 'Drei']);
    await drag('Drei', 'Eins');
    expect(shown(), ['Drei', 'Eins', 'Zwei']);
    await drag('Drei', 'Zwei');
    expect(shown(), ['Eins', 'Zwei', 'Drei']);

    await tester.tap(find.widgetWithText(ListTile, 'Anna'));
    await tester.pumpAndSettle();
    await drag('Eins', 'Zwei');
    expect(shown(), ['Zwei', 'Eins', 'Drei']);
    final saved = await Repository().load();
    expect(saved.notesOf('a').map((n) => n.title), ['Zwei', 'Eins', 'Drei']);
    expect(saved.notesOf(null).map((n) => n.title), ['Eins', 'Zwei', 'Drei']);

    // Antippen öffnet sie weiterhin.
    await tester.tap(find.text('Zwei'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Notiz bearbeiten'));
    await tester.pumpAndSettle();
    // Inzwischen woanders verschoben: Speichern lässt sie dort.
    await state.update((d) => d.moveNote(d.notesOf('a').first.id, after: 'a2'));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.notesOf('a').map((n) => n.title),
        ['Eins', 'Drei', 'Zwei']);
  });

  testWidgets('Notizen öffnen zum Lesen, bearbeiten über den Stift',
      (tester) async {
    init();
    await state.put(const Note(
        id: 'n',
        sort: 1,
        title: 'WLAN',
        text: 'Siehe **hier**: https://example.org\n- Router\n- Repeater'));
    await start(tester);
    await tester.tap(find.text('Familie').last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Siehe hier: https'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.byTooltip('Als PDF exportieren'), findsOneWidget);
    final links = <TextSpan>[];
    for (final t in tester.widgetList<RichText>(find.byType(RichText))) {
      t.text.visitChildren((s) {
        if (s is TextSpan && s.recognizer != null) links.add(s);
        return true;
      });
    }
    expect(links.single.text, 'https://example.org');

    // Alles kopieren behält die Zeilen.
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    final region =
        tester.state<SelectableRegionState>(find.byType(SelectableRegion).last);
    region.selectAll();
    await tester.pumpAndSettle();
    region.contextMenuButtonItems
        .firstWhere((b) => b.type == ContextMenuButtonType.copy)
        .onPressed!();
    await tester.pumpAndSettle();
    expect(copied, 'Siehe hier: https://example.org\n• Router\n• Repeater');

    await tester.tap(find.byTooltip('Notiz bearbeiten'));
    await tester.pumpAndSettle();
    final field = find.byType(TextField).last;
    await tester.enterText(field, 'Neu');
    await tester.tap(find.byTooltip('Fett'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Aufzählung'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.notes.single.text, '- **Neu**');
    // Wieder in der Ansicht, ohne Formatzeichen.
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Neu'), findsOneWidget);

    // Löschen führt zurück zur Übersicht.
    await tester.tap(find.byTooltip('Notiz bearbeiten'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Löschen'));
    await tester.pumpAndSettle();
    expect(state.data.notes, isEmpty);
    expect(find.byTooltip('Familiennotiz anlegen'), findsOneWidget);
  });

  testWidgets('Notiz mit Tabelle: ansehen, kopieren, einfügen',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800) * tester.view.devicePixelRatio;
    addTearDown(tester.view.reset);
    init();
    await state.put(const Note(
        id: 'n',
        sort: 1,
        title: 'Plan',
        text: 'Vorher\n|  | Nr. | Essen | Preis |\n|---|---|---|--:|\n'
            '| Mo | 1. | **Suppe** | 3 |\n| Di |\n| Mi | 2. |  | 4 |\n'
            '| Do | | DE02120300000000202051 |\nNachher'));
    await start(tester);
    await tester.tap(find.text('Familie').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plan'));
    await tester.pumpAndSettle();
    expect(
        find.descendant(of: find.byType(Table), matching: find.text('Suppe')),
        findsOneWidget);
    // Auch die letzte Spalte lässt sich ganz in Sicht schieben.
    final table = find.byType(Table);
    expect(tester.getRect(find.text('Preis')).right,
        lessThanOrEqualTo(tester.getRect(table).right));

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    final region =
        tester.state<SelectableRegionState>(find.byType(SelectableRegion).last);
    region.selectAll();
    await tester.pumpAndSettle();
    region.contextMenuButtonItems
        .firstWhere((b) => b.type == ContextMenuButtonType.copy)
        .onPressed!();
    await tester.pumpAndSettle();
    expect(copied, 'Vorher\n\tNr.\tEssen\tPreis\nMo\t1.\tSuppe\t3\nDi\t\t\t\n'
        'Mi\t2.\t\t4\nDo\t\tDE02120300000000202051\nNachher');

    await tester.tap(find.byTooltip('Notiz bearbeiten'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Neu');
    await tester.ensureVisible(find.byTooltip('Tabelle'));
    await tester.tap(find.byTooltip('Tabelle'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3 Spalten'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.notes.single.text,
        'Neu\n|  |  |  |\n| --- | --- | --- |\n|  |  |  |');
    expect(find.byType(Table), findsOneWidget);
  });

  testWidgets('Rezepte in mehrere Kategorien einordnen und filtern',
      (tester) async {
    init();
    await state.put(const Recipe(
        id: 'a', sort: 0, name: 'Auflauf', categories: ['Ofen']));
    await state.put(const Recipe(id: 'b', sort: 1, name: 'Brot'));
    await start(tester);
    await tester.tap(find.text('Kochen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rezepte'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Brot'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Rezept bearbeiten'));
    await tester.pumpAndSettle();
    final baking = find.widgetWithText(FilterChip, 'Backen');
    await tester.ensureVisible(baking);
    await tester.pumpAndSettle();
    // Antippen verschiebt die anderen nicht.
    final soups = find.widgetWithText(FilterChip, 'Suppen');
    await tester.tap(soups);
    await tester.pumpAndSettle();
    expect(
        tester
            .widgetList<FilterChip>(find.byType(FilterChip))
            .map((c) => (c.label as Text).data),
        ['Ofen', 'Backen', 'Schnell', 'Suppen']);
    await tester.tap(soups);
    await tester.tap(baking);
    final field = find.widgetWithText(TextField, 'Neue Kategorie');
    await tester.ensureVisible(field);
    // Vorhandene in ihrer Schreibweise, neue ohne Tipp auf das Plus.
    await tester.enterText(field, 'ofen');
    await tester.tap(find.byTooltip('Kategorie hinzufügen'));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'Frühstück');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.recipe('b')!.categories, ['Backen', 'Ofen', 'Frühstück']);
    expect(state.data.recipeCategories, ['Backen', 'Frühstück', 'Ofen']);

    // Nur dieses Rezept hat „Frühstück“: Die Schreibweise lässt sich ändern.
    await tester.tap(find.byTooltip('Rezept bearbeiten'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(field);
    await tester.enterText(field, 'FRÜHSTÜCK');
    await tester.tap(find.byTooltip('Kategorie hinzufügen'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilterChip, 'FRÜHSTÜCK'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Frühstück'), findsNothing);
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.recipe('b')!.categories, ['Backen', 'Ofen', 'FRÜHSTÜCK']);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Ofen'));
    await tester.pumpAndSettle();
    expect(find.text('Auflauf'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilterChip, 'Backen'));
    await tester.pumpAndSettle();
    expect(find.text('Auflauf'), findsNothing);
    expect(find.text('Brot'), findsOneWidget);
    // Ohne ein Rezept darin verschwindet die Kategorie samt Filter.
    await state.delete(state.data.recipe('b')!);
    await tester.pumpAndSettle();
    expect(find.text('Auflauf'), findsOneWidget);
  });

  testWidgets('Lieblingsrezepte markieren und filtern', (tester) async {
    init();
    await state.put(const Recipe(id: 'a', sort: 0, name: 'Auflauf'));
    await state.put(const Recipe(
        id: 'b', sort: 1, name: 'Brot', steps: 'Backen.'));
    await start(tester);
    await tester.tap(find.text('Kochen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rezepte'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lieblingsrezepte'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Noch keine Lieblingsrezepte'), findsOneWidget);
    await tester.tap(find.text('Lieblingsrezepte'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Brot als Lieblingsrezept merken'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lieblingsrezepte'));
    await tester.pumpAndSettle();
    expect(find.text('Auflauf'), findsNothing);

    // Bearbeiten lässt das Herz und den Rest stehen.
    await tester.tap(find.text('Brot'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Rezept bearbeiten'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Fladen');
    final note = find.widgetWithText(TextField, 'Notizen');
    await tester.dragUntilVisible(
        note, find.byType(Scrollable).hitTestable().first, const Offset(0, -200));
    await tester.enterText(note, 'Weniger Salz\nLänger backen');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Weniger Salz\nLänger backen'), findsOneWidget);
    final r = state.data.recipe('b')!;
    expect((r.name, r.steps, state.data.isFavorite(r)),
        ('Fladen', 'Backen.', true));
    await tester
        .tap(find.byTooltip('Fladen ist ein Lieblingsrezept, entfernen'));
    await tester.pumpAndSettle();
    expect(state.data.isFavorite(r), isFalse);

    // Mit dem Rezept verschwindet das Herz, und es kommt nicht zurück.
    await state.update((d) => d.setFavorite('b', true));
    await state.delete(r);
    await state.update((d) => d.setFavorite('b', true));
    expect(state.data.table(Kind.favorite), isEmpty);
  });

  testWidgets('Gericht ohne Tag anlegen und einem Tag zuordnen',
      (tester) async {
    init();
    await state.put(const Recipe(
        id: 'r', sort: 0, name: 'Suppe', ingredients: ['1 l Brühe']));
    await start(tester);
    await tester.tap(find.text('Kochen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ohne Tag'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Gericht ohne Tag hinzufügen'));
    await tester.pumpAndSettle();
    expect(find.text('Abendessen'), findsNothing);
    await tester.tap(find.text('Suppe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final stock = state.data.mealsWithoutDay.single;
    expect((stock.recipeId, stock.stocked), ('r', true));

    await tester.tap(find.byTooltip('Suppe einem Tag zuordnen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(state.data.mealsWithoutDay, isEmpty);
    expect(state.data.mealsOn(today()).single.id, stock.id);
    expect(find.byTooltip('Suppe einem Tag zuordnen'), findsNothing);
    // Die Zutaten sind da, also nichts für den Wocheneinkauf.
    await tester.tap(find.text('Kochplan'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Zutaten der Woche auf die Einkaufsliste'));
    await tester.pumpAndSettle();
    expect(find.text('Hinzufügen'), findsNothing);

    // Zurück zu „Ohne Tag“, dann über das Rezept: kein zweiter Eintrag.
    await state.put(stock);
    await tester.tap(find.text('Ohne Tag'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Suppe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einplanen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.mealsWithoutDay, isEmpty);
    expect(state.data.mealsOn(today()).single.stocked, isTrue);

    // Mehr Portionen: Dafür reicht der Vorrat womöglich nicht.
    await state.put(stock);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Suppe umplanen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mehr Portionen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.mealsWithoutDay.single.stocked, isFalse);
  });

  testWidgets('Nur verschoben: Ohne Tag gelten Zutaten nicht als vorhanden',
      (tester) async {
    init();
    await state.put(const Recipe(
        id: 'r', sort: 0, name: 'Suppe', ingredients: ['1 l Brühe']));
    await state.put(Meal(
        id: 'm', sort: 0, day: today(), name: 'Suppe', recipeId: 'r'));
    await start(tester);
    await tester.tap(find.text('Kochen').last);
    await tester.pumpAndSettle();
    final edit = find.byTooltip('Suppe umplanen');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(PickerField), matching: find.byType(IconButton)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.mealsWithoutDay.single.stocked, isFalse);

    await tester.tap(find.text('Ohne Tag'));
    await tester.pumpAndSettle();
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zutaten sind da'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.mealsWithoutDay.single.stocked, isTrue);
  });

  testWidgets('Von einer Person zu allen ihren Terminen, auch vergangenen',
      (tester) async {
    init();
    CalendarEvent event(String title, int days) => CalendarEvent(
        id: title,
        sort: 1,
        title: title,
        start: addDays(today(), days),
        end: addDays(today(), days),
        allDay: true,
        childIds: const ['k']);
    await state.update((d) => d
      ..put(const Child(id: 'k', sort: 1, name: 'Mia'))
      ..put(event('Einschulung', 200))
      ..put(event('Impfung', -400)));
    await start(tester);
    await tester.tap(find.text('Familie').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Mia'));
    await tester.pumpAndSettle();
    expect(find.text('Einschulung'), findsNothing);
    await tester.tap(find.text('Alle Termine anzeigen'));
    await tester.pumpAndSettle();
    expect(find.text('Einschulung'), findsOneWidget);
    expect(find.text('Impfung'), findsNothing);
    await tester.tap(find.text('Vergangene (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Impfung'), findsOneWidget);
    expect(find.text('Einschulung'), findsNothing);
  });

  testWidgets('Seite einer Person: drei Termine, alle auf Wunsch',
      (tester) async {
    init();
    CalendarEvent event(int days) => CalendarEvent(
        id: 't$days',
        sort: 1,
        title: 'Termin $days',
        start: addDays(today(), days),
        end: addDays(today(), days),
        allDay: true,
        childIds: const ['k']);
    await state.update((d) => d
      ..put(const Child(id: 'k', sort: 1, name: 'Mia'))
      ..put(event(1))
      ..put(event(2))
      ..put(event(3)));
    await start(tester);
    await tester.tap(find.text('Familie').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Mia'));
    await tester.pumpAndSettle();
    expect(find.text('Termin 3'), findsOneWidget);
    expect(find.textContaining('Alle in den nächsten'), findsNothing);

    await state.update((d) => d
      ..put(event(60))
      ..put(event(61)));
    await tester.pumpAndSettle();
    expect(find.text('Termin 3'), findsOneWidget);
    expect(find.text('Termin 60'), findsNothing);
    await tester.tap(find.text('Alle in den nächsten 60 Tagen (4)'));
    await tester.pumpAndSettle();
    expect(find.text('Termin 60'), findsOneWidget);
    expect(find.text('Termin 61'), findsNothing);
    await tester.tap(find.text('Weniger anzeigen'));
    await tester.pumpAndSettle();
    expect(find.text('Termin 60'), findsNothing);
  });

  testWidgets('Rezept anlegen, einplanen, Zutaten auf die Einkaufsliste',
      (tester) async {
    init();
    await state.put(const PlannerList(id: 'h', sort: 0, name: 'Haushalt'));
    // Auch mit Emoji statt Einkaufssymbol die Vorgabe für Zutaten.
    await state.put(
        const PlannerList(id: 's', sort: 1, name: 'Supermarkt', icon: '🛒'));
    await start(tester);
    await tester.tap(find.text('Kochen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rezepte'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Neues Rezept'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Name'), 'Pfannkuchen');
    await tester.enterText(
        find.widgetWithText(TextField, 'Zutaten, eine je Zeile'),
        '400 g Mehl\n\n4 Eier\nSalz');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.data.recipes.single.ingredients,
        ['400 g Mehl', '4 Eier', 'Salz']);

    await tester.tap(find.text('Pfannkuchen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mehr Portionen'));
    await tester.pumpAndSettle();
    expect(find.text('500 g Mehl'), findsOneWidget);
    await tester.tap(find.text('Einplanen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abendessen'));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final meal = state.data.mealsOn(today()).single;
    expect((meal.time, meal.servings), (MealTime.dinner, 5));

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kochplan'));
    await tester.pumpAndSettle();
    final cart = find.byTooltip('Zutaten der Woche auf die Einkaufsliste');
    await tester.tap(cart);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salz'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(state.data.itemsOf('s').map((i) => i.text),
        ['500 g Mehl', '5 Eier']);
    expect(state.data.meal(meal.id)!.shopped, isTrue);
    // Nicht noch einmal dasselbe.
    await tester.tap(cart);
    await tester.pumpAndSettle();
    expect(find.text('Hinzufügen'), findsNothing);
    // Auch nicht über das Rezept, jedenfalls nicht ohne Rückfrage.
    await tester.tap(find.text('Pfannkuchen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Auf die Einkaufsliste'));
    await tester.pumpAndSettle();
    expect(find.text('Noch einmal hinzufügen?'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    // Während der Auswahl plant jemand anderes um: Der Vermerk bleibt aus.
    await state.put(Meal(
        id: meal.id,
        sort: 1,
        day: meal.day,
        name: 'Pfannkuchen',
        recipeId: meal.recipeId));
    await tester.pumpAndSettle();
    await tester.tap(cart);
    await tester.pumpAndSettle();
    await state.put(Meal(
        id: meal.id,
        sort: 1,
        day: meal.day,
        name: 'Pfannkuchen',
        recipeId: meal.recipeId,
        servings: 9));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(state.data.meal(meal.id)!.shopped, isFalse);

    await state.delete(state.data.recipes.single);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Pfannkuchen'), 100,
        scrollable: find.byType(Scrollable).last);
  });

  testWidgets('Kochen als Modul aus- und wieder einschalten', (tester) async {
    init();
    await state.put(
        const Recipe(id: 'r', sort: 1, name: 'Pfannkuchen', servings: 4));
    await start(tester);
    Future<void> toggle() async {
      await tester.tap(find.text('Einstellungen').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SwitchListTile, 'Kochen'));
      await tester.pumpAndSettle();
    }

    final tab = find.descendant(
        of: find.byType(NavigationBar), matching: find.text('Kochen'));
    await toggle();
    expect(tab, findsNothing);
    // Der Reiter „Einstellungen“ bleibt offen, die Reiter danach stimmen.
    expect(find.text('Module'), findsOneWidget);
    await tester.tap(find.text('Familie').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Familie'), findsOneWidget);
    // Übersteht einen Neustart, mit den Daten.
    final saved = await Repository().load();
    expect(saved.isOn(AppModule.cooking), isFalse);
    expect(saved.recipes.single.name, 'Pfannkuchen');

    await toggle();
    await tester.tap(tab);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rezepte'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pfannkuchen'));
    await tester.pumpAndSettle();
    // Ein anderes Gerät schaltet aus, während das Rezept offen ist.
    await state.put(ModuleSwitch(AppModule.cooking, sort: 1, on: false));
    await tester.pumpAndSettle();
    expect(find.text('Pfannkuchen'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(tab, findsNothing);
    expect(find.byTooltip('Neuer Termin'), findsOneWidget);
  });

  testWidgets('Große Schrift läuft auf schmalen Bildschirmen nicht über',
      (tester) async {
    init();
    await state.put(const Child(id: 'k', sort: 1, name: 'Maximiliane-Charlotte'));
    await state.put(CalendarEvent(
        id: 'e',
        sort: 1,
        title: 'Kieferorthopädische Kontrolluntersuchung',
        start: today(),
        end: today(),
        childIds: const ['k']));
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await start(tester);
    for (final tab in ['Listen', 'Kochen', 'Familie', 'Einstellungen']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
    }
    showEditor(tester.element(find.byType(Scaffold).first), const EventEditor());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tagebuch: lange Texte, zu lange werden nicht gespeichert',
      (tester) async {
    init();
    await state.put(const Child(id: 'k', sort: 1, name: 'Mia'));
    final name = 'Was genau ist passiert ' * 8;
    await state.put(Diary(
        id: 'd',
        sort: 1,
        personId: 'k',
        name: 'Bauch',
        fields: [
          for (var i = 0; i < 6; i++) DiaryField(id: 'f$i', name: '$i $name'),
        ]));
    await start(tester);
    await tester.tap(find.text('Familie').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mia'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Neuer Eintrag in Bauch'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Neuer Eintrag in Bauch'));
    await tester.pumpAndSettle();
    final long = 'Lang genug. ' * 800;
    await tester.enterText(find.byType(TextField).first, long);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final saved = state.data.diaryEntriesOf('d').single;
    expect(saved.values['f0'], long.trim());

    // Zusammen mehr als ein Datensatz fasst (48 KB).
    await state.put(DiaryEntry(
        id: saved.id,
        sort: saved.sort,
        diaryId: 'd',
        at: saved.at,
        values: {'f1': 'ä' * 10000, 'f2': 'ä' * 10000}));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bauch'));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopLeft(find.byType(ListTile).first) +
        const Offset(30, 20));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'ä' * 10000);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Der Eintrag ist zu lang. Bitte kürze die Texte.'),
        findsWidgets);
    expect(state.data.diaryEntriesOf('d').single.values['f0'], isNull);
  });

  testWidgets('Tagebuch: Felder verschieben und Art ändern', (tester) async {
    init();
    await state.put(const Child(id: 'k', sort: 1, name: 'Mia'));
    await state.put(const Diary(
        id: 'd',
        sort: 1,
        personId: 'k',
        name: 'Bauch',
        fields: [
          DiaryField(id: 'a', name: 'Dauer'),
          DiaryField(id: 'b', name: 'Stärke'),
          DiaryField(id: 'c', name: 'Essen', type: FieldType.yesNo),
        ]));
    await state.put(DiaryEntry(
        id: 'e',
        sort: 1,
        diaryId: 'd',
        at: today(),
        values: const {'a': '7,5', 'b': 'stark', 'c': true}));
    await start(tester);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Familie').last);
    await tap(find.text('Mia'));
    await tap(find.text('Bauch').first);
    await tap(find.byTooltip('Tagebuch bearbeiten').last);
    const hint = 'Bisherige Antworten bleiben stehen.';
    for (final name in ['Dauer', 'Stärke']) {
      await tap(find.text(name).last);
      expect(find.textContaining(hint), findsNothing);
      await tap(find.widgetWithText(ChoiceChip, 'Zahl'));
      expect(find.textContaining(hint), findsOneWidget);
      await tap(find.byTooltip('Feld zuklappen'));
    }
    // „Essen“ ganz nach oben ziehen.
    final handles = find.byIcon(Icons.drag_indicator);
    await tester.ensureVisible(handles.last);
    await tester.pumpAndSettle();
    final drag =
        await tester.startGesture(tester.getCenter(handles.last));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await drag.up();
    await tester.pumpAndSettle();
    await tap(find.text('Speichern'));
    expect([for (final f in state.data.diaries.single.fields) f.id],
        ['c', 'a', 'b']);

    // „7,5“ wird zur Zahl, „stark“ bleibt, bis etwas anderes dasteht.
    Future<void> open() => tap(find.byWidgetPredicate((w) =>
        w is ListTile && w.onTap != null && w.subtitle != null).last);
    await open();
    expect(find.widgetWithText(TextField, '7,5'), findsOneWidget);
    expect(find.text('Bisher: stark'), findsOneWidget);
    await tap(find.text('Speichern'));
    DiaryEntry entry() => state.data.diaryEntriesOf('d').single;
    expect(entry().values, {'a': 7.5, 'b': 'stark', 'c': true});
    await open();
    await tap(find.text('Bisher: stark'));
    expect(find.text('Bisher: stark'), findsNothing);
    await tap(find.text('Speichern'));
    expect(entry().values, {'a': 7.5, 'c': true});
  });

  test('Antworten passen sich der Art des Felds an', () {
    Object? as(FieldType t, Object v) => fieldValueFor(
        DiaryField(id: 'f', name: 'F', type: t, options: const ['3', 'Ja']),
        v);
    expect(as(FieldType.text, 7.5), '7,5');
    expect(as(FieldType.text, true), 'Ja');
    expect(as(FieldType.number, '7,5'), 7.5);
    expect(as(FieldType.number, 'stark'), isNull);
    expect(as(FieldType.number, true), isNull);
    expect(as(FieldType.yesNo, 'nein'), false);
    expect(as(FieldType.yesNo, 3), isNull);
    expect(as(FieldType.choice, 3), '3');
    expect(as(FieldType.choice, true), 'Ja');
    expect(as(FieldType.choice, 'stark'), isNull);
  });

  testWidgets('Tagebuch mit eigenen Feldern anlegen und Eintrag schreiben',
      (tester) async {
    init();
    await state.put(const Child(id: 'k', sort: 1, name: 'Mia'));
    await start(tester);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Familie').last);
    await tap(find.text('Mia'));
    await tap(find.byTooltip('Tagebuch anlegen'));
    // Ohne Konto sieht es ohnehin niemand sonst.
    expect(find.text('Wer sieht das Tagebuch?'), findsNothing);
    await tester.enterText(
        find.widgetWithText(TextField, 'Name'), 'Bauchschmerzen');
    await tap(find.text('Feld hinzufügen'));
    await tester.enterText(
        find.widgetWithText(TextField, 'Name des Felds'), 'Stärke');
    await tap(find.text('Auswahl'));
    await tap(find.text('Speichern'));
    expect(find.text('Mindestens zwei, eine je Zeile oder mit Komma getrennt'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'Zur Auswahl'), 'leicht, stark');
    await tester.enterText(
        find.widgetWithText(TextField, 'Beschreibung (optional)'),
        'Stark heißt: Hinlegen nötig.');
    await tap(find.text('Speichern'));
    expect(state.data.diaries.single.fields.single.options,
        ['leicht', 'stark']);
    expect(find.text('Noch keine Einträge'), findsOneWidget);

    await tap(find.byTooltip('Neuer Eintrag in Bauchschmerzen'));
    expect(find.text('Stark heißt: Hinlegen nötig.'), findsOneWidget);
    await tap(find.text('stark'));
    await tap(find.text('Speichern'));
    final entry = state.data.diaryEntriesOf(state.data.diaries.single.id).single;
    expect(entry.values.values, ['stark']);
    expect(entry.hasTime, isTrue);
    expect(find.text('Letzter Eintrag gerade eben'), findsOneWidget);
    await tap(find.text('Bauchschmerzen'));
    // Über mehrere Zeilen gehören Kommas zum Text.
    await tap(find.byTooltip('Tagebuch bearbeiten'));
    await tap(find.text('Stärke').last);
    await tester.enterText(find.widgetWithText(TextField, 'Zur Auswahl'),
        'leicht, spielt noch\nstark');
    await tap(find.text('Speichern'));
    await tap(find.byTooltip('Tagebuch bearbeiten'));
    await tap(find.text('Speichern'));
    expect(state.data.diaries.single.fields.single.options,
        ['leicht, spielt noch', 'stark']);
    expect(find.textContaining('Stärke: stark', findRichText: true),
        findsOneWidget);
    await state.put(DiaryEntry(
        id: 'alt',
        sort: 1,
        diaryId: state.data.diaries.single.id,
        at: addDays(today(), -30)));
    await tester.pumpAndSettle();
    await tap(find.byTooltip('Als PDF exportieren'));
    expect(find.text('2 Einträge'), findsOneWidget);
    await tap(find.text('Letzte 30 Tage'));
    expect(find.text('1 Eintrag'), findsOneWidget);
    await tap(find.text('Abbrechen'));
    // Übersteht einen Neustart.
    expect((await Repository().load()).diaries, hasLength(1));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Bauchschmerzen: gerade eben'), findsOneWidget);
  });
}
