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

/// «1 alternativa», «2 alternativas».
String optionsCountLabel(int n) => n == 1 ? '1 alternativa' : '$n alternativas';
