import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../permissions.dart';
import '../screens/access_screen.dart';
import '../screens/account_screens.dart';
import '../screens/members_screen.dart';
import '../screens/security_screen.dart';
import '../sync/sync_service.dart';
import 'common.dart';
import 'value_tile.dart';

/// Einstellungen zu Konto, Familie und Verbindung.
class AccountTiles extends StatelessWidget {
  const AccountTiles({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final sync = state.sync;
    return ListenableBuilder(
      listenable: Listenable.merge([sync, for (final a in state.areas) a.sync]),
      builder: (context, _) {
        final account = sync.account;
        return Column(
          children: [
            for (final s in [sync, for (final a in state.areas) a.sync])
              if (s.notice case final notice?)
                ValueTile(
                  leading: const Icon(Icons.info_outline),
                  title: Text(notice),
                  keepTrailing: true,
                  trailing: IconButton(
                    tooltip: 'Ausblenden',
                    icon: const Icon(Icons.close),
                    onPressed: s.clearNotice,
                  ),
                ),
            if (sync.enabled) ..._connection(context, sync),
            for (final area in state.areas) ...[
              if (area.error case final error?)
                ValueTile(
                  leading: Icon(Icons.error_outline,
                      color: Theme.of(context).colorScheme.error),
                  title: Text('${area.audience.content} nur auf diesem Gerät'),
                  subtitle:
                      Text('Der Server nimmt sie noch nicht an: $error'),
                ),
              if (sync.problem == null)
                if (area.sync.problem case final problem?)
                  ValueTile(
                    leading: Icon(Icons.error_outline,
                        color: Theme.of(context).colorScheme.error),
                    title: Text('${area.audience.content} nicht abgeglichen'),
                    subtitle: Text(area.sync.error ?? problem.text),
                  ),
            ],
            if (account == null)
              ValueTile(
                leading: const Icon(Icons.login),
                title: const Text('Anmelden oder Konto anlegen'),
                subtitle: const Text('Damit die ganze Familie dieselben '
                    'Listen und Termine sieht'),
                onTap: () => openScreen(context, const WelcomeScreen()),
              )
            else ...[
              ValueTile(
                leading: const Icon(Icons.account_circle_outlined),
                title: Text(state.data.member(account.id)?.name ??
                    account.user),
                subtitle: Text(
                    'Angemeldet als ${account.user} · ${account.role.label}'),
                onTap: () => showEditor(context, const _NameEditor()),
              ),
              ValueTile(
                leading: const Icon(Icons.group_outlined),
                title: const Text('Familienmitglieder'),
                onTap: () => openScreen(context, const MembersScreen()),
              ),
              if (state.can(Permission.manageFamily))
                ValueTile(
                  leading: const Icon(Icons.home_outlined),
                  title: const Text('Home Assistant'),
                  subtitle: const Text('Zugriff auf Listen und Kalender'),
                  onTap: () => openScreen(context, const AccessScreen()),
                ),
              ValueTile(
                leading: const Icon(Icons.security),
                title: const Text('Anmeldung und Sicherheit'),
                subtitle: const Text(
                    'Passwort, Passkeys, Bestätigung in zwei Schritten'),
                onTap: () => openScreen(context, const SecurityScreen()),
              ),
              ValueTile(
                leading: const Icon(Icons.logout),
                title: const Text('Abmelden'),
                onTap: () => _logout(context, state),
              ),
            ],
          ],
        );
      },
    );
  }

  List<Widget> _connection(BuildContext context, SyncService sync) {
    final problem = sync.problem;
    final host = SyncService.wsUri(sync.url!).host;
    return [
      if (problem != null)
        ValueTile(
          leading: Icon(Icons.error_outline,
              color: Theme.of(context).colorScheme.error),
          title: Text(problem.title),
          subtitle: Text(sync.error ?? problem.text),
          onTap: problem.needsLogin
              ? () => openScreen(context, const AccountForm(AccountFormMode.login))
              : null,
        )
      else
        ValueTile(
          leading: Icon(_statusIcon(sync.displayStatus)),
          title: Text(_statusText(sync.displayStatus)),
          subtitle: Text([
            host,
            if (sync.displayStatus == SyncStatus.offline) ?sync.error,
          ].join(' · ')),
        ),
      if (sync.clockWarning case final warning?)
        ValueTile(
          leading: const Icon(Icons.schedule),
          title: const Text('Geräteuhr geht falsch'),
          subtitle: Text(warning),
        ),
    ];
  }

  static IconData _statusIcon(SyncStatus s) => switch (s) {
        SyncStatus.online || SyncStatus.otherTab => Icons.cloud_done_outlined,
        SyncStatus.connecting => Icons.cloud_sync_outlined,
        SyncStatus.offline || SyncStatus.off => Icons.cloud_off_outlined,
      };

  static String _statusText(SyncStatus s) => switch (s) {
        SyncStatus.online => 'Abgeglichen',
        SyncStatus.otherTab => 'Abgeglichen über einen anderen Tab',
        SyncStatus.connecting => 'Verbinde …',
        SyncStatus.offline => 'Offline – Änderungen werden später übertragen',
        SyncStatus.off => 'Aus',
      };

  Future<void> _logout(BuildContext context, AppState state) async {
    final pending = await state.hasPending();
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Abmelden?'),
        content: Text(pending
            ? 'Achtung: Auf diesem Gerät gibt es Änderungen, die noch nicht '
                'auf dem Server sind. Sie gehen beim Abmelden verloren.'
            : 'Die Daten werden von diesem Gerät entfernt. Auf dem Server '
                'bleiben sie erhalten.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(pending ? 'Trotzdem abmelden' : 'Abmelden')),
        ],
      ),
    );
    if (ok == true) await state.accounts.logout();
  }
}

