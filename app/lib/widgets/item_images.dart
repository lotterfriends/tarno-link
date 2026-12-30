import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../photo.dart';

/// Lässt Bilder auswählen und liefert sie als JPEG (base64).
///
/// [onLoading] kommt nach der Auswahl, bevor das Verkleinern beginnt.
Future<List<String>> pickItemImages(
    BuildContext context, VoidCallback onLoading) async {
  final messenger = ScaffoldMessenger.of(context);
  final images = <String>[];
  var failed = false;
  try {
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isNotEmpty) onLoading();
    for (final file in files) {
      final image = await preparePhoto(await file.readAsBytes(), itemPhoto);
      image == null ? failed = true : images.add(image);
    }
  } catch (e) {
    debugPrint('Bild nicht lesbar: $e');
    failed = true;
  }
  if (failed) {
    messenger.showSnackBar(const SnackBar(
        content: Text('Ein Bild konnte nicht gelesen werden. '
            'Bitte ein JPEG oder PNG wählen.')));
  }
  return images;
}

/// Beim Speichern, solange gewählte Bilder noch verkleinert werden.
void showImagesLoading(BuildContext context) =>
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Die Bilder werden noch geladen, bitte kurz warten.')));

/// Quadratische Vorschau eines Bildes.
class ImageThumb extends StatelessWidget {
  const ImageThumb(this.jpeg, {super.key, required this.size});

  final Uint8List jpeg;
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.memory(
          jpeg,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          // Klein im Speicher; doppelt, weil der Zuschnitt eine Seite kürzt.
          cacheWidth:
              (size * 2 * MediaQuery.devicePixelRatioOf(context)).round(),
          errorBuilder: (_, _, _) => _MissingImage(size: size),
        ),
      );
}

class _MissingImage extends StatelessWidget {
  const _MissingImage({this.size});

  final double? size;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: const Tooltip(
            message: 'Das Bild fehlt auf diesem Gerät',
            child: Center(child: Icon(Icons.broken_image_outlined))),
      );
}

/// Lädt [image] aus dem Bildspeicher. Mit einem Key je Bild verwenden.
class StoredImage extends StatefulWidget {
  const StoredImage(this.image, {super.key, this.size, required this.builder});

  final ItemImage image;

  /// Platz, solange das Bild lädt oder fehlt.
  final double? size;
  final Widget Function(Uint8List jpeg) builder;

  @override
  State<StoredImage> createState() => _StoredImageState();
}

class _StoredImageState extends State<StoredImage> {
  late final _jpeg = context.read<AppState>().loadImage(widget.image);

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _jpeg,
        builder: (_, s) => s.connectionState != ConnectionState.done
            ? SizedBox(width: widget.size, height: widget.size)
            : s.data == null
                ? _MissingImage(size: widget.size)
                : widget.builder(s.data!),
      );
}

/// Bilder eines Eintrags in der Liste, Antippen zeigt sie groß.
class ItemImagesRow extends StatelessWidget {
  const ItemImagesRow(this.images, {super.key, required this.title});

  final List<ItemImage> images;
  final String title;

  static const _size = 96.0;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (i, image) in images.indexed)
            Semantics(
              key: ValueKey(image.id),
              button: true,
              label: 'Bild ${i + 1} zu $title',
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => showItemImages(context, images, first: i),
                child: StoredImage(
                  image,
                  size: _size,
                  builder: (jpeg) => ImageThumb(jpeg, size: _size),
                ),
              ),
            ),
        ],
      );
}

/// Bilder im Formular: vorhandene, neu gewählte und ein Feld für weitere.
class ItemImagesField extends StatelessWidget {
  const ItemImagesField({
    super.key,
    required this.images,
    required this.added,
    required this.onRemove,
    required this.onRemoveAdded,
    required this.onAdd,
    this.loading = false,
  });

  final List<ItemImage> images;

  /// Noch nicht gespeicherte Bilder.
  final List<Uint8List> added;
  final ValueChanged<ItemImage> onRemove;
  final ValueChanged<Uint8List> onRemoveAdded;
  final VoidCallback onAdd;
  final bool loading;

