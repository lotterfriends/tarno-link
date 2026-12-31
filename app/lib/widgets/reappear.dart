import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';

/// Blendet [child] kurz verzögert ein, wenn [id] gerade erst durch das Abhaken
/// von etwas Wiederholtem entstanden ist. Sonst stünde der nächste Termin so
/// schnell an derselben Stelle, als wäre nichts passiert.
class Reappear extends StatefulWidget {
  /// [id] ist auch der Schlüssel: Folgt an derselben Stelle etwas anderes,
  /// beginnt es von vorn.
  Reappear({required this.id, required this.child}) : super(key: ValueKey(id));

  final String id;
  final Widget child;

  @override
  State<Reappear> createState() => _ReappearState();
}

class _ReappearState extends State<Reappear>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
      // Auch bei reduzierten Bewegungen: Die Pause ist die Rückmeldung.
      animationBehavior: AnimationBehavior.preserve,
      value: 1);

  /// Zwei Drittel der Zeit ist nichts zu sehen.
  late final _shown = CurvedAnimation(
      parent: _controller, curve: const Interval(2 / 3, 1, curve: Curves.easeOut));

  @override
  void initState() {
    super.initState();
    if (context.read<AppState>().justFollowed(widget.id)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizeTransition(
        sizeFactor: _shown,
        child: FadeTransition(opacity: _shown, child: widget.child),
      );
}
