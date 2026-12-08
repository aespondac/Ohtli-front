/// Búsqueda de la sección Lugares en el catálogo, tolerante a errores de escritura.
///
/// Son las mismas reglas que el motor (Yollotl-engine, `core/place_search.py`, detrás de
/// `GET /v1/pois?q=`), aplicadas a la selección del catálogo que descarga la app: así hay resultados
/// mientras se escribe, sin esperar la respuesta del motor, que busca en todo el catálogo (~15,000
/// lugares; la app tiene ~1,000). No confundir con `place_search.dart` (Google Places).
///
/// - Texto sin acentos, en minúsculas y sin puntuación; los artículos («de», «el»…) no cuentan para
///   encontrar, solo para reconocer el nombre exacto.
/// - Cada palabra coincide igual, como prefijo (la última se está escribiendo), con la misma clave
///   fonética del español de México («chapultepek», «artez», «xuba»), en singular («museos») o a una
///   distancia de edición de 1 a 3 según su largo («cueron» → «cuerno», «palcio» → «palacio»), sin
///   cambiar la primera letra.
/// - La distancia de edición solo se usa con palabras que el catálogo no tiene; si así no hay nada, se
///   corrige una palabra conocida a la vez («primo steak club» → «Prime Steak Club»).
/// - Todas las palabras deben coincidir: con un error grande no se encuentra nada.
/// - Dónde: el nombre; el tipo de lugar; la alcaldía; y, sin errores, la dirección, la cocina y el
///   texto con fuente. Nunca la receta del LLM ni las vibe tags.
/// - Orden: nombre exacto, nombre que empieza así, todas las palabras en el nombre, con errores, y al
///   final lo que coincide por tipo, zona o dirección.
library;

import '../models/poi_model.dart';

const Set<String> _stop = {
  'de', 'del', 'la', 'las', 'el', 'los', 'lo', 'y', 'e', 'en', 'a', 'al', 'un', 'una', 'unos', 'unas', //
  'por', 'para', 'con', 'the', 'of', 'and',
};

/// Tipo de lugar en español (las mismas etiquetas que [Poi.categoryLabel], con sinónimos).
const Map<String, String> catalogSearchCategoryWords = {
  'restaurant': 'restaurante comida',
  'cafe': 'cafeteria cafe',
  'coffee': 'cafeteria cafe',
  'internet_cafe': 'cibercafe',
  'fast_food': 'comida rapida',
  'food_court': 'zona de comida',
  'bakery': 'panaderia pan',
  'pastry': 'pasteleria pasteles',
  'confectionery': 'dulceria dulces',
  'ice_cream': 'heladeria helados nieves',
  'museum': 'museo',
  'gallery': 'galeria arte',
  'art': 'arte',
  'artwork': 'monumento arte escultura',
  'arts_centre': 'centro de las artes',
  'cultural_centre': 'centro cultural',
  'community_centre': 'centro comunitario',
  'theatre': 'teatro',
  'theater': 'teatro',
  'cinema': 'cine',
  'music_venue': 'foro de musica',
  'library': 'biblioteca',
  'books': 'libreria libros',
  'book_store': 'libreria libros',
  'department_store': 'tienda departamental',
  'marketplace': 'mercado tradicional',
  'market': 'mercado tradicional',
  'bar': 'bar cantina',
  'cantina': 'cantina',
  'pub': 'pub cerveceria',
  'biergarten': 'cerveceria',
  'nightclub': 'club nocturno antro',
  'pulqueria': 'pulqueria pulque',
  'park': 'parque jardin',
  'garden': 'jardin',
  'nature_reserve': 'area natural',
  'viewpoint': 'mirador',
  'zoo': 'zoologico',
  'aquarium': 'acuario',
  'theme_park': 'parque tematico',
  'water_park': 'parque acuatico',
  'attraction': 'atraccion turistica',
  'tourist_attraction': 'atraccion turistica',
  'monument': 'monumento',
  'memorial': 'monumento',
  'historic': 'sitio historico',
  'arqueologia': 'zona arqueologica',
  'archaeological_site': 'zona arqueologica',
  'place_of_worship': 'templo iglesia',
  'church': 'templo iglesia',
};

