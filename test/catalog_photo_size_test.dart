import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:othli_front/models/poi_model.dart';
import 'package:othli_front/widgets/place_report_page.dart';

/// Las fotos del catálogo (Wikimedia, guardadas a 500 px) se piden al tamaño en que se ven.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('«Reportar un dato» pide la miniatura chica para la ficha de 72 px', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const foto = 'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Ejemplo.jpg/500px-Ejemplo.jpg';
    final poi = Poi.fromMap({
      'poi_id': 'osm_1',
      'name': 'Lugar de ejemplo',
      'category': 'museum',
      'photo_url': foto,
      'location': {'lat': 19.43, 'lng': -99.13},
    });
    await tester.pumpWidget(
      MaterialApp(
        home: PlaceReportPage(poi: poi, startCase: 'name'),
      ),
    );
    await tester.pump();
    final urls = [
      for (final img in tester.widgetList<Image>(find.byType(Image)))
        if (img.image is NetworkImage) (img.image as NetworkImage).url,
    ];
    expect(urls, ['https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Ejemplo.jpg/250px-Ejemplo.jpg']);
  });
}
