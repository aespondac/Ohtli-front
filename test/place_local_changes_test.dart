// Una foto aprobada se ve al momento en el dispositivo de quien la aprobó, aunque el catálogo tarde en
// renovarse (8-dic-2026: se aprobó la foto de Rico Club y la app seguía mostrando la anterior).
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/models/poi_model.dart';
import 'package:othli_front/services/place_local_changes.dart';

const _url = 'https://firebasestorage.googleapis.com/v0/b/b/o/place_donations%2Fu%2Fd.jpg?alt=media';

Map<String, dynamic> _rico({String photo = ''}) => {
      'poi_id': 'osm_1219433710',
      'name': 'Rico Club',
      'category': 'bar',
      'location': {'lat': 19.4264394, 'lng': -99.16271},
      'photo_url': photo,
    };

void main() {
  setUp(PlaceLocalChanges.resetForTest);
  tearDown(PlaceLocalChanges.resetForTest);

  test('sin cambios anotados, la ficha queda igual', () {
    final raw = _rico();
    expect(identical(PlaceLocalChanges.apply(raw), raw), isTrue);
  });

  test('la foto aprobada va encima de la ficha vieja y avisa qué lugar cambió', () {
    String? aviso;
    void escucha() => aviso = PlaceLocalChanges.changed.value ?? aviso;
    PlaceLocalChanges.changed.addListener(escucha);
    addTearDown(() => PlaceLocalChanges.changed.removeListener(escucha));

    PlaceLocalChanges.record('osm_1219433710', {'photo_url': _url, 'photo_credit': 'Alfredo D. Esponda'});
    expect(aviso, 'osm_1219433710');
    final poi = Poi.fromMap(PlaceLocalChanges.apply(_rico()));
    expect(poi.photoUrl, _url);
    expect(poi.photoCredit, 'Alfredo D. Esponda');
    expect(poi.hasOwnPhoto, isTrue);
    // Otro lugar no se toca
    final otro = {..._rico(), 'poi_id': 'osm_1'};
    expect(PlaceLocalChanges.apply(otro)['photo_url'], '');
  });

  test('sigue tras recargar la página y caduca a la hora', () {
    var ahora = DateTime(2026, 12, 8, 6, 40);
    PlaceLocalChanges.now = () => ahora;
    PlaceLocalChanges.record('osm_1219433710', {'photo_url': _url});

    PlaceLocalChanges.forgetMemoryForTest();
    ahora = ahora.add(const Duration(minutes: 50));
    expect(PlaceLocalChanges.apply(_rico())['photo_url'], _url);

    ahora = ahora.add(const Duration(minutes: 11));
    expect(PlaceLocalChanges.apply(_rico())['photo_url'], '');
    PlaceLocalChanges.forgetMemoryForTest();
    expect(PlaceLocalChanges.apply(_rico())['photo_url'], '');
  });

  test('dos cambios al mismo lugar se suman', () {
    PlaceLocalChanges.record('osm_1219433710', {'photo_url': 'https://viejo.jpg', 'photo_credit': 'A'});
    PlaceLocalChanges.record('osm_1219433710', {'photo_url': _url});
    final out = PlaceLocalChanges.apply(_rico());
    expect(out['photo_url'], _url);
    expect(out['photo_credit'], 'A');
  });
}
