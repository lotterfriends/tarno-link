import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../icons.dart';
import '../models.dart';
import '../shared_list.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/item_text.dart';

/// Ansicht einer per Link freigegebenen Liste, ohne Konto und ohne Zugriff auf
/// Daten, die dieses Gerät sonst gespeichert hat.
class SharedListScreen extends StatefulWidget {
  const SharedListScreen(this.client, {super.key});

  /// `null`, wenn der Link ungültig ist.
  final SharedListClient? client;

  @override
  State<SharedListScreen> createState() => _SharedListScreenState();
}

class _SharedListScreenState extends State<SharedListScreen>
    with WidgetsBindingObserver {
  static const _every = Duration(seconds: 10);

  SharedList? _shared;
  DateTime? _asOf;
  bool _gone = false;
  bool _failed = false;
  bool _loading = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.client != null) _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    widget.client?.close();
    super.dispose();
  }

  /// Nur nachfragen, solange jemand hinsieht.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.client == null) return;
    if (state == AppLifecycleState.resumed) {
      _start();
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _timer?.cancel();
    }
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(_every, (_) => _load());
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final next = await widget.client!.fetch();
      if (!mounted) return;
      setState(() {
        _shared = next ?? _shared;
        _asOf = DateTime.now();
        _gone = _failed = false;
      });
    } on ShareGone {
      if (!mounted) return;
      _timer?.cancel();
      setState(() {
        _shared = null;
        _gone = true;
      });
    } catch (e) {
      debugPrint('Freigabe nicht geladen: $e');
      if (mounted) setState(() => _failed = true);
    } finally {
      _loading = false;
    }
  }

  Widget _tile(ListItem item) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, label) = item.done
        ? (Icons.check_circle, 'Erledigt')
        : item.pausedOn(today())
            ? (Icons.pause_circle_outline, 'Pausiert')
            : (Icons.circle_outlined, 'Offen');
    return Padding(
      key: ValueKey(item.id),
      padding: const EdgeInsets.only(bottom: rowGap),
      child: Card(
        child: ListTile(
          leading: Icon(icon,
              semanticLabel: label,
              color: item.done ? scheme.primary : scheme.onSurfaceVariant),
          title: ItemTitle(item),
          subtitle: itemDetails(context, item),
          trailing: item.price == null
              ? null
              : Text(formatPrice(item.price!),
                  style: Theme.of(context).textTheme.titleMedium),
        ),
      ),
    );
  }

  Widget _message(IconData icon, String text, {bool retry = false}) => Scaffold(
        body: Center(
          child: EmptyHint(
            icon: icon,
            text: text,
            action: retry
                ? FilledButton(
                    onPressed: _start, child: const Text('Erneut versuchen'))
                : null,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (widget.client == null) {
      return _message(Icons.link_off,
          'Dieser Link ist unvollständig. Bitte lass ihn dir noch einmal schicken.');
    }
    if (_gone) {
      return _message(Icons.link_off,
          'Diese Liste wird nicht mehr geteilt, oder der Link stimmt nicht.',
          retry: true);
    }
    final shared = _shared;
    if (shared == null) {
      return _failed
          ? _message(Icons.cloud_off_outlined,
              'Die Liste lässt sich gerade nicht laden.',
              retry: true)
          : const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final SharedList(:list, :items) = shared;
    bool isPaused(ListItem i) => !i.done && i.pausedOn(today());
    final open = items.where((i) => !i.done && !isPaused(i)).toList();
    final paused = items.where(isPaused).toList();
    final done = items.where((i) => i.done).toList();
    final theme = Theme.of(context);
    return Title(
      title: '${list.name} – Tarno Link',
      color: theme.colorScheme.primary,
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 24,
          bottom: ListHeader(
            leading: ListIcon(list.icon,
                size: 30, color: theme.colorScheme.primary),
            name: list.name,
            scaler: ListHeader.scalerOf(context),
            trailing: [
              Text('Nur Ansicht',
                  style: theme.textTheme.labelMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
        body: SafeArea(
          child: Narrow(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
              children: [
                if (_failed)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    child: Text(
                        'Keine Verbindung. Stand: '
                        '${formatDue(toWall(_asOf!), true)}',
                        style: TextStyle(color: theme.colorScheme.error)),
                  ),
                if (items.isEmpty)
                  EmptyHint(
                      leading: ListIcon(list.icon),
                      text: 'Diese Liste ist noch leer.'),
                if (list.offers)
                  ...itemsByStore(open, _tile)
                else
                  for (final i in open) _tile(i),
                if (paused.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: SectionTitle('Pausiert'),
                  ),
                  for (final i in paused) _tile(i),
                ],
                if (done.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: SectionTitle('Erledigt'),
                  ),
                  for (final i in done) _tile(i),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
