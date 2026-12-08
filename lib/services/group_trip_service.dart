import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'friend_options.dart';
import 'itinerary_blackboard_service.dart';

/// Plan hecho a mano: el viaje ya existe y quienes aceptan se suman como coautores.
const String kGroupKindManual = 'manual';

/// Plan con IA: las rutas salen de los gustos de quienes aceptan y luego se vota.
const String kGroupKindAi = 'ai';

/// Plan en grupo cancelado: ya no se responde. Lo cancela el motor (nadie aceptó a tiempo o no se
/// pudieron generar las rutas) o quien lo organizó, antes de que exista el viaje.
const String kGroupStatusCancelled = 'cancelled';

/// `cancelReason` cuando lo canceló quien organizó (POST /v1/group-trips/{id}/cancel).
const String kGroupCancelByHost = 'host_cancelled';

/// Estados en los que quien organiza todavía puede cancelar el plan con IA (antes de crear el viaje).
const Set<String> kGroupCancellableStatuses = {'inviting', 'generating', 'voting'};

/// Por qué se canceló el plan, dicho a quien lo ve (organizador o invitado).
String groupCancelledText(String? reason, {required bool isHost, required String hostName}) => switch (reason) {
      kGroupCancelByHost => isHost ? 'Cancelaste este plan. Les avisamos a quienes invitaste.' : '$hostName canceló este plan.',
      'generation_failed' => 'No pudimos generar las rutas.',
      _ => 'Nadie aceptó a tiempo.',
    };

/// ¿Quien ve el plan puede cancelarlo? Solo quien lo organizó, en un plan con IA y antes del viaje.
bool canCancelGroup(GroupTrip g, String? uid) =>
    uid != null && uid == g.hostId && g.kind == kGroupKindAi && kGroupCancellableStatuses.contains(g.status);

/// Solicitud de viaje en grupo (`group_trips/{id}`).
///
/// La lista de invitados ([invitedIds], [members]) la controla quien organiza; las respuestas,
/// intenciones y votos los escribe cada invitado en su propia llave (las reglas no dejan que
/// nadie responda por otro). Así nadie usa los gustos de una persona que no aceptó.
class GroupTrip {
  final String id;
  final String kind;
  final String hostId;
  final String hostName;
  final String? hostPhoto;
  final String title;
  final String status;
  final String? tripId;
  final DateTime? travelDate;
  final List<String> invitedIds;
  final Map<String, ({String name, String? photo})> members;
  final Map<String, String> responses;
  final Map<String, String> intentions;
  final Map<String, int> votes;
  /// Por qué no va cada quien (al rechazar la invitación o al retirarse después de aceptar).
  final Map<String, String> declineReasons;
  final DateTime? respondBy;
  final DateTime? voteBy;

  /// Lo escribe el motor: las 3 rutas, quiénes cuentan en el promedio y votan, la ganadora…
  final List<Map<String, dynamic>> options;
  /// Lo que pidió el organizador al motor: origen, destino, presupuesto, transporte, intención…
  final Map<String, dynamic> params;
  final List<String> participantIds;
  final int? winner;
  final String? generationError;
  final String? cancelReason;

  const GroupTrip({
    required this.id,
    required this.kind,
    required this.hostId,
    required this.hostName,
    this.hostPhoto,
    required this.title,
    required this.status,
    this.tripId,
    this.travelDate,
    this.invitedIds = const [],
    this.members = const {},
    this.responses = const {},
    this.intentions = const {},
    this.votes = const {},
    this.declineReasons = const {},
    this.respondBy,
    this.voteBy,
    this.options = const [],
    this.params = const {},
    this.participantIds = const [],
    this.winner,
    this.generationError,
    this.cancelReason,
  });

  bool get isManual => kind == kGroupKindManual;

  /// Quiénes votan: el organizador y quienes aceptaron, como cuenta el motor al cerrar
  /// (también quien aceptó tarde, aunque sus gustos ya no entraran en las rutas).
  List<String> get voters => {hostId, ...acceptedIds}.toList();

