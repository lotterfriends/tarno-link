import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../sync/account_client.dart';
import 'common.dart';

/// Liste per Link freigeben, den Link kopieren oder zurückziehen.
class ShareDialog extends StatefulWidget {
  const ShareDialog(this.list, {super.key});

  final PlannerList list;

  @override
  State<ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<ShareDialog> {
  bool _busy = false;

  /// Vor dem Erstellen gewählt, danach gilt [ListShare.check].
  bool _check = false;
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on AccountException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke() async {
    if (!await confirm(context,
            title: 'Link zurückziehen?',
            text: 'Wer ihn hat, sieht „${widget.list.name}“ dann nicht mehr. '
                'Ein neuer Link ist jederzeit möglich, der alte bleibt '
                'ungültig.',
            action: 'Zurückziehen') ||
        !mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    await _run(() async {
      final done = await context.read<AppState>().shares.revoke(widget.list);
      messenger.showSnackBar(SnackBar(
          content: Text(done
              ? 'Link zurückgezogen'
              : 'Keine Verbindung: Der Link endet, sobald dieses Gerät wieder '
                  'verbunden ist.')));
      if (mounted) navigator.pop();
    });
  }

  Future<void> _copy(String link) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) Navigator.pop(context);
    messenger.showSnackBar(const SnackBar(content: Text('Link kopiert')));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final share = state.data.share(widget.list.id);
    // Währenddessen abgemeldet oder zum Kinderkonto geworden.
    final link =
        share == null || !state.shares.allowedFor(widget.list)
        ? null : state.shares.linkOf(share);
    final check = share?.check ?? _check;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(link == null ? 'Per Link freigeben' : 'Freigegebener Link'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Jeder mit dem Link sieht „${widget.list.name}“ im Browser, ohne '
              'Anmeldung und immer auf dem aktuellen Stand: alle Einträge mit '
              'Terminen, Notizen und Preisen. Andere Listen bleiben '
              'unsichtbar.'),
          const SizedBox(height: 8),
          if (!widget.list.memo)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Abhaken erlauben'),
              subtitle: Text(check
                  ? 'Besucher geben dafür einen Namen an. Er steht dann am '
                      'Eintrag, für euch und für alle mit dem Link.'
                  : 'Ändern lässt sich über den Link nichts.'),
              value: check,
              onChanged: _busy || !state.shares.allowed
                  ? null
                  : (v) => share == null
                      ? setState(() => _check = v)
                      : state.shares.setCheck(widget.list, v),
            ),
          if (link != null) ...[
            const SizedBox(height: 16),
            SelectableText(link),
          ],
          if (link != null)
            if (state.shares.problemOf(widget.list) case final problem?) ...[
              const SizedBox(height: 16),
              Text('Der Link zeigt einen älteren Stand. $problem',
                  style: TextStyle(color: theme.colorScheme.error)),
            ],
          if (_error case final error?) ...[
            const SizedBox(height: 16),
            Text(error, style: TextStyle(color: theme.colorScheme.error)),
          ],
        ],
      ),
      actions: [
        if (link == null) ...[
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen')),
          FilledButton.icon(
              onPressed: _busy || !state.shares.allowed
                  ? null
                  : () => _run(() => state.shares
                      .create(widget.list, check: _check)),
              icon: const Icon(Icons.link),
              label: const Text('Link erstellen')),
        ] else ...[
          TextButton(
              onPressed: _busy ? null : _revoke,
              style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.error),
              child: const Text('Zurückziehen')),
          FilledButton.icon(
              onPressed: () => _copy(link),
              icon: const Icon(Icons.copy),
              label: const Text('Kopieren')),
        ],
      ],
    );
  }
}
