/// Etiquetas de intereses del planificador («Cafés», «Naturaleza»…). Las lee el motor con su tramo
/// (`interests` de /v1/trip-intent, también en la lectura rápida); las palabras de aquí son el respaldo
/// mientras no llega la primera lectura o si la llamada falla.
///
/// Cada palabra clave va sin acentos y cuenta solo como palabra completa: «verde» no enciende nada
/// dentro de «Verdes». Si termina en «*» es una raíz y basta con que la palabra empiece así
/// («museo*» → museo, museos). Una frase («aire libre») también va completa.
library;

/// Etiquetas del estilo del día, en el orden del catálogo, y las palabras que las delatan.
const Map<String, List<String>> kMoodTagKeywords = {
  'Cafés': ['cafe*', 'espresso*', 'capuch*'],
  'Murales': ['mural*', 'rivera', 'orozco', 'siqueiros'],
  'Historia': ['histori*', 'colonial*', 'prehispan*', 'centro historico', 'palacio*'],
  'Museos': ['museo*'],
  'Arquitectura': ['arquitect*', 'edificio*', 'barragan'],
  'Arte': ['arte', 'artes', 'galeria*', 'exposic*', 'artist*'],
  'Librerías': ['libreri*', 'libro*', 'leer', 'lectura*'],
  'Cantinas': ['cantina*', 'botana*'],
  'Mezcal y pulque': ['mezcal*', 'pulque*', 'tequila*', 'cerveza*', 'trago*'],
  'Mercados': ['mercado*', 'tianguis'],
  'Antojitos': ['antojit*', 'taco*', 'torta*', 'quesadill*', 'tamal*', 'garnacha*', 'fonda*', 'comida*', 'comer'],
  // «Cena» no encendía ninguna (6-dic). El Intérprete la lee con el mismo nombre.
  'Restaurantes': ['restaurant*', 'cena', 'cenas', 'cenar', 'desayun*'],
  'Postres': ['postre*', 'pan dulce', 'helado*', 'nieve*', 'dulce*', 'churro*'],
  'Naturaleza': ['parque*', 'bosque*', 'jardin*', 'lago', 'lagos', 'naturaleza', 'vivero*', 'aire libre', 'verde', 'area verde', 'areas verdes'],
  'Miradores': ['mirador*', 'vista', 'vistas', 'terraza*', 'azotea*', 'rooftop*'],
  'Música en vivo': ['musica', 'concierto*', 'jazz', 'mariachi*', 'en vivo', 'son jarocho'],
  'Compras': ['compra*', 'tienda*', 'boutique*', 'vinilo*', 'diseño*', 'artesan*'],
  'Vida nocturna': ['noche', 'noches', 'nocturn*', 'bar', 'bares', 'antro*', 'fiesta*'],
  'Tranquilo': ['tranquil*', 'calma*', 'relaj*', 'sin prisa', 'desconect*', 'pausa*'],
  'Fotografía': ['foto*', 'instagram*'],
  'En familia': ['niño*', 'familia*', 'hijo*'],
};

/// Tipos de etiqueta de la lectura que nombran un lugar: sus palabras no encienden intereses
/// («Metro Indios Verdes» no es «Naturaleza»; «Lago Algo» tampoco).
const Set<String> kPlaceChipKinds = {'origin', 'destination', 'zone', 'place', 'place_not_found'};

const String _from = 'áéíóúüñÁÉÍÓÚÜÑ';
const String _to = 'aeiouunaeiouun';

/// Minúsculas y sin acentos, con la misma longitud (los tramos del motor siguen valiendo).
String foldEs(String s) {
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = _from.indexOf(ch);
    b.write(i >= 0 ? _to[i] : ch);
  }
  return b.toString();
}

final Map<String, RegExp> _patterns = {};

RegExp _pattern(String keyword) => _patterns.putIfAbsent(keyword, () {
      final stem = keyword.endsWith('*');
      final word = RegExp.escape(foldEs(stem ? keyword.substring(0, keyword.length - 1) : keyword));
      return RegExp('(?<![a-z0-9])$word${stem ? '' : '(?![a-z0-9])'}');
    });

/// Si [keyword] aparece en [folded] (texto ya pasado por [foldEs]) como palabra completa o, si es
/// raíz, al inicio de una palabra.
bool keywordIn(String folded, String keyword) => _pattern(keyword).hasMatch(folded);

/// Etiquetas que aparecen en [text], sin contar lo que está dentro de [skip] (tramos que nombran un
/// lugar). Los tramos fuera del texto se recortan.
Set<String> detectMoodTags(String text,
    {Iterable<(int, int)> skip = const [], Map<String, List<String>> keywords = kMoodTagKeywords}) {
  if (text.trim().isEmpty) return {};
  final chars = foldEs(text).split('');
  for (final (a, b) in skip) {
    for (var i = a < 0 ? 0 : a; i < b && i < chars.length; i++) {
      chars[i] = ' ';
    }
  }
  final folded = chars.join();
  return {
    for (final e in keywords.entries)
      if (e.value.any((k) => keywordIn(folded, k))) e.key,
  };
}

/// Etiquetas encendidas: las que leyó el motor ([engineLabels], solo las del catálogo) o, si no hay
/// lectura (null), las palabras de [keywords] en [text] fuera de [skip].
Set<String> moodTagsFor(String text,
    {Iterable<String>? engineLabels,
    Iterable<(int, int)> skip = const [],
    Map<String, List<String>> keywords = kMoodTagKeywords}) {
  if (text.trim().isEmpty) return {};
  if (engineLabels != null) return {for (final l in engineLabels) if (keywords.containsKey(l)) l};
  return detectMoodTags(text, skip: skip, keywords: keywords);
}
