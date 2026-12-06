import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'itinerary_blackboard_service.dart';

/// «Describe tu viaje»: el motor lee la descripción libre (POST /v1/trip-intent) y devuelve el
/// formulario prellenado, los lugares que la persona pidió por nombre (paradas obligatorias) y lo
/// que falta preguntar. null si no hay sesión o el motor no responde: se sigue con el formulario.
class TripIntentService {
  /// [fast]: sin Gemini, solo reglas y catálogo (para las etiquetas mientras se escribe).
  static Future<TripIntent?> interpret(String text, {Map<String, double>? near, bool fast = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    String? token;
    try {
      token = await user.getIdToken();
    } catch (_) {}
    if (token == null) return null;
    final body = jsonEncode({
      'text': text,
      'origin': ?near,
      'today': DateTime.now().toIso8601String(),
      'fast': fast,
    });
    for (final base in ItineraryBlackboardService.apiBases) {
      try {
        final res = await http
            .post(Uri.parse('$base/v1/trip-intent'),
                headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'}, body: body)
            .timeout(Duration(seconds: fast ? 8 : 25));
        if (res.statusCode == 200) {
          return TripIntent.fromJson(jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
        }
        if (res.statusCode >= 400 && res.statusCode < 500) return null;
      } catch (_) {}
    }
    return null;
  }
}

/// Lugar del catálogo (botón «+ Lugar»).
class PlaceHit {
  final String poiId;
  final String name;
  final String? category;
  final String? photoUrl;
  final String? alcaldia;
  final double? lat;
  final double? lng;
  const PlaceHit(this.poiId, this.name, {this.category, this.photoUrl, this.alcaldia, this.lat, this.lng});
}

/// Busca lugares del catálogo por nombre (GET /v1/places-search).
Future<List<PlaceHit>> searchCatalogPlaces(String q, {Map<String, double>? near}) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null || q.trim().length < 2) return const [];
  String? token;
  try {
    token = await user.getIdToken();
  } catch (_) {}
  if (token == null) return const [];
  for (final base in ItineraryBlackboardService.apiBases) {
    try {
      final uri = Uri.parse('$base/v1/places-search').replace(queryParameters: {
        'q': q.trim(),
        if (near != null) 'lat': '${near['lat']}',
        if (near != null) 'lng': '${near['lng']}',
      });
      final res = await http.get(uri, headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final list = (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['places'] as List? ?? const [];
        return [
          for (final p in list)
            if (p is Map && p['poi_id'] != null)
              PlaceHit(p['poi_id'].toString(), (p['name'] ?? '').toString(),
                  category: p['category']?.toString(),
                  photoUrl: (p['photo_url']?.toString().isNotEmpty ?? false) ? p['photo_url'].toString() : null,
                  alcaldia: p['alcaldia']?.toString(),
                  lat: ((p['location'] as Map?)?['lat'] as num?)?.toDouble(),
                  lng: ((p['location'] as Map?)?['lng'] as num?)?.toDouble()),
        ];
      }
      if (res.statusCode >= 400 && res.statusCode < 500) return const [];
    } catch (_) {}
  }
  return const [];
}

/// Punto de inicio o final leído de la descripción: con coordenadas si es un lugar del catálogo,
/// o solo el texto ([query]) para buscarlo con Google Places.
class IntentEndpoint {
  final String? name;
  final double? lat;
  final double? lng;
  final String? query;
  const IntentEndpoint({this.name, this.lat, this.lng, this.query});

  bool get resolved => lat != null && lng != null;

  static IntentEndpoint? fromJson(dynamic j) {
    if (j is! Map) return null;
    return IntentEndpoint(
      name: j['name']?.toString(),
      lat: (j['lat'] as num?)?.toDouble(),
      lng: (j['lng'] as num?)?.toDouble(),
      query: j['query']?.toString(),
    );
  }
}

/// Lugar que la persona nombró: se vuelve parada obligatoria en las tres alternativas.
class RequiredPlace {
  final String poiId;
  final String name;
  final String? category;
  final double? priceMxn;
  const RequiredPlace(this.poiId, this.name, {this.category, this.priceMxn});
}

/// Lugar nombrado de forma dudosa («arte popular», un error de escritura grande, varios lugares
/// igual de probables): no es obligatorio hasta que la persona lo confirme en la vista.
class PlaceToConfirm {
  /// Lo que escribió la persona.
  final String mention;

  /// «¿Te refieres a X?» con el primer candidato (lo redacta el motor).
  final String? question;

  /// parte_del_nombre, escritura o varios.
  final String? reason;
  final int? start;
  final int? end;

  /// Candidatos del catálogo, del más parecido al menos.
  final List<RequiredPlace> candidates;
  const PlaceToConfirm(this.mention, this.candidates, {this.question, this.reason, this.start, this.end});

  Set<String> get ids => {for (final c in candidates) c.poiId};

  static PlaceToConfirm? fromJson(dynamic j) {
    if (j is! Map) return null;
    final candidates = [
      for (final c in (j['candidatos'] as List?) ?? const [])
        if (c is Map && c['poi_id'] != null)
          RequiredPlace(c['poi_id'].toString(), (c['nombre'] ?? '').toString(), category: c['categoria']?.toString()),
    ];
    if (candidates.isEmpty) return null;
    final q = j['pregunta']?.toString().trim();
    return PlaceToConfirm((j['mencion'] ?? '').toString(), candidates,
        question: q == null || q.isEmpty ? null : q,
        reason: j['motivo']?.toString(),
        start: (j['start'] as num?)?.toInt(),
        end: (j['end'] as num?)?.toInt());
  }
}

/// Dónde está un dato en el texto (para volverlo etiqueta).
class IntentSpan {
  final int start;
  final int end;
  final String kind;
  final dynamic value;
  final String? poiId;
  final String? name;
  final String? photoUrl;
  final String? category;
  // Datos extra del tramo (zona: centro y radio de una colonia, alcaldía o CP)
  final Map<String, dynamic>? data;
  // Una colonia o CP que el motor no pudo ubicar en el mapa
  final bool notFound;
  const IntentSpan(this.start, this.end, this.kind,
      {this.value, this.poiId, this.name, this.photoUrl, this.category, this.data, this.notFound = false});
}

/// Algo que no se puede cumplir tal como se pidió (presupuesto negativo, lugar no encontrado…).
class IntentConflict {
  final String kind;
  final String message;
  final int? start;
  final int? end;
  const IntentConflict(this.kind, this.message, {this.start, this.end});
}

class TripIntent {
  final IntentEndpoint? origin;
  final IntentEndpoint? destination;
  final bool? roundTrip;
  final String? transportMode;
  final String? limitBy;
  final double? budget;
  final int? maxPlaces;
  final String? budgetStrategy;
  final DateTime? travelDate;
  final String? startTime;
  final String? endTime;
  final String? companions;
  final List<RequiredPlace> places;
  final List<String> placesNotFound;

  /// Lugares nombrados de forma dudosa: la vista pregunta «¿Te refieres a X?» antes de calcular.
  final List<PlaceToConfirm> placesToConfirm;
  final List<String> missing;
  final List<IntentSpan> spans;
  final List<IntentConflict> conflicts;

  /// Id de esta lectura en el motor (`lectura_id`, solo en la lectura completa). El front lo devuelve
  /// al generar para que el Intérprete compare lo que entendió con lo que la persona mandó (sus
  /// correcciones por campo). null si el motor no lo dio: entonces no se manda nada.
  final String? readingId;

  const TripIntent({
    this.origin,
    this.destination,
    this.roundTrip,
    this.transportMode,
    this.limitBy,
    this.budget,
    this.maxPlaces,
    this.budgetStrategy,
    this.travelDate,
    this.startTime,
    this.endTime,
    this.companions,
    this.places = const [],
    this.placesNotFound = const [],
    this.placesToConfirm = const [],
    this.missing = const [],
    this.spans = const [],
    this.conflicts = const [],
    this.readingId,
  });

  static final RegExp _readingIdRe = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  /// El id solo si tiene la forma acordada (opaco, hasta 64 caracteres [A-Za-z0-9_-]).
  static String? readingIdFrom(Object? raw) {
    final s = (raw ?? '').toString().trim();
    return _readingIdRe.hasMatch(s) ? s : null;
  }

  /// Sin los datos de las etiquetas que la persona dejó como texto (no se aplican al plan).
  TripIntent withoutKinds(Set<String> kinds) {
    if (kinds.isEmpty) return this;
    bool off(String k) => kinds.contains(k);
    final noBudget = off('budget');
    final noPlaces = off('places_count');
    final limit = (limitBy == 'budget' && noBudget) || (limitBy == 'places' && noPlaces) ? null : limitBy;
    return TripIntent(
      origin: off('origin') ? null : origin,
      destination: off('destination') ? null : destination,
      roundTrip: off('round_trip') ? null : roundTrip,
      transportMode: off('transport') ? null : transportMode,
      limitBy: limit,
      budget: noBudget ? null : budget,
      maxPlaces: noPlaces ? null : maxPlaces,
      budgetStrategy: off('saving') ? null : budgetStrategy,
      travelDate: off('date') ? null : travelDate,
      startTime: off('schedule') ? null : startTime,
      endTime: off('schedule') ? null : endTime,
      companions: off('companions') ? null : companions,
      places: places,
      placesNotFound: placesNotFound,
      placesToConfirm: placesToConfirm,
      missing: {
        ...missing,
        if (off('origin')) 'origin',
        if (off('transport')) 'transport_mode',
        if (limit == null) 'limit',
        if (off('date')) 'travel_date',
        if (off('schedule')) 'schedule',
      }.toList(),
      spans: spans,
      conflicts: conflicts,
      readingId: readingId,
    );
  }

  factory TripIntent.fromJson(Map<String, dynamic> j) {
    final f = (j['fields'] as Map?) ?? const {};
    DateTime? date;
    final rawDate = f['travel_date']?.toString();
    if (rawDate != null && rawDate.isNotEmpty) {
      final d = DateTime.tryParse(rawDate);
      if (d != null) date = DateTime(d.year, d.month, d.day, 12);
    }
    return TripIntent(
      origin: IntentEndpoint.fromJson(f['origin']),
      destination: IntentEndpoint.fromJson(f['destination']),
      roundTrip: f['round_trip'] as bool?,
      transportMode: f['transport_mode']?.toString(),
      limitBy: f['limit_by']?.toString(),
      budget: (f['budget'] as num?)?.toDouble(),
      maxPlaces: (f['max_places'] as num?)?.toInt(),
      budgetStrategy: f['budget_strategy']?.toString(),
      travelDate: date,
      startTime: f['start_time']?.toString(),
      endTime: f['end_time']?.toString(),
      companions: f['companions']?.toString(),
      places: [
        for (final p in (j['places'] as List?) ?? const [])
          if (p is Map && p['poi_id'] != null)
            RequiredPlace(p['poi_id'].toString(), (p['name'] ?? '').toString(),
                category: p['category']?.toString(), priceMxn: (p['price_mxn'] as num?)?.toDouble()),
      ],
      placesNotFound: [for (final s in (j['places_not_found'] as List?) ?? const []) s.toString()],
      placesToConfirm: [
        for (final x in (j['por_confirmar'] as List?) ?? const [])
          ?PlaceToConfirm.fromJson(x),
      ],
      missing: [for (final s in (j['missing'] as List?) ?? const []) s.toString()],
      spans: [
        for (final sp in (j['spans'] as List?) ?? const [])
          if (sp is Map && sp['start'] is num && sp['end'] is num)
            IntentSpan((sp['start'] as num).toInt(), (sp['end'] as num).toInt(), (sp['kind'] ?? '').toString(),
                value: sp['value'],
                poiId: sp['poi_id']?.toString(),
                name: sp['name']?.toString(),
                photoUrl: (sp['photo_url']?.toString().isNotEmpty ?? false) ? sp['photo_url'].toString() : null,
                category: sp['category']?.toString(),
                data: sp['data'] is Map ? Map<String, dynamic>.from(sp['data'] as Map) : null,
                notFound: sp['not_found'] == true),
      ],
      conflicts: [
        for (final c in (j['conflicts'] as List?) ?? const [])
          if (c is Map)
            IntentConflict((c['kind'] ?? '').toString(), (c['message'] ?? '').toString(),
                start: (c['start'] as num?)?.toInt(), end: (c['end'] as num?)?.toInt()),
      ],
      readingId: readingIdFrom(j['lectura_id']),
    );
  }
}
