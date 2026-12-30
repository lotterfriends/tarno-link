import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../accounts.dart';
import '../app_state.dart';
import '../models.dart';
import '../permissions.dart';
import '../sync/account_client.dart';
import '../sync/sync_records.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Konten der Familie: ansehen, einladen, entfernen.
class MembersScreen extends StatefulWidget {
  const MembersScreen({super.key});

  @override
  State<MembersScreen> createState() => _MembersScreenState();
}

class _MembersScreenState extends State<MembersScreen> {
  late final Accounts _accounts = context.read<AppState>().accounts;
  late Future<List<ServerMember>> _members = _accounts.members();
  late Set<String> _known = _memberIds(context.read<AppState>());
  bool _busy = false;

  static Set<String> _memberIds(AppState state) =>
      state.data.table(Kind.member).keys.toSet();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Hat inzwischen jemand die Einladung angenommen, neu vom Server holen.
    final now = _memberIds(context.watch<AppState>());
    if (!_known.containsAll(now)) _members = _accounts.members();
    _known = now;
  }

  void _reload() => setState(() => _members = _accounts.members());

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

  Future<void> _invite() async {
    final who = await showDialog<_RoleChoice>(
      context: context,
      builder: (_) => _RoleDialog(
        title: 'Wer soll dazukommen?',
        action: 'Weiter',
        kids: context.read<AppState>().data.children,
      ),
    );
    if (who == null || !mounted) return;
    final link =
        await _run(() => _accounts.invite(who.role, childId: who.childId));
    if (link == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Einladung'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Schick diesen Link an die Person, die dazukommen '
                'soll. Er gilt sieben Tage und für ein Konto. Im Browser '
                'öffnet er die Webapp, in der Android-App lässt er sich unter '
                '„Einladung annehmen“ einfügen.'),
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
                if (c.mounted) Navigator.pop(c);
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

  Future<void> _edit(ServerMember m, String name) async {
    final state = context.read<AppState>();
    final next = await showDialog<_RoleChoice>(
      context: context,
      builder: (_) => _RoleDialog(
        title: name,
        action: 'Speichern',
        kids: state.data.children,
        initial: (role: m.role, childId: state.data.member(m.id)?.childId),
      ),
    );
    if (next == null || !mounted) return;
    await _run(() async {
      if (next.role != m.role) await _accounts.setRole(m.id, next.role);
      final member = state.data.member(m.id);
      if (member != null && member.childId != next.childId) {
        await state.put(member.copyWith(childId: () => next.childId));
      }
    });
    if (mounted) _reload();
  }

  Future<void> _remove(ServerMember m, String name,
      {required bool self, required bool last}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(self ? 'Eigenes Konto löschen?' : '$name entfernen?'),
        content: Text(last
            ? 'Du bist das letzte Mitglied. Mit deinem Konto werden alle '
                'Listen, Termine, Notizen und Tagebücher der Familie gelöscht, auf dem '
                'Server und auf diesem Gerät.'
            : self
                ? 'Du verlierst den Zugang zur Familie, und die Daten werden '
                    'von diesem Gerät entfernt. Die anderen behalten sie. '
                    'Deine persönlichen Listen, Tagebücher und Notizen '
                    'werden endgültig gelöscht.'
                : 'Das Konto wird gelöscht und bekommt keine Änderungen mehr. '
                    'Was schon auf den Geräten liegt, bleibt dort. Persönliche '
                    'Listen, Tagebücher und Notizen des Kontos werden auf '
                    'dem Server endgültig gelöscht.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(last
                  ? 'Alles löschen'
                  : self
                      ? 'Konto löschen'
                      : 'Entfernen')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final navigator = Navigator.of(context);
    await _run(() => _accounts.remove(m.id));
    if (!mounted) return;
    if (context.read<AppState>().sync.enabled) {
      _reload();
    } else {
      navigator.popUntil((r) => r.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final me = state.sync.account?.id;
    return Scaffold(
      appBar: AppBar(title: const Text('Familienmitglieder')),
      floatingActionButton: !state.can(Permission.manageFamily)
          ? null
          : AddButton(
        tooltip: 'Einladen',
        icon: Icons.person_add_outlined,
        onPressed: _busy ? null : _invite,
      ),
      body: Narrow(
        child: FutureBuilder(
          future: _members,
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
            final members = snapshot.data;
            if (members == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final manage = state.can(Permission.manageFamily);
            return ListView(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 96),
              children: [
                for (final m in members)
                  () {
                    final self = m.id == me;
                    final member = state.data.member(m.id);
                    final name = member?.name ?? m.user;
                    final kid = state.data.child(member?.childId);
                    final tile = ListTile(
                      leading: PersonAvatar(
                          member ?? Member(id: m.id, sort: 0, name: name)),
                      title: Text(self ? '$name (du)' : name),
                      subtitle: Text([
                        m.role.label,
                        m.user,
                        if (kid != null && kid.name != name)
                          'verknüpft mit ${kid.name}',
                      ].join(' · ')),
                      onTap: manage && !_busy ? () => _edit(m, name) : null,
                      trailing: manage
                          ? IconButton(
                              tooltip: self
                                  ? 'Eigenes Konto löschen'
                                  : '$name entfernen',
                              icon: Icon(self
                                  ? Icons.delete_outline
                                  : Icons.person_remove_outlined),
                              onPressed: _busy
                                  ? null
                                  : () => _remove(m, name,
                                      self: self,
                                      last: members.length == 1),
                            )
                          : null,
                    );
                    return Padding(
                      padding: const EdgeInsets.only(bottom: rowGap),
                      child: Card(child: tile),
                    );
                  }(),
              ],
            );
          },
        ),
      ),
    );
  }
}

typedef _RoleChoice = ({Role role, String? childId});

/// Rolle und, bei Kindern, das verknüpfte Kind.
class _RoleDialog extends StatefulWidget {
  const _RoleDialog({
    required this.title,
    required this.action,
    required this.kids,
    this.initial = (role: Role.parent, childId: null),
  });

  final String title;
  final String action;
  final List<Child> kids;
  final _RoleChoice initial;

  @override
  State<_RoleDialog> createState() => _RoleDialogState();
}

class _RoleDialogState extends State<_RoleDialog> {
  late Role _role = widget.initial.role;
  late String? _childId = widget.initial.childId;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<Role>(
                segments: [
                  for (final r in Role.values)
                    ButtonSegment(value: r, label: Text(r.label)),
                ],
                selected: {_role},
                onSelectionChanged: (v) => setState(() => _role = v.first),
              ),
              const SizedBox(height: 12),
              Text(_role == Role.parent
                  ? 'Darf Kinder anlegen und die Konten der Familie verwalten. '
                      'Sieht auch Listen, Tagebücher und Notizen nur für '
                      'Eltern.'
                  : 'Darf keine Kinder anlegen und keine Konten verwalten. '
                      'Sieht keine Listen, Tagebücher und Notizen nur für '
                      'Eltern.'),
              if (_role == Role.child) ...[
                const SizedBox(height: 16),
                PersonDropdown(
                  label: 'Gehört zu',
                  none: 'Keinem angelegten Kind',
                  people: widget.kids,
                  value: _childId,
                  onChanged: (v) => _childId = v,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(context, (
                    role: _role,
                    childId: _role == Role.child ? _childId : null,
                  )),
              child: Text(widget.action)),
        ],
      );
}
