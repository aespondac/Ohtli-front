
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'contribution_titles.dart';
import 'group_trip_service.dart';
import 'photo_storage.dart';
import 'place_local_changes.dart';
import 'poi_suggestion_service.dart';

/// Aportes de la comunidad a un lugar del catálogo (`place_feedback/{id}`), que el administrador
/// aprueba o rechaza:
/// - `photo`: alguien dona una foto suya; al aprobarla pasa a ser la foto del lugar.
/// - `report`: algo falta o está incorrecto (nombre, dirección, horario, precio…); al aprobarlo
///   se aplican los datos corregidos.
const String kFeedbackPhoto = 'photo';
const String kFeedbackReport = 'report';

const String kFeedbackPending = 'pending';
const String kFeedbackApproved = 'approved';
const String kFeedbackRejected = 'rejected';

/// Un reporte que solo decía «Está repetido»: ya no espera en «Reportes», vive en «Posibles duplicados».
const String kFeedbackInDuplicates = 'duplicates';

/// Un reporte que el administrador mandó a «Lugares por verificar» (la bandeja de reportes es solo un
/// prefiltro): ahí se ve la ficha completa con lo sugerido y se decide. Al decidir, el motor lo cierra
/// (aprobado o rechazado) y le avisa a quien reportó (api/admin_places.close_reviewed_reports).
const String kFeedbackInReview = 'in_review';

/// «Cerró o se mudó» → «No existe o no es un lugar» (extra.status). El administrador lo puede eliminar
/// del catálogo desde el reporte (motor: api/admin_places.remove_reported_place).
const String kClosedNotExists = 'no_existe';

/// Lo que se reportó en «Cerró o se mudó», según extra.status.
String closedStatusText(PlaceIssue i) => switch ((i.extra['status'] ?? 'definitivo').toString()) {
      'temporal' => 'cerró temporalmente',
      'mudanza' => 'se mudó',
      'reabrio' => 'volvió a abrir',
      kClosedNotExists => 'no existe o no es un lugar',
      _ => 'cerró definitivamente',
    };

/// 'missing' (falta) o 'wrong' (está incorrecto).
const String kIssueMissing = 'missing';
const String kIssueWrong = 'wrong';

/// Datos de un lugar que se pueden reportar. `applies`: campo de /pois que se corrige al aprobar
/// (null si el administrador lo resuelve a mano).
class PlaceField {
  final String id;
  final String label;
  final String hint;
  final String? applies;
  const PlaceField(this.id, this.label, this.hint, [this.applies]);
}

const List<PlaceField> kReportableFields = [
  PlaceField('name', 'Nombre', '¿Cómo se llama?', 'name'),
  PlaceField('address', 'Dirección', 'Calle, número y colonia', 'address'),
  PlaceField('location', 'Ubicación en el mapa', '¿Dónde está en realidad? (lat, lng)', 'location'),
  PlaceField('opening_hours', 'Horario', 'p. ej. Lun a vie 9:00–18:00', 'opening_hours'),
  PlaceField('price', 'Precio', 'Gasto promedio por persona en pesos', 'price_mxn_avg'),
  PlaceField('photo', 'Foto', '¿Qué tiene de malo la foto?'),
  PlaceField('category', 'Tipo de lugar', '¿Qué tipo de lugar es?', 'category'),
  PlaceField('accessibility', 'Accesibilidad', 'Rampas, elevador, baños…'),
  // Solo para adultos por contenido sexual: value "si" | "no". Al aprobar va como
  // values.solo_adultos_nivel (motor: api/admin_places.feedback_update, fuente «comunidad»).
  PlaceField('solo_adultos', 'Solo para adultos (+18)', '¿Es un lugar solo para adultos?'),
  PlaceField('description', 'Descripción', '¿Qué le falta o qué está mal?'),
  PlaceField('closed', 'Cerró, se mudó o no existe', 'Cuéntanos qué sabes'),
  // Es el mismo que otros lugares del catálogo (extra.duplicateOf: lista de poi_id y nombre). Se
  // fusiona en «Posibles duplicados», no al aprobar.
  PlaceField('duplicate', 'Está repetido', '¿Con qué otros lugares es el mismo?'),
  PlaceField('other', 'Algo más', 'Cuéntanos qué falta o qué está mal'),
];

/// Lo que reportó la persona en «Solo para adultos (+18)»: "si" | "no", o null si no lo reportó. Al aprobar
/// va como values.solo_adultos_nivel.
String? adultReportedLevel(List<PlaceIssue> issues) => issues
    .where((i) => i.field == 'solo_adultos' && (i.value == 'si' || i.value == 'no'))
    .map((i) => i.value)
    .firstOrNull;

