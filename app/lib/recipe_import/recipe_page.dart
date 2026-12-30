import 'dart:convert';
import 'dart:math';

import '../models.dart';

/// Findet in einer Webseite die Angaben, die sie für Suchmaschinen enthält
/// (JSON-LD, https://schema.org/Recipe). Gegenstück für die Webapp:
/// server/src/web-fetch.ts.
List<String> jsonLdBlocks(String html) {
  final out = <String>[];
  final lower = html.toLowerCase();
  for (var at = 0;;) {
    final start = lower.indexOf('<script', at);
    final open = start < 0 ? -1 : lower.indexOf('>', start);
    final end = open < 0 ? -1 : lower.indexOf('</script', open);
    if (end < 0) return out;
    if (lower.substring(start, open).contains('application/ld+json')) {
      out.add(html.substring(open + 1, end));
    }
    at = end;
  }
}

/// Adresse aus einem eingefügten Text, auch wenn mehr darin steht („Schau
/// mal: https://…“) oder das `https://` fehlt.
Uri? webUrl(String text) {
  text = text.trim();
  final found =
      RegExp(r'https?://\S+', caseSensitive: false).firstMatch(text)?[0] ??
          (RegExp(r'^[^\s/:@]+\.[^\s:@]+$').hasMatch(text)
              ? 'https://$text'
              : null);
  final url = found == null ? null : Uri.tryParse(found);
  return url == null || url.host.isEmpty ? null : url;
}

/// Name eines Servers, wie ihn das Netz kennt: `müller.de` heißt dort
/// `xn--mller-kva.de` (Punycode, RFC 3492). [Uri] liefert ihn mit
/// Prozentzeichen kodiert.
String asciiHost(String host) {
  if (!host.contains('%') && host.codeUnits.every((c) => c < 128)) return host;
  try {
    host = Uri.decodeComponent(host).toLowerCase();
  } on ArgumentError {
    return host;
  }
  return host
      .split('.')
      .map((l) => l.codeUnits.every((c) => c < 128) ? l : 'xn--${_punycode(l)}')
      .join('.');
}

String _punycode(String label) {
  String digit(int d) => String.fromCharCode(d < 26 ? 97 + d : 22 + d);
  final runes = label.runes.toList();
  final basic = runes.where((c) => c < 128).toList();
  final out = StringBuffer(String.fromCharCodes(basic));
  if (basic.isNotEmpty) out.write('-');
  var (n, delta, bias, done) = (128, 0, 72, basic.length);
  while (done < runes.length) {
    final next = runes.where((c) => c >= n).reduce(min);
    delta += (next - n) * (done + 1);
    n = next;
    for (final c in runes) {
      if (c < n) delta++;
      if (c != n) continue;
      var q = delta;
      for (var k = 36;; k += 36) {
        final t = (k - bias).clamp(1, 26);
        if (q < t) break;
        out.write(digit(t + (q - t) % (36 - t)));
        q = (q - t) ~/ (36 - t);
      }
      out.write(digit(q));
      // Neue Schwelle (adapt).
      delta = done == basic.length ? delta ~/ 700 : delta ~/ 2;
      delta += delta ~/ (done + 1);
      var k = 0;
      for (; delta > 455; k += 36) {
        delta ~/= 35;
      }
      bias = k + 36 * delta ~/ (delta + 38);
      delta = 0;
      done++;
    }
    delta++;
    n++;
  }
  return '$out';
}

/// Liest das Rezept aus den JSON-LD-Blöcken einer Seite; `null` = keins da.
/// [image] ist die Adresse des Bildes.
({Recipe recipe, Uri? image})? readRecipe(List<String> blocks, Uri page) {
  for (final node in blocks.expand((b) => _recipes(decodeJsonLd(b), 0))) {
    final name = _text(node['name']);
    final ingredients = [
      for (final i in _list(node['recipeIngredient'] ?? node['ingredients']))
        if (_text(i) case final t when t.isNotEmpty) _cut(t, 300),
    ];
    final steps = _steps(node['recipeInstructions'], 0).join('\n');
    // Verweise auf andere Rezepte haben nur einen Namen.
    if (name.isEmpty || ingredients.isEmpty && steps.isEmpty) continue;
    final minutes = _minutes(node['totalTime']) ??
        switch ((_minutes(node['prepTime']), _minutes(node['cookTime']))) {
          (null, null) => null,
          (final a, final b) => (a ?? 0) + (b ?? 0),
        };
    final image = _image(node['image']);
    return (
      recipe: Recipe(
        id: newId(),
        sort: newSort(),
        name: _cut(name, 200),
        servings: _servings(node['recipeYield']) ?? Recipe.defaultServings,
        minutes: minutes == 0 ? null : minutes,
        ingredients: ingredients.take(100).toList(),
        steps: _cut(steps, maxSteps),
        source: page.toString().length > 1000 ? null : page.toString(),
      ),
      image: image == null ? null : resolveLink(page, image),
    );
  }
  return null;
}

