/// Lectura del resultado de una búsqueda de rutas con IA (itinerary_jobs/{id}.result).
library;

/// Por qué el motor entregó menos de tres alternativas («Te mostramos dos alternativas: otra
/// repetía las mismas paradas.»). La escribe el filtro final del Orquestador; null si no quitó
/// ninguna o si el resultado no la trae.
String? optionsNoteOf(Object? result) {
  if (result is! Map) return null;
  final note = result['options_note'];
  if (note is! String) return null;
  final t = note.trim();
  return t.isEmpty ? null : t;
}

/// La descripción con que se pidieron unas rutas (request.mood_text), sin la línea vieja
/// «Intereses: …» (antes la app pegaba ahí las etiquetas) ni el texto por defecto de cuando no se
/// escribió nada. null si no hay.
String? descriptionOfRequest(Map? request) {
  final raw = request?['mood_text'];
  if (raw is! String) return null;
  final text = raw.split('\nIntereses:').first.trim();
  if (text.isEmpty || text.startsWith('Intereses:') || text == 'Conocer lo mejor de la Ciudad de México') return null;
  return text;
}

/// Etiquetas de un pedido guardado: el campo `tags` (las elegidas a mano) o, en un pedido viejo,
/// las de la última línea «Intereses: …» del texto.
List<String> tagsOfRequest(Map? request) {
  final tags = request?['tags'];
  if (tags is List) return [for (final t in tags) if (t.toString().trim().isNotEmpty) t.toString().trim()];
  final raw = request?['mood_text'];
  if (raw is! String) return const [];
  final i = raw.lastIndexOf('Intereses:');
  if (i < 0 || (i > 0 && raw[i - 1] != '\n')) return const [];
  return [for (final t in raw.substring(i + 'Intereses:'.length).split(',')) if (t.trim().isNotEmpty) t.trim()];
}

/// «1 alternativa», «2 alternativas».
String optionsCountLabel(int n) => n == 1 ? '1 alternativa' : '$n alternativas';

/// Subtítulo del selector de rutas con las que de verdad hay: «1 ruta calculada por IA»,
/// «2 rutas calculadas por IA» (el motor puede entregar menos de tres).
String routesReadySubtitle(int n) =>
    n <= 0 ? 'Rutas calculadas por IA' : (n == 1 ? '1 ruta calculada por IA' : '$n rutas calculadas por IA');

/// Precio de una parada solo si es dato (Google, Foursquare, OSM, comunidad): null si el motor lo
/// estimó por categoría o con el LLM (price_is_estimate distinto de false) o si no viene.
double? stopKnownPrice(Map stop) {
  if (stop['price_is_estimate'] != false) return null;
  final p = stop['price_mxn'];
  return p is num ? p.toDouble() : null;
}

/// Costo de una alternativa con solo lo que es dato: entradas con precio conocido más traslados,
/// y cuántas paradas no tienen precio con dato (decisión del usuario, 5-dic: solo precios con dato).
({double known, int unknown}) optionKnownCost(Map option) {
  var known = (option['total_transport_cost_mxn'] as num?)?.toDouble() ?? 0.0;
  var unknown = 0;
  for (final s in (option['route'] as List?) ?? const []) {
    if (s is! Map) continue;
    final p = stopKnownPrice(s);
    if (p == null) {
      unknown++;
    } else {
      known += p;
    }
  }
  return (known: known, unknown: unknown);
}

/// «$180 MXN», «Gratis», «Desde $180 MXN» (hay paradas sin precio con dato: es lo mínimo) o
/// null si no hay ningún precio con dato.
String? optionCostLabel(({double known, int unknown}) c) {
  final amount = '\$${c.known.toStringAsFixed(0)} MXN';
  if (c.unknown == 0) return c.known > 0 ? amount : 'Gratis';
  return c.known > 0 ? 'Desde $amount' : null;
}
