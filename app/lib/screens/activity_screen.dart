import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../activity.dart';
import '../app_state.dart';
import '../format.dart';
import '../icons.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'list_screen.dart';

/// Wer zuletzt was abgehakt hat, über alle Listen.
class ActivityScreen extends StatelessWidget {
  const ActivityScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final items = recentlyChecked(data)
        .where((i) => data.list(i.listId) != null)
        .take(200)
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Zuletzt abgehakt')),
      body: Narrow(
        child: items.isEmpty
            ? const EmptyHint(
                icon: Icons.history, text: 'Noch nichts abgehakt.')
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 32),
                separatorBuilder: (_, _) => const SizedBox(height: rowGap),
                itemCount: items.length,
                itemBuilder: (context, n) {
                  final item = items[n];
                  final list = data.list(item.listId)!;
                  return Card(
                      child: ListTile(
                    leading: ListIcon(list.icon),
                    title: Text(item.text),
                    subtitle:
                        Text('${formatChecked(item, data)} · ${list.name}'),
                    onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                            builder: (_) => ListScreen(
                                listId: list.id, showDone: true))),
                  ));
                },
              ),
      ),
    );
  }
}
