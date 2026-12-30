import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../accounts.dart';
import '../activity.dart';
import '../app_state.dart';
import '../format.dart';
import '../sync/account_client.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/common.dart';

/// Zugänge für Home Assistant: einrichten und zurückziehen.
class AccessScreen extends StatefulWidget {
  const AccessScreen({super.key});

  @override
  State<AccessScreen> createState() => _AccessScreenState();
}

class _AccessScreenState extends State<AccessScreen> {
  late final Accounts _accounts = context.read<AppState>().accounts;
  late Future<List<DeviceAccess>> _accesses = _accounts.accesses();
  bool _busy = false;

  void _reload() => setState(() => _accesses = _accounts.accesses());

  /// Führt [action] aus und zeigt eine Fehlermeldung an.
  Future<T?> _run<T>(Future<T> Function() action) async {
    if (_busy) return null;
    setState(() => _busy = true);
    try {
      return await action();
    } on AccountException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final parents = await showDialog<bool>(
        context: context, builder: (_) => const _AddDialog());
    if (parents == null || !mounted) return;
    final link = await _run(() => _accounts.addAccess(parents: parents));
    if (link == null || !mounted) return;
    _reload();
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Mit Home Assistant verbinden'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('In Home Assistant unter „Einstellungen → Geräte & '
                'Dienste → Integration hinzufügen“ Tarno Link wählen und '
                'diesen Link einfügen. Er wird nur jetzt angezeigt. Gib ihn '
                'nicht weiter: Wer ihn hat, kann lesen und ändern, was Home '
                'Assistant darf.'),
            const SizedBox(height: 16),
            SelectableText(link),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Schließen')),
          FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: link));
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Link kopiert')));
                }
              },
              icon: const Icon(Icons.copy),
              label: const Text('Kopieren')),
        ],
      ),
    );
  }

  Future<void> _remove(DeviceAccess a) async {
    if (!await confirm(context,
            title: 'Zugang zurückziehen?',
            text: 'Home Assistant bekommt keine Änderungen mehr und kann '
                'nichts mehr eintragen. Was es schon eingetragen hat, bleibt.',
            action: 'Zurückziehen') ||
        !mounted) {
      return;
    }
    await _run(() => _accounts.removeAccess(a.id));
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final data = context.select((AppState s) => s.data);
    return Scaffold(
        appBar: AppBar(title: const Text('Home Assistant')),
        floatingActionButton: AddButton(
          tooltip: 'Zugang einrichten',
          onPressed: _busy ? null : _add,
        ),
        body: Narrow(
          child: FutureBuilder(
            future: _accesses,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: EmptyHint(
                    icon: Icons.cloud_off_outlined,
                    text: '${snapshot.error}',
                    action: FilledButton.tonal(
                        onPressed: _reload,
                        child: const Text('Erneut versuchen')),
                  ),
                );
              }
              final accesses = snapshot.data;
              if (accesses == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (accesses.isEmpty) {
                return const Center(
                  child: EmptyHint(
                    icon: Icons.home_outlined,
                    text: 'Home Assistant kann Listen und Kalender lesen und '
                        'selbst etwas eintragen, zum Beispiel wenn die '
                        'Waschmaschine fertig ist. Mit dem Plus richtest du '
                        'den Zugang ein.',
                  ),
                );
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 96),
                children: [
                  for (final a in accesses)
                    Padding(
                      padding: const EdgeInsets.only(bottom: rowGap),
                      child: Card(
                        child: ListTile(
                          leading: const Icon(Icons.home_outlined),
                          title: const Text('Home Assistant'),
                          subtitle: Text([
                            'Eingerichtet: '
                                '${formatDue(toWall(a.createdAt), true)}, '
                                '${memberName(data, a.creator)}',
                            a.parents
                                ? 'mit Listen nur für Eltern'
                                : 'ohne Listen nur für Eltern',
                          ].join('\n')),
                          trailing: IconButton(
                            tooltip: 'Zurückziehen',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: _busy ? null : () => _remove(a),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      );
  }
}

/// Liefert, ob der Zugang auch für Listen nur für Eltern gilt.
class _AddDialog extends StatefulWidget {
  const _AddDialog();

  @override
  State<_AddDialog> createState() => _AddDialogState();
}

class _AddDialogState extends State<_AddDialog> {
  bool _parents = false;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Zugang einrichten'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Home Assistant sieht dann alle Listen und Termine der '
                'Familie und kann sie ändern. Persönliche Listen sieht es '
                'nie.'),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Listen nur für Eltern'),
              subtitle: const Text('Alle, die Home Assistant benutzen, können '
                  'sie dort sehen.'),
              value: _parents,
              onChanged: (v) => setState(() => _parents = v),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(context, _parents),
              child: const Text('Zugang einrichten')),
        ],
      );
}