/// Cocinas de OpenStreetMap (en inglés) en español.
const Map<String, String> catalogSearchCuisineWords = {
  'mexican': 'mexicana', 'regional': 'regional', 'chinese': 'china', 'japanese': 'japonesa', //
  'italian': 'italiana', 'pizza': 'pizza', 'sushi': 'sushi', 'tacos': 'tacos', 'seafood': 'mariscos',
  'chicken': 'pollo', 'fried_chicken': 'pollo frito', 'burger': 'hamburguesas', 'coffee_shop': 'cafe',
  'ice_cream': 'helados', 'vegetarian': 'vegetariana', 'vegan': 'vegana', 'steak_house': 'cortes carne',
  'grill': 'parrilla asador', 'spanish': 'espanola', 'french': 'francesa', 'korean': 'coreana',
  'argentinian': 'argentina', 'peruvian': 'peruana', 'venezuelan': 'venezolana', 'american': 'americana',
  'sandwich': 'sandwiches tortas', 'breakfast': 'desayunos', 'bakery': 'panaderia', 'barbecue': 'barbacoa',
};

// Campos, del que más pesa al que menos (1 tipo, 2 zona)
const int _name = 0, _text = 3;
// Cómo coincide una palabra, de mejor a peor (_close: prefijo, misma clave fonética o singular)
const int _exact = 0, _close = 1, _typo = 2;
// Prefijo de 1 a 3 letras: cuenta como _close, pero no en la dirección ni en el texto
const int _shortPrefix = 3;

const String _from = 'áàâäãåéèêëíìîïóòôöõúùûüñçýÿ';
const String _to = 'aaaaaaeeeeiiiiooooouuuuncyy';
final RegExp _nonWord = RegExp(r'[^a-z0-9]+');

/// Texto normalizado para buscar: minúsculas, sin acentos (la ñ queda como n, igual que en el
/// motor) y sin puntuación.
String normalizeSearchText(String? text) {
  final lower = (text ?? '').toLowerCase();
  final b = StringBuffer();
  for (final ch in lower.split('')) {
    final i = _from.indexOf(ch);
    b.write(i >= 0 ? _to[i] : ch);
  }
  return b.toString().replaceAll(_nonWord, ' ').trim();
}

List<String> _tokens(String? text) {
  final n = normalizeSearchText(text);
  return n.isEmpty ? const [] : n.split(' ');
}

List<String> _core(List<String> tokens) {
  final core = tokens.where((t) => !_stop.contains(t)).toList();
  return core.isEmpty ? List.of(tokens) : core;
}

final RegExp _ceCi = RegExp(r'c(?=[ei])');
final RegExp _geGi = RegExp(r'g(?=[ei])');
final RegExp _repeated = RegExp(r'(.)\1+');

/// Clave fonética del español de México para los errores más comunes (la de
/// `core.named_places._phon` del motor): ll/y, c/k/qu/s/z, b/v, g/j, h muda y letras repetidas.
String phoneticKey(String word) {
  var w = word.replaceAll('ñ', 'n');
  w = w.replaceAll('ll', 'y').replaceAll('ch', '\u0001').replaceAll('qu', 'k');
  w = w.replaceAll(_ceCi, 's');
  w = w.replaceAll('gue', 'ge').replaceAll('gui', 'gi');
  w = w.replaceAll(_geGi, 'j');
  w = w.replaceAll('c', 'k').replaceAll('z', 's').replaceAll('v', 'b').replaceAll('h', '').replaceAll('\u0001', 'ch');
  return w.replaceAllMapped(_repeated, (m) => m[1]!);
}

/// Errores admitidos según el largo de la palabra: ninguno en las cortas («bar» no es «mar»).
int maxTypos(int n) {
  if (n <= 3) return 0;
  if (n <= 7) return 1;
  if (n <= 11) return 2;
  return 3;
}

/// Distancia de edición con trasposición de letras vecinas (Damerau, «optimal string alignment»).
/// Si pasa de [limit], devuelve limit + 1 sin terminar la cuenta.
int osaDistance(String a, String b, int limit) {
  if (a == b) return 0;
  final la = a.length, lb = b.length;
  if ((la - lb).abs() > limit) return limit + 1;
  var prev2 = List<int>.filled(lb + 1, 0);
  var prev = List<int>.generate(lb + 1, (j) => j);
  for (var i = 1; i <= la; i++) {
    final cur = List<int>.filled(lb + 1, 0);
    cur[0] = i;
    var best = cur[0];
    final ai = a.codeUnitAt(i - 1);
    for (var j = 1; j <= lb; j++) {
      final cost = ai == b.codeUnitAt(j - 1) ? 0 : 1;
      var v = prev[j] + 1;
      if (cur[j - 1] + 1 < v) v = cur[j - 1] + 1;
      if (prev[j - 1] + cost < v) v = prev[j - 1] + cost;
      if (i > 1 && j > 1 && ai == b.codeUnitAt(j - 2) && a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
        if (prev2[j - 2] + 1 < v) v = prev2[j - 2] + 1;
      }
      cur[j] = v;
      if (v < best) best = v;
    }
    if (best > limit) return limit + 1;
    prev2 = prev;
    prev = cur;
  }
  return prev[lb];
}

