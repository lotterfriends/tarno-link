import 'models.dart';

/// Neues Bild aus einem JPEG (base64), geteilt für den Abgleich.
class NewItemImage {
  NewItemImage(String jpeg, [int index = 0])
      : _sort = newSort() + index,
        _parts = [
          for (var at = 0; at < jpeg.length; at += _partSize)
            jpeg.substring(at,
                at + _partSize < jpeg.length ? at + _partSize : jpeg.length),
        ];

  /// Gleichzeitig gewählte Bilder, in dieser Reihenfolge.
  static List<NewItemImage> all(List<String> jpegs) =>
      [for (final (i, j) in jpegs.indexed) NewItemImage(j, i)];

  /// Zeichen je Teil. Verschlüsselt und mit den übrigen Feldern bleibt er so
  /// unter der Datensatzgröße des Servers (48 KB).
  static const _partSize = 45000;

  final String id = newId();
  final int _sort;
  final List<String> _parts;

  /// Inhalte für `AppState.update`.
  Map<String, String> get contents => {
        for (final (i, data) in _parts.indexed) ItemImagePart.idOf(id, i): data,
      };

  /// Hängt das Bild an [item].
  void addTo(AppData data, ListItem item) {
    for (var i = 0; i < _parts.length; i++) {
      final part = ItemImagePart.idOf(id, i);
      data.put(ItemImagePart(
          id: part,
          sort: _sort,
          listId: item.listId,
          series: item.series,
          count: _parts.length,
          file: part));
    }
  }
}