/// Lo que dijo la persona en «Solo para adultos (+18)»: value "si" | "no" (otro valor: sin dato).
String adultReportText(String value) => switch (value) {
      'si' => 'es solo para adultos',
      'no' => 'no es solo para adultos',
      _ => 'sin dato',
    };

PlaceField placeFieldOf(String id) =>
    kReportableFields.firstWhere((f) => f.id == id, orElse: () => PlaceField(id, id, ''));

class PlaceIssue {
  final String field;
  final String kind;
  /// La corrección que se aplicaría (texto, monto en pesos, clave de categoría, horario OSM…).
  final String value;
  /// Lo que marcó de una lista cerrada (p. ej. «No es de este lugar», «Se mudó»).
  final List<String> options;
  /// Datos estructurados: nueva ubicación {lat, lng}, dirección, fechas sin abrir, lugar al que
  /// se mudó…
  final Map<String, dynamic> extra;
  const PlaceIssue({required this.field, required this.kind, this.value = '', this.options = const [], this.extra = const {}});

  Map<String, dynamic> toMap() => {
        'field': field,
        'kind': kind,
        if (value.trim().isNotEmpty) 'value': value.trim(),
        if (options.isNotEmpty) 'options': options.take(10).toList(),
        if (extra.isNotEmpty) 'extra': extra,
      };

  static PlaceIssue fromMap(Map m) => PlaceIssue(
        field: (m['field'] ?? '').toString(),
        kind: (m['kind'] ?? kIssueWrong).toString(),
        value: (m['value'] ?? '').toString(),
        options: [for (final o in (m['options'] as List?) ?? const []) o.toString()],
        extra: m['extra'] is Map ? Map<String, dynamic>.from(m['extra'] as Map) : const {},
      );
}

/// Cuántos lugares se pueden marcar como el mismo en un reporte de «Está repetido».
const int kMaxDuplicates = 5;

/// Los otros lugares de un reporte de «Está repetido» (extra.duplicateOf): una lista o, en reportes
/// viejos, un solo mapa. Cada uno con lo que traiga de poi_id, name, category y alcaldia; se omite el
/// que no trae ni id ni nombre.
List<Map<String, String>> duplicatesOf(PlaceIssue i) {
  final o = i.extra['duplicateOf'];
  final raw = o is List ? o : (o is Map ? [o] : const []);
  String v(Map d, String k) => (d[k] ?? '').toString().trim();
  return [
    for (final d in raw)
      if (d is Map && (v(d, 'poi_id').isNotEmpty || v(d, 'name').isNotEmpty))
        {
          for (final k in const ['poi_id', 'name', 'category', 'alcaldia'])
            if (v(d, k).isNotEmpty) k: v(d, k),
        },
  ];
}

/// Por qué el motor no llevó un «Está repetido» aprobado a «Posibles duplicados» (`omitido:<razón>`).
const Map<String, String> kDuplicateSkipped = {
  'mismo_lugar': 'marcó el mismo lugar que reporta',
  'sin_lugar': 'no trae otro lugar',
  'menos_de_dos': 'no quedaron dos lugares',
  'no_esta_en_catalogo': 'alguno ya no está en el catálogo',
  'excluido': 'alguno ya salió del catálogo',
  'distintos': 'ya se habían marcado como lugares distintos',
  'decidido': 'ese grupo ya se decidió',
  'dentro_de': 'uno está dentro del otro',
  'usos_distintos': 'son de distinto tipo y con otro nombre',
};

/// Lo que se le dice al administrador después de aprobar, según `duplicado` de la respuesta: '' si
/// no vino (el aporte no traía «Está repetido» o el motor no lo dice).
String duplicateOutcomeText(Object? raw) {
  final s = (raw ?? '').toString().trim();
  if (s.isEmpty) return '';
  if (s == 'creado') return ' El grupo pasó a «Posibles duplicados».';
  if (s == 'sumado') return ' Se sumó a un grupo que ya estaba en «Posibles duplicados».';
  if (s.startsWith('omitido:')) {
    final why = s.substring('omitido:'.length);
    final text = kDuplicateSkipped[why];
    return text == null
        ? ' No pasó a «Posibles duplicados» (${why.isEmpty ? 'sin motivo' : why}).'
        : ' No pasó a «Posibles duplicados»: $text.';
  }
  return '';
}

/// Los otros lugares de un reporte de «Está repetido»: «Café Avellaneda» (Coyoacán), «Avellaneda».
/// Si extra.duplicateOf no trae nombres, el que se guardó como valor.
String duplicateOfText(PlaceIssue i) {
  final names = [
    for (final d in duplicatesOf(i))
      if (d['name'] != null) d['alcaldia'] == null ? '«${d['name']}»' : '«${d['name']}» (${d['alcaldia']})',
  ];
  return names.isEmpty ? '«${i.value.trim()}»' : names.join(', ');
}

