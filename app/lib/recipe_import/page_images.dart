import 'dart:math';

import 'recipe_page.dart';

/// Tags, in denen eine Seite ihre Bilder nennt. Gegenstück für die Webapp:
/// server/src/web-fetch.ts.
List<String> imageTags(String html) => [
      for (final m in RegExp(r'<(?:img|meta|base)\s[^<>]*>',
              caseSensitive: false)
          .allMatches(html))
        // Sehr lange enthalten das Bild selbst (data:).
        if (m[0]!.length <= 8000) m[0]!,
    ];

const _metaNames = {
  'og:image',
  'og:image:url',
  'og:image:secure_url',
  'twitter:image',
  'twitter:image:src',
};

/// Adressen der Bilder einer Seite, die wichtigsten zuerst: das Bild für
/// Vorschauen, dann die Angaben für Suchmaschinen (JSON-LD), dann die übrigen
/// in der Reihenfolge der Seite.
List<Uri> pageImages(List<String> blocks, List<String> tags, Uri page) {
  final parsed = [
    for (final t in tags) (name: _tagName(t), attributes: _attributes(t)),
  ];
  final base = parsed
      .where((t) => t.name == 'base')
      .map((t) => t.attributes['href'])
      .nonNulls
      .firstOrNull;
  if (base != null) page = resolveLink(page, base) ?? page;
  final links = [
    for (final (:name, :attributes) in parsed)
      if (name == 'meta' &&
          _metaNames.contains(
              (attributes['property'] ?? attributes['name'])?.toLowerCase()))
        ?attributes['content'],
    for (final b in blocks) ..._ldImages(decodeJsonLd(b), 0),
    for (final (:name, :attributes) in parsed)
      if (name == 'img' && !_small(attributes)) ?_source(attributes),
  ];
  return {
    for (final l in links)
      if (l.trim() case final l
          when l.isNotEmpty && !l.toLowerCase().startsWith('data:'))
        if (resolveLink(page, l)?.removeFragment() case final u?
            when !RegExp(r'\.(svg|ico)$', caseSensitive: false)
                .hasMatch(u.path))
          u,
  }.toList();
}

String _tagName(String tag) =>
    RegExp(r'^<(\w+)').firstMatch(tag)![1]!.toLowerCase();

Map<String, String> _attributes(String tag) {
  final out = <String, String>{};
  for (final m in RegExp(
          r'''([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))''')
      .allMatches(tag)) {
    // Wie im Browser gilt das erste.
    out.putIfAbsent(
        m[1]!.toLowerCase(), () => plainText(m[2] ?? m[3] ?? m[4]!));
  }
  return out;
}

/// Symbole und Zählpixel, soweit die Seite die Größe nennt.
bool _small(Map<String, String> a) => [a['width'], a['height']].any((v) {
      final n = int.tryParse(v?.replaceFirst('px', '') ?? '');
      return n != null && n < 64;
    });

/// Viele Seiten laden Bilder nach; `src` ist dann nur ein Platzhalter.
String? _source(Map<String, String> a) =>
    _largest(a['data-srcset'] ?? a['srcset']) ??
    a['data-src'] ??
    a['data-original'] ??
    a['data-lazy-src'] ??
    a['src'];

/// Größtes Bild aus `srcset`, aber nicht viel größer als nötig.
String? _largest(String? srcset) {
  if (srcset == null) return null;
  final all = [
    for (final m
        in RegExp(r'(\S+)\s+(\d{1,5}(?:\.\d+)?)([wx])(?=\s*(?:,|$))')
            .allMatches(srcset))
      if (!m[1]!.startsWith('data:'))
        (
          // „1x“ hat keine Breite; nur die Reihenfolge zählt.
          size: double.parse(m[2]!) * (m[3] == 'x' ? 400 : 1),
          url: m[1]!.replaceFirst(RegExp('^,+'), ''),
        ),
  ];
  if (all.isEmpty) return null;
  final fitting = all.where((c) => c.size <= 1600);
  final size = fitting.isEmpty
      ? all.map((c) => c.size).reduce(min)
      : fitting.map((c) => c.size).reduce(max);
  return all.firstWhere((c) => c.size == size).url;
}

/// Alle Angaben unter `image`, gleich in welcher Art von Eintrag.
Iterable<String> _ldImages(Object? v, int depth) sync* {
  if (depth > 8) return;
  if (v is Map<String, dynamic>) {
    yield* _urls(v['image'], 0);
    for (final e in v.values) {
      yield* _ldImages(e, depth + 1);
    }
  } else if (v is List) {
    for (final e in v) {
      yield* _ldImages(e, depth + 1);
    }
  }
}

Iterable<String> _urls(Object? v, int depth) sync* {
  if (depth > 4) return;
  switch (v) {
    case String():
      yield v;
    case List():
      for (final e in v) {
        yield* _urls(e, depth + 1);
      }
    case {'url': final Object url} || {'contentUrl': final Object url}:
      yield* _urls(url, depth + 1);
  }
}
