import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../photo.dart';
import '../recipe_import/page_fetch.dart';
import '../recipe_import/page_images.dart';
import '../recipe_import/recipe_import.dart';
import '../widgets/common.dart';
import '../widgets/item_images.dart';

/// Lässt Bilder der Webseite [link] auswählen und liefert sie als JPEG
/// (base64).
///
/// [onLoading] kommt nach der Auswahl, bevor das Verkleinern beginnt.
Future<List<String>> pickPageImages(
    BuildContext context, String link, VoidCallback onLoading) async {
  final state = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  final files = await Navigator.of(context).push<List<Uint8List>>(
      MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => PageImagesScreen(Uri.parse(link),
              fetch: (url, kind, {page}) async =>
                  pageFetch(state)(url, kind, page: page))));
  if (files == null || files.isEmpty) return const [];
  onLoading();
  final images = <String>[];
  for (final f in files) {
    try {
      if (await preparePhoto(f, itemPhoto) case final image?) images.add(image);
    } catch (e) {
      debugPrint('Bild nicht lesbar: $e');
    }
  }
  if (images.length < files.length) {
    messenger.showSnackBar(const SnackBar(
        content: Text('Ein Bild konnte nicht gelesen werden.')));
  }
  return images;
}

/// Sucht auf [url] nach Bildern und zeigt sie zur Auswahl.
class PageImagesScreen extends StatefulWidget {
  const PageImagesScreen(this.url, {super.key, required this.fetch});

  final Uri url;
  final PageFetch fetch;

  @override
  State<PageImagesScreen> createState() => _PageImagesScreenState();
}

class _PageImagesScreenState extends State<PageImagesScreen> {
  /// So viele werden höchstens gezeigt bzw. dafür abgerufen. Der Server
  /// begrenzt die Abrufe je Konto (FETCHES in server/src/accounts.ts).
  static const _maxShown = 12;
  static const _maxFetched = 20;

  /// Kleiner sind Symbole und Platzhalter.
  static const _minSide = 100;

  /// Gefundene Bilder nach ihrem Platz auf der Seite.
  final _found = <int, Uint8List>{};
  final _selected = <int>{};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    try {
      final page = await widget.fetch(widget.url, FetchKind.images);
      if (page.bytes case final bytes?) {
        await _show(0, bytes);
      } else {
        final images = pageImages(page.blocks, page.tags, page.url)
            .take(_maxFetched)
            .toList();
        var next = 0;
        ImportException? limit;
        Future<void> work() async {
          while (mounted &&
              limit == null &&
              next < images.length &&
              _found.length < _maxShown) {
            final i = next++;
            try {
              final image = await widget.fetch(images[i], FetchKind.image,
                  page: page.url);
              if (image.bytes case final bytes?) await _show(i, bytes);
            } on ImportException catch (e) {
              debugPrint('Bild der Seite: $e');
              if (e.limited) limit = e;
            }
          }
        }

        await Future.wait([for (var i = 0; i < 4; i++) work()]);
        _error = limit?.message;
      }
      if (_found.isEmpty) {
        _error ??= 'Auf dieser Seite waren keine passenden Bilder zu finden. '
            'Manche Seiten sperren die Suche.';
      }
    } on ImportException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _show(int place, Uint8List bytes) async {
    if (!await _usable(bytes) || !mounted || _found.length >= _maxShown) {
      return;
    }
    // Dasselbe Bild unter mehreren Adressen.
    if (_found.values.any((b) => listEquals(b, bytes))) return;
    setState(() => _found[place] = bytes);
  }

  Future<bool> _usable(Uint8List bytes) async {
    var side = 0;
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(bytes),
        getTargetSize: (w, h) {
          side = min(w, h);
          return const ui.TargetImageSize(width: 16);
        },
      );
      (await codec.getNextFrame()).image.dispose();
      codec.dispose();
    } catch (_) {
      return false;
    }
    return side >= _minSide;
  }

  Widget _tile(int place, Uint8List bytes, int number) {
    final scheme = Theme.of(context).colorScheme;
    final on = _selected.contains(place);
    return Semantics(
      key: ValueKey(place),
      button: true,
      selected: on,
      label: 'Bild $number',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(
            () => on ? _selected.remove(place) : _selected.add(place)),
        child: Stack(
          children: [
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: on ? scheme.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(11),
              ),
              child: ImageThumb(bytes, size: 144),
            ),
            if (on)
              Positioned(
                top: 8,
                right: 8,
                child: CircleAvatar(
                  radius: 13,
                  backgroundColor: scheme.primary,
                  child: Icon(Icons.check, size: 18, color: scheme.onPrimary),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final places = _found.keys.toList()..sort();
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Abbrechen',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Bilder der Seite', style: TextStyle(fontSize: 20)),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: FilledButton(
              onPressed: _selected.isEmpty
                  ? null
                  : () => Navigator.pop(context, [
                        for (final p in places)
                          if (_selected.contains(p)) _found[p]!,
                      ]),
              child: const Text('Anhängen'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Narrow(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_error case final error?)
                EmptyHint(icon: Icons.image_not_supported_outlined, text: error),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (i, p) in places.indexed)
                    _tile(p, _found[p]!, i + 1),
                ],
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                      child: CircularProgressIndicator(
                          semanticsLabel: 'Bilder werden gesucht')),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
