import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../format.dart';
import '../icons.dart';
import '../models.dart';
import '../shared_list.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/item_steps.dart';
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

  /// Erledigtes aufgeklappt.
  bool _showDone = false;
  Future<void>? _loading;
  Timer? _timer;

  /// Mit diesem Namen hakt der Besucher ab; bleibt in diesem Browser.
  static const _kName = 'guestName';
  final _prefs = SharedPreferencesAsync();
  String? _name;

  /// Gerade Abgehaktes, bis der Server es bestätigt hat, nach ID.
  final _sending = <String, GuestCheck>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.client == null) return;
    _start();
    _prefs.getString(_kName).then((name) {
      if (mounted) setState(() => _name ??= name);
    });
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

  Future<void> _load() =>
      _loading ??= _fetch().whenComplete(() => _loading = null);

  Future<void> _fetch() async {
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
    }
  }

  Future<String?> _askName() async {
    final name = await showDialog<String>(
        context: context, builder: (_) => _NameDialog(_name));
    if (name == null || !mounted) return null;
    setState(() => _name = name);
    unawaited(_prefs.setString(_kName, name));
    return name;
  }

  Future<void> _check(ListItem item, bool done) async {
    if (_sending.containsKey(item.id)) return;
    final messenger = ScaffoldMessenger.of(context);
    final name = _name ?? await _askName();
    if (name == null || !mounted) return;
    final check = GuestCheck(item.id, done, name);
    setState(() => _sending[item.id] = check);
    String? error;
    try {
      await widget.client!.check(check);
    } on CheckForbidden {
      error = 'Abhaken ist in dieser Liste nicht mehr erlaubt.';
    } on ShareGone {
      // Zeigt gleich der nächste Abruf.
    } catch (e) {
      debugPrint('Nicht abgehakt: $e');
      error = 'Das hat nicht geklappt. Bitte versuch es noch einmal.';
    }
    // Ein laufender Abruf kennt den neuen Stand womöglich noch nicht.
    await _loading;
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    setState(() => _sending.remove(item.id));
    if (error != null) {
      messenger.showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Widget _tile(ListItem item, bool mayCheck, bool memo) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, label) = item.done
        ? (Icons.check_circle, 'Erledigt')
        : item.pausedOn(today())
            ? (Icons.pause_circle_outline, 'Pausiert')
            : (Icons.circle_outlined, 'Offen');
    // Was die Familie abgehakt hat, bleibt es.
    final checkbox = mayCheck &&
        (item.done ? item.guest != null : !item.pausedOn(today()));
    return Padding(
      key: ValueKey(item.id),
      padding: const EdgeInsets.only(bottom: rowGap),
      child: Card(
        child: ListTile(
          titleAlignment: stepsAlignment(item),
          leading: memo
              ? PointMark(done: item.done)
              : SizedBox.square(
                  dimension: mayCheck ? kMinInteractiveDimension : null,
                  child: checkbox
                      ? DoneCheckbox(
                          label: '${item.text} erledigt',
                          value: item.done,
                          onChanged: (v) => _check(item, v),
                        )
                      : Icon(icon,
                          semanticLabel: label,
                          color:
                              item.done ? scheme.primary : scheme.onSurfaceVariant),
                ),
          title: ItemTitle(item),
          subtitle: withSteps(item, itemDetails(context, item,
              checked: item.guest,
              tag: item.done || item.pausedOn(today())
                  ? item.tag
                  : null)),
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
    var shared = _shared;
    if (shared == null) {
      return _failed
          ? _message(Icons.cloud_off_outlined,
              'Die Liste lässt sich gerade nicht laden.',
              retry: true)
          : const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    for (final c in _sending.values) {
      shared = shared!.withCheck(c);
    }
    final SharedList(:list, :items, :check, :tagIcons) = shared!;
    Widget tile(ListItem i) => _tile(i, check, list.memo);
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
              if (check)
                Tooltip(
                  message: 'Name beim Abhaken',
                  child: TextButton.icon(
                    onPressed: _askName,
                    icon: const Icon(Icons.person_outline),
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 100),
                      child: Text(_name ?? 'Dein Name',
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                )
              else
                Text('Nur Ansicht',
                    style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant)),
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
                ...itemsByGroup(list, open, tile, 
                    tagOf: (i) => i.tag, tagIcon: (t) => tagIcons[t]),
                if (paused.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: SectionTitle('Pausiert'),
                  ),
                  for (final i in paused) tile(i),
                ],
                if (done.isNotEmpty) ...[
                  DoneTitle(
                    count: done.length,
                    expanded: _showDone,
                    onToggle: () => setState(() => _showDone = !_showDone),
                  ),
                  if (_showDone)
                    for (final i in done) tile(i),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Fragt, unter welchem Namen abgehakt wird.
class _NameDialog extends StatefulWidget {
  const _NameDialog(this.name);

  final String? name;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.name);
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final name = GuestCheck.cleanName(_text.text);
    if (name.isEmpty) {
      setState(() => _error = 'Bitte gib einen Namen ein.');
    } else {
      Navigator.pop(context, name);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Wie heißt du?'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Der Name steht an allem, was du abhakst. Ihn sehen alle, '
                'die diese Liste sehen.'),
            const SizedBox(height: 16),
            TextField(
              controller: _text,
              autofocus: true,
              maxLength: GuestCheck.maxName,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                  labelText: 'Dein Name', errorText: _error, counterText: ''),
              onSubmitted: (_) => _save(),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen')),
          FilledButton(onPressed: _save, child: const Text('Speichern')),
        ],
      );
}
