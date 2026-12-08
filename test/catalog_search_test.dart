// Búsqueda de la sección Lugares (lib/services/catalog_search.dart): las mismas reglas que el motor.
// test/fixtures/catalog_search_cases.dart lo genera el motor (Yollotl-engine:
// scripts/place_search_fixture.py) con core/place_search.py; aquí se exige el mismo orden, para que
// los resultados locales no cambien de lugar cuando llega la respuesta del motor.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/models/poi_model.dart';
import 'package:othli_front/services/catalog_search.dart';

import 'fixtures/catalog_search_cases.dart';

void main() {
  group('Mismo resultado que el motor', () {
    final data = jsonDecode(kCatalogSearchCasesJson) as Map<String, dynamic>;
    final catalog = [
      for (final p in data['catalog'] as List) Poi.fromMap(Map<String, dynamic>.from(p as Map)),
    ];
    final index = CatalogSearchIndex(catalog);
    for (final c in data['cases'] as List) {
      final q = c['q'] as String;
      test('«$q»', () {
        final res = index.search(q);
        expect([for (final m in res) m.poi.poiId], List<String>.from(c['expected'] as List));
        expect([for (final m in res) m.tier], List<int>.from(c['tiers'] as List));
      });
    }
  });

  group('Piezas', () {
    test('texto sin acentos, mayúsculas ni puntuación (la ñ como n, igual que el motor)', () {
      expect(normalizeSearchText('  Museo "Frida Kahlo" — COYOACÁN!  '), 'museo frida kahlo coyoacan');
      expect(normalizeSearchText('Peña'), 'pena');
      expect(normalizeSearchText('Güero'), 'guero');
    });

    test('clave fonética del español de México', () {
      expect(phoneticKey('chapultepek'), phoneticKey('chapultepec'));
      expect(phoneticKey('artez'), phoneticKey('artes'));
      expect(phoneticKey('xuba'), phoneticKey('xuva'));
      expect(phoneticKey('kalo'), phoneticKey('kahlo'));
      expect(phoneticKey('vasconselos'), phoneticKey('vasconcelos'));
    });

    test('distancia de edición con trasposición', () {
      expect(osaDistance('cueron', 'cuerno', 2), 1);
      expect(osaDistance('palcio', 'palacio', 2), 1);
      expect(osaDistance('museo', 'parque', 1), greaterThan(1));
      expect([for (final n in [3, 4, 7, 8, 11, 12]) maxTypos(n)], [0, 1, 1, 2, 2, 3]);
    });
  });

  test('la colonia que muestra la tarjeta también se busca (el catálogo no la trae)', () {
    // Sin dirección, en la Condesa: la tarjeta dice «Condesa, Cuauhtémoc»
    final enCondesa = Poi.fromMap({
      'poi_id': 'c1', 'name': 'Café Avellaneda', 'category': 'cafe', 'alcaldia': 'Cuauhtémoc',
      'location': {'lat': 19.412, 'lng': -99.180},
    });
    final otro = Poi.fromMap({
      'poi_id': 'c2', 'name': 'Café Lucerna', 'category': 'cafe', 'alcaldia': 'Cuauhtémoc',
      'location': {'lat': 19.30, 'lng': -99.10},
    });
    expect(enCondesa.coloniaAlcaldiaDisplay, 'Condesa, Cuauhtémoc');
    final index = CatalogSearchIndex([enCondesa, otro]);
    expect([for (final m in index.search('cafe condesa')) m.poi.poiId], ['c1']);
    // «Ciudad de México» (sin colonia deducida) no cuenta como zona
    expect(index.search('mexico'), isEmpty);
  });

  test('la alcaldía llega del motor al modelo', () {
    expect(Poi.fromMap({'poi_id': 'x', 'name': 'X', 'alcaldia': ' Coyoacán '}).alcaldia, 'Coyoacán');
    expect(Poi.fromMap({'poi_id': 'x', 'name': 'X'}).alcaldia, '');
  });

  test('1,000 lugares: índice y búsqueda rápidos', () {
    final pois = [
      for (var i = 0; i < 1000; i++)
        Poi.fromMap({
          'poi_id': 'p$i',
          'name': '${['Museo', 'Café', 'Taquería', 'Bar', 'Mercado'][i % 5]} Lugar $i ${['Roma', 'Centro', 'Sur'][i % 3]}',
          'category': ['museum', 'cafe', 'restaurant', 'bar', 'marketplace'][i % 5],
          'alcaldia': ['Cuauhtémoc', 'Coyoacán', 'Tlalpan'][i % 3],
          'address': 'Calle $i',
        }),
    ];
    final sw = Stopwatch()..start();
    final index = CatalogSearchIndex(pois);
    final built = sw.elapsedMilliseconds;
    sw.reset();
    for (final q in ['museo', 'cafe centro', 'taqeria', 'mercdo sur', 'lugar 99', 'm', 'coyoacan']) {
      index.search(q);
    }
    final searched = sw.elapsedMilliseconds;
    expect(index.search('taqeria').first.poi.name, startsWith('Taquería'));
    // Holgado para la CI: se mide para notar si algo se vuelve lento
    expect(built, lessThan(3000));
    expect(searched, lessThan(2000));
  });
}