class PlaceFeedback {
  final String id;
  final String type;
  final String poiId;
  final String poiName;
  final String by;
  final String byName;
  final String status;
  final String? photoUrl;
  final List<PlaceIssue> issues;
  final String note;
  final String? reviewNote;
  final DateTime? createdAt;

  /// Lo que respondió el motor al llevar «Está repetido» a «Posibles duplicados» (`creado`, `sumado`,
  /// `omitido:<razón>`); null si todavía no se intentó.
  final String? duplicateOutcome;

  /// Si el administrador eliminó el lugar del catálogo desde este reporte (`eliminado` del motor: quién,
  /// cuándo, nota, respaldo y, si se deshizo, `restaurado`); null si no.
  final Map<String, dynamic>? removed;

  const PlaceFeedback({
    required this.id,
    required this.type,
    required this.poiId,
    required this.poiName,
    required this.by,
    required this.byName,
    required this.status,
    this.photoUrl,
    this.issues = const [],
    this.note = '',
    this.reviewNote,
    this.createdAt,
    this.duplicateOutcome,
    this.removed,
  });

  bool get isPhoto => type == kFeedbackPhoto;

  /// Quien reportó dijo que el lugar no existe o no es un lugar.
  bool get saysNotExists => issues.any((i) => i.field == 'closed' && i.extra['status'] == kClosedNotExists);

  /// El lugar se eliminó del catálogo desde este reporte y sigue fuera.
  bool get placeRemoved => removed != null && removed!['restaurado'] == null;
  bool get pending => status == kFeedbackPending;

  /// Mandado a «Lugares por verificar»: se decide allá.
  bool get inReview => status == kFeedbackInReview;

  /// «Cerró, se mudó o no existe»: el único caso en que la bandeja ofrece «Eliminar del catálogo».
  bool get reportsClosed => issues.any((i) => i.field == 'closed');

  /// Pendiente con «Está repetido» que todavía no se intentó llevar a «Posibles duplicados».
  bool get duplicateToRoute => pending && duplicateOutcome == null && issues.any((i) => i.field == 'duplicate');

  factory PlaceFeedback.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return PlaceFeedback(
      id: doc.id,
      type: (d['type'] ?? kFeedbackReport).toString(),
      poiId: (d['poiId'] ?? '').toString(),
      poiName: (d['poiName'] ?? 'Lugar').toString(),
      by: (d['by'] ?? '').toString(),
      byName: (d['byName'] ?? 'Viajero Ohtli').toString(),
      status: (d['status'] ?? kFeedbackPending).toString(),
      photoUrl: d['photoUrl']?.toString(),
      issues: [for (final i in (d['issues'] as List?) ?? const []) if (i is Map) PlaceIssue.fromMap(i)],
      note: (d['note'] ?? '').toString(),
      reviewNote: d['reviewNote']?.toString(),
      createdAt: d['createdAt'] is Timestamp ? (d['createdAt'] as Timestamp).toDate() : null,
      duplicateOutcome: d['duplicado']?.toString(),
      removed: d['eliminado'] is Map ? Map<String, dynamic>.from(d['eliminado'] as Map) : null,
    );
  }
}

class PlaceFeedbackService {
  PlaceFeedbackService._();

  static FirebaseFirestore get _db => FirebaseFirestore.instance;
  static CollectionReference<Map<String, dynamic>> get _col => _db.collection('place_feedback');

  /// Dona una foto (data URL JPEG) a un lugar del catálogo. Se sube una copia propia, aparte del
  /// viaje, para que siga existiendo aunque el viaje se borre. Devuelve true si con esto ganó
  /// el título Nemactia.
  static Future<bool> donatePhoto({required String poiId, required String poiName, required String dataUrl, String? tripId}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Inicia sesión para donar fotos.');
    final ref = _col.doc();
    final url = await PhotoStorage.uploadDataUrl('place_donations/${user.uid}/${ref.id}.jpg', dataUrl);
    final me = await GroupTripService.me();
    await ref.set({
      'type': kFeedbackPhoto,
      'poiId': poiId,
      'poiName': poiName,
      'photoUrl': url,
      if (tripId != null) 'tripId': tripId,
      'by': user.uid,
      'byName': me.name,
      'status': kFeedbackPending,
      'createdAt': FieldValue.serverTimestamp(),
    });
    return ContributionTitles.grant(user.uid, kTitleDonor);
  }