  List<String> votersFor(int option) => [
        for (final u in voters)
          if (votes[u] == option) u,
      ];

  bool get everyoneVoted => voters.isNotEmpty && voters.every(votes.containsKey);

  bool get everyoneResponded => pendingIds.isEmpty;

  /// 'pending', 'accepted' o 'declined'.
  String responseOf(String uid) {
    final r = responses[uid];
    return (r == 'accepted' || r == 'declined') ? r! : 'pending';
  }

  List<String> get acceptedIds => [for (final u in invitedIds) if (responses[u] == 'accepted') u];
  List<String> get pendingIds => [for (final u in invitedIds) if (responseOf(u) == 'pending') u];

  String nameOf(String uid) => uid == hostId ? hostName : (members[uid]?.name ?? 'Viajero Ohtli');

  static DateTime? _date(Object? v) => v is Timestamp ? v.toDate() : null;

  static Map<String, String> _strings(Object? v) =>
      v is Map ? {for (final e in v.entries) e.key.toString(): e.value.toString()} : const {};

  factory GroupTrip.fromMap(String id, Map<String, dynamic> d) {
    final members = <String, ({String name, String? photo})>{};
    final rawMembers = d['members'];
    if (rawMembers is Map) {
      rawMembers.forEach((k, v) {
        if (v is Map) {
          final photo = v['photo']?.toString();
          members[k.toString()] = (name: (v['name'] ?? 'Viajero Ohtli').toString(), photo: (photo == null || photo.isEmpty) ? null : photo);
        }
      });
    }
    final votes = <String, int>{};
    final rawVotes = d['votes'];
    if (rawVotes is Map) {
      rawVotes.forEach((k, v) {
        if (v is num) votes[k.toString()] = v.toInt();
      });
    }
    final photo = d['hostPhoto']?.toString();
    return GroupTrip(
      id: id,
      kind: (d['kind'] ?? kGroupKindManual).toString(),
      hostId: (d['hostId'] ?? '').toString(),
      hostName: (d['hostName'] ?? 'Viajero Ohtli').toString(),
      hostPhoto: (photo == null || photo.isEmpty) ? null : photo,
      title: (d['title'] ?? 'Plan en grupo').toString(),
      status: (d['status'] ?? 'open').toString(),
      tripId: d['tripId']?.toString(),
      travelDate: _date(d['travelDate']),
      invitedIds: ((d['invitedIds'] as List?) ?? const []).map((e) => e.toString()).toList(),
      members: members,
      responses: _strings(d['responses']),
      intentions: _strings(d['intentions']),
      votes: votes,
      declineReasons: _strings(d['declineReasons']),
      respondBy: _date(d['respondBy']),
      voteBy: _date(d['voteBy']),
      options: [
        for (final o in (d['options'] as List?) ?? const [])
          if (o is Map) Map<String, dynamic>.from(o),
      ],
      params: d['params'] is Map ? Map<String, dynamic>.from(d['params'] as Map) : const {},
      participantIds: ((d['participantIds'] as List?) ?? const []).map((e) => e.toString()).toList(),
      winner: (d['winner'] as num?)?.toInt(),
      generationError: d['generationError']?.toString(),
      cancelReason: d['cancelReason']?.toString(),
    );
  }
}

class GroupTripService {
  static FirebaseFirestore get _db => FirebaseFirestore.instance;
  static CollectionReference<Map<String, dynamic>> get _col => _db.collection('group_trips');

  static String newId() => 'grp_${const Uuid().v4()}';

  static Stream<GroupTrip?> watch(String id) =>
      _col.doc(id).snapshots().map((s) => s.exists ? GroupTrip.fromMap(s.id, s.data()!) : null);