Set<String> _trigrams(String s, {bool end = true}) {
  final p = end ? '^$s\$' : '^$s';
  return {for (var k = 0; k + 3 <= p.length; k++) p.substring(k, k + 3)};
}

List<String> _singulars(String t) => [
      if (t.length >= 4 && t.endsWith('s')) t.substring(0, t.length - 1),
      if (t.length >= 5 && t.endsWith('es')) t.substring(0, t.length - 2),
    ];

bool _isNumber(String t) => int.tryParse(t) != null;

/// Un lugar encontrado: su nivel (0 nombre exacto … 5 tipo o zona con errores) y su puntaje.
class CatalogSearchMatch {
  final Poi poi;
  final int tier;
  final double score;
  const CatalogSearchMatch(this.poi, this.tier, this.score);
}

class _Doc {
  final String name;
  final List<String> nameCore;
  final List<List<String>> fields;
  final int quality;
  _Doc(this.name, this.nameCore, this.fields, this.quality);

  factory _Doc.of(Poi p) {
    final name = normalizeSearchText(p.name);
    final nameTokens = name.isEmpty ? <String>[] : name.split(' ');
    final catWords = <String>[];
    final cats = p.category.toLowerCase().replaceAll(',', ';').split(';').map((c) => c.trim()).where((c) => c.isNotEmpty);
    for (final c in [...cats, ...p.subcategories.map((s) => s.toLowerCase())]) {
      catWords
        ..addAll(_tokens(catalogSearchCategoryWords[c] ?? ''))
        ..addAll(_tokens(c));
    }
    final textWords = [..._tokens(p.address), ..._tokens(p.sourcedText)];
    for (final c in p.cuisine.toLowerCase().split(';').map((c) => c.trim()).where((c) => c.isNotEmpty)) {
      textWords
        ..addAll(_tokens(catalogSearchCuisineWords[c] ?? ''))
        ..addAll(_tokens(c));
    }
    List<String> uniq(List<String> l) => l.toSet().toList();
    return _Doc(
      name,
      _core(nameTokens),
      [nameTokens, uniq(catWords), uniq([..._tokens(p.alcaldia), ..._zoneShown(p)]), uniq(textWords)],
      (p.photoUrl.isNotEmpty ? 2 : 0) + (p.editorialSummary.isNotEmpty ? 1 : 0) + (p.openingHours.isNotEmpty ? 1 : 0),
    );
  }
}

/// La colonia que muestra la tarjeta cuando el lugar no tiene dirección («Condesa, Cuauhtémoc»,
/// por sus coordenadas): el catálogo no trae la colonia, y quien la ve en la tarjeta la busca así.
/// El motor no la tiene (allá la zona es la alcaldía).
List<String> _zoneShown(Poi p) {
  if (p.address.isNotEmpty) return const [];
  final shown = p.coloniaAlcaldiaDisplay;
  return shown == 'Ciudad de México' ? const [] : _tokens(shown);
}

class _Hit {
  final List<Object> key;
  final int i;
  final double score;
  _Hit(this.key, this.i, this.score);
}

int _compareKeys(List<Object> a, List<Object> b) {
  for (var k = 0; k < a.length; k++) {
    final x = a[k], y = b[k];
    final c = x is bool ? (x ? 1 : 0).compareTo((y as bool) ? 1 : 0) : (x as Comparable).compareTo(y);
    if (c != 0) return c;
  }
  return 0;
}

/// Índice de búsqueda de una lista de lugares; se arma una vez por lista.
class CatalogSearchIndex {
  final List<Poi> pois;
  final List<_Doc> _docs = [];
  final Map<String, List<int>> _postings = {};
  late final List<String> _vocab;
  final Map<String, List<String>> _byKey = {};
  final Map<String, List<String>> _tri = {};

