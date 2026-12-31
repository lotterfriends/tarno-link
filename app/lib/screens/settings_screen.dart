import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../permissions.dart';
import '../widgets/accent_picker.dart';
import '../widgets/account_tiles.dart';
import '../widgets/common.dart';
import '../widgets/update_tiles.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Einstellungen')),
      body: Narrow(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 32),
          children: [
            const SectionTitle('Konto und Familie'),
            const Card(child: AccountTiles()),
            if (state.sync.enabled) ...const [
              SectionTitle('Benachrichtigungen'),
              Card(child: NotifyTiles()),
            ],
            if (state.can(Permission.manageModules)) ...[
              const SectionTitle('Module'),
              Card(
                child: Column(children: [
                  for (final m in AppModule.values)
                    SwitchListTile(
                      secondary: Icon(switch (m) {
                        AppModule.cooking => Icons.restaurant_outlined,
                        AppModule.chores => Icons.cleaning_services_outlined,
                      }),
                      title: Text(m.label),
                      subtitle: Text(state.sync.account == null
                          ? '${m.description}. Beim Ausschalten bleiben die '
                              'Daten erhalten.'
                          : '${m.description}, für die ganze Familie. Beim '
                              'Ausschalten bleiben die Daten erhalten.'),
                      value: state.data.isOn(m),
                      onChanged: (on) =>
                          state.put(ModuleSwitch(m, sort: newSort(), on: on)),
                    ),
                ]),
              ),
            ],
            const SectionTitle('Ton'),
            Card(
              child: SwitchListTile(
                secondary: const Icon(Icons.music_note_outlined),
                title: const Text('Pling beim Abhaken'),
                subtitle: const Text('Nur auf diesem Gerät'),
                value: state.plingOn,
                onChanged: state.setPlingOn,
              ),
            ),
            const SectionTitle('Darstellung'),
            Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(
                      value: ThemeMode.system, label: Text('System')),
                  ButtonSegment(value: ThemeMode.light, label: Text('Hell')),
                  ButtonSegment(value: ThemeMode.dark, label: Text('Dunkel')),
                ],
                selected: {state.themeMode},
                onSelectionChanged: (v) => state.setThemeMode(v.first),
              ),
            ),
            const SizedBox(height: 16),
            const AccentPicker(),
            const SizedBox(height: 16),
            Card(
              child: SwitchListTile(
                secondary: const Icon(Icons.density_small),
                title: const Text('Kompakte Listenübersicht'),
                subtitle: const Text('Schmale Zeilen statt Karten, nur auf '
                    'diesem Gerät'),
                value: !state.listCards,
                onChanged: (on) => state.setListCards(!on),
              ),
            ),
            const SectionTitle('Geburtstage'),
            Card(
              child: Column(children: [
                SwitchListTile(
                  secondary: const Icon(Icons.cake_outlined),
                  title: const Text('Geburtstage im Kalender'),
                  subtitle: const Text('Nur auf diesem Gerät'),
                  value: state.showBirthdays,
                  onChanged: state.setShowBirthdays,
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.face_outlined),
                  title: const Text('Alter am Bild'),
                  subtitle: const Text('Nur auf diesem Gerät'),
                  value: state.showAge,
                  onChanged: state.setShowAge,
                ),
              ]),
            ),
            const SectionTitle('Über'),
            Card(
              child: Column(
                children: [
                  const UpdateTiles(),
                  ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: const Text('Lizenzen'),
                    onTap: () => showLicensePage(
                        context: context, applicationName: 'Tarno Link'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
