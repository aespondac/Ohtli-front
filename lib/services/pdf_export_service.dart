import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/poi_model.dart';
import '../models/trip_model.dart';
import 'trip_pdf_builder.dart';
import 'route_paths.dart' show legDirections, legEndpoints, traceLegsInMemory;
import 'app_check_headers.dart';

/// Guía de ruta en PDF de un viaje (portada, mapa tipo atlas, itinerario e índice).
/// El diseño vive en [TripPdfBuilder]; aquí se cargan tipografías e imágenes en la app.
class PdfExportService {
  PdfExportService._();

  static TripPdfFonts? _fonts;

  static Future<TripPdfFonts> _loadFonts() async {
    if (_fonts != null) return _fonts!;
    try {
      final f = await Future.wait([
        PdfGoogleFonts.outfitBlack(),
        PdfGoogleFonts.outfitExtraBold(),
        PdfGoogleFonts.outfitBold(),
        PdfGoogleFonts.interRegular(),
        PdfGoogleFonts.interMedium(),
        PdfGoogleFonts.interSemiBold(),
        PdfGoogleFonts.interBold(),
        PdfGoogleFonts.interItalic(),
      ]);
      return _fonts = TripPdfFonts(
        display: f[0],
        heading: f[1],
        headingBold: f[2],
        body: f[3],
        bodyMedium: f[4],
        bodySemiBold: f[5],
        bodyBold: f[6],
        bodyItalic: f[7],
      );
    } catch (_) {
      // Sin red para las fuentes: Helvetica, para que el PDF salga de todos modos
      return TripPdfFonts(
        display: pw.Font.helveticaBold(),
        heading: pw.Font.helveticaBold(),
        headingBold: pw.Font.helveticaBold(),
        body: pw.Font.helvetica(),
        bodyMedium: pw.Font.helvetica(),
        bodySemiBold: pw.Font.helveticaBold(),
        bodyBold: pw.Font.helveticaBold(),
        bodyItalic: pw.Font.helveticaOblique(),
      );
    }
  }

  static Future<Uint8List?> _fetch(String url) async {
    try {
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
      return res.statusCode == 200 ? res.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }

  static const String _apiUrl = String.fromEnvironment('yollotlApiUrl', defaultValue: 'https://api.ohtli.quest');

  /// "Cerca de ahí": lugares del catálogo del motor a ~10 minutos caminando.
  static Future<List<TripPdfNearby>> _nearby(double lat, double lng) async {
    try {
      final uri = Uri.parse('$_apiUrl/v1/pois').replace(queryParameters: {
        'near': '$lat,$lng',
        'radius': '800',
        'limit': '10',
      });
      final res = await http.get(uri, headers: await appCheckHeaders()).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return const [];
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is! Map || decoded['pois'] is! List) return const [];
      final out = <TripPdfNearby>[];
      for (final raw in decoded['pois'] as List) {
        if (raw is! Map) continue;
        final poi = Poi.fromMap(Map<String, dynamic>.from(raw));
        final meters = (raw['distance_m'] as num?)?.toDouble();
        if (meters == null || meters < 25 || !poi.isValidCulturalPlace) continue; // < 25 m: es la misma parada
        out.add(TripPdfNearby(name: poi.name, kind: poi.categoryDisplay, meters: meters));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// El mapa del PDF dibuja el trazo por calles de cada tramo: los que todavía no lo tienen
  /// (viajes viejos, la salida y el regreso) se trazan aquí, sin guardar. Si el servicio tarda,
  /// se usan los que haya.
  static Future<List<TripSection>> _withRoutes(Trip trip, List<TripSection> sections) async {
    try {
      final ends = legEndpoints(trip.startPoint, trip.endPoint, sections);
      return await traceLegsInMemory(sections, start: ends.start, end: ends.end).timeout(const Duration(seconds: 20));
    } catch (_) {
      return sections;
    }
  }

  /// Genera los bytes del PDF. Sin [edition], antes y durante el viaje sale la guía de
  /// bolsillo y después, la crónica.
  static Future<Uint8List> generateTripPdf({
    required Trip trip,
    required List<TripSection> sections,
    String? authorName,
    List<String>? coAuthors,
    String? qrBaseUrl,
    TripPdfEdition? edition,
    // «Con indicaciones»: paso a paso de cada traslado (si no se pasan, se piden al motor).
    bool withDirections = false,
    Map<String, List<String>>? directions,
  }) async {
    final routed = await _withRoutes(trip, sections);
    final ends = legEndpoints(trip.startPoint, trip.endPoint, routed);
    final dirs = directions ?? (withDirections ? await legDirections(routed, start: ends.start, end: ends.end) : null);
    return TripPdfBuilder.build(
      trip: trip,
      sections: routed,
      fonts: await _loadFonts(),
      fetch: _fetch,
      authorName: authorName,
      coAuthors: coAuthors,
      qrUrl: qrBaseUrl,
      edition: edition,
      nearby: _nearby,
      directions: dirs,
    );
  }

  /// Descarga el PDF en el navegador o lo comparte en el dispositivo.
  static Future<void> downloadTripPdf({
    required Trip trip,
    required List<TripSection> sections,
    String? authorName,
    List<String>? coAuthors,
    String? qrBaseUrl,
    bool withDirections = false,
  }) async {
    final bytes = await generateTripPdf(
      trip: trip,
      sections: sections,
      authorName: authorName,
      coAuthors: coAuthors,
      qrBaseUrl: qrBaseUrl,
      withDirections: withDirections,
    );
    final clean = trip.title.trim().isNotEmpty
        ? trip.title.trim().replaceAll(RegExp(r'[^\w\s-]'), '').replaceAll(RegExp(r'\s+'), '_')
        : 'Viaje';
    final kind = TripPdfBuilder.editionFor(trip) == TripPdfEdition.guide ? 'Guia' : 'Cronica';
    await Printing.sharePdf(bytes: bytes, filename: '${clean}_${kind}_Ohtli.pdf');
  }

  /// Abre el diálogo de impresión con la vista previa del PDF.
  static Future<void> printTripPdf({
    required Trip trip,
    required List<TripSection> sections,
    String? authorName,
    List<String>? coAuthors,
    String? qrBaseUrl,
    bool withDirections = false,
  }) async {
    // El trazo y las indicaciones se piden una vez (la vista de impresión puede volver a armar el PDF).
    final routed = await _withRoutes(trip, sections);
    final ends = legEndpoints(trip.startPoint, trip.endPoint, routed);
    final dirs = withDirections ? await legDirections(routed, start: ends.start, end: ends.end) : null;
    await Printing.layoutPdf(
      name: 'Ohtli · ${trip.title}',
      onLayout: (PdfPageFormat format) => generateTripPdf(
        trip: trip,
        sections: routed,
        authorName: authorName,
        coAuthors: coAuthors,
        qrBaseUrl: qrBaseUrl,
        directions: dirs,
      ),
    );
  }
}
