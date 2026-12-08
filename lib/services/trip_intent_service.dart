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
        final rejected = TripIntentRejected.fromResponse(res.statusCode, res.bodyBytes);
        if (rejected != null) throw rejected;
        if (res.statusCode >= 400 && res.statusCode < 500) return null;
      } on TripIntentRejected {
        rethrow;
      } catch (_) {}
    }
    return null;
  }
}

/// El motor rechazó el texto por parecer un intento de darle instrucciones al asistente (422
/// `texto_rechazado`) o la cuenta o su red están suspendidas (403 `cuenta_suspendida` /
/// `red_bloqueada`). Motor: core/abuse.py.
class TripIntentRejected implements Exception {
  final String code;
  final String message;
  final int strikes;
  final int limit;
  const TripIntentRejected(this.code, this.message, {this.strikes = 0, this.limit = 0});

  bool get suspended => code == 'cuenta_suspendida';

  static TripIntentRejected? fromResponse(int status, List<int> bodyBytes) {
    if (status != 422 && status != 403) return null;
    try {
      final detail = (jsonDecode(utf8.decode(bodyBytes)) as Map)['detail'];
      if (detail is! Map) return null;
      final code = '${detail['code'] ?? ''}';
      if (!const {'texto_rechazado', 'cuenta_suspendida', 'red_bloqueada'}.contains(code)) return null;
      return TripIntentRejected(code, '${detail['message'] ?? ''}',
          strikes: (detail['strikes'] as num?)?.toInt() ?? 0, limit: (detail['limit'] as num?)?.toInt() ?? 0);
    } catch (_) {
      return null;
    }
  }

  @override
  String toString() => message;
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

/// Etiqueta de intereses que leyó el motor (`interests`), con su tramo en el texto. Son las mismas
/// del catálogo del front (utils/mood_tags.dart), sin lo que está dentro de un lugar ni lo negado.
class IntentInterest {
  final String label;
  final int? start;
  final int? end;

  /// Lo que dice el texto en ese tramo.
  final String? text;

  /// reglas (lectura rápida) o gemini (lectura completa).
  final String? source;

  /// Categorías de lugar que cubre la etiqueta.
  final List<String> categories;
  const IntentInterest(this.label, {this.start, this.end, this.text, this.source, this.categories = const []});

  static IntentInterest? fromJson(dynamic j) {
    if (j is! Map) return null;
    final label = (j['label'] ?? '').toString().trim();
    if (label.isEmpty) return null;
    return IntentInterest(label,
        start: (j['start'] as num?)?.toInt(),
        end: (j['end'] as num?)?.toInt(),
        text: j['text']?.toString(),
        source: j['source']?.toString(),
        categories: [for (final c in (j['categories'] as List?) ?? const []) c.toString()]);
  }
}

/// Una respuesta posible a una pregunta de la lectura. Hace una de tres cosas o nada:
/// aplica [fields], quita la etiqueta [removeInterest] o abre el editor [edit]. Solo con [label]
/// («Dejarlo así»), deja todo como está.
class IntentQuestionOption {
  final String label;

  /// Campos que se aplican tal cual: round_trip y destination (null = sin final).
  final Map<String, dynamic>? fields;

  /// Etiqueta de intereses que se quita.
  final String? removeInterest;

  /// Control que se abre: transport_mode (medio), schedule (horario) o text (la descripción).
  final String? edit;
  const IntentQuestionOption(this.label, {this.fields, this.removeInterest, this.edit});

  static IntentQuestionOption? fromJson(dynamic j) {
    if (j is! Map) return null;
    final label = (j['label'] ?? '').toString().trim();
    if (label.isEmpty) return null;
    final remove = j['remove_interest']?.toString().trim();
    final edit = j['edit']?.toString().trim();
    return IntentQuestionOption(label,
        fields: j['fields'] is Map ? Map<String, dynamic>.from(j['fields'] as Map) : null,
        removeInterest: remove == null || remove.isEmpty ? null : remove,
        edit: edit == null || edit.isEmpty ? null : edit);
  }
}

/// Pregunta del Intérprete sobre su lectura («¿Terminas en La Raza o regresas a Indios Verdes?»).
/// Solo en la lectura completa, hasta [maxCount]. Se contesta antes de calcular, como «¿Te refieres a
/// X?». Lo que la persona conteste cambia el formulario, y eso viaja con `lectura_id` como corrección
/// de la lectura.
class IntentQuestion {
  static const int maxCount = 3;

  /// round_trip, travel, hours y ambiguous. Una de otro tipo no se muestra.
  static const Set<String> kinds = {'round_trip', 'travel', 'hours', 'ambiguous'};

  final String id;
  final String kind;

  /// Campo de la solicitud del que trata.
  final String? field;
  final String message;
  final int? start;
  final int? end;

  /// Lo que decía el texto en [start]..[end]. Si ahí ya no dice eso, la pregunta caducó.
  final String? mention;

  /// Etiqueta de intereses de la que habla (hours).
  final String? label;

  /// Minutos estimados del traslado (travel).
  final int? minutes;

