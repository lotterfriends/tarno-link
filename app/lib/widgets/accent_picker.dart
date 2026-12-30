import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../theme.dart';
import 'common.dart';

/// Auswahl der eigenen Akzentfarbe: Vorschläge und ein frei wählbarer Farbton.
class AccentPicker extends StatelessWidget {
  const AccentPicker({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final chosen = state.accent;
    final own =
        chosen != null && !accentColors.any((c) => c.$2 == chosen);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Akzentfarbe', style: text.titleSmall),
        Text(
            state.sync.account == null
                ? 'Gilt auf diesem Gerät'
                : 'Gilt nur für dich, auf allen deinen Geräten',
            style: text.bodySmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final (name, color) in <(String, int?)>[
              ('Blauviolett', null),
              ...accentColors,
            ])
              _Dot(
                label: name,
                color: accentColor(Theme.of(context).brightness, color),
                selected: chosen == color,
                onTap: () => state.setAccent(color),
              ),
            _Dot(
              label: 'Eigene Farbe',
              color: own
                  ? accentColor(Theme.of(context).brightness, chosen)
                  : null,
              selected: own,
              onTap: () => showEditor(context, _HueEditor(own ? chosen : null)),
            ),
          ],
        ),
      ],
    );
  }
}

/// Farbpunkt; ohne [color] ein Kreis mit allen Farbtönen.
class _Dot extends StatelessWidget {
  const _Dot({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color? color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      child: IconButton(
        tooltip: label,
        onPressed: onTap,
        icon: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            gradient: color == null ? SweepGradient(colors: _hues) : null,
            border: selected
                ? Border.all(
                    color: scheme.onSurface,
                    width: 2,
                    strokeAlign: BorderSide.strokeAlignOutside)
                : null,
          ),
          child: selected
              ? Icon(Icons.check, size: 20, color: scheme.onPrimary)
              : color == null
                  ? const Icon(Icons.colorize, size: 18, color: Colors.black)
                  : null,
        ),
      ),
    );
  }
}

int _ofHue(double hue) =>
    HSLColor.fromAHSL(1, hue, 0.65, 0.62).toColor().toARGB32() & 0xFFFFFF;

final _hues = [
  for (var h = 0; h <= 360; h += 30) Color(0xFF000000 | _ofHue(h % 360)),
];

class _HueEditor extends StatefulWidget {
  const _HueEditor(this.accent);

  final int? accent;

  @override
  State<_HueEditor> createState() => _HueEditorState();
}

class _HueEditorState extends State<_HueEditor> {
  late double _hue = switch (widget.accent) {
    null => 210,
    final accent => HSLColor.fromColor(Color(0xFF000000 | accent)).hue,
  };

  Future<bool> _save() async {
    await context.read<AppState>().setAccent(_ofHue(_hue));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    // Vorschau in den Farben, die die App damit bekommt.
    return Theme(
      data: appTheme(brightness, _ofHue(_hue)),
      child: EditorFrame(
        title: 'Eigene Farbe',
        onSave: _save,
        children: [
          Container(
            height: 12,
            margin: const EdgeInsets.symmetric(horizontal: 24),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              gradient: LinearGradient(colors: _hues),
            ),
          ),
          Slider(
            min: 0,
            max: 359,
            value: _hue.clamp(0, 359),
            semanticFormatterCallback: (v) => 'Farbton ${v.round()} Grad',
            onChanged: (v) => setState(() => _hue = v),
          ),
        ],
      ),
    );
  }
}
