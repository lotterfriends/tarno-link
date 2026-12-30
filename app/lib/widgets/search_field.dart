import 'package:material_ui/material_ui.dart';

/// Eingabe für einen Suchtext mit Knopf zum Leeren.
class SearchField extends StatelessWidget {
  const SearchField(
      {super.key,
      required this.controller,
      required this.hint,
      required this.onChanged,
      this.autofocus = false});

  final TextEditingController controller;
  final String hint;

  /// Auch nach dem Leeren.
  final VoidCallback onChanged;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        autofocus: autofocus,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Suche leeren',
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    controller.clear();
                    onChanged();
                  }),
        ),
        onChanged: (_) => onChanged(),
      );
}