  /// Reporta lo que falta o está incorrecto en un lugar. Devuelve true si con esto ganó Tlamatini.
  static Future<bool> report({required String poiId, required String poiName, required List<PlaceIssue> issues, String note = ''}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Inicia sesión para reportar un lugar.');
    if (issues.isEmpty) throw StateError('Marca qué falta o qué está mal.');
    final me = await GroupTripService.me();
    final ref = await _col.add({
      'type': kFeedbackReport,
      'poiId': poiId,
      'poiName': poiName,
      'issues': [for (final i in issues.take(12)) i.toMap()],
      if (note.trim().isNotEmpty) 'note': note.trim().length > 500 ? note.trim().substring(0, 500) : note.trim(),
      'by': user.uid,
      'byName': me.name,
      'status': kFeedbackPending,
      'createdAt': FieldValue.serverTimestamp(),
    });
    // «Está repetido» no espera en «Reportes»: el motor lo lleva directo a «Posibles duplicados».
    // Si falla, el reporte queda pendiente y la bandeja del administrador lo reintenta.
    if (issues.any((i) => i.field == 'duplicate')) {
      try {
        await routeDuplicate(ref.id);
      } catch (_) {}
    }
    return ContributionTitles.grant(user.uid, kTitleReporter);
  }

  /// Lleva a «Posibles duplicados» un reporte pendiente con «Está repetido» (quien lo reportó o el
  /// administrador). Devuelve la respuesta del motor: `status` y `duplicado`.
  static Future<Map<String, dynamic>> routeDuplicate(String feedbackId) =>
      PoiSuggestionService.postAdmin('/v1/place-feedback/$feedbackId/duplicate', const {});

  // --- Administrador ---

  static Stream<List<PlaceFeedback>> watchForReview() => _col
      .orderBy('createdAt', descending: true)
      .limit(200)
      .snapshots()
      .map((q) => [for (final d in q.docs) PlaceFeedback.fromDoc(d)]);

  static Stream<int> watchPendingCount() =>
      _col.where('status', isEqualTo: kFeedbackPending).snapshots().map((q) => q.size);

  /// Aprueba una foto: pasa a ser la foto del lugar (con crédito a quien la donó). Lo aplica el
  /// motor en su catálogo y en el del front, y le avisa a quien la donó.
  static Future<void> approvePhoto(PlaceFeedback f) async {
    await PoiSuggestionService.postAdmin('/v1/admin/place-feedback/${f.id}/approve', const {});
    // Los mismos campos que escribe el motor (api/admin_places.approve_place_feedback): así la foto
    // nueva se ve al momento en este dispositivo, sin esperar a que el catálogo se renueve
    final url = f.photoUrl ?? '';
    if (url.isNotEmpty) {
      PlaceLocalChanges.record(f.poiId, {
        'photo_url': url,
        'photo_source': 'community',
        if (f.byName.trim().isNotEmpty) 'photo_credit': f.byName.trim(),
      });
    }
  }

  /// Manda un reporte pendiente a «Lugares por verificar» (motor: api/admin_places.send_report_to_review).
  /// Devuelve `status` (in_review), `poi_id`, `revision` y `sugerencias` (campo de la ficha → valor).
  static Future<Map<String, dynamic>> toReview(PlaceFeedback f) =>
      PoiSuggestionService.postAdmin('/v1/admin/place-feedback/${f.id}/to-review', const {});

  /// «No existe o no es un lugar»: elimina el lugar del catálogo (sale de la app, la búsqueda y las
  /// recomendaciones; el motor guarda un respaldo) y aprueba el reporte. [note]: por qué, para el registro.
  static Future<Map<String, dynamic>> removePlace(PlaceFeedback f, {String note = ''}) =>
      PoiSuggestionService.postAdmin('/v1/admin/place-feedback/${f.id}/remove-place', {'nota': note.trim()});

  /// Deshace [removePlace]: el lugar vuelve al catálogo como estaba.
  static Future<Map<String, dynamic>> restorePlace(PlaceFeedback f, {String note = ''}) =>
      PoiSuggestionService.postAdmin('/v1/admin/place-feedback/${f.id}/restore-place', {'nota': note.trim()});

  static Future<void> reject(PlaceFeedback f, {String note = ''}) async {
    await _col.doc(f.id).update({
      'status': kFeedbackRejected,
      if (note.trim().isNotEmpty) 'reviewNote': note.trim(),
      'reviewedAt': FieldValue.serverTimestamp(),
    });
    await _notify(f, approved: false, note: note);
  }

  /// Aviso a quien aportó (lo escribe el administrador firmando con su uid).
  static Future<void> _notify(PlaceFeedback f, {required bool approved, String note = ''}) async {
    final admin = FirebaseAuth.instance.currentUser;
    if (admin == null || f.by.isEmpty || f.by == admin.uid) return;
    try {
      await _db.collection('users').doc(f.by).collection('notifications').doc('place_feedback_${f.id}').set({
        'type': f.isPhoto ? 'place_photo_reviewed' : 'place_report_reviewed',
        'approved': approved,
        'poiId': f.poiId,
        'poiName': f.poiName,
        if (note.trim().isNotEmpty) 'reason': note.trim(),
        'senderId': admin.uid,
        'senderName': 'Ohtli',
        'read': false,
        'timestamp': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }
}