  /// Tus planes en grupo: los que organizas y a los que te invitaron.
  static Stream<List<GroupTrip>> watchMine(String uid) {
    late StreamController<List<GroupTrip>> controller;
    var hosted = <GroupTrip>[];
    var invited = <GroupTrip>[];
    StreamSubscription? a;
    StreamSubscription? b;
    void emit() {
      final byId = {for (final g in [...hosted, ...invited]) g.id: g};
      controller.add(byId.values.toList());
    }

    controller = StreamController<List<GroupTrip>>(
      onListen: () {
        a = _col.where('hostId', isEqualTo: uid).snapshots().listen((s) {
          hosted = [for (final d in s.docs) GroupTrip.fromMap(d.id, d.data())];
          emit();
        }, onError: (_) {});
        b = _col.where('invitedIds', arrayContains: uid).snapshots().listen((s) {
          invited = [for (final d in s.docs) GroupTrip.fromMap(d.id, d.data())];
          emit();
        }, onError: (_) {});
      },
      onCancel: () {
        a?.cancel();
        b?.cancel();
      },
    );
    return controller.stream;
  }

  static Future<GroupTrip?> get(String id) async {
    final s = await _col.doc(id).get();
    return s.exists ? GroupTrip.fromMap(s.id, s.data()!) : null;
  }

  /// Nombre y foto de quien usa la app.
  static Future<({String name, String? photo})> me() async {
    final user = FirebaseAuth.instance.currentUser!;
    String name = user.displayName ?? '';
    String? photo = user.photoURL;
    try {
      final d = (await _db.collection('users').doc(user.uid).get()).data();
      if ((d?['displayName'] as String?)?.trim().isNotEmpty == true) name = (d!['displayName'] as String).trim();
      if ((d?['photoURL'] as String?)?.isNotEmpty == true) photo = d!['photoURL'] as String;
    } catch (_) {}
    return (name: name.trim().isEmpty ? 'Viajero Ohtli' : name.trim(), photo: photo);
  }

  /// Solicitud de un plan hecho a mano: el viaje [tripId] ya existe (con `groupTripId: id`).
  /// Avisa a cada invitado; quien acepta se suma como coautor.
  static Future<void> createManual({
    required String id,
    required String tripId,
    required String title,
    DateTime? travelDate,
    required List<FriendOption> invitees,
  }) async {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final host = await me();
    await _col.doc(id).set({
      'kind': kGroupKindManual,
      'hostId': uid,
      'hostName': host.name,
      'hostPhoto': ?host.photo,
      'title': title,
      'tripId': tripId,
      if (travelDate != null) 'travelDate': Timestamp.fromDate(travelDate),
      'invitedIds': [for (final f in invitees) f.uid],
      'members': {
        for (final f in invitees) f.uid: {'name': f.name, if (f.photoUrl != null) 'photo': f.photoUrl},
      },
      'responses': <String, String>{},
      'intentions': <String, String>{},
      'votes': <String, int>{},
      'status': 'open',
      'createdAt': FieldValue.serverTimestamp(),
    });
    await _notifyInvitees(id, title, host, uid, invitees, tripId: tripId);
  }

  /// Solicitud de un plan con IA: el motor genera las rutas con los gustos de quienes acepten
  /// (al responder todos o al vencer [respondWindow]) y luego votan durante [voteWindow].
  static Future<String> createAi({
    required String title,
    required DateTime travelDate,
    required Map<String, dynamic> params,
    required List<FriendOption> invitees,
    required Duration respondWindow,
    required Duration voteWindow,
    DateTime? decideBy,
  }) async {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final host = await me();
    final id = newId();
    final respondBy = DateTime.now().add(respondWindow);
    await _col.doc(id).set({
      'kind': kGroupKindAi,
      'hostId': uid,
      'hostName': host.name,
      'hostPhoto': ?host.photo,
      'title': title,
      'travelDate': Timestamp.fromDate(travelDate),
      'invitedIds': [for (final f in invitees) f.uid],
      'members': {
        for (final f in invitees) f.uid: {'name': f.name, 'photo': ?f.photoUrl},
      },
      'responses': <String, String>{},
      'intentions': <String, String>{},
      'votes': <String, int>{},
      'params': params,
      'respondBy': Timestamp.fromDate(respondBy),
      'voteBy': Timestamp.fromDate(respondBy.add(voteWindow)),
      // Límite para decidir (inicio del plan): el motor no alarga la votación más allá.
      if (decideBy != null) 'decideBy': Timestamp.fromDate(decideBy),
      'status': 'inviting',
      'createdAt': FieldValue.serverTimestamp(),
    });
    await _notifyInvitees(id, title, host, uid, invitees);
    return id;
  }

