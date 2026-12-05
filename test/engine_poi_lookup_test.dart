import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:othli_front/services/engine_poi_lookup.dart';

/// Ficha de Parker & Lenox tal como la devolvió el motor el 4-dic-2026
/// (GET /v1/pois?ids=osm_4597277989). En la réplica `pois` de la app no tenía horario.
const Map<String, dynamic> parkerLenoxMotor = {
  'poi_id': 'osm_4597277989',
  'name': 'Parker & Lenox',
  'category': 'bar',
  'subcategories': [],
  'location': {'lng': -99.1564936, 'lat': 19.4308352},
  'price_level': 2,
  'price_mxn_avg': 220.0,
  'price_is_estimate': true,
  'price_source': 'estimado_categoria',
  'price_range_mxn': null,
  'operational_status': 'operational',
  'cuisine': '',
  'photo_url': '',
  'photo_credit': '',
  'photos': [],
  'address': '',
  'alcaldia': 'Cuauhtémoc',
  'colonia': '',
  'opening_hours': 'Tu-Sa 18:00-02:00',
  'description': '',
  'editorial_summary': '',
  'semantic_description': '',
  'vibe_tags': ['nocturno', 'social', 'convivencia', 'bohemio'],
  'reviews_snippets': [],
  'wheelchair_accessible': null,
};

http.Response _ok(List<Map<String, dynamic>> pois) => http.Response.bytes(
      utf8.encode(jsonEncode({'status': 'success', 'total': pois.length, 'pois': pois})),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  late List<Uri> requests;

  setUp(() {
    requests = [];
    EnginePoiLookup.headers = () async => const {};
  });

  tearDown(() => EnginePoiLookup.client = null);

  void engineAnswers(List<Map<String, dynamic>> catalog) {
    EnginePoiLookup.client = MockClient((req) async {
      requests.add(req.url);
      final wanted = (req.url.queryParameters['ids'] ?? '').split(',');
      return _ok([for (final p in catalog) if (wanted.contains(p['poi_id'])) p]);
    });
  }

  test('el detalle de Parker & Lenox toma la ficha del motor, con su horario', () async {
    engineAnswers([parkerLenoxMotor]);
    final poi = await EnginePoiLookup.current('osm_4597277989');
    expect(poi, isNotNull);
    expect(poi!.hasOpeningHours, isTrue);
    // El detalle muestra «Horario» (no «Horario aprox.») con este texto
    expect(poi.openingHoursDisplay, 'Mar–Sáb 18:00–2:00');
    expect(poi.isClosedPermanently, isFalse);
    expect(requests.single.path, '/v1/pois');
    expect(requests.single.queryParameters['ids'], 'osm_4597277989');
  });

  test('si el motor no responde no hay ficha (quien llama usa la parada), nunca una vieja', () async {
    EnginePoiLookup.client = MockClient((req) async => http.Response('{"error":"maintenance"}', 503));
    expect(await EnginePoiLookup.current('osm_4597277989'), isNull);
    expect(await EnginePoiLookup.byIds(['osm_4597277989']), isNull);
    expect(await EnginePoiLookup.currentRaw('osm_4597277989'), isNull);
  });

  test('si el motor responde sin el lugar, no hay ficha', () async {
    engineAnswers(const []);
    expect(await EnginePoiLookup.current('osm_4597277989'), isNull);
    expect(await EnginePoiLookup.byIds(['osm_4597277989']), isEmpty);
  });

  test('se piden de 20 en 20 (el gateway recorta a 20 sin App Check) y se juntan', () async {
    final catalog = [
      for (var i = 0; i < 45; i++) {...parkerLenoxMotor, 'poi_id': 'osm_$i', 'name': 'Lugar $i'},
    ];
    engineAnswers(catalog);
    final found = await EnginePoiLookup.byIds([for (final p in catalog) p['poi_id'] as String, 'osm_0', '']);
    expect(found, isNotNull);
    expect(found!.length, 45);
    expect(requests.length, 3);
    for (final r in requests) {
      expect(r.queryParameters['ids']!.split(',').length, lessThanOrEqualTo(EnginePoiLookup.idsPerRequest));
    }
    expect(found['osm_44']!.name, 'Lugar 44');
  });

  test('si falla un tramo se considera que el motor no respondió (no se mezcla a medias)', () async {
    var n = 0;
    EnginePoiLookup.client = MockClient((req) async => ++n == 2 ? http.Response('', 500) : _ok(const []));
    final found = await EnginePoiLookup.byIds([for (var i = 0; i < 30; i++) 'osm_$i']);
    expect(found, isNull);
  });

  test('currentRaw da el documento del motor (p. ej. para comparar la foto actual)', () async {
    engineAnswers([
      {...parkerLenoxMotor, 'photo_url': 'https://upload.wikimedia.org/x.jpg'},
    ]);
    final d = await EnginePoiLookup.currentRaw('osm_4597277989');
    expect(d?['photo_url'], 'https://upload.wikimedia.org/x.jpg');
  });
}