  final List<IntentQuestionOption> options;
  const IntentQuestion(this.id, this.kind, this.message,
      {this.field, this.start, this.end, this.mention, this.label, this.minutes, this.options = const []});

  IntentQuestion withOptions(List<IntentQuestionOption> options) => IntentQuestion(id, kind, message,
      field: field, start: start, end: end, mention: mention, label: label, minutes: minutes, options: options);

  /// [fallbackId] si el motor no le puso id.
  static IntentQuestion? fromJson(dynamic j, {required String fallbackId}) {
    if (j is! Map) return null;
    final kind = (j['kind'] ?? '').toString();
    final message = (j['message'] ?? '').toString().trim();
    if (!kinds.contains(kind) || message.isEmpty) return null;
    final id = (j['id'] ?? '').toString().trim();
    final mention = j['mention']?.toString();
    return IntentQuestion(id.isEmpty ? fallbackId : id, kind, message,
        field: j['field']?.toString(),
        start: (j['start'] as num?)?.toInt(),
        end: (j['end'] as num?)?.toInt(),
        mention: mention == null || mention.trim().isEmpty ? null : mention,
        label: j['label']?.toString(),
        minutes: (j['minutes'] as num?)?.toInt(),
        options: [
          for (final o in (j['options'] as List?) ?? const [])
            ?IntentQuestionOption.fromJson(o),
        ]);
  }
}

/// Lo que el motor llenará por su cuenta porque el texto no lo dijo (`relleno` de la lectura
/// completa): se muestra en «Esto entendí» antes de calcular.
class IntentFill {
  /// transport_mode, schedule, limit, budget_strategy o shape.
  static const Set<String> fields = {'transport_mode', 'schedule', 'limit', 'budget_strategy', 'shape'};

  final String field;
  final dynamic value;

  /// Texto listo para mostrar («En transporte público»).
  final String text;

  /// `habitual` (lo que la persona suele pedir), `texto` (deducido de sus palabras: «cenar al
  /// final» da un horario) o `defecto`. Una fuente desconocida cuenta como `defecto`.
  final String source;

  const IntentFill(this.field, this.value, this.text, this.source);

  /// Horario del relleno como («10:00», «17:30»): acepta «10:00-17:30», [inicio, fin] o un mapa con
  /// start/end (o start_time/end_time). null si no trae las dos horas.
  (String, String)? get times {
    final v = value;
    String? a, b;
    if (v is String) {
      final p = v.split(RegExp(r'\s*[-–]\s*'));
      if (p.length == 2) (a, b) = (p[0], p[1]);
    } else if (v is List && v.length == 2) {
      (a, b) = (v[0]?.toString(), v[1]?.toString());
    } else if (v is Map) {
      a = (v['start'] ?? v['start_time'])?.toString();
      b = (v['end'] ?? v['end_time'])?.toString();
    }
    final hhmm = RegExp(r'^([01]?\d|2[0-3]):[0-5]\d$');
    if (a == null || b == null || !hhmm.hasMatch(a.trim()) || !hhmm.hasMatch(b.trim())) return null;
    return (a.trim(), b.trim());
  }

  static IntentFill? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final field = (raw['campo'] ?? '').toString();
    final text = (raw['texto'] ?? '').toString().trim();
    if (!fields.contains(field) || text.isEmpty) return null;
    return IntentFill(field, raw['valor'], text, const {'habitual', 'texto'}.contains(raw['fuente']) ? raw['fuente'] as String : 'defecto');
  }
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

  /// Etiquetas de intereses con su tramo (también en la lectura rápida). null si el motor no las
  /// mandó: entonces el front las busca con sus palabras (utils/mood_tags.dart).
  final List<IntentInterest>? interests;

  /// Preguntas de la lectura completa, para «Completa tu plan».
  final List<IntentQuestion> questions;

  /// Lo que el motor llenará por su cuenta (uno por campo). Vacío si el motor no lo manda.
  final List<IntentFill> fills;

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
    this.interests,
    this.questions = const [],
    this.fills = const [],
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
      interests: interests,
      // Una pregunta sobre lo que la persona dejó como texto ya no aplica
      questions: [
        for (final q in questions)
          if (!(q.kind == 'round_trip' && (off('round_trip') || off('destination'))) &&
              !(q.kind == 'travel' && off('transport')) &&
              !(q.kind == 'hours' && off('schedule')))
            q,
      ],
      fills: fills,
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
      fills: () {
        final seen = <String>{};
        return [
          for (final x in (j['relleno'] as List?) ?? const [])
            if (IntentFill.fromJson(x) case final f? when seen.add(f.field)) f,
        ];
      }(),
      readingId: readingIdFrom(j['lectura_id']),
      interests: j['interests'] is List
          ? [
              for (final x in j['interests'] as List)
                ?IntentInterest.fromJson(x),
            ]
          : null,
      questions: [
        for (final (i, q) in ((j['questions'] as List?) ?? const []).indexed)
          ?IntentQuestion.fromJson(q, fallbackId: 'q${i + 1}'),
      ].take(IntentQuestion.maxCount).toList(),
    );
  }
}