  /// Pide al motor generar las rutas ya (el organizador, o cualquiera cuando todos respondieron).
  static Future<bool> generate(String id) => _postEngine('/v1/group-trips/$id/generate');

  /// Pide al motor cerrar la votación y crear el viaje (el organizador, o cuando todos votaron).
  static Future<bool> close(String id) => _postEngine('/v1/group-trips/$id/close');

  /// Quien organizó cancela el plan antes de que exista el viaje; el motor avisa a los invitados.
  static Future<bool> cancel(String id) => _postEngine('/v1/group-trips/$id/cancel');

  static Future<bool> _postEngine(String path) async {
    String? token;
    try {
      token = await FirebaseAuth.instance.currentUser?.getIdToken();
    } catch (_) {}
    for (final base in ItineraryBlackboardService.apiBases) {
      try {
        final res = await http
            .post(Uri.parse('$base$path'),
                headers: {'Content-Type': 'application/json', 'Authorization': ?(token == null ? null : 'Bearer $token')},
                body: jsonEncode(const {}))
            .timeout(const Duration(seconds: 15));
        if (res.statusCode >= 200 && res.statusCode < 300) return true;
        // Un 4xx (sin permiso, estado que no lo permite) no cambia en el otro servidor.
        if (res.statusCode >= 400 && res.statusCode < 500) return false;
      } catch (_) {}
    }
    return false;
  }

  /// Tu voto (índice de la ruta). Si con él ya votaron todos, se cierra la votación.
  static Future<void> vote(GroupTrip g, int option) async {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    await _col.doc(g.id).update({'votes.$uid': option});
    final fresh = await get(g.id);
    if (fresh != null && fresh.status == 'voting' && fresh.everyoneVoted) unawaited(close(g.id));
  }

  static Future<void> _notifyInvitees(String id, String title, ({String name, String? photo}) host, String hostId,
      List<FriendOption> invitees,
      {String? tripId}) async {
    final batch = _db.batch();
    for (final f in invitees) {
      batch.set(_db.collection('users').doc(f.uid).collection('notifications').doc('group_${id}_invite'), {
        'type': 'group_trip_invite',
        'senderId': hostId,
        'senderName': host.name,
        'senderPhoto': ?host.photo,
        'groupTripId': id,
        'tripId': ?tripId,
        'tripOwnerId': hostId,
        'tripTitle': title,
        'isPlan': true,
        'status': 'pending',
        'read': false,
        'timestamp': FieldValue.serverTimestamp(),
      });
    }
    try {
      await batch.commit();
    } catch (_) {
      // Un aviso que ya existía no se puede reescribir: los demás se mandan uno por uno.
      for (final f in invitees) {
        try {
          await _db.collection('users').doc(f.uid).collection('notifications').doc('group_${id}_invite').set({
            'type': 'group_trip_invite',
            'senderId': hostId,
            'senderName': host.name,
            'senderPhoto': ?host.photo,
            'groupTripId': id,
            'tripId': ?tripId,
            'tripOwnerId': hostId,
            'tripTitle': title,
            'isPlan': true,
            'status': 'pending',
            'read': false,
            'timestamp': FieldValue.serverTimestamp(),
          });
        } catch (_) {}
      }
    }
  }

  /// Te suma como coautor al viaje ya creado de un grupo en el que aceptaste (las reglas solo
  /// dejan agregarse a uno mismo, y solo con la respuesta 'accepted'). No pasa nada si ya estabas.
  static Future<void> joinTrip(String hostId, String tripId, {String? name}) async {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final who = name ?? (await me()).name;
    await _db.collection('users').doc(hostId).collection('trips').doc(tripId).update({
      'coAuthorIds': FieldValue.arrayUnion([uid]),
      'coAuthorNames': FieldValue.arrayUnion([who]),
    });
  }

