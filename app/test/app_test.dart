import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tarno_link/app_state.dart';
import 'package:tarno_link/calendar.dart';
import 'package:tarno_link/main.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/repository.dart';
import 'package:tarno_link/screens/event_editor.dart';
import 'package:tarno_link/wall_time.dart';
import 'package:tarno_link/widgets/common.dart';

void main() {
  late AppState state;

  setUpAll(() => initializeDateFormatting('de_DE'));

  /// Erst im Test aufrufen: Der Speicher muss zu dessen Zeitzone (FakeAsync)
  /// gehören, sonst warten Änderungen ewig.
  void init() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    state = AppState(Repository(), AppData());
  }

  Future<void> start(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(400, 850)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(TarnoLinkApp(state: state));
    await tester.pumpAndSettle();
  }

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
    await tester.enterText(find.byType(TextField), 'Milch');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(state.data.items.single.done, isTrue);
    await tester.tap(find.text('Alle löschen'));
    await tester.pumpAndSettle();
    expect(state.data.items, isEmpty);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(state.data.items.single.text, 'Milch');
    // Übersteht einen Neustart.
    expect((await Repository().load()).items.single.text, 'Milch');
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
        repeat: Repeat.daily);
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
    for (final tab in ['Listen', 'Kinder', 'Einstellungen']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
    }
    showEditor(tester.element(find.byType(Scaffold).first), const EventEditor());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