/// So lang darf die Zubereitung sein, damit das Rezept in einen Datensatz passt.
const maxSteps = 8000;

String _cut(String s, int length) =>
    s.length <= length ? s : String.fromCharCodes(s.runes.take(length));

Uri? resolveLink(Uri page, String link) {
  try {
    final u = page.resolve(link);
    return u.isScheme('http') || u.isScheme('https') ? u : null;
  } on FormatException {
    return null;
  }
}

Object? decodeJsonLd(String json) {
  try {
    return jsonDecode(json);
  } on FormatException {
    // Verbreiteter Fehler: Zeilenumbrüche mitten in einem Text.
    try {
      return jsonDecode(json.replaceAll(RegExp(r'[\x00-\x1f]'), ' '));
    } on FormatException {
      return null;
    }
  }
}

List<Object?> _list(Object? v) => v is List ? v : [?v];

bool _is(Map<String, dynamic> node, String type) => _list(node['@type'])
    .any((t) => t is String && t.split(RegExp('[/:]')).last == type);

/// Alle Rezepte in [v], auch verschachtelte.
Iterable<Map<String, dynamic>> _recipes(Object? v, int depth) sync* {
  if (depth > 8) return;
  if (v is Map<String, dynamic>) {
    if (_is(v, 'Recipe')) yield v;
    v = v.values.toList();
  }
  if (v is! List) return;
  for (final e in v) {
    yield* _recipes(e, depth + 1);
  }
}

List<String> _steps(Object? v, int depth) {
  if (depth > 10) return const [];
  return switch (v) {
    String() => [
        for (final line in plainText(v).split('\n'))
          if (line.trim().isNotEmpty) line.trim(),
      ],
    List() => [for (final e in v) ..._steps(e, depth + 1)],
    {'itemListElement': final Object items}
        when _steps(items, depth + 1).isNotEmpty =>
      [
        // Überschrift eines Abschnitts.
        if (_text(v['name']) case final t when t.isNotEmpty)
          t.endsWith(':') ? t : '$t:',
        ..._steps(items, depth + 1),
      ],
    {'text': final String text} => _steps(text, depth + 1),
    {'name': final String text} => _steps(text, depth + 1),
    _ => const [],
  };
}

int? _servings(Object? v) {
  for (final e in _list(v)) {
    final n = RegExp(r'\d+').firstMatch('$e')?[0];
    if (n != null && n.length < 5) return max(1, min(99, int.parse(n)));
  }
  return null;
}

/// ISO 8601: `PT1H30M`, `P0DT45M`
int? _minutes(Object? v) {
  if (v is! String) return null;
  final m = RegExp(
          r'^P(?:(\d{1,3})D)?(?:T(?:(\d{1,4})H)?(?:(\d{1,5})M)?(?:[\d.]+S)?)?$')
      .firstMatch(v.trim());
  if (m == null) return null;
  int part(int i) => int.parse(m[i] ?? '0');
  return part(1) * 24 * 60 + part(2) * 60 + part(3);
}

String? _image(Object? v) => switch (v) {
      String() => v,
      List() => v.map(_image).nonNulls.firstOrNull,
      {'url': final Object url} => _image(url),
      {'contentUrl': final Object url} => _image(url),
      _ => null,
    };

/// Einzeiliger Text.
String _text(Object? v) =>
    v is String ? plainText(v).replaceAll(RegExp(r'\s+'), ' ').trim() : '';

const _entities = {
  'amp': '&', 'shy': '', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': ' ',
  'auml': 'ä', 'ouml': 'ö', 'uuml': 'ü', 'Auml': 'Ä', 'Ouml': 'Ö',
  'Uuml': 'Ü', 'szlig': 'ß', 'eacute': 'é', 'egrave': 'è', 'agrave': 'à',
  'ccedil': 'ç', 'ntilde': 'ñ', 'frac12': '½', 'frac14': '¼', 'frac34': '¾',
  'deg': '°', 'ndash': '–', 'mdash': '–', 'hellip': '…', 'bdquo': '„',
  'ldquo': '“', 'rdquo': '”', 'rsquo': '’', 'times': '×', //
};

/// Ohne HTML; Absätze werden Zeilen.
String plainText(String s) => s
    .replaceAll(
        RegExp(r'<(?:br|/p|/li|/div)\b[^<>]*>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[a-z/!][^<>]*>', caseSensitive: false), '')
    .replaceAllMapped(RegExp(r'&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|(\w+));'),
        (m) {
      final code = m[1] != null
          ? int.parse(m[1]!)
          : m[2] != null
              ? int.parse(m[2]!, radix: 16)
              : null;
      if (code == null) return _entities[m[3]] ?? m[0]!;
      return code == 0 || code > 0x10ffff || code >= 0xd800 && code < 0xe000
          ? ''
          : String.fromCharCode(code);
    })
    .replaceAll('\u00a0', ' ')
    .replaceAll('\u00ad', '');
