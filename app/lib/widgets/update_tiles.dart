import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../update/release.dart';
import '../update/update_service.dart';
import '../wall_time.dart';

/// Einstellungen → Über: installierte Version und, wo die App sich selbst
/// aktualisieren kann, die Suche nach einer neueren.
class UpdateTiles extends StatelessWidget {
  const UpdateTiles({super.key, this.service});

  /// Für Tests; sonst [UpdateService.instance].
  final UpdateService? service;

  @override
  Widget build(BuildContext context) {
    final updates = service ?? UpdateService.instance;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final found = updates.available;
        final last = updates.lastCheck;
        final error = updates.error;
        return Column(
          children: [
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text('Version ${updates.version ?? '…'}'),
              subtitle: updates.supported && found == null && last != null
                  ? Text('Aktuell, geprüft: ${formatDue(toWall(last), true)}')
                  : null,
              trailing: !updates.supported || found != null
                  ? null
                  : updates.status == UpdateStatus.checking
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : TextButton(
                          onPressed: updates.check,
                          child: const Text('Suchen')),
            ),
            if (found != null)
              ListTile(
                leading: const Icon(Icons.system_update_alt),
                title: Text('Version ${found.version} ist verfügbar'),
                subtitle: switch (updates.status) {
                  UpdateStatus.downloading => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Wird geladen: '
                            '${(updates.progress * 100).round()} %'),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: updates.progress),
                      ],
                    ),
                  UpdateStatus.installing => const Text('Wird installiert …'),
                  _ => Text(_megabytes(found.size)),
                },
                trailing: updates.busy
                    ? null
                    : FilledButton(
                        onPressed: () => _install(context, updates, found),
                        child: const Text('Installieren')),
              ),
            if (error != null)
              ListTile(
                leading: Icon(Icons.error_outline,
                    color: Theme.of(context).colorScheme.error),
                title: Text(error),
              ),
            if (updates.supported)
              SwitchListTile(
                secondary: const Icon(Icons.update),
                title: const Text('Automatisch nach Updates suchen'),
                subtitle: const Text('Fragt gelegentlich bei GitHub nach'),
                value: updates.auto,
                onChanged: updates.setAuto,
              ),
          ],
        );
      },
    );
  }

  static String _megabytes(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} MB';

  static Future<void> _install(
      BuildContext context, UpdateService updates, AppRelease found) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Version ${found.version} installieren?'),
        content: Text('${_megabytes(found.size)} werden heruntergeladen. '
            'Danach fragt Android, ob die App aktualisiert werden soll. Beim '
            'ersten Mal muss Tarno Link dafür das Installieren von Apps '
            'erlaubt werden.\n\nDeine Daten bleiben erhalten.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Später')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Installieren')),
        ],
      ),
    );
    if (go == true) await updates.install();
  }
}