  CatalogSearchIndex(Iterable<Poi> pois) : pois = List.unmodifiable(pois) {
    final typoVocab = <String>{};
    for (var i = 0; i < this.pois.length; i++) {
      final d = _Doc.of(this.pois[i]);
      _docs.add(d);
      for (var f = 0; f < d.fields.length; f++) {
        for (final t in d.fields[f]) {
          final lst = _postings.putIfAbsent(t, () => []);
          if (lst.isEmpty || lst.last != i) lst.add(i);
          if (f != _text && t.length >= 3 && !_isNumber(t)) typoVocab.add(t);
        }
      }
    }
    _vocab = _postings.keys.toList()..sort();
    for (final t in _postings.keys) {
      if (t.length >= 3 && !_isNumber(t)) _byKey.putIfAbsent(phoneticKey(t), () => []).add(t);
    }
    for (final t in typoVocab) {
      for (final g in _trigrams(phoneticKey(t))) {
        _tri.putIfAbsent(g, () => []).add(t);
      }
    }
  }

  int get length => _docs.length;

  List<String> _prefixed(String t) {
    var lo = 0, hi = _vocab.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_vocab[mid].compareTo(t) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final out = <String>[];
    for (var k = lo; k < _vocab.length && _vocab[k].startsWith(t); k++) {
      out.add(_vocab[k]);
    }
    return out;
  }

  Map<String, int> _closeTo(String t, bool last, int nTokens) {
    final cand = <String, int>{};
    final isNum = _isNumber(t);
    if (_postings.containsKey(t)) cand[t] = _exact;
    final minPrefix = last && nTokens > 1 ? 1 : (last ? 2 : 3);
    if (t.length >= minPrefix && !isNum) {
      final kind = t.length >= 4 ? _close : _shortPrefix;
      for (final v in _prefixed(t)) {
        cand.putIfAbsent(v, () => kind);
      }
    }
    if (t.length >= 3 && !isNum) {
      for (final v in _byKey[phoneticKey(t)] ?? const <String>[]) {
        cand.putIfAbsent(v, () => _close);
      }
      for (final s in _singulars(t)) {
        if (_postings.containsKey(s)) cand.putIfAbsent(s, () => _close);
      }
    }
    return cand;
  }

  /// Palabras del nombre, el tipo o la zona a pocos errores de [t] (o, si es la última palabra, que
  /// empiezan con algo a un error de [t]: «palacio naco» → «nacional»). La primera letra (o su
  /// sonido) no cambia: «kelly» no trae «Casa Bell».
  Map<String, int> _typos(String t, bool last, int nTokens) {
    final out = <String, int>{};
    final k = maxTypos(t.length);
    if (k == 0 || _isNumber(t)) return out;
    final kt = phoneticKey(t);
    if (kt.isEmpty) return out;
    final kKey = k < maxTypos(kt.length) ? k : maxTypos(kt.length);
    final prefixOk = last && (t.length >= 5 || (t.length >= 4 && nTokens > 1));
    final grams = _trigrams(kt);
    final counts = <String, int>{};
    for (final g in grams) {
      for (final v in _tri[g] ?? const <String>[]) {
        counts[v] = (counts[v] ?? 0) + 1;
      }
    }
    final needWhole = grams.length - 3 * k > 1 ? grams.length - 3 * k : 1;
    final pre = _trigrams(kt, end: false).length - 3;
    final needPrefix = pre > 1 ? pre : 1;
    counts.forEach((v, c) {
      final kv = phoneticKey(v);
      if (v[0] != t[0] && (kv.isEmpty || kv[0] != kt[0])) return;
      // Tampoco se corrige hacia una palabra de 3 letras o menos («sani» no es «San»)
      if (c >= needWhole && (v.length - t.length).abs() <= k && v.length >= 4) {
        if (osaDistance(t, v, k) <= k || osaDistance(kt, kv, kKey) <= kKey) {
          out[v] = _typo;
          return;
        }
      }
      if (prefixOk && c >= needPrefix && v.length > t.length && v[0] == t[0]) {
        final a = osaDistance(t, v.substring(0, t.length), 1);
        final b = osaDistance(t, v.substring(0, t.length + 1), 1);
        if ((a < b ? a : b) <= 1) out[v] = _typo;
      }
    });
    return out;
  }

