import 'dart:async';

import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'app_state.dart';
import 'click_cursor.dart';
import 'repository.dart';
import 'screens/account_screens.dart';
import 'screens/calendar_screen.dart';
import 'screens/family_screen.dart';
import 'screens/cooking_screen.dart';
import 'screens/lists_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/shared_list_screen.dart';
import 'shared_list.dart';
import 'sync/hosting_server.dart';
import 'update/update_service.dart';
import 'widgets/app_frame.dart';
import 'widgets/common.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('de_DE');
  if (openedShareLink() case final link?) {
    // Vor allem anderen: Die Ansicht einer Freigabe rührt die Daten einer hier
    // angemeldeten Familie nicht an.
    final code = shareCode(link);
    runApp(AppFrame(
        home: SharedListScreen(code == null
            ? null
            : SharedListClient(link.substring(0, link.indexOf('#')), code))));
    return;
  }
  final repo = Repository();
  final state = AppState(repo, await repo.load(),
      themeMode: await repo.loadThemeMode(),
      localAccent: await repo.loadAccent(),
      localOnly: await repo.loadFlag(Repository.kLocalOnly),
      notify: await repo.loadFlag(Repository.kNotify),
      notifyEvents: await repo.loadFlag(Repository.kNotifyEvents));
  final invite = takeInviteLink();
  // Vor dem ersten Bild: Davon hängt ab, ob die Anmeldung erscheint.
  await state.startSync();
  unawaited(state.listenBackground());
  unawaited(UpdateService.instance.start());
  runApp(TarnoLinkApp(state: state, invite: invite));
}

class TarnoLinkApp extends StatelessWidget {
  const TarnoLinkApp({super.key, required this.state, this.invite});

  final AppState state;

  /// Einladungslink, mit dem die Webapp geöffnet wurde.
  final String? invite;

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider.value(
        value: state,
        child: Builder(
          builder: (context) => AppFrame(
            themeMode: context.select((AppState s) => s.themeMode),
            accent: context.select((AppState s) => s.accent),
            home: context.select((AppState s) => s.unlocked)
                ? const HomeShell()
                : WelcomeScreen(invite: invite),
          ),
        ),
      );
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  final _updates = UpdateService.instance;

  /// Version, auf die schon hingewiesen wurde.
  String? _announced;

  Timer? _midnight;

  static const _settings = 4;
  static const _pages = <(IconData, IconData, String, Widget)>[
    (Icons.calendar_month_outlined, Icons.calendar_month, 'Kalender',
      CalendarScreen()),
    (Icons.checklist_outlined, Icons.checklist, 'Listen', ListsScreen()),
    (Icons.restaurant_outlined, Icons.restaurant, 'Kochen', CookingScreen()),
    (Icons.family_restroom_outlined, Icons.family_restroom, 'Familie',
      FamilyScreen()),
    (Icons.settings_outlined, Icons.settings, 'Einstellungen',
      SettingsScreen()),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updates.addListener(_announceUpdate);
    _awaitMidnight();
  }

  /// Um Mitternacht ändern sich „Heute“, Überfälliges und Pausen.
  void _awaitMidnight() {
    final now = DateTime.now();
    _midnight?.cancel();
    _midnight = Timer(
        DateTime(now.year, now.month, now.day + 1).difference(now), () {
      context.read<AppState>().refreshDay();
      _awaitMidnight();
    });
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _updates.removeListener(_announceUpdate);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final app = context.read<AppState>();
    if (state == AppLifecycleState.resumed) {
      app
        ..resumeSync()
        ..refreshDay();
      // Im Hintergrund stehen Timer still.
      _awaitMidnight();
      _announceUpdate();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      app.pauseSync();
    }
  }

  /// Einmal je Version und nur, wenn jemand hinsieht; danach bleibt der Punkt
  /// an „Einstellungen“.
  void _announceUpdate() {
    final version = _updates.available?.version;
    if (version == null ||
        version == _announced ||
        _index == _settings ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _announced = version;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Version $version ist verfügbar'),
      persist: false,
      action: SnackBarAction(label: 'Ansehen', onPressed: () => _go(_settings)),
    ));
  }

  /// Mit Punkt an „Einstellungen“, wenn es ein Update gibt.
  Widget _icon(int i, IconData icon) => i != _settings
      ? Icon(icon)
      : ListenableBuilder(
          listenable: _updates,
          builder: (_, _) => Badge(
              isLabelVisible: _updates.available != null, child: Icon(icon)));

  void _go(int i) => setState(() => _index = i);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= wideLayout;
    final body = IndexedStack(
      index: _index,
      children: [for (final p in _pages) p.$4],
    );
    return Scaffold(
      body: !wide
          ? body
          : Row(
              children: [
                ClickCursorArea(
                  child: NavigationRail(
                    labelType: NavigationRailLabelType.all,
                    selectedIndex: _index,
                    onDestinationSelected: _go,
                    destinations: [
                      for (final (i, (icon, active, label, _)) in _pages.indexed)
                        NavigationRailDestination(
                            icon: _icon(i, icon),
                            selectedIcon: _icon(i, active),
                            label: Text(label)),
                    ],
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: body),
              ],
            ),
      bottomNavigationBar: wide
          ? null
          : ClickCursorArea(
              // Fünf Beschriftungen nebeneinander: nur so groß, wie es passt.
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor:
                    (MediaQuery.sizeOf(context).width / 360).clamp(1.0, 1.3),
                child: NavigationBar(
                  labelTextStyle: WidgetStatePropertyAll(Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(letterSpacing: 0)),
                  selectedIndex: _index,
                  onDestinationSelected: _go,
                  destinations: [
                    for (final (i, (icon, active, label, _)) in _pages.indexed)
                      NavigationDestination(
                          icon: _icon(i, icon),
                          selectedIcon: _icon(i, active),
                          label: label),
                  ],
                ),
              ),
            ),
    );
  }
}