  static const _size = 88.0;

  Widget _tile(Widget image, VoidCallback onRemove) => Stack(
        children: [
          image,
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              tooltip: 'Bild entfernen',
              style: IconButton.styleFrom(
                  backgroundColor: Colors.black54,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.square(28),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              iconSize: 18,
              icon: const Icon(Icons.close),
              onPressed: onRemove,
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (i, image) in images.indexed)
          _tile(
            InkWell(
              onTap: () => showItemImages(context, images, first: i),
              child: StoredImage(
                image,
                key: ValueKey(image.id),
                size: _size,
                builder: (jpeg) => ImageThumb(jpeg, size: _size),
              ),
            ),
            () => onRemove(image),
          ),
        for (final jpeg in added)
          _tile(ImageThumb(jpeg, size: _size), () => onRemoveAdded(jpeg)),
        Tooltip(
          message: 'Bild hinzufügen',
          child: Material(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: loading ? null : onAdd,
              child: SizedBox.square(
                dimension: _size,
                child: loading
                    ? const Center(child: CircularProgressIndicator())
                    : Icon(Icons.add_photo_alternate_outlined,
                        color: scheme.primary),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

Future<void> showItemImages(BuildContext context, List<ItemImage> images,
        {int first = 0}) =>
    Navigator.of(context).push(MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _ImageViewer(images, first: first)));

/// Bilder groß: wischen zum Blättern, mit zwei Fingern oder Mausrad zoomen.
class _ImageViewer extends StatefulWidget {
  const _ImageViewer(this.images, {required this.first});

  final List<ItemImage> images;
  final int first;

  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> {
  late final _pages = PageController(initialPage: widget.first);
  final _zoom = TransformationController();
  late int _page = widget.first;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() {
      final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
      if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _go(int page) => _pages.animateToPage(page,
      duration: const Duration(milliseconds: 250), curve: Curves.easeOut);

  @override
  Widget build(BuildContext context) {
    final count = widget.images.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        leading: IconButton(
          tooltip: 'Schließen',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: count == 1
            ? null
            : Text('${_page + 1} von $count',
                style: const TextStyle(fontSize: 16, color: Colors.white)),
        actions: [
          if (count > 1) ...[
            IconButton(
              tooltip: 'Vorheriges Bild',
              icon: const Icon(Icons.chevron_left),
              onPressed: _page == 0 ? null : () => _go(_page - 1),
            ),
            IconButton(
              tooltip: 'Nächstes Bild',
              icon: const Icon(Icons.chevron_right),
              onPressed: _page == count - 1 ? null : () => _go(_page + 1),
            ),
          ],
        ],
      ),
      body: PageView(
        controller: _pages,
        // Vergrößert verschiebt Wischen das Bild.
        physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
        onPageChanged: (i) => setState(() {
          _page = i;
          _zoom.value = Matrix4.identity();
        }),
        children: [
          for (final (i, image) in widget.images.indexed)
            InteractiveViewer(
              transformationController: i == _page ? _zoom : null,
              panEnabled: _zoomed,
              maxScale: 5,
              child: Center(
                child: IconTheme(
                  data: const IconThemeData(color: Colors.white),
                  child: StoredImage(
                    image,
                    key: ValueKey(image.id),
                    builder: (jpeg) => Image.memory(jpeg,
                        errorBuilder: (_, _, _) => const _MissingImage()),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Neu gewählte Bilder, bis sie gespeichert werden.
class PickedImages {
  final _jpegs = <Uint8List, String>{};

  List<Uint8List> get previews => _jpegs.keys.toList();
  List<String> get jpegs => _jpegs.values.toList();
  int get length => _jpegs.length;
  bool get isEmpty => _jpegs.isEmpty;

  void add(List<String> jpegs) {
    for (final j in jpegs) {
      _jpegs[base64Decode(j)] = j;
    }
  }

  void remove(Uint8List preview) => _jpegs.remove(preview);
  void clear() => _jpegs.clear();
}