  /// Los lugares que coinciden con [query], del mejor al peor.
  List<CatalogSearchMatch> search(String query, {int limit = 0}) {
    final qTokens = _tokens(query);
    if (qTokens.isEmpty) return const [];
    final core = _core(qTokens);
    final n = core.length;
    final last = [for (var i = 0; i < n; i++) i == n - 1 && core[i] == qTokens.last];
    final closes = [for (var i = 0; i < n; i++) _closeTo(core[i], last[i], n)];
    // Primera pasada: errores de escritura solo en las palabras que el catálogo no tiene
    final base = [
      for (var i = 0; i < n; i++) {if (closes[i].isEmpty) ..._typos(core[i], last[i], n), ...closes[i]},
    ];
    var hits = _match(qTokens, core, base);
    if (hits.isEmpty) {
      // Segunda: una palabra que sí existe pudo ser otra mal escrita, una a la vez
      final seen = <int, _Hit>{};
      for (var j = 0; j < n; j++) {
        if (closes[j].isEmpty) continue;
        final extra = _typos(core[j], last[j], n);
        if (extra.isEmpty) continue;
        final cands = List.of(base);
        cands[j] = {...extra, ...closes[j]};
        for (final h in _match(qTokens, core, cands)) {
          final prev = seen[h.i];
          if (prev == null || _compareKeys(h.key, prev.key) < 0) seen[h.i] = h;
        }
      }
      hits = seen.values.toList();
    }
    hits.sort((a, b) => _compareKeys(a.key, b.key));
    if (limit > 0 && hits.length > limit) hits = hits.sublist(0, limit);
    return [for (final h in hits) CatalogSearchMatch(pois[h.i], h.key[0] as int, h.score)];
  }

  List<_Hit> _match(List<String> qTokens, List<String> core, List<Map<String, int>> cands) {
    if (cands.any((c) => c.isEmpty)) return [];
    // Lugares que tienen la palabra más rara; el resto se revisa lugar por lugar
    var first = 0, firstSize = -1;
    for (var k = 0; k < cands.length; k++) {
      var size = 0;
      for (final v in cands[k].keys) {
        size += _postings[v]?.length ?? 0;
      }
      if (firstSize < 0 || size < firstSize) {
        first = k;
        firstSize = size;
      }
    }
    final docs = <int>{};
    for (final v in cands[first].keys) {
      docs.addAll(_postings[v] ?? const <int>[]);
    }
    final qNorm = qTokens.join(' ');
    final qCore = core.join(' ');
    // La última palabra a medias («palacio na») cuenta como inicio del nombre; completa
    // («coyoacan»), «La Coyoacana» no empieza con ella
    final typing = !_postings.containsKey(qTokens.last);
    final out = <_Hit>[];
    for (final i in docs) {
      final d = _docs[i];
      final kinds = <int>[];
      var inName = 0;
      final matchedName = <String>{};
      var ok = true;
      for (final c in cands) {
        int? bestField, bestKind;
        String? bestTok;
        for (var f = 0; f < d.fields.length; f++) {
          for (final t in d.fields[f]) {
            var kind = c[t];
            if (kind == null) continue;
            if (kind == _shortPrefix) {
              if (f == _text) continue;
              kind = _close;
            } else if (f == _text && kind == _typo) {
              continue;
            }
            if (bestField == null || f < bestField || (f == bestField && kind < bestKind!)) {
              bestField = f;
              bestKind = kind;
              bestTok = t;
            }
          }
          if (bestField == _name) break;
        }
        if (bestField == null) {
          ok = false;
          break;
        }
        kinds.add(bestKind!);
        if (bestField == _name) {
          inName++;
          matchedName.add(bestTok!);
        }
      }
      if (!ok) continue;
      final worst = kinds.reduce((a, b) => a > b ? a : b);
      final sumKinds = kinds.fold<int>(0, (a, b) => a + b);
      final nameCore = d.nameCore.join(' ');
      final exactFull = d.name == qNorm;
      int tier;
      if (exactFull || (d.nameCore.isNotEmpty && nameCore == qCore)) {
        tier = 0;
      } else if (d.name.startsWith('$qNorm ') ||
          nameCore.startsWith('$qCore ') ||
          (typing && (d.name.startsWith(qNorm) || nameCore.startsWith(qCore)))) {
        tier = 1;
      } else if (inName == cands.length) {
        tier = worst < _typo ? 2 : 3;
      } else {
        tier = worst < _typo ? 4 : 5;
      }
      final nCore = d.nameCore.isEmpty ? 1 : d.nameCore.length;
      final covered = matchedName.intersection(d.nameCore.toSet()).length / nCore;
      final coverage = covered > 1 ? 1.0 : covered;
      final score = (6 - tier) + coverage - 0.1 * sumKinds / kinds.length;
      // Dentro del nivel: palabras iguales antes que prefijos o errores; luego el nombre que más cubre
      // lo buscado (más corto), el lugar con más información y el nombre
      out.add(_Hit([tier, !exactFull, !d.name.startsWith(qNorm), sumKinds, -coverage, nCore, -d.quality, d.name], i, score));
    }
    return out;
  }
}
