import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/models/poi_model.dart';

/// La app solo muestra del lugar texto con fuente (4-dic-2026): nunca la receta OEP que redactó el
/// LLM ni «Un rincón fascinante de la Ciudad de México…».
void main() {
  const recipe = '[EJE 1 - VOCACIÓN CULTURAL Y GASTRONÓMICA]: Jazzatlan Capital es un bar de jazz.\n'
      '[EJE 2 - ATMÓSFERA Y EXPERIENCIA SENSORIAL]: Música en vivo que estimula el oído.';
  Map<String, dynamic> base(String name, String category) =>
      {'name': name, 'category': category, 'location': {'lat': 19.4159, 'lng': -99.1649}};

  test('sin texto con fuente no hay descripción (ni receta ni frase de relleno)', () {
    final poi = Poi.fromMap({...base('Café Sin Datos', 'cafe'), 'semantic_description': recipe, 'description': recipe}, 'c');
    expect(poi.sourcedDescription, isNull);
    expect(poi.sourcedText, isEmpty);
  });

  test('la descripción con fuente va primero, con su cita y su enlace', () {
    final poi = Poi.fromMap({
      ...base('Museo del Servicio de Transportes Eléctricos', 'museum'),
      'semantic_description': recipe,
      'description': recipe,
      'editorial_summary': 'Otro resumen.',
      'cultural_description': 'El Museo de Transportes Eléctricos del Distrito Federal es un museo dedicado al transporte eléctrico.',
      'description_source': 'wikipedia_es',
      'description_source_url': 'https://es.wikipedia.org/wiki/Museo_de_Transportes_El%C3%A9ctricos_del_Distrito_Federal',
      'description_license': 'CC BY-SA 4.0',
    }, 'osm_7393104441');
    final d = poi.sourcedDescription!;
    expect(d.text, startsWith('El Museo de Transportes'));
    expect(d.attribution, 'Fuente: Wikipedia · CC BY-SA 4.0');
    expect(d.url, startsWith('https://es.wikipedia.org/wiki/'));
    // Al copiarla a una parada del viaje la cita viaja con el texto (en cursiva con *, la URL lleva _)
    expect(d.forTrip, endsWith('*Fuente: Wikipedia · CC BY-SA 4.0 · ${d.url}*'));
  });

  test('citas de las demás fuentes', () {
    PoiSourcedText cite(String source, String license) => PoiSourcedText.fromMap(
        {'cultural_description': 'Texto.', 'description_source': source, 'description_license': license})!;
    expect(cite('osm', 'ODbL 1.0').attribution, 'Fuente: colaboradores de OpenStreetMap · ODbL 1.0');
    expect(cite('sic', 'Datos abiertos de la Secretaría de Cultura').attribution,
        'Fuente: Sistema de Información Cultural (Secretaría de Cultura)');
    expect(cite('datos_abiertos_cdmx', 'Datos abiertos de la Ciudad de México').attribution,
        'Fuente: Datos Abiertos de la Ciudad de México');
  });

  test('sin descripción citada, el resumen editorial (también si llega como el objeto de Google)', () {
    final jazz = Poi.fromMap({
      ...base('jazzatlan Capital', 'bar'),
      'semantic_description': recipe,
      'editorial_summary': 'Lugar de reunión con música en vivo y un ambiente bohemio.',
    }, 'osm_8237730820');
    expect(jazz.sourcedText, 'Lugar de reunión con música en vivo y un ambiente bohemio.');
    expect(jazz.sourcedDescription!.attribution, 'Resumen editorial');
    expect(jazz.sourcedDescription!.forTrip, jazz.sourcedText);
    final legacy = Poi.fromMap({...base('Bar', 'bar'), 'editorial_summary': {'overview': 'Cantina de 1920.'}}, 'b');
    expect(legacy.sourcedText, 'Cantina de 1920.');
  });

  test('la receta no pasa aunque llegue en un campo con fuente', () {
    expect(PoiSourcedText.fromMap({'editorial_summary': recipe}), isNull);
    expect(PoiSourcedText.fromMap({'cultural_description': recipe, 'description_source': 'osm'}), isNull);
    // «Eje 7 Sur» es una calle, no la receta
    expect(PoiSourcedText.fromMap({'editorial_summary': 'Está en el Eje 7 Sur, Iztapalapa.'})?.text, isNotNull);
    // Texto sin fuente registrada no se cita como descripción
    expect(PoiSourcedText.fromMap({'cultural_description': 'Texto.', 'description_source': ''}), isNull);
  });

  test('música en vivo: manda el nivel del Recolector y se dice quién lo afirma', () {
    final google = Poi.fromMap({...base('jazzatlan Capital', 'bar'), 'musica_en_vivo_nivel': 'si', 'musica_en_vivo_fuente': 'google'}, 'j');
    expect(google.musicaEnVivo, isTrue);
    expect(google.musicaEnVivoFuente, 'google');
    final sinDato = Poi.fromMap({...base('Bar', 'bar'), 'musica_en_vivo_nivel': 'sin_dato', 'musica_en_vivo': true}, 'b');
    expect(sinDato.musicaEnVivo, isFalse);
    final antes = Poi.fromMap({...base('Bar', 'bar'), 'musica_en_vivo': true}, 'b');
    expect(antes.musicaEnVivo, isTrue);
  });
}