  /// Responder la invitación o retirarse después de aceptar. Para no ir hace falta [reason]
  /// (se le muestra al grupo). Si el viaje ya existe (a mano desde el inicio; con IA, una vez
  /// cerrada la votación), aceptar te suma como coautor y retirarte te quita; en uno con IA,
  /// retirarte también quita tu voto e intención. Devuelve el id del viaje al que te sumaste.
  /// Un plan cancelado ya no se responde (las reglas tampoco lo dejan).
  static Future<String?> respond(GroupTrip g, {required bool accept, String intention = '', String reason = ''}) async {
    if (g.status == kGroupStatusCancelled) throw StateError('Este plan se canceló: ya no se puede responder.');
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final mine = await me();
    final answer = accept ? 'accepted' : 'declined';
    final wasAccepted = g.responseOf(uid) == 'accepted';
    final text = intention.trim();
    final why = reason.trim();
    if (!accept && why.isEmpty) throw ArgumentError('Falta la razón para no ir.');
    await _col.doc(g.id).update({
      'responses.$uid': answer,
      if (accept && text.isNotEmpty) 'intentions.$uid': text,
      if (accept) 'declineReasons.$uid': FieldValue.delete(),
      if (!accept) 'declineReasons.$uid': why.length > 200 ? why.substring(0, 200) : why,
      if (!accept && g.intentions.containsKey(uid)) 'intentions.$uid': FieldValue.delete(),
      if (!accept && g.votes.containsKey(uid)) 'votes.$uid': FieldValue.delete(),
    });
    // Aceptar tarde (con IA, después de la votación) también te suma al viaje ya creado.
    // [g] puede venir de antes de que se creara: se vuelve a leer para no perder el viaje.
    String? joinedTripId;
    if (accept) {
      final tripId = g.tripId ?? (g.isManual ? null : (await get(g.id))?.tripId);
      if (tripId != null) {
        await joinTrip(g.hostId, tripId, name: mine.name);
        joinedTripId = tripId;
      }
    }
    // Retirarse de un viaje ya creado: deja de ser coautor
    if (!accept && wasAccepted && g.tripId != null) {
      try {
        await _db.collection('users').doc(g.hostId).collection('trips').doc(g.tripId).update({
          'coAuthorIds': FieldValue.arrayRemove([uid]),
          'coAuthorNames': FieldValue.arrayRemove([mine.name]),
        });
      } catch (_) {}
    }
    // Si al irte ya votaron todos los que quedan, se cierra la votación.
    if (!accept && !g.isManual && g.status == 'voting') {
      try {
        final fresh = await get(g.id);
        if (fresh != null && fresh.status == 'voting' && fresh.everyoneVoted) unawaited(close(g.id));
      } catch (_) {}
    }
    // Plan con IA: si con esta respuesta ya respondieron todos, se generan las rutas.
    if (!g.isManual) {
      try {
        final fresh = await get(g.id);
        // Si todos rechazaron, el motor lo cancela al momento (en vez de esperar al plazo).
        if (fresh != null && fresh.status == 'inviting' && fresh.everyoneResponded) {
          unawaited(generate(g.id));
        }
      } catch (_) {}
    }
    // Tu aviso queda como respondido.
    try {
      await _db.collection('users').doc(uid).collection('notifications').doc('group_${g.id}_invite').update({'status': answer, 'read': true});
    } catch (_) {}
    // Y quien organiza se entera.
    try {
      final type = accept ? 'group_trip_accepted' : (wasAccepted ? 'group_trip_left' : 'group_trip_declined');
      await _db.collection('users').doc(g.hostId).collection('notifications').doc('group_${g.id}_${type.substring(11)}_$uid').set({
        'type': type,
        if (!accept) 'reason': why,
        'senderId': uid,
        'senderName': mine.name,
        'senderPhoto': ?mine.photo,
        'groupTripId': g.id,
        'tripId': ?(joinedTripId ?? g.tripId),
        'tripOwnerId': g.hostId,
        'tripTitle': g.title,
        'isPlan': true,
        'read': false,
        'timestamp': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
    return joinedTripId;
  }
}