/// Schalter für Benachrichtigungen auf diesem Gerät.
class NotifyTiles extends StatelessWidget {
  const NotifyTiles({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.notifications_outlined),
          title: const Text('Wenn jemand etwas abhakt'),
          subtitle: const Text('Nur auf diesem Gerät'),
          value: state.notify,
          onChanged: (on) => switchNotify(context, checked: on),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.event_outlined),
          title: const Text('Wenn jemand einen Termin einträgt'),
          subtitle: const Text('Nur auf diesem Gerät'),
          value: state.notifyEvents,
          onChanged: (on) => switchNotify(context, events: on),
        ),
      ],
    );
  }
}

Future<void> switchNotify(BuildContext context,
    {bool? checked, bool? events}) async {
  final messenger = ScaffoldMessenger.of(context);
  if (!await context
      .read<AppState>()
      .setNotify(checked: checked, events: events)) {
    messenger.showSnackBar(const SnackBar(
        content: Text('Benachrichtigungen sind nicht erlaubt. Bitte in den '
            'Einstellungen des Geräts oder Browsers freigeben.')));
  }
}

class _NameEditor extends StatefulWidget {
  const _NameEditor();

  @override
  State<_NameEditor> createState() => _NameEditorState();
}

class _NameEditorState extends State<_NameEditor> {
  late final _name = TextEditingController(
      text: context.read<AppState>().data.member(_id)?.name);
  late final _id = context.read<AppState>().sync.account!.id;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final name = _name.text.trim();
    setState(() => _error = name.isEmpty ? 'Bitte einen Namen eingeben' : null);
    if (_error != null) return false;
    await context.read<AppState>().update((d) => d.put(
        d.member(_id)?.copyWith(name: name) ??
            Member(id: _id, sort: newSort(), name: name)));
    return true;
  }

  @override
  Widget build(BuildContext context) => EditorFrame(
        title: 'Dein Name',
        onSave: _save,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
                labelText: 'Name',
                helperText: 'So sehen dich die anderen, zum Beispiel wenn du '
                    'etwas abhakst.',
                helperMaxLines: 3,
                errorText: _error),
          ),
        ],
      );
}
