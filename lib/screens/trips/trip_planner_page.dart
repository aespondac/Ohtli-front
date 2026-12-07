// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use, avoid_print

import '../../services/labs_invite.dart';
import '../../services/feedback_service.dart';
import '../../widgets/discard_reason_sheet.dart';
import '../../services/user_private_data.dart';
import '../../services/saved_places.dart';
import 'dart:async';
import 'package:uuid/uuid.dart';
import 'package:web/web.dart' as web;
import 'dart:ui' show lerpDouble;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../models/poi_model.dart';
import '../../models/trip_model.dart';
import '../../services/itinerary_blackboard_service.dart';
import '../../services/option_trip.dart';
import '../../services/mood_idea_service.dart';
import '../../services/place_search.dart';
import '../../services/trip_intent_service.dart';
import '../../services/zone_search.dart';
import '../../config/admin.dart' show isSuperUser;
import '../../services/prompt_people.dart';
import '../../services/friend_options.dart';
import '../../services/group_trip_service.dart';
import '../../services/manual_plan.dart';
import '../../services/trip_service.dart';
import '../../services/outing_prefs.dart';
import '../../services/trip_transfers.dart';
import '../../services/route_paths.dart' show LatLng, optionPieces;
import '../../theme/cdmx_photos.dart';
import '../../theme/colors.dart';
import '../../widgets/ohtli_ui.dart';
import '../../widgets/feedback_dialog.dart';
import '../../widgets/ohtli_service_icon.dart';
import '../../widgets/osrm_map_widget.dart';
import '../../widgets/place_search_field.dart';
import '../../widgets/prompt_chips.dart';
import '../../widgets/prompt_typewriter.dart' show kPromptHeroTag, promptBoxDecoration, promptHeroShuttle;
import '../../widgets/ohtli_aurora.dart';
import '../../widgets/address_picker_widget.dart';
import '../../utils/friendly_errors.dart';
import '../../utils/itinerary_result.dart';
import '../../widgets/poi_detail_dialog.dart';
import '../../widgets/photo_credit.dart';
import '../../widgets/poi_source_line.dart';
import '../construction_page.dart'; // RouteBackgroundPainter
import '../places/places_page.dart';
import 'trip_viewer_page.dart';
import 'trip_editor_page.dart';
import 'group_trip_page.dart';
import '../../services/engine_poi_lookup.dart';
import '../../utils/mood_tags.dart';
import '../../widgets/reading_questions.dart';

/// Valor para «Como venga» en las opciones de administrador (quita la opción).
class _AdminReset {
  const _AdminReset();
}

/// Un conflicto de «Cuéntanos tu viaje»: qué pasa y dónde está en el texto (para corregirlo).
class _PromptConflict {
  final String kind;
  final String message;
  final int? start;
  final int? end;
  const _PromptConflict(this.kind, this.message, {this.start, this.end});
}

/// `dismissed_tags` para el motor: las etiquetas que se detectaron en el texto y la persona quitó, en el
/// orden del catálogo. No van las que eligió a mano y luego quitó (el texto no las menciona) ni las que
/// volvió a elegir. null si no hay ninguna.
List<String>? dismissedDetectedTags(
  Iterable<String> catalog, {
  required Set<String> detected,
  required Set<String> dismissed,
  required Set<String> picked,
}) {
  final out = [
    for (final t in catalog)
      if (detected.contains(t) && dismissed.contains(t) && !picked.contains(t)) t,
  ];
  return out.isEmpty ? null : out;
}

/// `lectura_revisada` para el Intérprete: solo va junto con `lectura_id`. true si la persona vio una
/// pantalla de revisión después de la última lectura; false si se generó directo, sin revisión.
bool? readingReviewedFor(String? readingId, bool reviewed) => readingId == null ? null : reviewed;

enum PlannerStep {
  bifurcation,
  // «Describe tu viaje»: la descripción libre prellena el formulario (plan con IA)
  describe,
  // «Completa tu plan»: un solo paso con lo que la descripción no mencionó
  complete,
  startingPoint,
  companions,
  preferences,
  blackboardProcessing,
  routeTriadCarousel,
}

class TripPlannerPage extends StatefulWidget {
  final Poi? initialOriginPoi;

  /// Empieza directo en el plan hecho a mano (forma de ruta y puntos), sin la bifurcación.
  final bool startManual;
  /// Empieza directo en el plan con IA (sin la pantalla para elegir cómo planear).
  final bool startAi;

  /// Votación de un plan con IA en grupo: las 3 rutas salen del grupo y el botón vota.
  final String? groupTripId;
  final List<Map<String, dynamic>>? initialGeneratedOptions;
  final String? initialActiveJobId;

  /// Trabajo del que vienen [initialGeneratedOptions] (al abrir un plan listo desde la lista):
  /// sirve para marcarlo como elegido y para la retroalimentación.
  final String? optionsJobId;
  final String? originName;

  const TripPlannerPage({
    super.key,
    this.initialOriginPoi,
    this.startManual = false,
    this.startAi = false,
    this.groupTripId,
    this.initialGeneratedOptions,
    this.initialActiveJobId,
    this.optionsJobId,
    this.originName,
  });

  static void open(
    BuildContext context, {
    Poi? initialOriginPoi,
    bool startManual = false,
    bool startAi = false,
    List<Map<String, dynamic>>? initialGeneratedOptions,
    String? initialActiveJobId,
    String? optionsJobId,
    String? originName,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => TripPlannerPage(
          initialOriginPoi: initialOriginPoi,
          startManual: startManual,
          startAi: startAi,
          initialGeneratedOptions: initialGeneratedOptions,
          initialActiveJobId: initialActiveJobId,
          optionsJobId: optionsJobId,
          originName: originName,
        ),
      ),
    );
  }

  /// Ruta del planificador abierto desde la caja de Explorar: se funde sobre Explorar (sin
  /// deslizarse) y la caja viaja a su lugar con un Hero.
  static Route<void> promptRoute() => PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 720),
        reverseTransitionDuration: const Duration(milliseconds: 520),
        pageBuilder: (_, _, _) => const TripPlannerPage(startAi: true),
        transitionsBuilder: (_, anim, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: const Interval(0.1, 0.9, curve: Curves.easeInOutCubic)),
          child: child,
        ),
      );

  @override
  State<TripPlannerPage> createState() => _TripPlannerPageState();
}

class _TripPlannerPageState extends State<TripPlannerPage> with SingleTickerProviderStateMixin {
  final ItineraryBlackboardService _blackboardService = ItineraryBlackboardService();
  final TextEditingController _originSearchController = TextEditingController();
  final TextEditingController _destinationSearchController = TextEditingController();
  // 'origin' o 'destination' cuando la persona reabre un punto ya elegido para corregirlo.
  String? _editingEndpoint;
  // «Cuéntanos tu viaje»: los datos detectados se vuelven etiquetas dentro del texto
  final PromptChipController _customMoodController = PromptChipController();
  final TextEditingController _budgetController = TextEditingController(text: '450');
  int _ideaIndex = 0;

  PlannerStep _currentStep = PlannerStep.describe;

  // Plan hecho a mano: pasa por la forma de ruta, con quién y la fecha, y abre el editor.
  bool _manualMode = false;

  // ¿Con quién vas? 'solo', 'amigos' o 'sorpresa' (solo para un mejor amigo mutuo).
  String _companions = 'solo';
  // Van niños: chip del paso «¿Con quién vas?» (se combina con solo, amigos o sorpresa).
  bool _withKids = false;
  // Accesibilidad (silla de ruedas): sale activada si se pidió en el onboarding; la persona puede
  // apagarla para un viaje. null = no se tocó ni hay dato en el perfil (el motor lee el texto).
  bool? _accessibility;
  bool _accessibilityTouched = false;
  // Lo puso una etiqueta del prompt (para quitarlo si se quita la etiqueta)
  bool _kidsByChip = false;
  bool _accessibilityByChip = false;
  // Capas urbanas elegidas con el menú «Entorno» (claves de core/urban_layers.py)
  final Set<String> _layers = {};
  List<FriendOption>? _friendOptions;
  bool _friendsLoading = false;
  final Set<String> _invitedIds = {};
  String? _surpriseTargetId;

  // Plan con IA en grupo: plazos para responder y votar (horas) y, en la votación, el grupo.
  int _respondHours = 6;
  int _voteHours = 6;
  GroupTrip? _group;
  StreamSubscription<GroupTrip?>? _groupSub;
  bool _leftForGroupTrip = false;

  // Form State
  String _selectedOriginName = '';
  Map<String, double>? _selectedOriginCoords;
  List<Map<String, dynamic>> _userSavedAddresses = [];
  // Lugares guardados en "Mis lugares" (máximo 3) como puntos de partida
  List<Poi> _savedPlaces = [];

  double _budgetMxn = 450.0;
  // Cómo usar el presupuesto: 'presupuesto' (entre 80 % y 100 %) o 'ahorro' (lo menos posible).
  String _budgetStrategy = 'presupuesto';
  // Qué limita el plan: el presupuesto por persona o cuántos lugares visitar.
  String _limitBy = 'budget';
  int _maxPlaces = 4;
  // Estilo del día: el texto libre manda; las etiquetas se detectan en él o se eligen.
  final Set<String> _pickedTags = {};
  final Set<String> _dismissedTags = {};
  String _selectedTopology = 'anillo'; // anillo (ida y vuelta) o radio (abierta)
  // Ruta abierta: qué extremos fija la persona (inicio, fin o ambos).
  String _openEnds = 'inicio';
  String _destinationName = '';
  Map<String, double>? _destinationCoords;
  // Medio de traslado para el motor (kPlannerModes). Arranca con la preferencia del perfil.
  String _selectedTransportMode = 'walking';
  bool _transportModeTouched = false;

  // «Describe tu viaje»: lo que se leyó de la descripción, los lugares obligatorios (y los que la
  // persona quitó) y el horario de la jornada (null = lo decide el plan).
  TripIntent? _intent;
  // Si después de la última lectura se dibujó una pantalla de revisión: «Completa tu plan» o el
  // formulario (inicio, compañía, preferencias), que muestran lo que se leyó. Sin ella, la lectura
  // salió directo a generar (_askFields vacío) y el Intérprete no la cuenta como revisada.
  bool _readingReviewed = false;
  static const Set<PlannerStep> _reviewSteps = {
    PlannerStep.complete,
    PlannerStep.startingPoint,
    PlannerStep.companions,
    PlannerStep.preferences,
  };
  bool _intentLoading = false;
  Set<String> _prefilled = {};
  // Valores del plan justo después de leer la descripción: lo que cambie después lo definió la
  // persona a mano. Lo que ni dijo ni tocó queda a criterio de los agentes (defined_fields).
  Map<String, String>? _intentSnapshot;

  /// Firma de cada dato que los agentes pueden elegir si la persona no lo define.
  Map<String, String> _planSignature() => {
        'shape': '$_selectedTopology|$_openEnds',
        'transport_mode': _selectedTransportMode,
        'limit': '$_limitBy|$_budgetMxn|$_maxPlaces',
        'budget_strategy': _budgetStrategy,
        'travel_date': _selectedTravelDate.toIso8601String().substring(0, 10),
        'schedule': _scheduleSet ? '${_fmtTime(_startTime!)}-${_fmtTime(_endTime!)}' : '',
      };

  /// Lo que la persona definió: lo que dijo en su descripción y lo que cambió a mano después.
  /// Sin descripción (plan con el formulario de siempre) no se manda: todo cuenta como definido.
  List<String>? _definedFields() {
    final snap = _intentSnapshot;
    if (_intent == null || snap == null) return null;
    final now = _planSignature();
    return {
      for (final k in now.keys)
        if (_prefilled.contains(k) || now[k] != snap[k]) k,
    }.toList();
  }
  final List<RequiredPlace> _requiredPlaces = [];
  final Set<String> _dismissedPlaceIds = {};
  List<String> _placesNotFound = [];
  // Lugares nombrados de forma dudosa («arte popular», un error grande): se pregunta «¿Te refieres
  // a X?» en el mismo paso final. Sí lo vuelve obligatorio (sigue así si se lee otra vez el texto);
  // no lo descarta. La respuesta vive en _confirmedPlaceIds y _dismissedPlaceIds.
  List<PlaceToConfirm> _placesToConfirm = [];
  final Set<String> _confirmedPlaceIds = {};
  // Preguntas de la lectura completa («¿Terminas en La Raza o regresas a Indios Verdes?»), también en
  // «Completa tu plan» y también se contestan antes de calcular. La respuesta (índice de la opción) por
  // id; _questionUndo guarda la etiqueta que quitó una respuesta y si estaba elegida, para devolverla
  // si la persona cambia de respuesta.
  List<IntentQuestion> _questions = [];
  final Map<String, int> _questionAnswers = {};
  final Map<String, (String, bool)> _questionUndo = {};
  TimeOfDay? _startTime;
  TimeOfDay? _endTime;
  // Campos que pide «Completa tu plan»: se fijan al leer la descripción para que no
  // desaparezcan mientras la persona los llena.
  Set<String> _askFields = {};
  // Detección mientras se escribe (sin Gemini) y conflictos por resolver antes de avanzar
  Timer? _detectTimer;
  int _detectSeq = 0;
  // Ideas para empezar: se alternan solas cada pocos segundos (se pausan con el puntero encima)
  Timer? _ideaTimer;
  int _ideaPage = 0;
  bool _ideasHovered = false;
  List<_PromptConflict> _liveConflicts = [];
  // Personas de la descripción: destinataria de la sorpresa y acompañantes
  PeopleDetection _people = const PeopleDetection();
  // Acompañantes de una sorpresa: se invitan como en el plan a mano (coautores, sin votación)
  final Set<String> _surpriseCompanionIds = {};
  // Detectando etiquetas (aviva la aurora) e inicio/final que no se encontraron en el mapa
  bool _detecting = false;
  // Etiquetas de intereses que leyó el motor (`interests`) y el texto que leyó. null: todavía no hay
  // lectura o la llamada falló; entonces se buscan las palabras de utils/mood_tags.dart.
  List<IntentInterest>? _readingInterests;
  String? _readingInterestsText;
  // «Con indicaciones»: paso a paso del motor de Ohtli y, si hay cupo, de Google Maps (servicio
  // externo); el aviso se muestra una vez
  bool _wantsDirections = false;
  // Foco de cada menú de etiquetas (Ruta, Cuándo, Plan, Con quién): con él se usa con teclado
  final Map<String, FocusNode> _menuFocus = {};
  // Grupo «Admin» (solo superusuario): opciones del Agente Evaluador elegidas, por clave del motor
  final Map<String, dynamic> _adminOptions = {};
  // Primera opción de cada menú: al abrirlo el foco entra ahí (flechas, Enter y Esc dentro del menú)
  final Map<String, FocusNode> _menuFirstItem = {};
  // Botones del Evaluador: zona a la que quiere ir, categorías a evitar y ritmo de visita
  String? _zoneName;
  // Colonia, alcaldía o CP: centro y radio (las zonas conocidas no los llevan; el motor ya las tiene)
  Map<String, double>? _zoneCenter;
  double? _zoneRadiusKm;
  final Set<String> _avoidCategories = {};
  double? _stayFactor;
  bool _directionsNoticeShown = false;
  List<(String, String)> _endpointIssues = [];
  bool _showAllDetail = false;

  /// La persona ya movió el presupuesto: el de su perfil ya no lo reemplaza al cargar.
  bool _budgetTouched = false;
  DateTime _selectedTravelDate = DateTime.now().add(const Duration(days: 1));
  // La fecha siempre la define la persona: con descripción, hasta que la diga o la elija no hay
  // fecha (el «mañana» por defecto no cuenta) y no se puede calcular.
  bool _dateChosen = false;
  bool get _needsDate => _intent != null && !_dateChosen;

  void _chooseDate(DateTime d) => setState(() {
        _selectedTravelDate = d;
        _dateChosen = true;
      });

  String _formatDate(DateTime d) {
    const months = [
      'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
      'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre'
    ];
    const weekdays = [
      'Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'
    ];
    final dayName = weekdays[d.weekday - 1];
    final monthName = months[d.month - 1];
    return '$dayName, ${d.day} de $monthName de ${d.year}';
  }

  DateTime _getNextWeekend() {
    final now = DateTime.now();
    int daysUntilSaturday = (DateTime.saturday - now.weekday + 7) % 7;
    if (daysUntilSaturday == 0) daysUntilSaturday = 7;
    return now.add(Duration(days: daysUntilSaturday));
  }

  Future<void> _pickTravelDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedTravelDate.isBefore(now) ? now : _selectedTravelDate,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: OhtliColors.stormyTeal,
              onPrimary: Colors.white,
              onSurface: OhtliColors.onyx,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) _chooseDate(picked);
  }

  Widget _buildQuickDateChip(String label, DateTime targetDate) {
    final isSelected = !_needsDate &&
        _selectedTravelDate.year == targetDate.year &&
        _selectedTravelDate.month == targetDate.month &&
        _selectedTravelDate.day == targetDate.day;
    return OhtliChoiceChip(
      label: label,
      selected: isSelected,
      onTap: () => _chooseDate(targetDate),
    );
  }

  // Blackboard / SMA State
  String? _activeJobId;
  StreamSubscription<DocumentSnapshot>? _jobSubscription;
  // Estado de fallo del trabajo de IA (error del motor, sin opciones, sin conexión o sin avance)
  String? _jobError;
  Timer? _jobWatchdog;
  DateTime _lastJobUpdateAt = DateTime.now();
  static const Duration _jobStallTimeout = Duration(minutes: 4);
  int _blackboardProgress = 15;
  String _currentAgentName = 'Evaluador';
  List<Map<String, dynamic>> _generatedOptions = [];
  // Solicitud con que se generaron las opciones (origen, destino, forma de la ruta): de ahí
  // salen el inicio y el fin que se marcan en el mapa de cada opción.
  Map<String, dynamic>? _routeRequest;
  // Por qué el motor entrega menos de tres alternativas (filtro final del Orquestador); null si
  // no quitó ninguna. Se muestra bajo el encabezado del carrusel.
  String? _optionsNote;
  bool _isSavingTrip = false;

  // Carrusel cinematográfico de multirutas
  PageController? _triadPageController;
  double _currentViewportFraction = 0.88;
  int _activeCarouselIndex = 1;
  bool _isDetailExpanded = false;
  final Map<int, ScrollController> _cardScrollControllers = {};

  // Transición tipo Apple TV: la tarjeta enfocada se transforma (morph) en la vista de detalle
  late final AnimationController _expandController = AnimationController(vsync: this, duration: const Duration(milliseconds: 560), reverseDuration: const Duration(milliseconds: 440));
  late final CurvedAnimation _expandCurve = CurvedAnimation(parent: _expandController, curve: Curves.easeOutQuart, reverseCurve: Curves.easeInOutCubic);
  // Bloqueo breve tras cada transición: evita que la inercia del trackpad/rueda
  // vuelva a disparar el gesto contrario (causa del parpadeo expandir↔contraer)
  DateTime _expandLockUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _detailAtTopSince;
  double _wheelAccum = 0;
  double _pullDownAccum = 0;
  Timer? _wheelResetTimer;
  final ValueNotifier<Offset> _hoverTilt = ValueNotifier(Offset.zero);
  final FocusNode _carouselFocusNode = FocusNode(debugLabel: 'routeCarousel');

  ScrollController _getCardScrollController(int index) {
    return _cardScrollControllers.putIfAbsent(index, () => ScrollController(keepScrollOffset: false));
  }

  bool get _expandLocked => DateTime.now().isBefore(_expandLockUntil);

  // Señal implícita: desde cuándo está abierto el detalle de una alternativa.
  DateTime? _detailOpenedAt;
  int _detailOpenedIndex = 0;

  void _reportDetailClosed() {
    final t = _detailOpenedAt;
    if (t == null) return;
    _detailOpenedAt = null;
    FeedbackService.optionOpened(_activeJobId, _detailOpenedIndex, DateTime.now().difference(t).inMilliseconds / 1000.0);
  }

  void _setDetailExpanded(bool value) {
    if (value == _isDetailExpanded || _expandLocked) return;
    if (value) {
      _detailOpenedAt = DateTime.now();
      _detailOpenedIndex = _activeCarouselIndex;
    } else {
      _reportDetailClosed();
    }
    _expandLockUntil = DateTime.now().add(const Duration(milliseconds: 700));
    _wheelAccum = 0;
    _pullDownAccum = 0;
    _detailAtTopSince = DateTime.now();
    _hoverTilt.value = Offset.zero;
    setState(() => _isDetailExpanded = value);
    if (value) {
      _expandController.forward();
    } else {
      _expandController.reverse();
    }
  }

  void _accumulateWheel(double dy) {
    _wheelAccum += dy;
    _wheelResetTimer?.cancel();
    _wheelResetTimer = Timer(const Duration(milliseconds: 220), () => _wheelAccum = 0);
  }

  // Rueda/trackpad sobre la tarjeta compacta: scroll hacia abajo abre el detalle a pantalla completa
  void _handleCompactWheel(PointerSignalEvent event, bool isFocused) {
    if (!isFocused || _isDetailExpanded || event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    final dx = event.scrollDelta.dx;
    if (dx.abs() > dy.abs() || dy <= 0) {
      _wheelAccum = 0;
      return;
    }
    _accumulateWheel(dy);
    if (_wheelAccum > 60) _setDetailExpanded(true);
  }

  // Rueda/trackpad en el detalle: solo un "tirón" intencional hacia arriba estando ya en el tope cierra
  void _handleDetailWheel(PointerSignalEvent event) {
    if (!_isDetailExpanded || event is! PointerScrollEvent) return;
    final c = _cardScrollControllers[_activeCarouselIndex];
    final atTop = c == null || !c.hasClients || c.offset <= 0.5;
    final dy = event.scrollDelta.dy;
    final settledAtTop = atTop && _detailAtTopSince != null && DateTime.now().difference(_detailAtTopSince!) > const Duration(milliseconds: 320);
    if (!settledAtTop || dy >= 0) {
      _wheelAccum = 0;
      return;
    }
    _accumulateWheel(dy);
    if (_wheelAccum < -180) _setDetailExpanded(false);
  }

  // Gesto táctil: arrastrar hacia abajo desde el tope (no la inercia) cierra el detalle
  bool _handleDetailScrollNotification(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final px = n.metrics.pixels;
    if (px > 0.5) {
      _detailAtTopSince = null;
      _pullDownAccum = 0;
    } else {
      _detailAtTopSince ??= DateTime.now();
    }
    if (n is OverscrollNotification && n.dragDetails != null && n.overscroll < 0) {
      _pullDownAccum += -n.overscroll;
    } else if (n is ScrollUpdateNotification && n.dragDetails != null && px < 0) {
      _pullDownAccum = -px;
    } else if (n is ScrollEndNotification) {
      _pullDownAccum = 0;
    }
    if (_pullDownAccum > 90) _setDetailExpanded(false);
    return false;
  }

  KeyEventResult _handleCarouselKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_isDetailExpanded) {
      if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.backspace) {
        _setDetailExpanded(false);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final controller = _triadPageController;
    if (key == LogicalKeyboardKey.arrowRight && controller != null) {
      controller.nextPage(duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft && controller != null) {
      controller.previousPage(duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.space) {
      _setDetailExpanded(true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  PageController _getTriadPageController(double targetFraction) {
    if (_triadPageController == null || (_currentViewportFraction - targetFraction).abs() > 0.01) {
      final initialPage = (_triadPageController?.hasClients == true)
          ? (_triadPageController!.page?.round() ?? _activeCarouselIndex)
          : (_generatedOptions.length > 2 ? 1 : _activeCarouselIndex);
      _triadPageController?.dispose();
      _triadPageController = PageController(
        viewportFraction: targetFraction,
        initialPage: initialPage,
      );
      _currentViewportFraction = targetFraction;
    }
    return _triadPageController!;
  }

  // Seis puntos de partida populares de la CDMX. Si la cuenta tiene direcciones o
  // lugares guardados, éstos ocupan los primeros lugares y se recorta esta lista.
  static const List<Map<String, dynamic>> _popularStartPoints = [
    {
      'name': 'Palacio de Bellas Artes',
      'area': 'Centro Histórico',
      'match': 'bellas artes',
      'coords': {'lat': 19.4352, 'lng': -99.1412},
      'icon': Icons.theater_comedy_rounded,
    },
    {
      'name': 'Museo Soumaya',
      'area': 'Plaza Carso, Polanco',
      'match': 'soumaya',
      'coords': {'lat': 19.4406, 'lng': -99.2047},
      'icon': Icons.museum_rounded,
    },
    {
      'name': 'Zócalo',
      'area': 'Plaza de la Constitución, Centro',
      'match': 'zócalo',
      'coords': {'lat': 19.4326, 'lng': -99.1332},
      'icon': Icons.account_balance_rounded,
    },
    {
      'name': 'Museo Nacional de Antropología',
      'area': 'Bosque de Chapultepec',
      'match': 'antropología',
      'coords': {'lat': 19.4260, 'lng': -99.1863},
      'icon': Icons.account_balance_outlined,
    },
    {
      'name': 'Ángel de la Independencia',
      'area': 'Paseo de la Reforma, Juárez',
      'match': 'ángel de la independencia',
      'coords': {'lat': 19.4270, 'lng': -99.1677},
      'icon': Icons.flag_rounded,
    },
    {
      'name': 'Museo Frida Kahlo',
      'area': 'Casa Azul, Coyoacán',
      'match': 'frida kahlo',
      'coords': {'lat': 19.3551, 'lng': -99.1625},
      'icon': Icons.palette_rounded,
    },
  ];

  /// Etiquetas del estilo del día y las palabras que las delatan en el texto (utils/mood_tags.dart).
  static const Map<String, List<String>> _moodTagKeywords = kMoodTagKeywords;

  static String _fold(String s) {
    const from = 'áéíóúüñÁÉÍÓÚÜÑ';
    const to = 'aeiouunaeiouun';
    final b = StringBuffer();
    for (final ch in s.toLowerCase().split('')) {
      final i = from.indexOf(ch);
      b.write(i >= 0 ? to[i] : ch);
    }
    return b.toString();
  }

  /// Etiquetas que leyó el motor en lo que escribió la persona (`interests`, con su tramo). Si no hay
  /// lectura de este texto ni viene una en camino, o la llamada falló, se buscan sus palabras: por
  /// palabra completa y sin contar los tramos que la lectura marcó como lugar (inicio, final, zona,
  /// lugares nombrados o por confirmar): «Metro Indios Verdes» no enciende «Naturaleza».
  Set<String> get _detectedTags {
    final plain = _customMoodController.plainText;
    final read = _readingInterests;
    // La lectura vale para su texto y se queda mientras llega la siguiente
    if (read != null && (plain == _readingInterestsText || _detectPending)) {
      return moodTagsFor(plain, engineLabels: [for (final i in read) i.label]);
    }
    final ranges = _customMoodController.chipRanges;
    final chips = _customMoodController.chips;
    final skip = <(int, int)>[
      for (var i = 0; i < ranges.length && i < chips.length; i++)
        if (kPlaceChipKinds.contains(chips[i].kind)) ranges[i],
      // Por confirmar: solo si el tramo sigue diciendo lo mismo (el texto pudo cambiar después)
      for (final p in _placesToConfirm)
        if (p.start != null && p.end != null && p.end! <= plain.length && p.start! < p.end! &&
            foldEs(plain.substring(p.start!, p.end!)).trim() == foldEs(p.mention).trim())
          (p.start!, p.end!),
    ];
    return moodTagsFor(plain, skip: skip);
  }

  /// Hay una lectura del texto en camino (la rápida al escribir o la completa al continuar).
  bool get _detectPending => (_detectTimer?.isActive ?? false) || _detecting || _intentLoading;

  /// Etiquetas activas, en el orden del catálogo: las detectadas (salvo las que se quitaron) y las elegidas.
  List<String> get _activeTags {
    final detected = _detectedTags.difference(_dismissedTags);
    return [for (final t in _moodTagKeywords.keys) if (detected.contains(t) || _pickedTags.contains(t)) t];
  }

  /// Lo que se manda al motor como intención: el texto y, aparte, las etiquetas.
  String get _moodForEngine {
    final text = _customMoodController.plainText.trim();
    final tags = _activeTags;
    if (text.isEmpty && tags.isEmpty) return 'Conocer lo mejor de la Ciudad de México';
    if (tags.isEmpty) return text;
    if (text.isEmpty) return 'Intereses: ${tags.join(', ')}';
    return '$text\nIntereses: ${tags.join(', ')}';
  }

  @override
  void initState() {
    super.initState();
    _ideaTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted || _ideasHovered || _currentStep != PlannerStep.describe) return;
      if (_customMoodController.plainText.trim().isNotEmpty) return;
      setState(() => _ideaPage++);
    });
    _loadUserSavedAddresses();
    SavedPlaces.ensureStarted();
    SavedPlaces.ids.addListener(_loadSavedPlaces);
    _loadSavedPlaces();
    _customMoodController.onChipTap = _onChipTap;
    // Amigos para reconocer sus nombres en «Cuéntanos tu viaje»
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadFriendOptions();
    });

    if (widget.initialOriginPoi != null) {
      _selectedOriginName = widget.initialOriginPoi!.name;
      _selectedOriginCoords = {
        'lat': widget.initialOriginPoi!.location.lat,
        'lng': widget.initialOriginPoi!.location.lng,
      };
      _originSearchController.text = _selectedOriginName;
    }

    if (widget.startManual) {
      _manualMode = true;
      _currentStep = PlannerStep.startingPoint;
    } else if (widget.startAi) {
      _currentStep = PlannerStep.describe;
    }
    if (widget.groupTripId != null) {
      _currentStep = PlannerStep.routeTriadCarousel;
      _groupSub = GroupTripService.watch(widget.groupTripId!).listen(_onGroupUpdate, onError: (_) {});
    }

    if (widget.initialActiveJobId != null && widget.initialActiveJobId!.isNotEmpty) {
      _activeJobId = widget.initialActiveJobId;
      _selectedOriginName = widget.originName ?? 'CDMX';
      _currentStep = PlannerStep.blackboardProcessing;
      _listenToBlackboardJob(widget.initialActiveJobId!);
    } else if (widget.initialGeneratedOptions != null && widget.initialGeneratedOptions!.isNotEmpty) {
      _generatedOptions = widget.initialGeneratedOptions!;
      _activeJobId = widget.optionsJobId;
      _loadRouteRequest(widget.optionsJobId);
      _selectedOriginName = widget.originName ?? 'CDMX';
      _currentStep = PlannerStep.routeTriadCarousel;
      _activeCarouselIndex = _generatedOptions.length > 2 ? 1 : 0;
      _reportOptionShown();
    }
  }

  Future<void> _loadRouteRequest(String? jobId) async {
    if (jobId == null || jobId.isEmpty) return;
    try {
      final d = (await FirebaseFirestore.instance.collection('itinerary_jobs').doc(jobId).get()).data();
      final req = d?['request'];
      final note = optionsNoteOf(d?['result']);
      if (!mounted) return;
      setState(() {
        if (req is Map) _routeRequest = Map<String, dynamic>.from(req);
        _optionsNote = note;
      });
    } catch (_) {}
  }

  static LatLng? _latLngOf(Map<String, dynamic>? p) {
    final lat = p?['lat'], lng = p?['lng'];
    return lat is num && lng is num ? (lat: lat.toDouble(), lng: lng.toDouble()) : null;
  }

  /// Inicio y fin de una opción para el mapa: el punto de partida pedido y, según la forma de la
  /// ruta, el mismo punto (ida y vuelta), el destino fijado o, en una ruta abierta, la última parada.
  ({Map<String, dynamic>? start, Map<String, dynamic>? end}) _optionEndpoints(Map<String, dynamic> option) {
    final req = _routeRequest ?? const <String, dynamic>{};
    Map<String, dynamic>? point(Object? raw, String name) {
      if (raw is! Map) return null;
      final lat = raw['lat'] ?? raw['latitude'];
      final lng = raw['lng'] ?? raw['longitude'];
      if (lat is! num || lng is! num) return null;
      return {'name': name, 'lat': lat.toDouble(), 'lng': lng.toDouble()};
    }

    final originName = (req['origin_name'] ?? _selectedOriginName).toString();
    final route = (option['route'] as List?) ?? const [];
    final topology = (req['topology'] ?? '').toString();
    // «fin» y «libre» empiezan en la primera parada: el origen de la solicitud no es un punto de paso
    final openStart = topology == 'fin' || topology == 'libre';
    Map<String, dynamic>? firstStop;
    if (openStart && route.isNotEmpty && route.first is Map) {
      final m = route.first as Map;
      firstStop = point(m['location'] ?? m, (m['name'] ?? 'Primera parada').toString());
    }
    final start = openStart ? firstStop : point(req['origin'], originName.isEmpty ? 'Punto de partida' : originName);
    Map<String, dynamic>? lastStop;
    if (route.isNotEmpty && route.last is Map) {
      final m = route.last as Map;
      lastStop = point(m['location'] ?? m, 'Última parada · ${(m['name'] ?? '').toString()}');
    }
    final finalLeg = option['final_leg'];
    final toOrigin = finalLeg is Map && finalLeg['to'] == 'origin';
    Map<String, dynamic>? end;
    if (toOrigin || topology == 'anillo') {
      end = start;
    } else {
      final dest = point(req['destination'], (req['destination_name'] ?? 'Punto final').toString());
      final sameAsStart = dest != null && start != null && dest['lat'] == start['lat'] && dest['lng'] == start['lng'];
      end = (dest != null && !sameAsStart) ? dest : lastStop;
    }
    return (start: start, end: end);
  }

  /// «Ninguna me convence»: pregunta el motivo (opcional), lo registra y lleva a ajustar preferencias.
  /// Si la persona omite la pregunta, el descarte se registra sin motivo (no se vuelve a preguntar
  /// al regenerar).
  Future<void> _noneConvinces() async {
    final reason = await askDiscardReason(context, moment: DiscardMoment.noneConvinces);
    if (!mounted) return;
    FeedbackService.itineraryDiscarded(_activeJobId, reason: reason);
    _setDetailExpanded(false);
    setState(() => _currentStep = PlannerStep.preferences);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(reason == null ? 'Ajusta lo que quieras y vuelve a calcular.' : 'Gracias. Ajusta lo que quieras y vuelve a calcular.',
              style: GoogleFonts.inter())),
    );
  }

  /// Salir del planificador. Si vio opciones y no eligió ni descartó ninguna, pregunta por qué (un
  /// toque, opcional). Con motivo se registra el descarte; si lo omite no se manda nada: las rutas
  /// siguen en Mis viajes > Planes y puede volver a elegir.
  bool _askedOnLeave = false;
  Future<void> _leavePlanner() async {
    if (_shouldAskOnLeave) {
      _askedOnLeave = true;
      final reason = await askDiscardReason(context, moment: DiscardMoment.leaving);
      if (!mounted) return;
      if (reason == discardDecideLater) {
        // No es un descarte: las rutas se quedan en Mis viajes > Planes para elegir después.
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        messenger.showSnackBar(SnackBar(
          content: Text('Tus rutas te esperan en Mis viajes > Planes.', style: GoogleFonts.inter()),
          backgroundColor: OhtliColors.stormyTeal,
        ));
        return;
      }
      if (reason != null) FeedbackService.itineraryDiscarded(_activeJobId, reason: reason);
    }
    if (mounted) Navigator.of(context).pop();
  }

  bool get _shouldAskOnLeave =>
      !_askedOnLeave &&
      widget.groupTripId == null &&
      _currentStep == PlannerStep.routeTriadCarousel &&
      _generatedOptions.isNotEmpty &&
      !_isSavingTrip &&
      FeedbackService.leavingWithoutChoosing(_activeJobId);

  /// Retroalimentación: qué opción generada vio la persona.
  void _reportOptionShown() {
    if (_activeCarouselIndex < 0 || _activeCarouselIndex >= _generatedOptions.length) return;
    FeedbackService.itineraryShown(_activeJobId, _activeCarouselIndex, _generatedOptions[_activeCarouselIndex]);
  }

  void _onGroupUpdate(GroupTrip? g) {
    if (!mounted || g == null) return;
    setState(() {
      _group = g;
      if (g.params.isNotEmpty) _routeRequest = g.params;
      if (_generatedOptions.isEmpty && g.options.isNotEmpty) {
        _generatedOptions = g.options;
        _activeCarouselIndex = g.options.length > 2 ? 1 : 0;
      }
    });
    // Se cerró la votación: al viaje que salió.
    if (g.status == 'created' && g.tripId != null && !_leftForGroupTrip) {
      _leftForGroupTrip = true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(g.winner != null ? 'Ganó la opción ${g.winner! + 1}. ¡Ya pueden editar el plan!' : '¡El plan quedó listo!',
            style: GoogleFonts.inter()),
        backgroundColor: OhtliColors.stormyTeal,
      ));
      _openInEditor(g.hostId, g.tripId!);
    }
  }

  /// Al aceptar un plan se pasa directo a editarlo. Se relee el viaje para que el editor tenga
  /// todo lo guardado (recomendación, grupo); si no se puede, se abre en el visor.
  Future<void> _openInEditor(String ownerId, String tripId, {Trip? fallback}) async {
    final nav = Navigator.of(context);
    Trip? trip;
    try {
      trip = await TripService().getTrip(ownerId, tripId);
    } catch (_) {}
    trip ??= fallback;
    if (!mounted) return;
    final t = trip;
    nav.pushReplacement(MaterialPageRoute(
      builder: (_) => t != null ? TripEditorPage(trip: t) : TripViewerPage(tripId: tripId, authorId: ownerId),
    ));
  }

  int? get _myVote => _group?.votes[FirebaseAuth.instance.currentUser?.uid];

  /// Texto del botón de una ruta: elegir (solo) o votar (grupo).
  String _chooseLabel(Map<String, dynamic> option, {bool compact = false}) {
    if (widget.groupTripId != null) {
      final voted = _myVote != null && _myVote == _generatedOptions.indexOf(option);
      if (voted) return compact ? 'Tu voto' : 'Votaste por esta ruta';
      return compact ? 'Votar' : 'Votar por esta ruta';
    }
    if (_isSavingTrip) return compact ? 'Creando…' : 'Creando viaje…';
    // La cifra solo si todas las paradas tienen precio con dato (si no, no es el total).
    final c = optionKnownCost(option);
    if (c.unknown > 0) return compact ? 'Elegir' : 'Elegir esta ruta';
    final amount = c.known > 0 ? '\$${c.known.toStringAsFixed(0)}' : 'Gratis';
    return compact ? 'Elegir · $amount' : 'Elegir esta ruta · $amount${c.known > 0 ? ' MXN' : ''}';
  }

  Future<void> _voteForOption(Map<String, dynamic> option) async {
    final g = _group;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (g == null || uid == null) return;
    void say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text, style: GoogleFonts.inter())));
    if (g.status != 'voting') {
      say('La votación ya cerró.');
      return;
    }
    if (!g.voters.contains(uid)) {
      say('Votan quienes aceptaron el plan.');
      return;
    }
    final i = _generatedOptions.indexOf(option);
    if (i < 0) return;
    setState(() => _isSavingTrip = true);
    try {
      await GroupTripService.vote(g, i);
      if (mounted) say('Votaste por la opción ${i + 1}. Te avisamos cuando cierre la votación.');
    } catch (e) {
      if (mounted) say(friendlyError(e, fallback: 'No se pudo guardar tu voto.'));
    } finally {
      if (mounted) setState(() => _isSavingTrip = false);
    }
  }

  @override
  void dispose() {
    _reportDetailClosed();
    _groupSub?.cancel();
    _jobSubscription?.cancel();
    _jobWatchdog?.cancel();
    _triadPageController?.dispose();
    _expandCurve.dispose();
    _expandController.dispose();
    _wheelResetTimer?.cancel();
    _hoverTilt.dispose();
    _carouselFocusNode.dispose();
    for (final c in _cardScrollControllers.values) {
      c.dispose();
    }
    SavedPlaces.ids.removeListener(_loadSavedPlaces);
    _originSearchController.dispose();
    _destinationSearchController.dispose();
    _detectTimer?.cancel();
    _ideaTimer?.cancel();
    for (final n in [..._menuFocus.values, ..._menuFirstItem.values]) {
      n.dispose();
    }
    _customMoodController.dispose();
    _budgetController.dispose();
    super.dispose();
  }

  Future<void> _loadUserSavedAddresses() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      // Las direcciones viven en el documento privado (users/{uid}/private/account)
      final data = await UserPrivateData.get(user.uid);
      if (data.isNotEmpty) {
        final profile = data['cultural_profile'];
        if (profile is Map && !_transportModeTouched && mounted) {
          setState(() => _selectedTransportMode =
              plannerModeFromPreferences(OutingPref.transport.read(profile)));
        }
        // Accesibilidad universal pedida en el onboarding: el chip sale activado
        if (profile is Map && profile['accessibility_needs'] == 'accesibilidad_universal' && !_accessibilityTouched && mounted) {
          setState(() => _accessibility = true);
        }
        // Gasto promedio por salida que estimó en el cuestionario de gustos
        final avgBudget = profile is Map ? profile['avg_budget_mxn'] : null;
        if (avgBudget is num && avgBudget > 0 && !_budgetTouched && mounted) {
          // Al paso del deslizador (150–2000, de 50 en 50)
          final value = (150.0 + ((avgBudget.toDouble() - 150.0) / 50).round() * 50.0).clamp(150.0, 2000.0);
          setState(() {
            _budgetMxn = value;
            _budgetController.text = value.toStringAsFixed(0);
          });
        }
        final list = data['addresses'];
        if (list is List) {
          setState(() {
            _userSavedAddresses = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
          });
        }
      }
    } catch (e) {
      debugPrint('Error cargando direcciones guardadas: $e');
    }
  }

  /// Lugares guardados de la cuenta (SavedPlaces, del más reciente al más antiguo) con datos del catálogo.
  Future<void> _loadSavedPlaces() async {
    try {
      final ids = SavedPlaces.ids.value;
      if (ids.isEmpty) {
        if (mounted && _savedPlaces.isNotEmpty) setState(() => _savedPlaces = []);
        return;
      }
      final catalog = await PlacesPage.loadCatalog();
      final byId = {for (final p in catalog) p.poiId: p};
      final places = <Poi>[];
      for (final id in ids) {
        final poi = byId[id];
        if (poi != null && poi.location.isValid) places.add(poi);
        if (places.length == 3) break;
      }
      if (mounted) setState(() => _savedPlaces = places);
    } catch (e) {
      debugPrint('Error cargando lugares guardados: $e');
    }
  }

  /// Tarjeta de punto de partida (dirección, lugar guardado o zona).
  Widget _buildOriginCard({
    required Widget leading,
    required String title,
    String? subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final card = OhtliSurface(
      selected: selected,
      radius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      onTap: onTap,
      child: Row(
        children: [
          SizedBox(width: 30, height: 30, child: FittedBox(child: leading)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.outfit(
                    fontSize: 13, height: 1.15, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
          ),
        ],
      ),
    );
    if (subtitle == null || subtitle.trim().isEmpty) return card;
    return Tooltip(message: subtitle, waitDuration: const Duration(milliseconds: 400), child: card);
  }

  Widget _thumb(String? url, IconData icon, Color color, bool selected) {
    final fallback = OhtliServiceIcon(icon: icon, color: color, size: 44, soft: !selected);
    if (url == null || url.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 44,
        height: 44,
        // Miniatura de 44 px: la foto más pequeña de Wikimedia (antes 1280 px)
        child: Image.network(CdmxPhotos.sized(url, 44, 2), fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
      ),
    );
  }

  /// Hasta 6 tarjetas: direcciones guardadas, lugares guardados (máx. 3) y,
  /// para completar, los puntos populares de la CDMX. Con [forDestination] eligen
  /// el punto final de una ruta abierta.
  List<Widget> _startPointCards({bool forDestination = false}) {
    const total = 6;
    final cards = <Widget>[];
    final current = forDestination ? _destinationName : _selectedOriginName;
    void select(String name, double lat, double lng) => setState(() {
          _editingEndpoint = null;
          if (forDestination) {
            _destinationName = name;
            _destinationCoords = {'lat': lat, 'lng': lng};
            _destinationSearchController.text = name;
            return;
          }
          _selectedOriginName = name;
          _selectedOriginCoords = {'lat': lat, 'lng': lng};
          _originSearchController.text = name;
        });

    for (final addr in _userSavedAddresses) {
      if (cards.length == total) break;
      final label = (addr['label'] ?? addr['name'] ?? 'Dirección').toString();
      final addressStr = (addr['address'] ?? '').toString();
      final lat = (addr['lat'] as num?)?.toDouble() ?? 19.4326;
      final lng = (addr['lng'] as num?)?.toDouble() ?? -99.1332;
      final lower = label.toLowerCase();
      final icon = lower.contains('casa') || lower.contains('home')
          ? Icons.home_rounded
          : (lower.contains('trabajo') || lower.contains('oficina') ? Icons.work_rounded : Icons.bookmark_rounded);
      final isSelected = current == label || current == addressStr;
      cards.add(_buildOriginCard(
        leading: OhtliServiceIcon(icon: icon, color: OhtliColors.stormyTeal, size: 44, soft: !isSelected),
        title: label,
        subtitle: addressStr.isEmpty ? 'Tu dirección guardada' : addressStr,
        selected: isSelected,
        onTap: () => select(label, lat, lng),
      ));
    }

    for (final poi in _savedPlaces.take(3)) {
      if (cards.length == total) break;
      final isSelected = current == poi.name;
      cards.add(_buildOriginCard(
        leading: _thumb(poi.hasOwnPhoto ? poi.photoUrl : null, poi.categoryIcon, poi.categoryColor, isSelected),
        title: poi.name,
        subtitle: 'Guardado · ${poi.coloniaAlcaldiaDisplay}',
        selected: isSelected,
        onTap: () => select(poi.name, poi.location.lat, poi.location.lng),
      ));
    }

    final taken = {for (final p in _savedPlaces) p.name.toLowerCase()};
    for (final point in _popularStartPoints) {
      if (cards.length == total) break;
      final name = point['name'] as String;
      if (taken.any((t) => t.contains((point['match'] as String)))) continue;
      final coords = point['coords'] as Map<String, double>;
      final isSelected = current == name;
      cards.add(_buildOriginCard(
        leading: OhtliServiceIcon(icon: point['icon'] as IconData, color: OhtliColors.stormyTeal, size: 44, soft: !isSelected),
        title: name,
        subtitle: point['area'] as String,
        selected: isSelected,
        onTap: () => select(name, coords['lat']!, coords['lng']!),
      ));
    }
    return cards;
  }

  /// Puntos de partida en una sola fila: en escritorio caben seis; si hay más, o en móvil,
  /// la fila se desliza de lado en vez de partirse en una cuadrícula descuadrada.
  Widget _buildOriginGrid(bool isMobile, List<Widget> cards) {
    const gap = 10.0;
    const height = 58.0;
    if (!isMobile && cards.length <= 6) {
      return SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (int i = 0; i < 6; i++) ...[
              if (i > 0) const SizedBox(width: gap),
              Expanded(child: i < cards.length ? cards[i] : const SizedBox.shrink()),
            ],
          ],
        ),
      );
    }
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        physics: const BouncingScrollPhysics(),
        itemCount: cards.length,
        separatorBuilder: (_, _) => const SizedBox(width: gap),
        itemBuilder: (_, i) => SizedBox(width: isMobile ? 196 : 210, child: cards[i]),
      ),
    );
  }


  /// Centro de la búsqueda cuando la persona no dijo dónde empieza: la colonia o alcaldía que
  /// nombró, si no su casa (dirección guardada) y si no el Centro. Las zonas conocidas («en
  /// Coyoacán») las ubica el motor por su cuenta.
  ({Map<String, double>? coords, String name}) get _freeStartCenter {
    if (_zoneCenter != null) return (coords: _zoneCenter, name: _zoneName ?? 'Zona elegida');
    for (final a in _userSavedAddresses) {
      final label = (a['label'] ?? a['customName'] ?? a['name'] ?? '').toString();
      final lower = label.toLowerCase();
      if ((lower.contains('casa') || lower.contains('home')) && a['lat'] is num && a['lng'] is num) {
        return (coords: {'lat': (a['lat'] as num).toDouble(), 'lng': (a['lng'] as num).toDouble()}, name: label);
      }
    }
    return (coords: null, name: 'Ciudad de México');
  }

  /// Lo que el motor necesita de la ruta: origen, forma (anillo, radio, fin o elipse, como en
  /// core/topology.py), destino e intención. Si falta el punto final, avisa y devuelve null.
  ({Map<String, double> origin, String originName, String topology, Map<String, double>? destination, String mood})?
      _engineRoute() {
    final free = _selectedTopology == 'radio' && _openEnds == 'libre';
    final coords = (free ? _freeStartCenter.coords : null) ??
        (!_fixesOrigin ? _destinationCoords : null) ??
        _selectedOriginCoords ??
        {'lat': 19.4326, 'lng': -99.1332};
    final bool needsDestination = _fixesDestination;
    if (needsDestination && _destinationCoords == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Elige dónde quieres terminar tu recorrido.', style: GoogleFonts.inter()),
          backgroundColor: OhtliColors.warning,
        ),
      );
      return null;
    }
    final topology = _selectedTopology == 'anillo'
        ? 'anillo'
        : (free ? 'libre' : (_openEnds == 'fin' ? 'fin' : (_openEnds == 'ambos' ? 'elipse' : 'radio')));
    final mood = _moodForEngine;
    final originName = free
        ? _freeStartCenter.name
        : !_fixesOrigin && _destinationName.isNotEmpty
        ? _destinationName
        : (_originSearchController.text.trim().isNotEmpty
            ? _originSearchController.text.trim()
            : (widget.originName ?? 'Ciudad de México'));
    return (
      origin: coords,
      originName: originName,
      topology: topology,
      destination: needsDestination ? _destinationCoords : null,
      mood: mood,
    );
  }

  bool get _isAiGroup => !_manualMode && _companions == 'amigos' && _invitedIds.isNotEmpty;

  /// Plan con IA en grupo: se crea la solicitud, se avisa a los invitados y se pasa a la sala
  /// del grupo. Las rutas las genera el motor con los gustos de quienes acepten.
  Future<void> _createAiGroup() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Inicia sesión para planear en grupo.', style: GoogleFonts.inter()), backgroundColor: OhtliColors.warning),
      );
      return;
    }
    final route = _engineRoute();
    final invitees = _invitedFriends;
    if (route == null || invitees.isEmpty) return;
    setState(() => _isSavingTrip = true);
    try {
      final d = _selectedTravelDate;
      const weekdays = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
      const months = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
      final id = await GroupTripService.createAi(
        title: 'Salida del ${weekdays[d.weekday - 1]} ${d.day} de ${months[d.month - 1]}',
        travelDate: d,
        params: {
          'budget': _budgetMxn,
          'origin': route.origin,
          'origin_name': route.originName,
          'destination': route.destination,
          if (route.destination != null && _destinationName.isNotEmpty) 'destination_name': _destinationName,
          'topology': route.topology,
          'mood_text': route.mood,
          'transport_mode': _selectedTransportMode,
          'budget_strategy': _budgetStrategy,
          'limit_by': _limitBy,
          if (_limitBy == 'places') 'max_places': _maxPlaces,
          'travel_date': d.toIso8601String(),
        },
        invitees: invitees,
        respondWindow: Duration(hours: _groupDeadlines.$1),
        voteWindow: Duration(hours: _groupDeadlines.$2),
      );
      if (!mounted) return;
      setState(() => _isSavingTrip = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          invitees.length == 1
              ? 'Invitamos a ${invitees.first.name}. Las rutas se arman cuando responda.'
              : 'Invitamos a ${invitees.length} amigos. Las rutas se arman cuando respondan.',
          style: GoogleFonts.inter(),
        ),
        backgroundColor: OhtliColors.stormyTeal,
      ));
      final nav = Navigator.of(context);
      nav.pushReplacement(MaterialPageRoute(builder: (_) => GroupTripPage(groupId: id)));
      // Primer plan con IA en grupo: invitación a Labs (una vez), sobre la página del grupo.
      unawaited(LabsInvite.maybeShow(nav, LabsInviteMoment.aiGroup, delay: const Duration(milliseconds: 900)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSavingTrip = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e, fallback: 'No pudimos crear el plan en grupo. Intenta de nuevo.'), style: GoogleFonts.inter()),
          backgroundColor: OhtliColors.warning,
        ),
      );
    }
  }

  Future<void> _launchBlackboardJob() async {
    // Volver a generar con opciones en pantalla = no le convenció ninguna: se pregunta por qué
    // (un toque, opcional), salvo que ya lo haya dicho con «Ninguna me convence».
    // Si la omite va la acción sin motivo («regenerar»), que el motor no cuenta como dato.
    if (_generatedOptions.isNotEmpty && !FeedbackService.wasDiscarded(_activeJobId) && !FeedbackService.wasChosen(_activeJobId)) {
      final reason = await askDiscardReason(context, moment: DiscardMoment.regenerate);
      if (!mounted) return;
      FeedbackService.itineraryDiscarded(_activeJobId, reason: reason ?? FeedbackService.actionRegenerate);
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Por favor inicia sesión para generar tu itinerario.', style: GoogleFonts.inter()),
          backgroundColor: OhtliColors.warning,
        ),
      );
      return;
    }

    final route = _engineRoute();
    if (route == null) return;
    final coords = route.origin;
    final bool needsDestination = route.destination != null;
    final String engineTopology = route.topology;
    final effectiveMood = route.mood;

    setState(() {
      _currentStep = PlannerStep.blackboardProcessing;
      _blackboardProgress = 15;
      _currentAgentName = 'Evaluador';
      _jobError = null;
    });

    try {
      final originTitle = route.originName;

      final jobId = await _blackboardService.requestItineraryJob(
        userId: user.uid,
        budget: _budgetMxn,
        origin: coords,
        originName: originTitle,
        destinationName: needsDestination && _destinationName.isNotEmpty ? _destinationName : null,
        topology: engineTopology,
        destination: needsDestination ? _destinationCoords : null,
        moodText: effectiveMood,
        travelDate: _selectedTravelDate,
        transportMode: _selectedTransportMode,
        budgetStrategy: _budgetStrategy,
        limitBy: _limitBy,
        maxPlaces: _limitBy == 'places' ? _maxPlaces : null,
        // Sorpresa para un mejor amigo mutuo: el motor suma sus gustos a los tuyos.
        surpriseTargetId: _companions == 'sorpresa' ? _surpriseTargetId : null,
        startTime: _scheduleSet ? _fmtTime(_startTime!) : null,
        endTime: _scheduleSet ? _fmtTime(_endTime!) : null,
        requiredPoiIds: [for (final p in _requiredPlaces) p.poiId],
        wantsDirections: _wantsDirections ? true : null,
        zoneName: _zoneName,
        zoneCenter: _zoneCenter,
        zoneRadiusKm: _zoneRadiusKm,
        avoidCategories: _avoidCategories.isEmpty ? null : _avoidCategories.toList(),
        stayFactor: _stayFactor,
        adminOptions: isSuperUser() && _adminOptions.isNotEmpty ? Map.of(_adminOptions) : null,
        dismissedPoiIds: _dismissedPlaceIds.toList(),
        withKids: _withKids ? true : null,
        // Activado o apagado a propósito se manda; sin tocar y sin dato en el perfil, el motor decide
        accessibility: _accessibilityTouched || _accessibility != null ? _accessibility : null,
        layers: _layers.isEmpty ? null : _layers.toList(),
        definedFields: _definedFields(),
        // Solo si el plan salió de una lectura de la descripción y el motor le dio id
        intentReadingId: _intent?.readingId,
        intentReadingReviewed: readingReviewedFor(_intent?.readingId, _readingReviewed),
        dismissedTags: dismissedDetectedTags(_moodTagKeywords.keys,
            detected: _detectedTags, dismissed: _dismissedTags, picked: _pickedTags),
      );

      _activeJobId = jobId;
      _listenToBlackboardJob(jobId);
    } on ItineraryApiUnavailableException catch (e) {
      // El motor no aceptó la solicitud: se avisa con la opción de reintentar. Nunca se
      // muestra un itinerario que no haya calculado el motor.
      _activeJobId = e.jobId;
      _failJob(e.message ?? ItineraryBlackboardService.apiUnavailableMessage);
    } catch (e) {
      debugPrint('Error solicitando job al Blackboard: $e');
      setState(() {
        _currentStep = _intent != null ? PlannerStep.complete : PlannerStep.preferences;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyError(e, fallback: 'No pudimos iniciar el cálculo de tu ruta. Intenta de nuevo.'), style: GoogleFonts.inter()),
            backgroundColor: OhtliColors.warning,
          ),
        );
      }
    }
  }

  void _failJob(String message) {
    _jobWatchdog?.cancel();
    if (!mounted) return;
    setState(() => _jobError = message);
  }

  void _listenToBlackboardJob(String jobId) {
    _jobSubscription?.cancel();
    _jobWatchdog?.cancel();
    _lastJobUpdateAt = DateTime.now();
    if (mounted && _jobError != null) setState(() => _jobError = null);

    // Si el motor deja de reportar avance, avisamos en lugar de girar para siempre
    _jobWatchdog = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_jobError == null && DateTime.now().difference(_lastJobUpdateAt) > _jobStallTimeout) {
        _failJob('El cálculo está tardando más de lo normal. Puedes seguir esperando, reintentar o revisarlo más tarde en Mis Viajes > Planes.');
      }
    });

    try {
      _jobSubscription = _blackboardService.streamJob(jobId).listen(
        (snapshot) {
          if (!snapshot.exists || snapshot.data() == null) return;
          final data = snapshot.data() as Map<String, dynamic>;

          final progress = (data['progress_percent'] as num?)?.toInt() ?? 15;
          // El Agente Comparador ahora es el Evaluador (la clave del pizarrón se conserva)
          final rawAgent = (data['current_agent'] ?? 'comparador').toString();
          final agent = rawAgent.toLowerCase() == 'comparador' ? 'Evaluador' : rawAgent;
          final status = (data['status'] ?? '').toString();

          if (progress != _blackboardProgress || agent.toLowerCase() != _currentAgentName.toLowerCase()) {
            _lastJobUpdateAt = DateTime.now();
          }

          if (status == 'error' || status == 'failed') {
            _jobSubscription?.cancel();
            if (data['error_code'] == 'api_unavailable') {
              _failJob(ItineraryBlackboardService.apiUnavailableMessage);
              return;
            }
            _failJob('No logramos armar tu ruta esta vez. Prueba de nuevo o ajusta tus preferencias (presupuesto, estilo o punto de partida).');
            return;
          }

          if (mounted) {
            setState(() {
              _blackboardProgress = progress;
              _currentAgentName = agent.isEmpty ? 'Evaluador' : agent[0].toUpperCase() + agent.substring(1);
              // Si llegó avance después de un aviso por demora, el aviso deja de aplicar
              if (_jobError != null && status != 'completed') _jobError = null;
            });
          }

          if (status == 'completed') {
            final res = data['result'] as Map<String, dynamic>? ?? {};
            final rawOptions = res['options'] as List<dynamic>? ?? [];
            _jobSubscription?.cancel();
            if (rawOptions.isEmpty) {
              _failJob('No encontramos lugares que encajen con estas preferencias. Prueba con otro estilo, un presupuesto mayor o un punto de partida distinto.');
              return;
            }
            _jobWatchdog?.cancel();
            if (mounted) {
              setState(() {
                _jobError = null;
                _generatedOptions = rawOptions.map((e) => Map<String, dynamic>.from(e as Map)).toList();
                _optionsNote = optionsNoteOf(res);
                if (data['request'] is Map) _routeRequest = Map<String, dynamic>.from(data['request'] as Map);
                _currentStep = PlannerStep.routeTriadCarousel;
                _activeCarouselIndex = _generatedOptions.length > 2 ? 1 : 0;
                _reportOptionShown();
                _triadPageController?.dispose();
                _triadPageController = null;
                _isDetailExpanded = false;
                _expandController.value = 0;
              });
              _showRequiredPlacesNotice(res);
            }
          }
        },
        onError: (Object e) {
          _failJob(friendlyError(e, fallback: 'Perdimos la conexión con el cálculo de tu ruta. Revisa tu internet e intenta de nuevo.'));
        },
      );
    } catch (e) {
      _failJob(friendlyError(e, fallback: 'Perdimos la conexión con el cálculo de tu ruta. Revisa tu internet e intenta de nuevo.'));
    }
  }

  int _computeOptionTotalDuration(Map<String, dynamic> option) {
    // La misma jornada que mostrará el viaje guardado (de la salida real al regreso).
    final span = optionTimeSpan(option);
    if (span != null) return span.end - span.start;
    final direct = (option['total_duration_mins'] as num?)?.toInt() ??
        (option['estimated_time_mins'] as num?)?.toInt();
    if (direct != null && direct > 0) return direct;

    final stops = option['route'] as List<dynamic>? ?? [];
    int staySum = 0;
    int travelSum = 0;
    for (final s in stops) {
      if (s is Map) {
        staySum += (s['stay_duration_mins'] as num?)?.toInt() ?? 60;
        travelSum += (s['travel_time_from_prev_mins'] as num?)?.toInt() ?? 0;
      }
    }
    final total = staySum + travelSum;
    return total > 0 ? total : 180;
  }

  // Fichas completas de lugares para que la descripción del itinerario sea exactamente la misma
  // que muestra el detalle del lugar. Solo fichas del motor: la colección `pois` de la app es un
  // índice mínimo, sin horario, precio ni descripción.
  final Map<String, Poi> _poiCache = {};
  final Set<String> _poiRequested = {};

  String _stopPoiId(Map<String, dynamic> stop) => (stop['poi_id'] ?? stop['id'] ?? '').toString();

  /// Precarga las fichas del motor (/v1/pois?ids=), con las reseñas, el precio y el horario al
  /// día. Si el motor no responde, la descripción sale de la parada y el detalle lo reintenta.
  void _prefetchStopPois(List<dynamic> stops) {
    final ids = <String>[];
    for (final s in stops) {
      if (s is! Map) continue;
      final id = _stopPoiId(Map<String, dynamic>.from(s));
      if (id.isNotEmpty && _poiRequested.add(id)) ids.add(id);
    }
    if (ids.isEmpty) return;
    EnginePoiLookup.byIds(ids).then((found) {
      if (!mounted || found == null || found.isEmpty) return;
      setState(() => _poiCache.addAll(found));
    });
  }

  Poi _poiFromStop(Map<String, dynamic> stop) {
    final poiId = _stopPoiId(stop);
    final loc = stop['location'] ?? stop['coords'] ?? stop['coordinates'];
    double lat = 0.0;
    double lng = 0.0;
    if (loc is Map) {
      lat = (loc['lat'] as num?)?.toDouble() ?? (loc['latitude'] as num?)?.toDouble() ?? 0.0;
      lng = (loc['lng'] as num?)?.toDouble() ?? (loc['longitude'] as num?)?.toDouble() ?? 0.0;
    } else {
      lat = (stop['lat'] as num?)?.toDouble() ?? (stop['latitude'] as num?)?.toDouble() ?? 0.0;
      lng = (stop['lng'] as num?)?.toDouble() ?? (stop['longitude'] as num?)?.toDouble() ?? 0.0;
    }
    final poiMap = <String, dynamic>{
      'poi_id': poiId.isNotEmpty ? poiId : 'poi_${(stop['name'] ?? '').hashCode}',
      'name': stop['name'] ?? 'Lugar de interés',
      'category': stop['category'] ?? stop['type'] ?? 'cultural',
      'subcategories': stop['subcategories'] ?? [],
      'location': {'lat': lat, 'lng': lng},
      'price_level': stop['price_level'] ?? 1,
      'price_mxn_avg': (stop['price_mxn'] as num?)?.toDouble() ?? 0.0,
      'description': stop['description'] ?? '',
      'editorial_summary': stop['editorial_summary'] ?? '',
      // Descripción con fuente y su cita (el motor la pasa en cada parada desde el 4-dic)
      'cultural_description': stop['cultural_description'] ?? '',
      'description_source': stop['description_source'] ?? '',
      'description_source_url': stop['description_source_url'] ?? '',
      'description_license': stop['description_license'] ?? '',
      'semantic_description': stop['semantic_description'] ?? '',
      // Solo la foto del lugar: con la de referencia, la ficha la mostraba como propia.
      'photo_url': _ownStopPhoto(stop),
      'photo_credit': stop['photo_credit'] ?? '',
      'address': stop['address'] ?? stop['alcaldia'] ?? 'Ciudad de México',
      'opening_hours': stop['opening_hours'] ?? '',
      'rating': (stop['rating'] as num?)?.toDouble(),
      'price_is_estimate': stop['price_is_estimate'] != false,
      'vibe_tags': stop['vibe_tags'] ?? [],
    };
    return Poi.fromMap(poiMap, poiId);
  }

  /// Misma descripción que "Sobre este lugar" en el detalle del lugar.
  /// Narración del Recomendador para una parada de la alternativa (highlight, historia, consejo).
  static Map<String, String> _stopNarration(Map<String, dynamic> option, Map<String, dynamic> stop) {
    final pid = stop['poi_id']?.toString();
    final idx = (stop['stop_index'] as num?)?.toInt();
    for (final n in (option['stops_narration'] as List?) ?? const []) {
      if (n is! Map) continue;
      if ((pid != null && n['poi_id']?.toString() == pid) || (idx != null && (n['stop_index'] as num?)?.toInt() == idx)) {
        return {
          'highlight': (n['highlight'] ?? '').toString().trim(),
          'story': (n['cultural_story'] ?? '').toString().trim(),
          'tip': (n['curator_tip'] ?? '').toString().trim(),
        };
      }
    }
    return const {};
  }

  /// Texto del lugar con su fuente (null si no hay: entonces la parada no lleva descripción).
  PoiSourcedText? _stopSourcedDescription(Map<String, dynamic> stop) {
    final cached = _poiCache[_stopPoiId(stop)];
    return (cached ?? _poiFromStop(stop)).sourcedDescription;
  }

  void _openStopPoiModal(Map<String, dynamic> stop) async {
    final poiId = _stopPoiId(stop);
    Poi? fullPoi = _poiCache[poiId];

    if (fullPoi == null && poiId.isNotEmpty) {
      // Si el motor no responde se muestra la parada tal como vino en el itinerario
      fullPoi = await EnginePoiLookup.current(poiId);
      if (fullPoi != null) _poiCache[poiId] = fullPoi;
    }

    fullPoi ??= _poiFromStop(stop);

    if (!mounted) return;
    PoiDetailDialog.show(
      context,
      fullPoi,
      isSaved: false,
      surface: 'itinerary',
    );
  }

  Future<void> _chooseRouteAndCreateTrip(Map<String, dynamic> option) async {
    if (widget.groupTripId != null) {
      await _voteForOption(option);
      return;
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Inicia sesión para guardar este plan en tu perfil.', style: GoogleFonts.inter()),
          backgroundColor: OhtliColors.warning,
        ),
      );
      return;
    }

    setState(() => _isSavingTrip = true);

    try {
      final trip = await _blackboardService.saveOptionAsTrip(
        userId: user.uid,
        chosenOption: option,
        defaultTitle: 'Ruta Ohtli IA',
        travelDate: _selectedTravelDate,
        jobId: _activeJobId,
        optionIndex: _activeCarouselIndex,
        surpriseTargetId: _companions == 'sorpresa' ? _surpriseTarget?.uid : null,
        surpriseTargetName: _companions == 'sorpresa' ? _surpriseTarget?.name : null,
        routeShape: routeShapeOf(_selectedTopology, _openEnds),
        startPoint: _optionEndpoints(option).start,
        endPoint: _optionEndpoints(option).end,
      );

      if (_activeJobId != null) {
        await FirebaseFirestore.instance.collection('itinerary_jobs').doc(_activeJobId!).set({
          'chosen_option_index': _activeCarouselIndex,
          'created_trip_id': trip.id,
          'status': 'chosen',
        }, SetOptions(merge: true));
      }
      // Sorpresa con acompañantes («voy con Ian y es sorpresa para Sarahi»): se invitan como en el
      // plan a mano; al aceptar se suman como coautores. La destinataria no se invita.
      final companions = _companions == 'sorpresa'
          ? [
              for (final f in _friendOptions ?? const <FriendOption>[])
                if (_surpriseCompanionIds.contains(f.uid) && f.uid != _surpriseTargetId) f,
            ]
          : const <FriendOption>[];
      if (companions.isNotEmpty) {
        final groupId = GroupTripService.newId();
        await GroupTripService.createManual(
          id: groupId,
          tripId: trip.id,
          title: trip.title,
          travelDate: _selectedTravelDate,
          invitees: companions,
        );
        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('trips')
            .doc(trip.id)
            .set({'groupTripId': groupId}, SetOptions(merge: true));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
              companions.length == 1
                  ? 'Invitamos a ${companions.first.name}: cuando acepte, podrá editar contigo.'
                  : 'Invitamos a ${companions.length} amigos: quien acepte podrá editar contigo.',
              style: GoogleFonts.inter(),
            ),
            backgroundColor: OhtliColors.stormyTeal,
          ));
        }
      }

      if (mounted) {
        setState(() => _isSavingTrip = false);
        // Directo a editarlo.
        await _openInEditor(user.uid, trip.id, fallback: trip);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingTrip = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyError(e, fallback: 'No pudimos guardar este viaje. Intenta de nuevo.'), style: GoogleFonts.inter()),
            backgroundColor: OhtliColors.warning,
          ),
        );
      }
    }
  }

  FriendOption? get _surpriseTarget {
    for (final f in _friendOptions ?? const <FriendOption>[]) {
      if (f.uid == _surpriseTargetId) return f;
    }
    return null;
  }

  List<FriendOption> get _invitedFriends => [
        for (final f in _friendOptions ?? const <FriendOption>[])
          if (_invitedIds.contains(f.uid)) f,
      ];

  Future<void> _loadFriendOptions() async {
    if (_friendOptions != null || _friendsLoading) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() => _friendOptions = const []);
      return;
    }
    setState(() => _friendsLoading = true);
    try {
      final list = await loadFriendOptions(user.uid);
      if (mounted) setState(() => _friendOptions = list);
    } catch (e) {
      debugPrint('[Planner] no se cargaron los amigos: $e');
      if (mounted) setState(() => _friendOptions = const []);
    } finally {
      if (mounted) setState(() => _friendsLoading = false);
    }
  }

  /// Plan hecho a mano: crea el viaje con el punto de partida (y el regreso o el punto de
  /// llegada, según la forma de la ruta), la fecha y con quién va, y abre el editor.
  Future<void> _createManualPlan() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Inicia sesión para crear tu plan.', style: GoogleFonts.inter()), backgroundColor: OhtliColors.warning),
      );
      return;
    }
    setState(() => _isSavingTrip = true);
    try {
      final now = DateTime.now();
      final shape = routeShapeOf(_selectedTopology, _openEnds);
      int n = 0;
      final sections = manualPlanSections(
        routeShape: shape,
        originName: _selectedOriginName,
        origin: _selectedOriginCoords,
        destinationName: _destinationName,
        destination: _destinationCoords,
        originPoi: widget.initialOriginPoi,
        newId: (tag) => 'sec_${now.millisecondsSinceEpoch}_${n++}_$tag',
      );
      final title = manualPlanTitle(routeShape: shape, originName: _selectedOriginName, destinationName: _destinationName);
      final surprise = _companions == 'sorpresa' ? _surpriseTarget : null;
      final invitees = _companions == 'amigos' ? _invitedFriends : const <FriendOption>[];
      final groupId = invitees.isNotEmpty ? GroupTripService.newId() : null;
      final poi = widget.initialOriginPoi;
      // Solo la foto propia del lugar de partida; sin ella el viaje queda sin portada (no una
      // postal de otro lugar de la ciudad).
      final cover = (poi != null && poi.name == _selectedOriginName.trim() && poi.hasOwnPhoto) ? poi.photoUrl : '';
      // Con id propio: sin él, el editor no tiene dónde guardar ("Sin guardar").
      final trip = Trip(
        id: const Uuid().v4(),
        userId: user.uid,
        title: title,
        description: '',
        coverUrl: cover,
        status: 'draft',
        visibility: 'private',
        createdAt: now,
        updatedAt: now,
        travelDate: _selectedTravelDate,
        isSurprise: surprise != null,
        surpriseTargetIds: surprise != null ? [surprise.uid] : const [],
        surpriseTargetNames: surprise != null ? [surprise.name] : const [],
        unlockOnPublish: surprise != null,
        routeShape: shape,
        // Inicio y fin elegidos en el asistente (en ida y vuelta, el mismo punto)
        startPoint: shape == 'fin' ? null : tripPointFrom(_selectedOriginCoords, name: _selectedOriginName),
        endPoint: shape == 'anillo'
            ? tripPointFrom(_selectedOriginCoords, name: _selectedOriginName)
            : ((shape == 'fin' || shape == 'ambos') ? tripPointFrom(_destinationCoords, name: _destinationName) : null),
        groupTripId: groupId,
      );
      final service = TripService();
      await service.createTrip(user.uid, trip);
      await service.updateTripContent(user.uid, trip.id, TripContent(sections: sections));
      if (groupId != null) {
        await GroupTripService.createManual(
          id: groupId,
          tripId: trip.id,
          title: title,
          travelDate: _selectedTravelDate,
          invitees: invitees,
        );
      }
      if (!mounted) return;
      setState(() => _isSavingTrip = false);
      if (invitees.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
            invitees.length == 1
                ? 'Invitamos a ${invitees.first.name}: cuando acepte, podrá editar contigo.'
                : 'Invitamos a ${invitees.length} amigos: quien acepte podrá editar contigo.',
            style: GoogleFonts.inter(),
          ),
          backgroundColor: OhtliColors.stormyTeal,
        ));
      }
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (context) => TripEditorPage(trip: trip)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSavingTrip = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e, fallback: 'No pudimos crear tu plan. Intenta de nuevo.'), style: GoogleFonts.inter()),
          backgroundColor: OhtliColors.warning,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Atrás del navegador o del sistema con opciones sin elegir: primero la pregunta de un toque.
    return PopScope(
      canPop: !_shouldAskOnLeave,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leavePlanner();
      },
      child: _buildPlanner(context),
    );
  }

  Widget _buildPlanner(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;
    final isMobile = ohtliIsMobileWidth(screenSize.width);
    final isDark = OhtliSettings.instance.isDarkMode;

    return Scaffold(
      backgroundColor: OhtliColors.cloudDancer,
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF1E1E22) : const Color(0xFFE4E1DA),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: OhtliColors.stormyTeal),
          onPressed: () {
            if (_currentStep == PlannerStep.routeTriadCarousel && _isDetailExpanded) {
              _expandLockUntil = DateTime.fromMillisecondsSinceEpoch(0);
              _setDetailExpanded(false);
            } else if (_currentStep == PlannerStep.preferences) {
              setState(() => _currentStep = PlannerStep.companions);
            } else if (_currentStep == PlannerStep.companions) {
              setState(() => _currentStep = PlannerStep.startingPoint);
            } else if (_currentStep == PlannerStep.startingPoint && !widget.startManual) {
              setState(() {
                _manualMode = false;
                _currentStep = PlannerStep.describe;
              });
            } else if (_currentStep == PlannerStep.complete) {
              setState(() => _currentStep = PlannerStep.describe);
            } else {
              _leavePlanner();
            }
          },
        ),
        title: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: OhtliColors.stormyTeal.withOpacity(0.15),
                shape: BoxShape.circle,
              ),
              child: SvgPicture.asset(
                'assets/icon_isologo.svg',
                colorFilter: const ColorFilter.mode(OhtliColors.stormyTeal, BlendMode.srcIn),
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Planea tu viaje',
                  style: GoogleFonts.outfit(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: OhtliColors.onyx,
                  ),
                ),
                Text(
                  widget.groupTripId != null
                      ? (_group == null
                          ? 'Votación del grupo'
                          : 'Votación del grupo · votaron ${_group!.voters.where(_group!.votes.containsKey).length} de ${_group!.voters.length}')
                      : _currentStep == PlannerStep.routeTriadCarousel
                      ? routesReadySubtitle(_generatedOptions.length)
                      : (_currentStep == PlannerStep.bifurcation
                          ? 'Diseño inteligente de experiencias en CDMX'
                          : (_manualMode ? 'Plan por tu cuenta' : 'Plan con IA')),
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: OhtliColors.subtleText,
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          if (_currentStep == PlannerStep.blackboardProcessing)
            TextButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Tu itinerario se está calculando en segundo plano. Puedes consultarlo en Mis Viajes > Planes.',
                      style: GoogleFonts.inter(),
                    ),
                    backgroundColor: OhtliColors.stormyTeal,
                  ),
                );
              },
              icon: const Icon(Icons.explore_outlined, color: OhtliColors.stormyTeal, size: 16),
              label: Text(
                'Explorar en segundo plano',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: OhtliColors.stormyTeal,
                ),
              ),
            ),
          // Comentarios sobre los planes con IA (no en el plan armado a mano)
          if (!_manualMode && _currentStep != PlannerStep.bifurcation)
            FeedbackButton(
              compact: isMobile,
              screen: 'planear_con_ia',
              contextBuilder: () => {
                'paso': _currentStep.name,
                if (_activeJobId != null) 'job_id': _activeJobId!,
                if (_currentStep == PlannerStep.routeTriadCarousel && _generatedOptions.isNotEmpty)
                  'opcion': '${_activeCarouselIndex + 1} de ${_generatedOptions.length}',
                if (widget.groupTripId != null) 'plan_en_grupo': 'sí',
              },
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: Stack(
        children: [
          // Background Route Canvas
          Positioned.fill(
            child: CustomPaint(
              painter: RouteBackgroundPainter(OhtliColors.routeLine),
            ),
          ),
          // Aurora de «Cuéntanos tu viaje»: se aviva mientras se leen las etiquetas o el plan
          if (_currentStep == PlannerStep.describe)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: OhtliAurora(active: _intentLoading || _detecting, height: isMobile ? 230 : 330),
            ),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: _currentStep == PlannerStep.routeTriadCarousel || _currentStep == PlannerStep.describe
                      ? double.infinity
                      : (_currentStep == PlannerStep.startingPoint ||
                              (_currentStep == PlannerStep.complete &&
                                  (_askFields.contains('endpoints') || _askFields.contains('shape')))
                          ? 1080
                          : 780),
                ),
                child: _currentStep == PlannerStep.routeTriadCarousel
                    // El selector de rutas ocupa todo el alto disponible (sin scroll externo)
                    ? Padding(
                        padding: EdgeInsets.only(top: isMobile ? 8 : 16),
                        child: _buildStepContent(isMobile),
                      )
                    // «Cuéntanos tu viaje» ocupa toda la pantalla: ideas al centro y la caja abajo
                    : _currentStep == PlannerStep.describe
                    ? SizedBox.expand(child: _buildDescribeStep(isMobile))
                    : SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        padding: EdgeInsets.symmetric(
                          horizontal: isMobile ? 16 : 24,
                          vertical: isMobile ? 12 : 24,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 300),
                              child: _buildStepContent(isMobile),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepContent(bool isMobile) {
    // La persona tiene a la vista una pantalla de revisión con la lectura ya aplicada
    if (_intent != null && _reviewSteps.contains(_currentStep)) _readingReviewed = true;
    switch (_currentStep) {
      case PlannerStep.bifurcation:
        return _buildBifurcationStep(isMobile);
      case PlannerStep.describe:
        return _buildDescribeStep(isMobile);
      case PlannerStep.complete:
        return _buildCompleteStep(isMobile);
      case PlannerStep.startingPoint:
        return _buildStartingPointStep(isMobile);
      case PlannerStep.companions:
        return _buildCompanionsStep(isMobile);
      case PlannerStep.preferences:
        return _buildPreferencesStep(isMobile);
      case PlannerStep.blackboardProcessing:
        return _buildBlackboardProcessingStep(isMobile);
      case PlannerStep.routeTriadCarousel:
        return _buildRouteTriadCarouselStep(isMobile);
    }
  }

  Widget _buildJobErrorState(bool isMobile) {
    final stalled = _jobError!.startsWith('El cálculo está tardando');
    final offline = _jobError == ItineraryBlackboardService.apiUnavailableMessage;
    final limited = _jobError!.startsWith('Pediste muchas rutas') || _jobError!.startsWith('Llegaste al límite');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const SizedBox(height: 30),
        Container(
          width: 84,
          height: 84,
          decoration: BoxDecoration(
            color: (stalled ? OhtliColors.warning : OhtliColors.accentFill).withOpacity(0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(
            stalled || limited ? Icons.hourglass_top_rounded : (offline ? Icons.cloud_off_rounded : Icons.route_outlined),
            size: 38,
            color: stalled ? OhtliColors.warning : OhtliColors.accent,
          ),
        ),
        const SizedBox(height: 24),
        Text(
          stalled ? 'Esto está tardando' : (limited ? 'Un momento' : (offline ? 'Sin conexión con el motor' : 'No pudimos armar tu ruta')),
          textAlign: TextAlign.center,
          style: GoogleFonts.outfit(
            fontSize: isMobile ? 22 : 26,
            fontWeight: FontWeight.w800,
            color: OhtliColors.onyx,
          ),
        ),
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Text(
            _jobError!,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.subtleText, height: 1.45),
          ),
        ),
        const SizedBox(height: 28),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          runSpacing: 12,
          children: [
            OhtliPrimaryButton(
              label: 'Reintentar',
              icon: Icons.refresh_rounded,
              onPressed: _launchBlackboardJob,
            ),
            OhtliSecondaryButton(
              label: 'Ajustar preferencias',
              icon: Icons.tune_rounded,
              onPressed: () {
                _jobSubscription?.cancel();
                _jobWatchdog?.cancel();
                setState(() {
                  _jobError = null;
                  _currentStep = _intent != null ? PlannerStep.complete : PlannerStep.preferences;
                });
              },
            ),
            if (stalled)
              TextButton(
                onPressed: () {
                  _lastJobUpdateAt = DateTime.now();
                  if (_activeJobId != null) _listenToBlackboardJob(_activeJobId!);
                },
                child: Text('Seguir esperando', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: OhtliColors.subtleText)),
              ),
          ],
        ),
      ],
    );
  }

  // ==========================================
  // PASO 0: BIFURCACIÓN INICIAL
  // ==========================================
  Widget _buildBifurcationStep(bool isMobile) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const SizedBox(height: 12),
        Text(
          '¿Cómo deseas planear tu viaje?',
          textAlign: TextAlign.center,
          style: GoogleFonts.outfit(
            fontSize: isMobile ? 24 : 32,
            fontWeight: FontWeight.w800,
            color: OhtliColors.onyx,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Deja que la IA te proponga rutas o arma cada parada por tu cuenta.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13,
            color: OhtliColors.subtleText,
          ),
        ),
        const SizedBox(height: 36),

        // Tarjeta 1: Obtener planes con IA
        _buildBifurcationCard(
          title: 'Obtener planes con IA',
          subtitle: 'Cuéntanos tu viaje como se lo contarías a alguien: armamos el plan y te proponemos 3 rutas que lo cumplen.',
          badge: 'RECOMENDADO',
          badgeColor: OhtliColors.stormyTeal,
          icon: Icons.explore_rounded,
          accentColor: OhtliColors.stormyTeal,
          onTap: () {
            setState(() {
              _manualMode = false;
              _currentStep = PlannerStep.describe;
            });
          },
        ),
        const SizedBox(height: 18),

        // Tarjeta 2: Quiero hacerlo por mi cuenta
        _buildBifurcationCard(
          title: 'Quiero hacerlo por mi cuenta',
          subtitle: 'Eliges la forma de la ruta, el inicio y con quién vas; las paradas, fotos y notas las agregas tú en el editor.',
          icon: Icons.edit_note_rounded,
          accentColor: OhtliColors.accent,
          onTap: () => setState(() {
            _manualMode = true;
            _currentStep = PlannerStep.startingPoint;
          }),
        ),
      ],
    );
  }

  // ==========================================
  // PASO 0: DESCRIBE TU VIAJE (plan con IA)
  // ==========================================
  static const Map<String, String> _missingLabels = {
    'origin': 'Punto de inicio',
    'destination': 'Punto final',
    'transport_mode': 'Cómo te mueves',
    'limit': 'Presupuesto o número de lugares',
    'travel_date': 'Fecha',
    'schedule': 'Horario',
  };

  Widget _buildDescribeStep(bool isMobile) {
    final text = _customMoodController.plainText.trim();
    final hasConflicts = _liveConflicts.isNotEmpty || _endpointIssues.isNotEmpty;
    final canSend = text.length >= 3 && !_intentLoading && !hasConflicts;
    final hPad = isMobile ? 16.0 : 24.0;
    // En escritorio la caja (y lo que la acompaña) ocupa el 85 % del ancho; en móvil, todo
    Widget wide(Widget child) =>
        isMobile ? child : Center(child: FractionallySizedBox(widthFactor: 0.85, child: child));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Arriba el encabezado; al centro, las ideas que se alternan (o los conflictos al escribir)
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) => SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.symmetric(horizontal: hPad),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: c.maxHeight),
                child: IntrinsicHeight(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // En móvil, con conflictos, el encabezado cede su lugar al aviso
                      if (!(isMobile && hasConflicts)) ...[
                      SizedBox(height: isMobile ? 12 : 28),
                      Center(
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [OhtliColors.stormyTeal, OhtliColors.xoconostle],
                            ),
                          ),
                          child: const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 22),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text('Cuéntanos tu viaje', textAlign: TextAlign.center, style: OhtliUi.title(size: isMobile ? 28 : 36)),
                      const SizedBox(height: 8),
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: Text(
                            'Escríbelo como se lo contarías a alguien: qué quieres ver o comer, cuándo, desde dónde, '
                            'cómo te mueves, con quién vas y cuánto quieres gastar.',
                            textAlign: TextAlign.center,
                            style: OhtliUi.body(size: 14),
                          ),
                        ),
                      ),
                      ],
                      const Spacer(),
                      SizedBox(height: isMobile ? 20 : 24),
                      AnimatedOpacity(
                        duration: const Duration(milliseconds: 250),
                        opacity: text.isEmpty ? 1 : 0,
                        child: IgnorePointer(
                          ignoring: text.isNotEmpty,
                          child: Visibility(visible: text.isEmpty, child: wide(_buildSuggestionCards(isMobile))),
                        ),
                      ),
                      SizedBox(height: isMobile ? 20 : 24),
                      const Spacer(),
                      if (hasConflicts) ...[wide(_buildConflictsCard()), const SizedBox(height: 12)],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        // Abajo, como en un chat: aviso de IA, la caja y los controles avanzados
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 4, hPad, isMobile ? 6 : 14),
          child: wide(Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Aviso de IA (Términos, sección 6), justo arriba de la caja (abajo de la pantalla)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(Icons.info_outline_rounded, size: 14, color: OhtliColors.subtleText),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        style: OhtliUi.body(size: 11.5),
                        children: [
                          const TextSpan(
                              text: 'La IA de Ohtli puede cometer errores: verifica siempre lo que se llenó y los resultados. '
                                  'Lo que le escribes es tu responsabilidad. '),
                          TextSpan(
                            text: 'Términos',
                            style: const TextStyle(decoration: TextDecoration.underline, fontWeight: FontWeight.w600),
                            recognizer: TapGestureRecognizer()..onTap = () => web.window.open('/tyc', '_blank'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // La caja: texto con etiquetas y, abajo, los botones para agregar y el de enviar
              Hero(
                tag: kPromptHeroTag,
                flightShuttleBuilder: promptHeroShuttle,
                child: Container(
                decoration: promptBoxDecoration(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 18, 22, 6),
                      child: TextField(
                        controller: _customMoodController,
                        minLines: 3,
                        maxLines: 9,
                        maxLength: 1200,
                        autofocus: true,
                        style: GoogleFonts.inter(fontSize: 16, color: OhtliColors.onyx, height: 1.9),
                        cursorColor: OhtliColors.stormyTeal,
                        decoration: InputDecoration(
                          hintText: 'Quiero ir al Museo Soumaya el sábado en la tarde, salgo de la Roma en metro, con 400 pesos…',
                          hintStyle: GoogleFonts.inter(fontSize: 15, color: OhtliColors.subtleText),
                          border: InputBorder.none,
                          isDense: true,
                          counterText: '',
                        ),
                        onChanged: (_) => _scheduleDetect(),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 10, 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(child: _buildAddChipsBar()),
                          const SizedBox(width: 10),
                          _buildSendButton(canSend),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              ),
              _buildAdminOptionsRow(),
              SizedBox(height: isMobile ? 4 : 8),
              // Controles avanzados: discretos, al final
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 4,
                runSpacing: 2,
                children: [
                  TextButton.icon(
                    onPressed: _intentLoading
                        ? null
                        : () => setState(() {
                              _manualMode = false;
                              _currentStep = PlannerStep.startingPoint;
                            }),
                    icon: const Icon(Icons.tune_rounded, size: 16),
                    label: const Text('Formulario completo'),
                    style: TextButton.styleFrom(foregroundColor: OhtliColors.subtleText),
                  ),
                  TextButton.icon(
                    onPressed: _intentLoading
                        ? null
                        : () => setState(() {
                              _manualMode = true;
                              _currentStep = PlannerStep.startingPoint;
                            }),
                    icon: const Icon(Icons.edit_note_rounded, size: 18),
                    label: const Text('Plan a mano'),
                    style: TextButton.styleFrom(foregroundColor: OhtliColors.subtleText),
                  ),
                ],
              ),
            ],
          )),
        ),
      ],
    );
  }

  /// Botón de enviar dentro de la caja (círculo teal de la app).
  Widget _buildSendButton(bool enabled) {
    return Tooltip(
      message: 'Armar mi plan',
      child: Semantics(
        button: true,
        label: 'Armar mi plan',
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: enabled || _intentLoading ? 1 : 0.45,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: Ink(
              width: 48,
              height: 48,
              // Teal de la app (como los botones principales), con la flecha blanca en claro y oscuro
              decoration: const ShapeDecoration(shape: CircleBorder(), color: OhtliColors.stormyTeal),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: enabled ? () => _analyzeDescription() : null,
                child: Center(
                  child: _intentLoading
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                      : const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 24),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const List<(IconData, String, String)> _describeIdeas = [
    (Icons.museum_rounded, 'Sábado de museos',
        'El sábado en la tarde quiero ir al Museo Soumaya y tomar un café cerca. Salgo de la colonia Roma, en metro, con unos 400 pesos.'),
    (Icons.groups_rounded, 'Con amigos por el Centro',
        'Mañana con mis amigos, 4 lugares por el Centro: el Templo Mayor y una cantina tradicional. De 11 a 7, caminando.'),
    (Icons.pedal_bike_rounded, 'Domingo en bici',
        'Un domingo tranquilo en bici por Coyoacán: la Casa Azul, un mercado y un helado. Algo barato.'),
    (Icons.music_note_rounded, 'Noche de jazz',
        'El viernes en la noche quiero cenar en la Condesa y luego escuchar jazz en vivo. Voy en metrobús, con 600 pesos.'),
    (Icons.family_restroom_rounded, 'Con niños',
        'El domingo con mis hijos al Bosque de Chapultepec: el Papalote y un lugar para comer. Salimos a las 10 en auto.'),
    (Icons.park_rounded, 'Mañana al aire libre',
        'Una mañana tranquila en Xochimilco: trajinera, un mercado y comida típica. Sin prisa, con 500 pesos.'),
    (Icons.restaurant_rounded, 'Ruta de tacos',
        'Quiero probar tres taquerías en la Roma y la Narvarte el jueves en la noche, caminando y gastando poco.'),
    (Icons.palette_rounded, 'Arte y café',
        'El sábado, galerías en la San Rafael y un café de especialidad. Salgo de la ESCOM en metro, de 12 a 6.'),
    (Icons.cake_rounded, 'Sorpresa de cumpleaños',
        'Una sorpresa para mi pareja el domingo: desayuno bonito, el Museo Frida Kahlo y un postre. En Uber.'),
    (Icons.account_balance_rounded, 'Historia en el Centro',
        'Quiero conocer el Palacio de Bellas Artes, el Palacio Nacional y la Catedral en una tarde, a pie, con una comida a medio camino.'),
    (Icons.local_mall_rounded, 'Mercados y antojos',
        'Un recorrido por mercados: La Merced, Sonora y Jamaica, con algo de comer en cada uno. El miércoles en la mañana.'),
    (Icons.nightlife_rounded, 'Fin de semana en la Juárez',
        'El sábado en la noche: cena, un bar con terraza y un lugar para bailar en la Juárez. Regreso en taxi, con mil pesos.'),
  ];

  /// Ideas para empezar: un grupo que cambia solo cada pocos segundos (tres en escritorio, una en
  /// móvil). Las tarjetas tienen el mismo alto; con el puntero encima dejan de cambiar.
  Widget _buildSuggestionCards(bool isMobile) {
    const accents = [OhtliColors.stormyTeal, OhtliColors.xoconostle, OhtliColors.cempasuchil];
    final perPage = isMobile ? 1 : 3;
    final pages = (_describeIdeas.length / perPage).ceil();
    final page = _ideaPage % pages;
    final items = [for (var k = 0; k < perPage; k++) (page * perPage + k) % _describeIdeas.length];

    Widget card(int i, int slot) {
      final (icon, title, body) = _describeIdeas[i];
      return _IdeaCard(
        icon: icon,
        title: title,
        body: body,
        accent: accents[slot % accents.length],
        compact: isMobile,
        onTap: () {
          _customMoodController.setPlain(body);
          setState(() {});
          _detectNow();
        },
      );
    }

    final group = isMobile
        ? Column(key: ValueKey(page), children: [
            for (var k = 0; k < items.length; k++) ...[if (k > 0) const SizedBox(height: 10), card(items[k], k)],
          ])
        : IntrinsicHeight(
            key: ValueKey(page),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var k = 0; k < items.length; k++) ...[
                  if (k > 0) const SizedBox(width: 16),
                  Expanded(child: card(items[k], k)),
                ],
              ],
            ),
          );

    return MouseRegion(
      onEnter: (_) => _ideasHovered = true,
      onExit: (_) => _ideasHovered = false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('IDEAS PARA EMPEZAR', textAlign: TextAlign.center, style: OhtliUi.eyebrow(OhtliColors.subtleText)),
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 650),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween(begin: const Offset(0, 0.08), end: Offset.zero).animate(anim),
                child: child,
              ),
            ),
            child: group,
          ),
          const SizedBox(height: 14),
          // Puntos: en qué grupo va y permite saltar a otro
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var j = 0; j < pages; j++)
                GestureDetector(
                  onTap: () => setState(() => _ideaPage = j),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: j == page ? 22 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: j == page ? OhtliColors.stormyTeal : OhtliColors.cardBorder,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Icono de cada tipo de conflicto (en el aviso y en el menú de la etiqueta).
  static IconData _conflictIcon(String kind) => switch (kind) {
        'date' => Icons.event_busy_rounded,
        'schedule' => Icons.schedule_rounded,
        'budget' || 'over_budget' => Icons.payments_outlined,
        'places_count' => Icons.pin_outlined,
        'limit_both' => Icons.balance_rounded,
        'place_not_found' || 'origin' || 'destination' => Icons.wrong_location_outlined,
        'surprise' => Icons.card_giftcard_rounded,
        _ => Icons.error_outline_rounded,
      };

  /// Conflictos de la descripción: se avisan antes de avanzar; se pueden resolver o ignorar.
  Widget _buildConflictsCard() {
    // Todo en una lista: lugares de inicio/final que no están en el mapa y los conflictos del texto
    final items = <(IconData, String, List<(String, IconData, VoidCallback)>)>[
      for (final (kind, query) in _endpointIssues)
        (
          _conflictIcon(kind),
          'No encontramos «$query» en el mapa.',
          [
            (
              kind == 'origin' ? 'Elegir el inicio en el mapa' : 'Elegir el final en el mapa',
              Icons.add_location_alt_rounded,
              () {
                final idx = _customMoodController.chips.indexWhere((c) => c.kind == kind);
                _addEndpointChip(kind, initialQuery: query, replaceIndex: idx >= 0 ? idx : null);
              }
            ),
          ]
        ),
      for (final c in _liveConflicts) (_conflictIcon(c.kind), c.message, _conflictActions(c)),
    ];
    final n = items.length;
    return Container(
      decoration: BoxDecoration(
        color: OhtliColors.cardBg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: OhtliColors.warning.withValues(alpha: 0.35)),
        boxShadow: [BoxShadow(color: OhtliColors.warning.withValues(alpha: 0.10), blurRadius: 24, offset: const Offset(0, 8))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Encabezado con franja cálida
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                OhtliColors.warning.withValues(alpha: 0.16),
                OhtliColors.warning.withValues(alpha: 0.04),
              ]),
            ),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: OhtliColors.warning.withValues(alpha: 0.18), shape: BoxShape.circle),
                child: const Icon(Icons.priority_high_rounded, size: 19, color: OhtliColors.warning),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Antes de armar tu plan',
                      style: GoogleFonts.inter(fontSize: 14.5, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
                  Text(n == 1 ? 'Hay una cosa que no cuadra en tu descripción.' : 'Hay $n cosas que no cuadran en tu descripción.',
                      style: OhtliUi.body(size: 12)),
                ]),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Column(children: [
              for (var k = 0; k < items.length; k++) ...[
                if (k > 0) const SizedBox(height: 8),
                _conflictTile(items[k].$1, items[k].$2, items[k].$3),
              ],
            ]),
          ),
          // Pie: seguir sin resolver
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 12, 12),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 6,
              children: [
                Text('Si lo dejas así, lo tomamos tal como lo escribiste.', style: OhtliUi.body(size: 12)),
                OutlinedButton.icon(
                  onPressed: _intentLoading ? null : () => _analyzeDescription(ignoreConflicts: true),
                  icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                  label: const Text('Continuar de todos modos'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: OhtliColors.accentText,
                    side: BorderSide(color: OhtliColors.accentText.withValues(alpha: 0.4)),
                    shape: const StadiumBorder(),
                    textStyle: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Un conflicto: icono, qué pasa y cómo resolverlo (la primera acción resalta; omitir y quitar, discretas).
  Widget _conflictTile(IconData icon, String message, List<(String, IconData, VoidCallback)> actions) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 8),
      decoration: BoxDecoration(
        color: OhtliColors.warning.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: OhtliColors.warning.withValues(alpha: 0.14)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 18, color: OhtliColors.warning),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(message, style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w600, color: OhtliColors.onyx, height: 1.35)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (var j = 0; j < actions.length; j++)
                _conflictActionButton(actions[j], primary: j == 0 && !_isQuietAction(actions[j].$1)),
            ]),
          ]),
        ),
      ]),
    );
  }

  static bool _isQuietAction(String label) => label == 'Omitir' || label == 'Quitar';

  Widget _conflictActionButton((String, IconData, VoidCallback) a, {required bool primary}) {
    final (label, icon, action) = a;
    final onPressed = _intentLoading ? null : action;
    final text = GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700);
    if (primary) {
      return FilledButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 15),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: OhtliColors.stormyTeal,
          foregroundColor: Colors.white,
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          textStyle: text,
        ),
      );
    }
    final quiet = _isQuietAction(label);
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 15),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: quiet ? OhtliColors.subtleText : OhtliColors.accentText,
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        textStyle: text,
      ),
    );
  }

  // ==========================================
  // Botones para agregar etiquetas y modales
  // ==========================================
  Widget _buildAddChipsBar() {
    // Los botones de lo que ya está en el texto desaparecen; «Lugar», «Amigos» y «Evitar» admiten varios.
    final has = {for (final c in _customMoodController.chips) c.kind};
    final limit = has.contains('budget') || has.contains('places_count');
    PromptChip pinned(String kind, String text, String label, IconData icon) =>
        PromptChip(kind: kind, text: text, label: label, icon: icon, pinned: true);
    // Por secciones: Ruta, Cuándo, Plan y Con quién. Cada una es un menú desplegable (una sección sin
    // opciones no se muestra).
    final sections = <(String, IconData, List<(IconData, String, VoidCallback)>)>[
      ('Ruta', Icons.route_rounded, [
        (Icons.add_location_alt_rounded, 'Lugar', _addPlaceChip),
        if (!has.contains('origin')) (Icons.trip_origin_rounded, 'Inicio', () => _addEndpointChip('origin')),
        if (!has.contains('destination') && !has.contains('round_trip'))
          (Icons.flag_rounded, 'Final', () => _addEndpointChip('destination')),
        if (!has.contains('round_trip') && !has.contains('open_route') && !has.contains('destination'))
          (Icons.sync_rounded, 'Ida y vuelta',
              () => _placeChip(pinned('round_trip', 'ida y vuelta', 'Ida y vuelta', Icons.sync_rounded), null)),
        // Abierta: termina donde acabe la última parada (o en el final, si se elige)
        if (!has.contains('round_trip') && !has.contains('open_route'))
          (Icons.east_rounded, 'Abierta',
              () => _placeChip(pinned('open_route', 'sin regresar al inicio', 'Ruta abierta', Icons.east_rounded), null)),
        if (!has.contains('zone')) (Icons.explore_rounded, 'Zona', _addZoneChip),
        if (!has.contains('transport')) (Icons.directions_rounded, 'Medio', _addTransportChip),
      ]),
      ('Cuándo', Icons.event_rounded, [
        if (!has.contains('date')) (Icons.event_rounded, 'Fecha', _addDateChip),
        if (!has.contains('schedule')) (Icons.schedule_rounded, 'Horario', _addScheduleChip),
        if (!has.contains('pace')) (Icons.speed_rounded, 'Ritmo', _addPaceChip),
      ]),
      ('Plan', Icons.payments_outlined, [
        if (!limit) (Icons.payments_outlined, 'Presupuesto', _addBudgetChip),
        if (!limit) (Icons.pin_outlined, 'Nº lugares', _addPlacesCountChip),
        if (!has.contains('saving'))
          (Icons.savings_outlined, 'Ahorro',
              () => _placeChip(pinned('saving', 'gastando poco', 'Modo ahorro', Icons.savings_outlined), null)),
        (Icons.block_rounded, 'Evitar', _addAvoidChip),
      ]),
      // Capas urbanas del motor (core/urban_layers.py): dónde está el lugar, no qué es
      ('Entorno', Icons.layers_rounded, [
        for (final (key, icon, label, words) in _urbanLayers)
          if (!_customMoodController.chips.any((c) => c.kind == 'layer' && c.data?['layer'] == key))
            (icon, label, () => _placeChip(PromptChip(kind: 'layer', text: words, label: label, icon: icon, pinned: true,
                data: {'layer': key}), null)),
      ]),
      ('Con quién', Icons.groups_rounded, [
        (Icons.group_add_rounded, 'Amigos', _addFriendsChip),
        if (!has.contains('surprise')) (Icons.card_giftcard_rounded, 'Sorpresa', _addSurpriseChip),
        if (!has.contains('kids'))
          (Icons.child_care_rounded, 'Van niños',
              () => _placeChip(pinned('kids', 'con niños', 'Van niños', Icons.child_care_rounded), null)),
        if (!has.contains('accessibility'))
          (Icons.accessible_rounded, 'Accesibilidad',
              () => _placeChip(pinned('accessibility', 'accesible', 'Accesibilidad', Icons.accessible_rounded), null)),
      ]),
      // Solo el administrador: todas las opciones, estrategias y herramientas del Agente Evaluador
      if (isSuperUser())
        ('Admin', Icons.admin_panel_settings_rounded, [
          for (final o in _adminOptionSpecs) (o.$1, o.$2, () => _pickAdminOption(o)),
        ]),
    ];
    final label = GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: OhtliColors.accentText);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (title, icon, items) in sections)
          if (items.isNotEmpty)
            // Menú desplegable: se cierra al elegir o al tocar fuera, se acomoda dentro de la pantalla
            // y se usa con teclado (flechas, Enter, Esc)
            MenuAnchor(
              childFocusNode: _menuFocus.putIfAbsent(title, () => FocusNode(debugLabel: 'menu $title')),
              style: MenuStyle(
                backgroundColor: WidgetStatePropertyAll(OhtliColors.cardBg),
                shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
              ),
              menuChildren: [
                for (final (n, (itemIcon, itemLabel, action)) in items.indexed)
                  MenuItemButton(
                    focusNode: n == 0 ? _menuFirstItem.putIfAbsent(title, () => FocusNode(debugLabel: 'menu $title 1')) : null,
                    leadingIcon: Icon(itemIcon, size: 18, color: OhtliColors.accentText),
                    onPressed: _intentLoading ? null : action,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Text(itemLabel, style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx)),
                    ),
                  ),
              ],
              builder: (context, controller, _) => Material(
                color: OhtliColors.stormyTeal.withValues(alpha: controller.isOpen ? 0.16 : 0.07),
                shape: const StadiumBorder(),
                child: InkWell(
                  focusNode: _menuFocus[title],
                  customBorder: const StadiumBorder(),
                  onTap: _intentLoading
                      ? null
                      : () {
                          // El foco pasa al botón del grupo: así las flechas recorren el menú y Esc lo cierra
                          _menuFocus[title]?.requestFocus();
                          if (controller.isOpen) {
                            controller.close();
                          } else {
                            controller.open();
                            WidgetsBinding.instance.addPostFrameCallback((_) => _menuFirstItem[title]?.requestFocus());
                          }
                        },
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(icon, size: 15, color: OhtliColors.accentText),
                      const SizedBox(width: 5),
                      Text(title, style: label),
                      Icon(controller.isOpen ? Icons.arrow_drop_up_rounded : Icons.arrow_drop_down_rounded,
                          size: 20, color: OhtliColors.accentText),
                    ]),
                  ),
                ),
              ),
            ),
      ],
    );
  }

  /// Menú de una etiqueta: dejarla como texto (sus palabras se quedan, pero no se aplican),
  /// cambiar el punto en el mapa o quitarla con sus palabras.
  /// Qué se puede hacer con una etiqueta, además de dejarla como texto o quitarla: corregirla con su
  /// selector (reemplaza la misma etiqueta) o completarla.
  List<(String, IconData, VoidCallback)> _chipEditActions(int i, PromptChip chip) {
    PromptChip pinned(String kind, String text, String label, IconData icon) =>
        PromptChip(kind: kind, text: text, label: label, icon: icon, pinned: true);
    final name = chip.data?['name']?.toString() ?? chip.text;
    return switch (chip.kind) {
      'origin' => [('Cambiar el inicio en el mapa', Icons.edit_location_alt_rounded, () => _addEndpointChip('origin', initialQuery: name, replaceIndex: i))],
      'destination' => [('Cambiar el final en el mapa', Icons.edit_location_alt_rounded, () => _addEndpointChip('destination', initialQuery: name, replaceIndex: i))],
      'place' => [
          ('Cambiar por otro lugar', Icons.swap_horiz_rounded, () => _addPlaceChip(replaceIndex: i)),
          ('Agregar otro lugar', Icons.add_location_alt_outlined, () => _addPlaceChip()),
        ],
      'place_not_found' => [('Buscar el lugar', Icons.search_rounded, () => _addPlaceChip(replaceIndex: i, initialQuery: chip.text))],
      'date' => [('Cambiar la fecha', Icons.event_rounded, () => _addDateChip(replaceIndex: i))],
      'schedule' => [('Cambiar el horario', Icons.schedule_rounded, () => _addScheduleChip(replaceIndex: i))],
      'budget' => [('Cambiar el presupuesto', Icons.payments_outlined, () => _addBudgetChip(replaceIndex: i))],
      'saving' => [('Poner un presupuesto', Icons.payments_outlined, () => _addBudgetChip(replaceIndex: i))],
      'places_count' => [('Cambiar cuántos lugares', Icons.pin_outlined, () => _addPlacesCountChip(replaceIndex: i))],
      'transport' => [('Cambiar cómo te mueves', Icons.directions_rounded, () => _addTransportChip(replaceIndex: i))],
      'zone' => [('Cambiar la zona', Icons.map_outlined, () => _addZoneChip(replaceIndex: i))],
      'pace' => [('Cambiar el ritmo', Icons.speed_rounded, () => _addPaceChip(replaceIndex: i))],
      'surprise' => [('Cambiar para quién es', Icons.card_giftcard_rounded, () => _addSurpriseChip(replaceIndex: i))],
      'friend' || 'companions' => [('Agregar amigos', Icons.group_add_rounded, () => _addFriendsChip())],
      'avoid' => [('Evitar algo más', Icons.block_rounded, () => _addAvoidChip())],
      'round_trip' => [
          ('Cambiar a ruta abierta', Icons.east_rounded,
              () => _placeChip(pinned('open_route', 'sin regresar al inicio', 'Ruta abierta', Icons.east_rounded), i)),
        ],
      'open_route' => [
          ('Cambiar a ida y vuelta', Icons.sync_rounded,
              () => _placeChip(pinned('round_trip', 'ida y vuelta', 'Ida y vuelta', Icons.sync_rounded), i)),
        ],
      _ => const [],
    };
  }

  /// Menú de una etiqueta: si tiene conflicto, primero qué pasa y cómo resolverlo; luego cambiarla,
  /// dejarla como texto o quitarla.
  Future<void> _onChipTap(int index, PromptChip chip, Offset at) async {
    _PromptConflict? conflict;
    for (final c in _liveConflicts) {
      if (_conflictChipIndex(c) == index) {
        conflict = c;
        break;
      }
    }
    // Acciones: las del conflicto (sin omitir/quitar, que van al final) y las de la etiqueta
    final actions = <(String, IconData, VoidCallback)>[
      if (conflict != null) ..._conflictActions(conflict).where((a) => !_isQuietAction(a.$1)),
    ];
    for (final a in _chipEditActions(index, chip)) {
      // Sin repetir lo que ya ofrece el conflicto (mismo selector, otro nombre)
      if (!actions.any((b) => b.$2 == a.$2 || b.$1.toLowerCase() == a.$1.toLowerCase())) actions.add(a);
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final choice = await showMenu<Object>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy + 8, at.dx + 1, at.dy + 9),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      constraints: const BoxConstraints(minWidth: 260, maxWidth: 320),
      items: [
        PopupMenuItem(
          enabled: false,
          height: 34,
          child: Row(children: [
            Icon(chip.icon, size: 16, color: OhtliColors.accentText),
            const SizedBox(width: 8),
            Expanded(
              child: Text(chip.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
            ),
          ]),
        ),
        if (conflict != null)
          PopupMenuItem(
            enabled: false,
            height: 0,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                color: OhtliColors.warning.withValues(alpha: dark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(_conflictIcon(conflict.kind), size: 15, color: OhtliColors.warning),
                const SizedBox(width: 8),
                Expanded(child: Text(conflict.message, style: OhtliUi.body(size: 12))),
              ]),
            ),
          ),
        for (var k = 0; k < actions.length; k++)
          PopupMenuItem(
            value: k,
            height: 40,
            child: Row(children: [
              Icon(actions[k].$2, size: 18, color: OhtliColors.accentText),
              const SizedBox(width: 12),
              Expanded(
                child: Text(actions[k].$1,
                    style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
              ),
            ]),
          ),
        if (actions.isNotEmpty) const PopupMenuDivider(height: 8),
        PopupMenuItem(
          value: 'text',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.text_fields_rounded, color: OhtliColors.subtleText),
            title: const Text('Dejar como texto'),
            subtitle: const Text('Las palabras siguen contando como parte de tu intención'),
          ),
        ),
        PopupMenuItem(
          value: 'remove',
          height: 40,
          child: Row(children: [
            Icon(Icons.close_rounded, size: 18, color: OhtliColors.subtleText),
            const SizedBox(width: 12),
            Text('Quitar con sus palabras', style: GoogleFonts.inter(fontSize: 13.5, color: OhtliColors.onyx)),
          ]),
        ),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice is int) {
      actions[choice].$3();
      return;
    }
    // La etiqueta pudo moverse mientras el menú estaba abierto (detección en curso): se busca otra vez
    var i = index;
    if (i >= _customMoodController.chips.length || _customMoodController.chips[i].text != chip.text) {
      i = _customMoodController.chips.indexWhere((c) => c.kind == chip.kind && c.text == chip.text);
      if (i < 0) return;
    }
    switch (choice) {
      case 'text':
        if (chip.kind == 'place' && chip.poiId != null) {
          _dismissedPlaceIds.add(chip.poiId!);
          _requiredPlaces.removeWhere((p) => p.poiId == chip.poiId);
        }
        _customMoodController.unchip(i);
        _scheduleDetect();
      case 'remove':
        _customMoodController.removeChipAt(i);
        _scheduleDetect();
    }
  }

  /// Indicaciones paso a paso (Ohtli y Google Maps): opción del formulario, desactivada por defecto.
  /// Al activarla se muestra el aviso del servicio externo.
  Widget _buildDirectionsToggle() {
    return OhtliSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _wantsDirections,
        activeThumbColor: OhtliColors.stormyTeal,
        secondary: Icon(Icons.turn_right_rounded, color: OhtliColors.accentText),
        title: Text('Indicaciones paso a paso',
            style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
        subtitle: Text('De cada traslado: una ruta de Ohtli y otra de Google Maps (servicio externo). Sin ellas por defecto.',
            style: OhtliUi.body(size: 12)),
        onChanged: (v) {
          setState(() => _wantsDirections = v);
          if (v) _showDirectionsNotice();
        },
      ),
    );
  }

  /// La primera vez que aparece la etiqueta «Con indicaciones»: aviso de que parte del paso a paso
  /// lo ofrece un servicio externo (Google Maps).
  Future<void> _maybeShowDirectionsNotice() async {
    if (_directionsNoticeShown || !mounted) return;
    if (!_customMoodController.chips.any((c) => c.kind == 'directions')) return;
    await _showDirectionsNotice();
  }

  Future<void> _showDirectionsNotice() async {
    if (_directionsNoticeShown || !mounted) return;
    _directionsNoticeShown = true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.turn_right_rounded, color: OhtliColors.stormyTeal),
        title: Text('Indicaciones de un servicio externo', style: GoogleFonts.outfit(fontWeight: FontWeight.w800)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            'Cada traslado trae una ruta de Ohtli, hecha con datos abiertos (OpenStreetMap y el GTFS de la CDMX), '
            'y otra de Google Maps, un servicio externo a Ohtli, mientras haya consultas disponibles en el mes. '
            'Ninguna refleja siempre obras, cierres, cambios en el transporte o situaciones de riesgo, y Ohtli no '
            'controla la información de terceros. Revisa el camino antes de salir y durante el recorrido.',
            style: OhtliUi.body(size: 14),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Entendido')),
        ],
      ),
    );
  }

  void _insertPinned(PromptChip chip) {
    _customMoodController.insertChip(chip);
    _scheduleDetect();
  }

  Future<T?> _sheet<T>(String title, Widget Function(BuildContext, StateSetter) body) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: OhtliColors.cloudDancer,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8, maxWidth: 640),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(width: 40, height: 4, decoration: BoxDecoration(color: OhtliColors.cardBorder, borderRadius: BorderRadius.circular(2))),
                ),
                const SizedBox(height: 14),
                Text(title, style: OhtliUi.title(size: 20)),
                const SizedBox(height: 14),
                Flexible(child: body(ctx, setSheet)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// «+ Lugar»: busca en el catálogo y agrega el lugar como parada obligatoria.
  Future<void> _addPlaceChip({int? replaceIndex, String? initialQuery}) async {
    final ctrl = TextEditingController(text: initialQuery ?? '');
    var results = <PlaceHit>[];
    var loading = false;
    Timer? debounce;
    if ((initialQuery ?? '').trim().length >= 2) {
      results = await searchCatalogPlaces(initialQuery!, near: _selectedOriginCoords);
      if (!mounted) return;
    }
    final picked = await _sheet<PlaceHit>('¿Qué lugar no te quieres perder?', (ctx, setSheet) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'Museo, parque, restaurante…',
            prefixIcon: const Icon(Icons.search_rounded),
            filled: true,
            fillColor: OhtliColors.cardBg,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide.none),
          ),
          onChanged: (v) {
            debounce?.cancel();
            debounce = Timer(const Duration(milliseconds: 300), () async {
              setSheet(() => loading = true);
              final r = await searchCatalogPlaces(v, near: _selectedOriginCoords);
              if (ctx.mounted && ctrl.text == v) {
                setSheet(() {
                  results = r;
                  loading = false;
                });
              }
            });
          },
        ),
        const SizedBox(height: 10),
        if (loading) const LinearProgressIndicator(minHeight: 2, color: OhtliColors.stormyTeal),
        Flexible(
          child: ListView(shrinkWrap: true, children: [
            for (final p in results)
              ListTile(
                // Sin foto propia, un ícono (no la foto de otro lugar de su categoría)
                leading: CircleAvatar(
                  backgroundColor: OhtliColors.stormyTeal.withValues(alpha: 0.15),
                  backgroundImage: (p.photoUrl ?? '').isNotEmpty ? NetworkImage(p.photoUrl!) : null,
                  child: (p.photoUrl ?? '').isNotEmpty ? null : const Icon(Icons.place_rounded, size: 20, color: OhtliColors.stormyTeal),
                ),
                title: Text(p.name, style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
                subtitle: Text([if (p.alcaldia != null) p.alcaldia!, if (p.category != null) p.category!].join(' · ')),
                onTap: () => Navigator.of(ctx).pop(p),
              ),
            if (!loading && results.isEmpty && ctrl.text.trim().length >= 2)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text('No encontramos ese lugar en el catálogo.', style: OhtliUi.body(size: 13)),
              ),
          ]),
        ),
      ]);
    });
    debounce?.cancel();
    if (picked == null || !mounted) return;
    _placeChip(PromptChip(
      kind: 'place', text: picked.name, label: picked.name, icon: Icons.place_rounded,
      photoUrl: picked.photoUrl,
      poiId: picked.poiId, pinned: true, data: {'poi_id': picked.poiId, 'name': picked.name},
    ), replaceIndex);
  }

  /// «+ Inicio» / «+ Final»: tus direcciones, Google Places o crear la dirección en el mapa.
  Future<void> _addEndpointChip(String kind, {String? initialQuery, int? replaceIndex}) async {
    final isOrigin = kind == 'origin';
    final ctrl = TextEditingController(text: initialQuery ?? '');
    final saved = [
      for (final a in _userSavedAddresses)
        if (a['lat'] is num && a['lng'] is num)
          (name: (a['customName'] ?? a['street'] ?? 'Mi dirección').toString(),
              lat: (a['lat'] as num).toDouble(), lng: (a['lng'] as num).toDouble()),
    ];
    final picked = await _sheet<({String name, double lat, double lng})>(
      isOrigin ? '¿Dónde empiezas?' : '¿Dónde terminas?',
      (ctx, setSheet) => SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          PlaceSearchField(
            controller: ctrl,
            onSelected: (name, lat, lng) => Navigator.of(ctx).pop((name: name, lat: lat, lng: lng)),
            onCleared: () {},
          ),
          if (saved.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('TUS DIRECCIONES', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final a in saved)
                ActionChip(
                  avatar: const Icon(Icons.home_rounded, size: 16),
                  label: Text(a.name),
                  onPressed: () => Navigator.of(ctx).pop(a),
                ),
            ]),
          ],
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () async {
              final created = await _createAddressOnMap(isOrigin: isOrigin, suggestedName: ctrl.text.trim());
              if (created != null && ctx.mounted) Navigator.of(ctx).pop(created);
            },
            icon: const Icon(Icons.add_location_alt_rounded),
            label: const Text('¿No aparece? Créala en el mapa'),
            style: OutlinedButton.styleFrom(foregroundColor: OhtliColors.accentText, shape: const StadiumBorder()),
          ),
        ]),
      ),
    );
    if (picked == null || !mounted) return;
    final chip = PromptChip(
      kind: kind,
      text: replaceIndex != null ? _customMoodController.chips[replaceIndex].text : (isOrigin ? 'salgo de ${picked.name}' : 'termino en ${picked.name}'),
      label: '${isOrigin ? 'Inicio' : 'Final'} · ${picked.name}',
      icon: isOrigin ? Icons.trip_origin_rounded : Icons.flag_rounded,
      pinned: true,
      data: {'name': picked.name, 'lat': picked.lat, 'lng': picked.lng},
    );
    if (replaceIndex != null) {
      // Reemplaza la etiqueta detectada (mismas palabras) por la fija con coordenadas
      _customMoodController.replaceChip(replaceIndex, chip);
      setState(() => _endpointIssues.removeWhere((e) => e.$1 == kind));
      _scheduleDetect();
    } else {
      _insertPinned(chip);
    }
  }

  /// Modal con el mapa (pin arrastrable) para crear una dirección que Google no encuentra.
  /// Si la persona le pone nombre, se guarda también en «Tus direcciones».
  Future<({String name, double lat, double lng})?> _createAddressOnMap({required bool isOrigin, String suggestedName = ''}) async {
    Map<String, dynamic>? result;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 760),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: AddressPickerWidget(
              initialAddress: suggestedName.isEmpty ? null : {'customName': suggestedName},
              title: isOrigin ? 'Crear punto de inicio' : 'Crear punto final',
              saveLabel: 'Usar esta dirección',
              existingNames: [for (final a in _userSavedAddresses) (a['customName'] ?? '').toString()],
              onSave: (addr) {
                result = addr;
                Navigator.of(ctx).pop();
              },
              onCancel: () => Navigator.of(ctx).pop(),
            ),
          ),
        ),
      ),
    );
    final r = result;
    if (r == null || r['lat'] is! num || r['lng'] is! num) return null;
    final name = (r['customName']?.toString().trim().isNotEmpty ?? false)
        ? r['customName'].toString().trim()
        : [r['street'], r['suburb']].where((x) => (x ?? '').toString().trim().isNotEmpty).join(', ');
    final user = FirebaseAuth.instance.currentUser;
    if (user != null && (r['customName']?.toString().trim().isNotEmpty ?? false)) {
      try {
        final list = [..._userSavedAddresses, r];
        await UserPrivateData.save(user.uid, {'addresses': list});
        if (mounted) setState(() => _userSavedAddresses = list);
      } catch (e) {
        debugPrint('[Planner] no se guardó la dirección: $e');
      }
    }
    return (name: name.isEmpty ? 'Punto en el mapa' : name, lat: (r['lat'] as num).toDouble(), lng: (r['lng'] as num).toDouble());
  }

  static const List<String> _weekdaysLong = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
  static const List<String> _monthsLong = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto',
    'septiembre', 'octubre', 'noviembre', 'diciembre'];

  Future<void> _addDateChip({int? replaceIndex}) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _selectedTravelDate.isBefore(now) ? now : _selectedTravelDate,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
      helpText: '¿Qué día vas?',
    );
    if (d == null || !mounted) return;
    _placeChip(PromptChip(
      kind: 'date', text: 'el ${_weekdaysLong[d.weekday - 1]} ${d.day} de ${_monthsLong[d.month - 1]}',
      label: _shortDate(d), icon: Icons.event_rounded, pinned: true,
      data: {'date': DateTime(d.year, d.month, d.day, 12).toIso8601String()},
    ), replaceIndex);
  }

  Future<void> _addScheduleChip({int? replaceIndex}) async {
    final picked = await _sheet<(TimeOfDay, TimeOfDay)>('¿En qué horario?', (ctx, setSheet) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final p in _schedulePresets)
              ListTile(
                leading: const Icon(Icons.schedule_rounded),
                title: Text(p.$1),
                onTap: () => Navigator.of(ctx).pop((p.$2, p.$3)),
              ),
            ListTile(
              leading: const Icon(Icons.edit_calendar_rounded),
              title: const Text('Otro horario'),
              onTap: () async {
                final a = await showTimePicker(context: ctx, initialTime: const TimeOfDay(hour: 10, minute: 0), helpText: '¿A qué hora empiezas?');
                if (a == null || !ctx.mounted) return;
                final b = await showTimePicker(context: ctx, initialTime: _addMinutes(a, 6 * 60), helpText: '¿A qué hora terminas?');
                if (b == null || !ctx.mounted) return;
                Navigator.of(ctx).pop((a, b));
              },
            ),
          ],
        ));
    if (picked == null || !mounted) return;
    final (a, b) = picked;
    _placeChip(PromptChip(
      kind: 'schedule', text: 'de ${_fmtTime(a)} a ${_fmtTime(b)}', label: '${_fmtTime(a)} a ${_fmtTime(b)}',
      icon: Icons.schedule_rounded, pinned: true, warning: b.hour * 60 + b.minute <= a.hour * 60 + a.minute,
      data: {'start': _fmtTime(a), 'end': _fmtTime(b)},
    ), replaceIndex);
  }

  Future<void> _addBudgetChip({int? replaceIndex}) async {
    final ctrl = TextEditingController(text: _budgetMxn.toStringAsFixed(0));
    final value = await _sheet<double>('¿Cuánto quieres gastar por persona?', (ctx, setSheet) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              decoration: InputDecoration(prefixText: '\$ ', suffixText: 'MXN', filled: true, fillColor: OhtliColors.cardBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none)),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: OhtliPrimaryButton(
                label: 'Agregar',
                icon: Icons.check_rounded,
                onPressed: () {
                  final v = double.tryParse(ctrl.text);
                  if (v != null && v > 0) Navigator.of(ctx).pop(v);
                },
              ),
            ),
          ],
        ));
    if (value == null || !mounted) return;
    _placeChip(PromptChip(
      kind: 'budget', text: 'con \$${value.toStringAsFixed(0)}', label: '\$${value.toStringAsFixed(0)}',
      icon: Icons.payments_outlined, pinned: true, data: {'budget': value},
    ), replaceIndex);
  }

  Future<void> _addPlacesCountChip({int? replaceIndex}) async {
    var n = _maxPlaces;
    final value = await _sheet<int>('¿Cuántos lugares quieres visitar?', (ctx, setSheet) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton.filledTonal(onPressed: n > 2 ? () => setSheet(() => n--) : null, icon: const Icon(Icons.remove_rounded)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text('$n', style: GoogleFonts.outfit(fontSize: 34, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
              ),
              IconButton.filledTonal(onPressed: n < 8 ? () => setSheet(() => n++) : null, icon: const Icon(Icons.add_rounded)),
            ]),
            // Igual que en el formulario: más de 4 es posible, solo con este aviso
            if (n > 4) ...[
              const SizedBox(height: 10),
              _plannerNote(Icons.info_outline_rounded, 'Más de 4 lugares puede restar precisión a la recomendación.'),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: OhtliPrimaryButton(label: 'Agregar', icon: Icons.check_rounded, onPressed: () => Navigator.of(ctx).pop(n)),
            ),
          ],
        ));
    if (value == null || !mounted) return;
    _placeChip(PromptChip(
      kind: 'places_count', text: '$value lugares', label: '$value lugares', icon: Icons.place_outlined,
      pinned: true, data: {'places': value},
    ), replaceIndex);
  }

  static const Map<String, String> _modePhrases = {
    'walking': 'a pie', 'bike': 'en bici', 'transit': 'en metro', 'mixto': 'caminando y en transporte público',
    'taxi': 'en taxi', 'car': 'en auto',
  };

  Future<void> _addTransportChip({int? replaceIndex}) async {
    final mode = await _sheet<PlannerMode>('¿Cómo te mueves?', (ctx, setSheet) => Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in kPlannerModes)
            OhtliChoiceChip(label: m.label, icon: m.icon, selected: false, onTap: () => Navigator.of(ctx).pop(m)),
        ]));
    if (mode == null || !mounted) return;
    _placeChip(PromptChip(
      kind: 'transport', text: _modePhrases[mode.id] ?? mode.label, label: mode.label, icon: mode.icon,
      pinned: true, data: {'mode': mode.id},
    ), replaceIndex);
  }

  Widget _friendAvatar(FriendOption f) => CircleAvatar(
        backgroundImage: f.photoUrl != null ? NetworkImage(f.photoUrl!) : null,
        child: f.photoUrl == null ? Text(f.initials) : null,
      );

  Future<void> _addFriendsChip() async {
    await _loadFriendOptions();
    if (!mounted) return;
    final chosen = <String>{};
    final ok = await _sheet<bool>('¿Con quién vas?', (ctx, setSheet) {
      final list = _friendOptions ?? const <FriendOption>[];
      return Column(mainAxisSize: MainAxisSize.min, children: [
        if (list.isEmpty) Text('Aún no tienes amigos en Ohtli.', style: OhtliUi.body(size: 13)),
        Flexible(
          child: ListView(shrinkWrap: true, children: [
            for (final f in list)
              CheckboxListTile(
                value: chosen.contains(f.uid),
                onChanged: (v) => setSheet(() => v == true ? chosen.add(f.uid) : chosen.remove(f.uid)),
                secondary: _friendAvatar(f),
                title: Text(f.name),
                activeColor: OhtliColors.stormyTeal,
              ),
          ]),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: OhtliPrimaryButton(label: 'Agregar', icon: Icons.check_rounded, onPressed: chosen.isEmpty ? null : () => Navigator.of(ctx).pop(true)),
        ),
      ]);
    });
    if (ok != true || !mounted) return;
    for (final f in (_friendOptions ?? const <FriendOption>[]).where((f) => chosen.contains(f.uid))) {
      final first = f.name.split(' ').first;
      _customMoodController.insertChip(PromptChip(
        kind: 'friend', text: 'con $first', label: first, icon: Icons.person_rounded, photoUrl: f.photoUrl,
        friendUid: f.uid, pinned: true, data: {'uid': f.uid},
      ));
    }
    _scheduleDetect();
  }

  /// «+ Sorpresa»: solo para mejores amigos mutuos (los demás aparecen sin poder elegirse).
  Future<void> _addSurpriseChip({int? replaceIndex}) async {
    await _loadFriendOptions();
    if (!mounted) return;
    final f = await _sheet<FriendOption>('¿Para quién es la sorpresa?', (ctx, setSheet) {
      final list = _friendOptions ?? const <FriendOption>[];
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Solo se puede preparar una sorpresa para un mejor amigo mutuo.', style: OhtliUi.body(size: 13)),
        const SizedBox(height: 8),
        Flexible(
          child: ListView(shrinkWrap: true, children: [
            for (final f in list)
              ListTile(
                enabled: f.isMutualCloseFriend,
                leading: _friendAvatar(f),
                title: Text(f.name),
                subtitle: Text(f.isMutualCloseFriend ? 'Mejor amigo mutuo' : 'No es mejor amigo mutuo'),
                onTap: () => Navigator.of(ctx).pop(f),
              ),
          ]),
        ),
      ]);
    });
    if (f == null || !mounted) return;
    final first = f.name.split(' ').first;
    _placeChip(PromptChip(
      kind: 'surprise', text: 'sorpresa para $first', label: 'Sorpresa · $first', icon: Icons.card_giftcard_rounded,
      photoUrl: f.photoUrl, friendUid: f.uid, pinned: true, data: {'uid': f.uid},
    ), replaceIndex);
  }

  /// Capas urbanas (claves de core/urban_layers.py del motor): pueblo originario, junto a un mercado
  /// público, con áreas verdes cerca y zona patrimonial (3+ inmuebles del INAH o el INBAL).
  static const List<(String, IconData, String, String)> _urbanLayers = [
    ('pueblo_originario', Icons.diversity_3_rounded, 'Pueblo originario', 'en un pueblo originario'),
    ('mercado', Icons.storefront_rounded, 'Junto a un mercado', 'junto a un mercado'),
    ('area_verde', Icons.park_rounded, 'Con áreas verdes', 'con áreas verdes cerca'),
    ('patrimonio', Icons.account_balance_rounded, 'Zona patrimonial', 'en zona patrimonial'),
  ];

  // Zonas de core/zonas.py del motor (mismos nombres)
  static const List<String> _zones = [
    'Centro Histórico', 'Coyoacán', 'San Ángel', 'Roma', 'Condesa', 'Polanco', 'Chapultepec', 'Reforma / Juárez',
    'Santa María la Ribera', 'Tlatelolco', 'Xochimilco', 'Tlalpan', 'Del Valle / Narvarte', 'Basílica de Guadalupe',
    'Ciudad Universitaria', 'Azcapotzalco',
  ];

  /// Opciones del Agente Evaluador para el grupo «Admin»: ícono, nombre, clave del motor
  /// (ItineraryRequest.admin_options) y valores posibles. Deben coincidir con ADMIN_OPTIONS del motor.
  static const List<(IconData, String, String, List<(String, Object)>)> _adminOptionSpecs = [
    // Modo del viaje: «Anónimo» ignora el gusto de todos los involucrados (también su historial y
    // retroalimentación); «Autodescubrimiento» usa solo tus gustos e ignora la intención del texto.
    (Icons.theater_comedy_rounded, 'Modo del viaje', 'trip_mode', [('Anónimo', 'anonimo'), ('Autodescubrimiento', 'autodescubrimiento')]),
    (Icons.radar_rounded, 'Radio de búsqueda', 'radius_km', [('2 km', 2.0), ('4 km', 4.0), ('6 km', 6.0), ('10 km', 10.0), ('15 km', 15.0)]),
    (Icons.filter_list_rounded, 'Candidatos por afinidad', 'top_k', [('24', 24), ('36', 36), ('60', 60), ('90', 90)]),
    (Icons.travel_explore_rounded, 'Cosecha del Recolector', 'a2a_harvest', [('Activada', true), ('Desactivada', false)]),
    (Icons.person_search_rounded, 'Ajuste personal (RF-12)', 'personal_feedback', [('Activado', true), ('Desactivado', false)]),
    (Icons.psychology_rounded, 'Intención con Gemini', 'intent_llm', [('Gemini y reglas', true), ('Solo reglas', false)]),
    (Icons.alt_route_rounded, 'Política del Generador', 'policy_arm',
        [('Estándar', 'estandar'), ('Compacta', 'compacta'), ('Temática', 'tematica'), ('Variada', 'variada')]),
    (Icons.fact_check_rounded, 'Correcciones del Evaluador', 'max_corrections', [('Sin revisión', 0), ('1', 1), ('2', 2), ('3', 3)]),
    (Icons.explore_rounded, 'Mínimo en la zona pedida', 'zone_share_min', [('50 %', 0.5), ('60 %', 0.6), ('80 %', 0.8), ('100 %', 1.0)]),
    // Interruptores para comparar el sistema con y sin cada pieza. Las corridas con cualquier
    // opción de administrador son experimentos: no entrenan el aprendizaje de los agentes.
    (Icons.casino_rounded, 'Exploración del Evaluador', 'explore', [('Activada', true), ('Desactivada', false)]),
    (Icons.school_rounded, 'Aprendido del Crítico', 'learned', [('Usarlo', true), ('Ignorarlo', false)]),
    (Icons.auto_fix_high_rounded, 'Libre criterio y hábitos', 'free_criteria', [('Activado', true), ('Desactivado', false)]),
  ];

  String _adminLabel(String key, Object value) {
    final spec = _adminOptionSpecs.firstWhere((o) => o.$3 == key);
    final choice = spec.$4.where((c) => c.$2 == value).firstOrNull;
    return '${spec.$2}: ${choice?.$1 ?? value}';
  }

  /// Elige el valor de una opción de administrador (o la quita).
  Future<void> _pickAdminOption((IconData, String, String, List<(String, Object)>) spec) async {
    final (icon, label, key, choices) = spec;
    final picked = await _sheet<Object>(label, (ctx, setSheet) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Opción del Agente Evaluador (solo administrador).', style: OhtliUi.body(size: 12.5)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (cl, cv) in choices)
                OhtliChoiceChip(label: cl, icon: icon, selected: _adminOptions[key] == cv, onTap: () => Navigator.of(ctx).pop(cv)),
              if (_adminOptions.containsKey(key))
                OhtliChoiceChip(label: 'Como venga', icon: Icons.restart_alt_rounded, selected: false,
                    onTap: () => Navigator.of(ctx).pop(const _AdminReset())),
            ]),
          ],
        ));
    if (picked == null || !mounted) return;
    setState(() {
      if (picked is _AdminReset) {
        _adminOptions.remove(key);
      } else {
        _adminOptions[key] = picked;
      }
    });
  }

  /// Lo que el administrador fijó, bajo la caja: se quita con su ×.
  Widget _buildAdminOptionsRow() {
    if (!isSuperUser() || _adminOptions.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(spacing: 6, runSpacing: 6, children: [
        for (final e in _adminOptions.entries)
          InputChip(
            avatar: Icon(Icons.admin_panel_settings_rounded, size: 15, color: OhtliColors.accentText),
            label: Text(_adminLabel(e.key, e.value)),
            labelStyle: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: OhtliColors.accentText),
            backgroundColor: OhtliColors.stormyTeal.withValues(alpha: 0.08),
            side: BorderSide(color: OhtliColors.stormyTeal.withValues(alpha: 0.3)),
            shape: const StadiumBorder(),
            visualDensity: VisualDensity.compact,
            deleteIcon: const Icon(Icons.close_rounded, size: 14),
            onDeleted: () => setState(() => _adminOptions.remove(e.key)),
          ),
      ]),
    );
  }

  /// «Zona»: cualquier colonia, alcaldía o código postal de la CDMX (buscador de OpenStreetMap),
  /// o una de las zonas conocidas con un toque. La etiqueta guarda el centro y el radio.
  Future<void> _addZoneChip({int? replaceIndex}) async {
    final ctrl = TextEditingController();
    Timer? debounce;
    var results = <ZoneResult>[];
    var searching = false;
    var searchedFor = '';
    final pick = await _sheet<Object>('¿A qué zona quieres ir?', (ctx, setSheet) {
      void runSearch(String q) {
        debounce?.cancel();
        if (q.trim().length < 3) {
          setSheet(() {
            results = [];
            searching = false;
            searchedFor = '';
          });
          return;
        }
        setSheet(() => searching = true);
        debounce = Timer(const Duration(milliseconds: 500), () async {
          final r = await ZoneSearch.search(q);
          if (!ctx.mounted || ctrl.text != q) return;
          setSheet(() {
            results = r;
            searching = false;
            searchedFor = q.trim();
          });
        });
      }

      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Cualquier colonia, alcaldía o código postal de la CDMX. Saldrás de tu punto de inicio y los '
                'lugares se buscan en esa zona.', style: OhtliUi.body(size: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: runSearch,
              style: GoogleFonts.inter(fontSize: 15, color: OhtliColors.onyx),
              decoration: InputDecoration(
                hintText: 'Ej. Doctores, Iztapalapa, 06700…',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: searching
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : null,
                filled: true,
                fillColor: OhtliColors.cardBg,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: OhtliColors.cardBorder)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: OhtliColors.cardBorder)),
              ),
            ),
            if (results.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: OhtliColors.cardBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: OhtliColors.cardBorder),
                ),
                child: Column(children: [
                  for (var k = 0; k < results.length; k++) ...[
                    if (k > 0) Divider(height: 1, color: OhtliColors.cardBorder),
                    ListTile(
                      leading: Icon(
                        switch (results[k].kind) {
                          'CP' => Icons.markunread_mailbox_outlined,
                          'Alcaldía' => Icons.account_balance_outlined,
                          _ => Icons.location_city_rounded,
                        },
                        color: OhtliColors.accentText,
                      ),
                      title: Text(results[k].name,
                          style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
                      subtitle: Text('${results[k].kind} · ${results[k].detail}', style: OhtliUi.body(size: 12)),
                      onTap: () => Navigator.of(ctx).pop(results[k]),
                    ),
                  ],
                ]),
              ),
            ] else if (!searching && searchedFor.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('No encontramos «$searchedFor» en la CDMX. Prueba con el nombre de la colonia, la alcaldía o el código postal.',
                  style: OhtliUi.body(size: 12.5)),
            ],
            const SizedBox(height: 16),
            Text('ZONAS POPULARES', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final z in _zones)
                OhtliChoiceChip(label: z, icon: Icons.explore_rounded, selected: z == _zoneName, onTap: () => Navigator.of(ctx).pop(z)),
            ]),
          ],
        ),
      );
    });
    debounce?.cancel();
    ctrl.dispose();
    if (pick == null || !mounted) return;
    if (pick is ZoneResult) {
      final text = switch (pick.kind) {
        'CP' => 'en el código postal ${pick.name.replaceFirst('CP ', '')}',
        'Alcaldía' => 'en la alcaldía ${pick.name}',
        _ => 'en la colonia ${pick.name}',
      };
      _placeChip(PromptChip(kind: 'zone', text: text, label: 'Zona · ${pick.name}', icon: Icons.explore_rounded,
          pinned: true, value: pick.name, data: pick.toData()), replaceIndex);
      return;
    }
    final z = pick as String;
    _placeChip(PromptChip(kind: 'zone', text: 'en la zona de $z', label: 'Zona · $z', icon: Icons.explore_rounded,
        pinned: true, value: z, data: {'zone': z}), replaceIndex);
  }

  static const List<(String, String, List<String>)> _avoidOptions = [
    ('Iglesias', 'iglesias', ['place_of_worship']),
    ('Museos', 'museos', ['museum']),
    ('Bares y cantinas', 'bares y cantinas', ['bar', 'pub', 'cantina', 'pulqueria']),
    ('Antros', 'antros', ['nightclub']),
    ('Mercados', 'mercados', ['marketplace']),
    ('Parques', 'parques', ['park', 'garden']),
    ('Comida rápida', 'comida rápida', ['fast_food']),
  ];

  /// «+ Evitar»: categorías que no quieres en el plan («sin iglesias»).
  Future<void> _addAvoidChip() async {
    final chosen = <int>{};
    final ok = await _sheet<bool>('¿Qué prefieres evitar?', (ctx, setSheet) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (var i = 0; i < _avoidOptions.length; i++)
                OhtliChoiceChip(
                  label: _avoidOptions[i].$1,
                  icon: Icons.block_rounded,
                  selected: chosen.contains(i),
                  onTap: () => setSheet(() => chosen.contains(i) ? chosen.remove(i) : chosen.add(i)),
                ),
            ]),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: OhtliPrimaryButton(label: 'Agregar', icon: Icons.check_rounded, onPressed: chosen.isEmpty ? null : () => Navigator.of(ctx).pop(true)),
            ),
          ],
        ));
    if (ok != true || !mounted) return;
    for (final i in chosen) {
      final (label, words, cats) = _avoidOptions[i];
      _customMoodController.insertChip(PromptChip(kind: 'avoid', text: 'sin $words', label: 'Sin ${label.toLowerCase()}',
          icon: Icons.block_rounded, pinned: true, data: {'categories': cats}));
    }
    _scheduleDetect();
  }

  /// «+ Ritmo»: cuánto tiempo en cada lugar (relajado = 25 % más; intenso = 20 % menos).
  Future<void> _addPaceChip({int? replaceIndex}) async {
    const paces = [('Relajado', 'con calma', 1.25), ('Normal', 'a ritmo normal', 1.0), ('Intenso', 'aprovechando el día', 0.8)];
    final p = await _sheet<(String, String, double)>('¿A qué ritmo?', (ctx, setSheet) => Wrap(spacing: 8, runSpacing: 8, children: [
          for (final p in paces)
            OhtliChoiceChip(label: p.$1, icon: Icons.speed_rounded, selected: _stayFactor == p.$3, onTap: () => Navigator.of(ctx).pop(p)),
        ]));
    if (p == null || !mounted) return;
    _placeChip(PromptChip(kind: 'pace', text: p.$2, label: 'Ritmo ${p.$1.toLowerCase()}', icon: Icons.speed_rounded,
        pinned: true, data: {'stay_factor': p.$3}), replaceIndex);
  }

  /// Lo que la persona fijó con botones manda sobre lo que se leyó del texto.
  void _applyPinnedChips() {
    // Se recalculan desde las etiquetas actuales (si se quitó una, ya no aplica)
    _avoidCategories.clear();
    _stayFactor = null;
    // Niños y silla de ruedas: si los puso una etiqueta y ya no está, dejan de aplicar
    final chipKinds = {for (final c in _customMoodController.chips) c.kind};
    if (_kidsByChip && !chipKinds.contains('kids')) _withKids = false;
    if (_accessibilityByChip && !chipKinds.contains('accessibility')) _accessibility = null;
    _kidsByChip = chipKinds.contains('kids');
    _layers
      ..clear()
      ..addAll([
        for (final c in _customMoodController.chips)
          if (c.kind == 'layer' && (c.data?['layer'] ?? c.value) != null) (c.data?['layer'] ?? c.value).toString(),
      ]);
    _accessibilityByChip = chipKinds.contains('accessibility');
    if (_accessibilityByChip) {
      _accessibility = true;
      _accessibilityTouched = true;
    }
    for (final c in _customMoodController.chips.where((c) => c.pinned)) {
      final d = c.data ?? const {};
      switch (c.kind) {
        case 'origin':
          _selectedOriginName = d['name'].toString();
          _selectedOriginCoords = {'lat': (d['lat'] as num).toDouble(), 'lng': (d['lng'] as num).toDouble()};
          _originSearchController.text = _selectedOriginName;
          _prefilled.add('origin');
          if (_selectedTopology == 'radio' && _openEnds == 'libre') _openEnds = 'inicio';
          if (_selectedTopology == 'radio' && _openEnds == 'fin') _openEnds = 'ambos';
        case 'destination':
          _destinationName = d['name'].toString();
          _destinationCoords = {'lat': (d['lat'] as num).toDouble(), 'lng': (d['lng'] as num).toDouble()};
          _destinationSearchController.text = _destinationName;
          _selectedTopology = 'radio';
          _openEnds = _selectedOriginCoords != null ? 'ambos' : 'fin';
          _prefilled.add('destination');
        case 'place':
          final id = d['poi_id']?.toString();
          if (id != null && !_requiredPlaces.any((p) => p.poiId == id)) {
            _requiredPlaces.add(RequiredPlace(id, d['name']?.toString() ?? c.label));
          }
          _dismissedPlaceIds.remove(id);
        case 'date':
          final dt = DateTime.tryParse(d['date']?.toString() ?? '');
          if (dt != null) {
            _selectedTravelDate = dt;
            _dateChosen = true;
            _prefilled.add('travel_date');
          }
        case 'schedule':
          _startTime = _parseHm(d['start']?.toString());
          _endTime = _parseHm(d['end']?.toString());
          if (_scheduleSet) _prefilled.add('schedule');
        case 'budget':
          _limitBy = 'budget';
          _budgetMxn = (d['budget'] as num).toDouble();
          _budgetController.text = _budgetMxn.toStringAsFixed(0);
          _budgetTouched = true;
          _prefilled.add('limit');
        case 'places_count':
          _limitBy = 'places';
          _maxPlaces = (d['places'] as num).toInt().clamp(2, 8);
          _prefilled.add('limit');
        case 'transport':
          _selectedTransportMode = d['mode'].toString();
          _transportModeTouched = true;
          _prefilled.add('transport_mode');
        case 'avoid':
          _avoidCategories.addAll([for (final x in (d['categories'] as List? ?? const [])) x.toString()]);
        case 'pace':
          _stayFactor = (d['stay_factor'] as num?)?.toDouble();
        case 'kids':
          _withKids = true;
        case 'saving':
          _budgetStrategy = 'ahorro';
        case 'round_trip':
          _selectedTopology = 'anillo';
        case 'open_route':
          _selectedTopology = 'radio';
          if (_destinationCoords == null) _openEnds = _selectedOriginCoords != null ? 'inicio' : 'libre';
      }
    }
    // «Ruta abierta» escrita en el texto (no del menú) también cuenta
    if (_customMoodController.chips.any((c) => c.kind == 'open_route' && !c.pinned)) {
      _selectedTopology = 'radio';
      if (_destinationCoords == null) _openEnds = _selectedOriginCoords != null ? 'inicio' : 'libre';
    }
    // Evitar, ritmo, niños y ahorro también cuando vienen del texto (no solo de un botón)
    for (final c in _customMoodController.chips.where((c) => !c.pinned)) {
      switch (c.kind) {
        case 'avoid':
          _avoidCategories.addAll([for (final x in (c.value as List? ?? const [])) x.toString()]);
        case 'pace':
          _stayFactor = (c.value as num?)?.toDouble();
        case 'kids':
          _withKids = true;
      }
    }
    // Zona: la de la etiqueta (del texto o del botón); el motor busca ahí y sale del inicio hacia ella
    final zoneChip = _customMoodController.chips.where((c) => c.kind == 'zone').firstOrNull;
    _zoneName = zoneChip == null ? null : (zoneChip.data?['zone'] ?? zoneChip.value)?.toString();
    final zc = zoneChip?.data?['center'];
    _zoneCenter = zc is Map && zc['lat'] is num && zc['lng'] is num
        ? {'lat': (zc['lat'] as num).toDouble(), 'lng': (zc['lng'] as num).toDouble()}
        : null;
    _zoneRadiusKm = _zoneCenter == null ? null : (zoneChip?.data?['radius_km'] as num?)?.toDouble();
  }

  /// Etiqueta del conflicto: la que ocupa su tramo del texto o, sin tramo, la de su tipo.
  int? _conflictChipIndex(_PromptConflict c) {
    final ranges = _customMoodController.chipRanges;
    if (c.start != null && c.end != null) {
      for (var i = 0; i < ranges.length; i++) {
        if (ranges[i].$1 < c.end! && ranges[i].$2 > c.start!) return i;
      }
    }
    final byKind = {'over_budget': 'place', 'surprise': 'surprise'}[c.kind] ?? c.kind;
    final i = _customMoodController.chips.indexWhere((x) => x.kind == byKind);
    return i >= 0 ? i : null;
  }

  /// Cómo resolver cada conflicto: corregirlo con su selector (reemplaza la etiqueta), omitirlo
  /// (las palabras se quedan como texto) o quitarlo con sus palabras.
  List<(String, IconData, VoidCallback)> _conflictActions(_PromptConflict c) {
    // Presupuesto y número de lugares a la vez: quedarse con uno (se quita la otra etiqueta)
    if (c.kind == 'limit_both') {
      void drop(String kind) {
        final j = _customMoodController.chips.indexWhere((x) => x.kind == kind);
        if (j >= 0) _customMoodController.removeChipAt(j);
        _scheduleDetect();
      }
      final places = _customMoodController.chips.where((x) => x.kind == 'places_count').firstOrNull;
      final budget = _customMoodController.chips.where((x) => x.kind == 'budget').firstOrNull;
      return [
        ('Quedarme con ${budget?.label ?? 'el presupuesto'}', Icons.payments_outlined, () => drop('places_count')),
        ('Quedarme con ${places?.label ?? 'los lugares'}', Icons.pin_outlined, () => drop('budget')),
      ];
    }
    final i = _conflictChipIndex(c);
    final fix = switch (c.kind) {
      'budget' => ('Cambiar presupuesto', Icons.payments_outlined, () => _addBudgetChip(replaceIndex: i)),
      'over_budget' => (
          'Cambiar presupuesto',
          Icons.payments_outlined,
          () {
            final b = _customMoodController.chips.indexWhere((x) => x.kind == 'budget');
            _addBudgetChip(replaceIndex: b >= 0 ? b : null);
          }
        ),
      'places_count' => ('Elegir cuántos', Icons.pin_outlined, () => _addPlacesCountChip(replaceIndex: i)),
      'date' => ('Elegir fecha', Icons.event_rounded, () => _addDateChip(replaceIndex: i)),
      'schedule' => ('Elegir horario', Icons.schedule_rounded, () => _addScheduleChip(replaceIndex: i)),
      'place_not_found' => (
          'Buscar el lugar',
          Icons.search_rounded,
          () => _addPlaceChip(replaceIndex: i, initialQuery: i != null ? _customMoodController.chips[i].text : null)
        ),
      'surprise' => ('Elegir a mi mejor amigo', Icons.card_giftcard_rounded, () => _addSurpriseChip(replaceIndex: i)),
      _ => null,
    };
    return [
      ?fix,
      if (i != null)
        ('Omitir', Icons.text_fields_rounded, () {
          final chip = _customMoodController.chips[i];
          if (chip.kind == 'place' && chip.poiId != null) {
            _dismissedPlaceIds.add(chip.poiId!);
            _requiredPlaces.removeWhere((p) => p.poiId == chip.poiId);
          }
          _customMoodController.unchip(i);
          _scheduleDetect();
        }),
      if (i != null)
        ('Quitar', Icons.close_rounded, () {
          _customMoodController.removeChipAt(i);
          _scheduleDetect();
        }),
    ];
  }

  /// Pone una etiqueta de un selector: reemplaza la indicada (al corregir un conflicto) o la
  /// inserta donde está el cursor.
  void _placeChip(PromptChip chip, int? replaceIndex) {
    if (replaceIndex != null && replaceIndex >= 0 && replaceIndex < _customMoodController.chips.length) {
      _customMoodController.replaceChip(replaceIndex, chip);
      _scheduleDetect();
    } else {
      _insertPinned(chip);
    }
  }

  void _scheduleDetect() {
    setState(() {});
    _detectTimer?.cancel();
    _detectTimer = Timer(const Duration(milliseconds: 800), _detectNow);
  }

  /// Detección rápida (reglas y catálogo, sin Gemini) para ir marcando etiquetas.
  Future<void> _detectNow() async {
    final plain = _customMoodController.plainText;
    final seq = ++_detectSeq;
    if (plain.trim().length < 3) {
      setState(() {
        _liveConflicts = [];
        _readingInterests = null;
      });
      return;
    }
    setState(() => _detecting = true);
    final it = await TripIntentService.interpret(plain, near: _selectedOriginCoords, fast: true);
    if (!mounted) return;
    if (seq == _detectSeq) setState(() => _detecting = false);
    if (seq != _detectSeq || plain != _customMoodController.plainText) return;
    _applyDetection(plain, it);
  }

  /// Etiquetas en el texto y conflictos: lo que detectó el motor más los amigos y la sorpresa,
  /// que se buscan aquí con la lista de amigos de la persona.
  void _applyDetection(String plain, TripIntent? it) {
    final spans = <(int, int, PromptChip Function(String), int)>[]; // inicio, fin, etiqueta, prioridad
    final conflicts = <_PromptConflict>[];
    final serverConflicts = it?.conflicts ?? const <IntentConflict>[];
    bool hasConflictAt(int a, int b) =>
        serverConflicts.any((c) => c.start != null && c.end != null && c.start! < b && c.end! > a);
    for (final sp in it?.spans ?? const <IntentSpan>[]) {
      if (sp.end > plain.length) continue;
      final warn = sp.kind == 'place_not_found' || sp.notFound || hasConflictAt(sp.start, sp.end);
      spans.add((sp.start, sp.end, (t) => _chipForSpan(sp, t, warn), 1));
    }
    conflicts.addAll([
      for (final c in serverConflicts)
        if (c.start == null || c.end == null || c.end! > plain.length ||
            !_customMoodController.isDismissedConflictText(plain.substring(c.start!, c.end!)))
          _PromptConflict(c.kind, c.message, start: c.start, end: c.end),
    ]);

    // Amigos por nombre: la destinataria de la sorpresa y los acompañantes (prompt_people.dart)
    final people = detectPeople(plain, _friendOptions ?? const <FriendOption>[],
        ignored: (a, b, kind) => _customMoodController.isDismissedConflict(kind, plain.substring(a, b)));
    for (final mf in people.friends) {
      final f = mf.friend;
      spans.add((mf.start, mf.end, (t) => PromptChip(
            kind: 'friend', text: t, label: f.name.split(' ').first, icon: Icons.person_rounded,
            photoUrl: f.photoUrl, friendUid: f.uid, warning: people.warnFor(mf)), 2));
    }
    // Indicaciones paso a paso («con indicaciones», «paso a paso», «cómo llegar»)
    final directions = RegExp(r'\b(con |y |quiero )?(indicaciones( paso a paso)?|paso a paso|como llegar)\b')
        .firstMatch(_fold(plain));
    if (directions != null) {
      spans.add((directions.start, directions.end, (t) => PromptChip(
            kind: 'directions', text: t, label: 'Con indicaciones', icon: Icons.turn_right_rounded), 2));
    }
    final word = people.surpriseWord;
    if (word != null) {
      spans.add((word.$1, word.$2, (t) => PromptChip(
            kind: 'surprise', text: t, label: 'Sorpresa', icon: Icons.card_giftcard_rounded,
            warning: !people.surpriseValid), 2));
    }
    conflicts.addAll([for (final m in people.conflicts) _PromptConflict('surprise', m)]);

    // Sin traslapes: gana el más largo; a igual largo, amigos y sorpresa sobre el motor
    spans.sort((a, b) {
      final l = (b.$2 - b.$1).compareTo(a.$2 - a.$1);
      return l != 0 ? l : b.$4.compareTo(a.$4);
    });
    final kept = <(int, int, PromptChip Function(String), int)>[];
    for (final sp in spans) {
      if (kept.every((k) => sp.$2 <= k.$1 || sp.$1 >= k.$2)) kept.add(sp);
    }
    _customMoodController.applySpans([for (final k in kept) DetectedSpan(k.$1, k.$2, k.$3)]);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowDirectionsNotice());
    setState(() {
      _liveConflicts = conflicts;
      _people = people;
      _readingInterests = it?.interests;
      _readingInterestsText = plain;
      if (_customMoodController.chips.any((c) => c.kind == 'directions')) _wantsDirections = true;
      final kinds = {for (final c in _customMoodController.chips) if (!c.pinned) c.kind};
      _endpointIssues = [for (final e in _endpointIssues) if (kinds.contains(e.$1)) e];
    });
  }

  /// Foto redonda de un lugar: solo la suya si el catálogo la tiene (sin ella, el ícono del chip).
  String? _chipPhoto(IntentSpan sp) {
    final own = sp.photoUrl;
    return own != null && own.isNotEmpty ? own : null;
  }

  PromptChip _chipForSpan(IntentSpan sp, String text, bool warning) {
    final v = sp.value;
    switch (sp.kind) {
      case 'place':
        return PromptChip(kind: 'place', text: text, label: sp.name ?? text, icon: Icons.place_rounded,
            photoUrl: _chipPhoto(sp), poiId: sp.poiId, warning: warning);
      case 'place_not_found':
        return PromptChip(kind: 'place_not_found', text: text, label: text, icon: Icons.search_off_rounded, warning: true);
      case 'origin':
        return PromptChip(kind: 'origin', text: text, label: 'Inicio · ${sp.name ?? text}', icon: Icons.trip_origin_rounded,
            photoUrl: _chipPhoto(sp), warning: warning);
      case 'destination':
        return PromptChip(kind: 'destination', text: text, label: 'Final · ${sp.name ?? text}', icon: Icons.flag_rounded,
            photoUrl: _chipPhoto(sp), warning: warning);
      case 'budget':
        final n = (v as num?)?.round() ?? 0;
        return PromptChip(kind: 'budget', text: text, label: n < 0 ? '-\$${-n}' : '\$$n', icon: Icons.payments_outlined,
            value: v, warning: warning);
      case 'places_count':
        return PromptChip(kind: 'places_count', text: text, label: '$v lugares', icon: Icons.place_outlined, warning: warning);
      case 'saving':
        return PromptChip(kind: 'saving', text: text, label: 'Modo ahorro', icon: Icons.savings_outlined, warning: warning);
      case 'date':
        final d = DateTime.tryParse(v?.toString() ?? '');
        return PromptChip(kind: 'date', text: text, label: d != null ? _shortDate(d) : text, icon: Icons.event_rounded,
            warning: warning);
      case 'schedule':
        final m = v is Map ? v : const {};
        final a = m['start']?.toString();
        final b = m['end']?.toString();
        return PromptChip(kind: 'schedule', text: text, label: a == null ? text : (b != null ? '$a a $b' : 'Desde $a'), icon: Icons.schedule_rounded,
            warning: warning);
      case 'transport':
        final mode = kPlannerModes.where((x) => x.id == v?.toString()).firstOrNull;
        return PromptChip(kind: 'transport', text: text, label: mode?.label ?? text, icon: mode?.icon ?? Icons.directions_rounded,
            warning: warning);
      case 'zone':
        // Zona a la que quiere ir («al zócalo»): el motor busca ahí aunque el inicio esté lejos
        // Colonia, alcaldía o CP: el motor manda su centro y radio
        return PromptChip(kind: 'zone', text: text, label: 'Zona · ${sp.name ?? text}', icon: Icons.explore_rounded,
            value: sp.value, warning: warning, data: sp.data == null ? null : {'zone': sp.name ?? text, ...sp.data!});
      case 'kids':
        return PromptChip(kind: 'kids', text: text, label: 'Van niños', icon: Icons.child_care_rounded, value: true, warning: warning);
      case 'layer':
        final layer = _urbanLayers.where((l) => l.$1 == v?.toString()).firstOrNull;
        return PromptChip(kind: 'layer', text: text, label: layer?.$3 ?? text, icon: layer?.$2 ?? Icons.layers_rounded,
            value: v, data: {'layer': v?.toString()}, warning: warning);
      case 'accessibility':
        return PromptChip(kind: 'accessibility', text: text, label: 'Accesibilidad', icon: Icons.accessible_rounded,
            value: true, warning: warning);
      case 'pace':
        final f = (v as num?)?.toDouble() ?? 1.0;
        return PromptChip(kind: 'pace', text: text, label: f > 1 ? 'Ritmo relajado' : (f < 1 ? 'Ritmo intenso' : 'Ritmo normal'),
            icon: Icons.speed_rounded, value: f, warning: warning);
      case 'avoid':
        return PromptChip(kind: 'avoid', text: text, label: text[0].toUpperCase() + text.substring(1), icon: Icons.block_rounded,
            value: v, warning: warning);
      case 'round_trip':
        return PromptChip(kind: 'round_trip', text: text, label: 'Ida y vuelta', icon: Icons.sync_rounded, warning: warning);
      case 'open_route':
        return PromptChip(kind: 'open_route', text: text, label: 'Ruta abierta', icon: Icons.east_rounded, warning: warning);
      case 'companions':
        final solo = v?.toString() == 'solo';
        return PromptChip(kind: 'companions', text: text, label: solo ? 'Solo yo' : 'Con amigos',
            icon: solo ? Icons.person_rounded : Icons.groups_rounded, warning: warning);
      default:
        return PromptChip(kind: sp.kind, text: text, label: text, icon: Icons.label_outline_rounded, warning: warning);
    }
  }

  Future<void> _analyzeDescription({bool ignoreConflicts = false}) async {
    final text = _customMoodController.plainText.trim();
    if (text.length < 3) return;
    _detectTimer?.cancel();
    setState(() => _intentLoading = true);
    final read = await TripIntentService.interpret(text, near: _selectedOriginCoords);
    if (!mounted) return;
    // Lo dejado como texto sigue siendo parte de la intención (categorías, tono, datos); solo los
    // conflictos que se dejaron como texto se omiten
    final intent = read?.withoutKinds(_customMoodController.dismissedConflictKinds);
    if (intent == null) {
      setState(() {
        _intentLoading = false;
        _currentStep = PlannerStep.startingPoint;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('No pudimos leer tu descripción ahora. Llena el formulario; tu texto se usa como estilo del día.',
            style: GoogleFonts.inter()),
        backgroundColor: OhtliColors.warning,
      ));
      return;
    }
    // La lectura completa (con Gemini) puede encontrar más conflictos: se avisan antes de avanzar
    if (_customMoodController.plainText.trim() == text) _applyDetection(_customMoodController.plainText, read);
    if (_liveConflicts.isNotEmpty && !ignoreConflicts) {
      setState(() => _intentLoading = false);
      return;
    }
    await _applyIntent(intent);
    if (!mounted) return;
    setState(_applyPinnedChips);
    if (_endpointIssues.isNotEmpty && !ignoreConflicts) {
      setState(() => _intentLoading = false);
      return;
    }
    // Amigos y sorpresa detectados en el texto (una sorpresa no posible se omite)
    setState(() {
      final people = _people;
      _surpriseCompanionIds.clear();
      if (people.surpriseValid) {
        // Sorpresa: el motor promedia solo organizador y destinataria; los acompañantes se
        // invitan al crear el viaje como coautores (sin votación) y la destinataria no.
        _companions = 'sorpresa';
        _surpriseTargetId = people.targets.first.uid;
        _invitedIds.clear();
        _surpriseCompanionIds.addAll(people.companions.map((f) => f.uid).where((u) => u != _surpriseTargetId));
      } else if (people.companions.isNotEmpty) {
        // Sin sorpresa (o una sorpresa no posible que se omitió): viaje con amigos
        _companions = 'amigos';
        _surpriseTargetId = null;
        _invitedIds
          ..clear()
          ..addAll(people.companions.map((f) => f.uid));
      } else if (people.isSurprise) {
        _companions = 'solo';
        _surpriseTargetId = null;
      }
      _intentLoading = false;
      _askFields = _computeAskFields(intent);
      _showAllDetail = false;
    });
    if (_companions == 'amigos') _loadFriendOptions();
    if (_askFields.isEmpty && _completeReady) {
      // Nada que preguntar: directo a calcular
      if (_isAiGroup) {
        setState(() => _currentStep = PlannerStep.complete);
      } else {
        _launchBlackboardJob();
      }
      return;
    }
    setState(() => _currentStep = PlannerStep.complete);
  }

  /// Prellena el formulario con lo que se leyó. Lo que la persona no dijo se queda como estaba.
  Future<void> _applyIntent(TripIntent it) async {
    final filled = <String>{};
    setState(() {
      final mode = it.transportMode;
      if (mode != null && kPlannerModes.any((m) => m.id == mode)) {
        _selectedTransportMode = mode;
        _transportModeTouched = true;
        filled.add('transport_mode');
      }
      if (it.limitBy == 'places' && it.maxPlaces != null) {
        _limitBy = 'places';
        _maxPlaces = it.maxPlaces!.clamp(2, 8);
        filled.add('limit');
      } else if (it.budget != null) {
        _limitBy = 'budget';
        _budgetMxn = it.budget!;
        _budgetController.text = it.budget!.toStringAsFixed(0);
        _budgetTouched = true;
        filled.add('limit');
      }
      if (it.budgetStrategy == 'ahorro') {
        _budgetStrategy = 'ahorro';
        filled.add('budget_strategy');
      }
      if (it.travelDate != null) {
        _selectedTravelDate = it.travelDate!;
        _dateChosen = true;
        filled.add('travel_date');
      }
      final st = _parseHm(it.startTime);
      if (st != null) {
        _startTime = st;
        _endTime = _parseHm(it.endTime) ?? _addMinutes(st, 6 * 60);
        filled.add('schedule');
      }
      if (it.companions == 'amigos' || it.companions == 'solo') {
        _companions = it.companions!;
        filled.add('companions');
      }
      if (it.roundTrip != null || it.destination != null) filled.add('shape');
      final hasOrigin = it.origin != null || _selectedOriginCoords != null;
      if (it.roundTrip == true) {
        _selectedTopology = 'anillo';
      } else if (it.destination != null) {
        _selectedTopology = 'radio';
        _openEnds = it.origin != null ? 'ambos' : 'fin';
      } else if (!hasOrigin) {
        // No dijo dónde empieza: no se le pregunta; se empieza en la primera parada
        _selectedTopology = 'radio';
        _openEnds = 'libre';
      } else if (it.roundTrip == false) {
        _selectedTopology = 'radio';
        _openEnds = 'inicio';
      }
      _requiredPlaces
        ..clear()
        ..addAll(it.places.where((p) => !_dismissedPlaceIds.contains(p.poiId)));
      _placesNotFound = it.placesNotFound;
      final named = {for (final p in it.places) p.poiId};
      _placesToConfirm = [
        for (final pc in it.placesToConfirm)
          if (!pc.ids.any(named.contains)) pc,
      ];
      for (final pc in _placesToConfirm) {
        final yes = _confirmAnswer(pc);
        if (yes != null && yes.isNotEmpty && !_requiredPlaces.any((p) => p.poiId == yes)) {
          _requiredPlaces.add(pc.candidates.firstWhere((c) => c.poiId == yes));
        }
      }
      _questions = usableQuestions(it.questions);
      _questionAnswers.clear();
      _questionUndo.clear();
    });
    final pinnedKinds = {for (final c in _customMoodController.chips) if (c.pinned) c.kind};
    final origin = pinnedKinds.contains('origin') ? null : await _resolveEndpoint(it.origin, _originSearchController);
    final dest = pinnedKinds.contains('destination') ? null : await _resolveEndpoint(it.destination, _destinationSearchController);
    if (!mounted) return;
    setState(() {
      _endpointIssues = [
        if (origin == null && !pinnedKinds.contains('origin') && (it.origin?.query ?? '').isNotEmpty) ('origin', it.origin!.query!),
        if (dest == null && !pinnedKinds.contains('destination') && (it.destination?.query ?? '').isNotEmpty)
          ('destination', it.destination!.query!),
      ];
      if (origin != null) {
        _selectedOriginName = origin.name;
        _selectedOriginCoords = {'lat': origin.lat, 'lng': origin.lng};
        _originSearchController.text = origin.name;
        filled.add('origin');
      }
      if (dest != null) {
        _destinationName = dest.name;
        _destinationCoords = {'lat': dest.lat, 'lng': dest.lng};
        _destinationSearchController.text = dest.name;
        filled.add('destination');
      }
      _prefilled = filled;
      _intent = it;
      _readingReviewed = false;
      _intentSnapshot = _planSignature();
    });
  }

  /// Inicio o final de la descripción: del catálogo trae coordenadas; si no, se busca con Google
  /// Places y se toma la primera sugerencia. Si no se encuentra, el texto queda en el buscador.
  Future<ResolvedPlace?> _resolveEndpoint(IntentEndpoint? e, TextEditingController controller) async {
    if (e == null) return null;
    if (e.resolved) return ResolvedPlace(e.name ?? 'Punto elegido', e.lat!, e.lng!);
    final q = (e.query ?? '').trim();
    if (q.isEmpty) return null;
    try {
      final found = await PlaceSearch.suggest(q);
      if (found.isNotEmpty) {
        final place = await PlaceSearch.resolve(found.first);
        if (place != null) return ResolvedPlace(found.first.title, place.lat, place.lng);
      }
    } catch (_) {}
    controller.text = q;
    return null;
  }

  /// Lo esencial que la descripción no dijo y se pregunta en «Solo nos falta un paso más»: la
  /// fecha (siempre la define la persona), a quién invita si habló de amigos y un punto que ella
  /// misma fijó sin ubicarlo (p. ej. «ida y vuelta» sin decir desde dónde). Lo demás (forma, medio,
  /// presupuesto, horario, punto de partida) queda a libre criterio de los agentes, con lo que la
  /// persona suele hacer; «Ver todo el detalle» lo muestra para quien quiera fijarlo.
  Set<String> _computeAskFields(TripIntent it) {
    return {
      if (_placesToConfirm.isNotEmpty) 'confirm_places',
      if (_liveQuestions.isNotEmpty) 'questions',
      if ((_fixesOrigin && _selectedOriginCoords == null) || (_fixesDestination && _destinationCoords == null)) 'endpoints',
      if (!_prefilled.contains('travel_date')) 'travel_date',
      if (_companions == 'amigos' && _invitedIds.isEmpty) 'friends',
    };
  }

  /// Lo que la persona dejó libre, para decirle que lo eligen los agentes.
  List<String> get _freeLabels {
    final p = _prefilled;
    return [
      if (!_fixesOrigin && !p.contains('origin')) 'dónde empiezas',
      if (!p.contains('transport_mode')) 'cómo te mueves',
      if (!p.contains('limit')) 'presupuesto',
      if (!p.contains('schedule')) 'horario',
    ];
  }

  /// Respuesta a «¿Te refieres a X?»: el poi_id elegido, '' si dijo que no, null si falta.
  String? _confirmAnswer(PlaceToConfirm pc) {
    for (final c in pc.candidates) {
      // Si después lo quitó de los obligatorios (etiqueta con ×), cuenta como «no».
      if (_confirmedPlaceIds.contains(c.poiId) && !_dismissedPlaceIds.contains(c.poiId)) return c.poiId;
    }
    return pc.ids.every(_dismissedPlaceIds.contains) ? '' : null;
  }

  /// [choice] null = «No»: ninguno de los candidatos es el lugar que quiso decir.
  void _answerPlaceToConfirm(PlaceToConfirm pc, RequiredPlace? choice) {
    setState(() {
      _confirmedPlaceIds.removeAll(pc.ids);
      _requiredPlaces.removeWhere((p) => pc.ids.contains(p.poiId));
      if (choice == null) {
        _dismissedPlaceIds.addAll(pc.ids);
      } else {
        _dismissedPlaceIds.removeAll(pc.ids);
        _confirmedPlaceIds.add(choice.poiId);
        _requiredPlaces.add(choice);
      }
    });
  }

  /// Preguntas de la lectura que siguen en pie: las que tienen mención, solo si el texto que se lee
  /// todavía dice eso en su tramo.
  List<IntentQuestion> get _liveQuestions {
    final text = _customMoodController.plainText.trim();
    return [for (final q in _questions) if (questionStillApplies(q, text)) q];
  }

  /// Respuesta a una pregunta de la lectura: cambia el formulario como dice la opción, y eso viaja
  /// con `lectura_id` como corrección. Cambiar de respuesta devuelve la etiqueta que quitó la anterior.
  /// «Lo corrijo en mi texto» (edit text) vuelve a la descripción, que se lee de nuevo al continuar.
  void _answerQuestion(IntentQuestion q, int index) {
    if (index < 0 || index >= q.options.length) return;
    final o = q.options[index];
    if (_questionAnswers[q.id] == index) {
      if (o.edit == 'text') setState(() => _currentStep = PlannerStep.describe);
      return;
    }
    setState(() {
      final undo = _questionUndo.remove(q.id);
      if (undo != null) {
        _dismissedTags.remove(undo.$1);
        if (undo.$2) _pickedTags.add(undo.$1);
      }
      _questionAnswers[q.id] = index;
      final roundTrip = o.fields?['round_trip'];
      if (roundTrip == true) {
        // Regresa al inicio: el final que se leyó ya no se usa (se guarda por si cambia de respuesta)
        _selectedTopology = 'anillo';
        _prefilled = {..._prefilled}..remove('destination');
      } else if (roundTrip == false) {
        _selectedTopology = 'radio';
        _openEnds = _intent?.origin != null ? 'ambos' : 'fin';
        if (_destinationCoords != null) {
          _prefilled = {..._prefilled, 'destination'};
        } else {
          _askFields = {..._askFields, 'endpoints'};
        }
      }
      final tag = o.removeInterest;
      if (tag != null && !_dismissedTags.contains(tag)) {
        _questionUndo[q.id] = (tag, _pickedTags.remove(tag));
        _dismissedTags.add(tag);
      }
      final edit = o.edit;
      if (edit == 'text') {
        _currentStep = PlannerStep.describe;
      } else if (edit != null) {
        _askFields = {..._askFields, edit};
      }
    });
  }

  Widget _buildPlacesToConfirm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, pc) in _placesToConfirm.indexed) ...[
          if (i > 0) const SizedBox(height: 10),
          OhtliSurface(
            key: ValueKey('confirm_place_$i'),
            radius: 18,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Builder(builder: (context) {
              final answer = _confirmAnswer(pc);
              final one = pc.candidates.length == 1;
              final question = one
                  ? (pc.question ?? '¿Te refieres a ${pc.candidates.first.name}?')
                  : '¿A cuál de estos lugares te refieres?';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (pc.mention.trim().isNotEmpty)
                    Text('Escribiste «${pc.mention.trim()}».', style: OhtliUi.body(size: 13)),
                  const SizedBox(height: 2),
                  Text(question,
                      style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.w700, color: OhtliColors.onyx, height: 1.25)),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in pc.candidates.take(3))
                        OhtliChoiceChip(
                          label: one ? 'Sí, ese' : c.name,
                          icon: Icons.place_outlined,
                          selected: answer == c.poiId,
                          onTap: () => _answerPlaceToConfirm(pc, c),
                        ),
                      OhtliChoiceChip(
                        label: one ? 'No' : 'Ninguno',
                        selected: answer == '',
                        onTap: () => _answerPlaceToConfirm(pc, null),
                      ),
                    ],
                  ),
                ],
              );
            }),
          ),
        ],
      ],
    );
  }

  bool get _completeReady =>
      _placesToConfirm.every((pc) => _confirmAnswer(pc) != null) &&
      _liveQuestions.every((q) => _questionAnswers.containsKey(q.id)) &&
      !_needsDate &&
      !(_fixesOrigin && _selectedOriginCoords == null) &&
      !(_fixesDestination && _destinationCoords == null) &&
      !(_companions == 'amigos' && _invitedIds.isEmpty);

  /// «Completa tu plan»: un solo paso con lo que faltó en la descripción, y a calcular.
  Widget _buildCompleteStep(bool isMobile) {
    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(text, style: OhtliUi.eyebrow(OhtliColors.subtleText)),
        );
    // «Ver todo el detalle» muestra en esta misma vista todo lo que se tomó de la descripción
    final ask = _showAllDetail
        ? {..._askFields, 'shape', 'endpoints', 'transport_mode', 'limit', 'travel_date', 'schedule'}
        : _askFields;
    final sections = <Widget>[
      if (ask.contains('confirm_places') && _placesToConfirm.isNotEmpty)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          label(_placesToConfirm.length == 1 ? 'CONFIRMA UN LUGAR' : 'CONFIRMA ESTOS LUGARES'),
          _buildPlacesToConfirm(),
        ]),
      if (ask.contains('questions') && _liveQuestions.isNotEmpty)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          label(_liveQuestions.length == 1 ? 'UNA DUDA SOBRE TU PLAN' : 'UNAS DUDAS SOBRE TU PLAN'),
          ReadingQuestionsList(questions: _liveQuestions, answers: _questionAnswers, onAnswer: _answerQuestion),
        ]),
      if (ask.contains('shape')) _buildRouteShapeSection(),
      if (ask.contains('shape') || ask.contains('endpoints')) _buildEndpointsSection(isMobile),
      if (ask.contains('transport_mode')) _buildTransportSection(),
      if (ask.contains('limit')) _buildLimitSection(),
      if (ask.contains('travel_date')) Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        label('FECHA DEL VIAJE'),
        _buildTravelDateSurface(),
      ]),
      if (ask.contains('schedule')) Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        label('HORARIO'),
        _buildScheduleSurface(),
      ]),
      if (ask.contains('friends')) Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        label('¿A QUIÉN INVITAS?'),
        _buildFriendPicker(),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() {
              _companions = 'solo';
              _invitedIds.clear();
              _askFields = {..._askFields}..remove('friends');
            }),
            child: Text('Mejor voy solo',
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: OhtliColors.accentText)),
          ),
        ),
        if (_isAiGroup) ...[
          const SizedBox(height: 12),
          label('PLAZOS DEL GRUPO'),
          _buildGroupDeadlines(),
        ],
      ]),
      if (_showAllDetail)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          label('INDICACIONES'),
          _buildDirectionsToggle(),
        ]),
      if (_showAllDetail && (_requiredPlaces.isNotEmpty || _placesNotFound.isNotEmpty))
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          label('LUGARES QUE SÍ O SÍ QUIERES VISITAR'),
          _buildRequiredPlacesSurface(),
        ]),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(child: Text('Solo nos falta un paso más', style: OhtliUi.title(size: isMobile ? 24 : 30))),
            TextButton(
              onPressed: () => setState(() => _showAllDetail = !_showAllDetail),
              style: TextButton.styleFrom(foregroundColor: OhtliColors.subtleText, padding: const EdgeInsets.symmetric(horizontal: 8)),
              child: Text(_showAllDetail ? 'Ocultar detalle' : 'Ver todo el detalle',
                  style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, decoration: TextDecoration.underline)),
            ),
          ],
        ),
        if (!_showAllDetail && _freeLabels.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('Lo que no mencionaste (${_freeLabels.join(', ')}) lo elegimos según lo que sueles hacer.',
              style: OhtliUi.body(size: 13)),
        ],
        for (final w in sections) ...[const SizedBox(height: 28), w],
        const SizedBox(height: 32),
        Align(
          alignment: Alignment.centerRight,
          child: OhtliPrimaryButton(
              label: _isAiGroup ? 'Invitar y esperar respuestas' : 'Calcular opciones de viaje',
              icon: _isAiGroup ? Icons.groups_rounded : Icons.auto_awesome_rounded,
              highlight: true,
              loading: _isAiGroup && _isSavingTrip,
              onPressed: !_completeReady
                  ? null
                  : (_isAiGroup ? (_isSavingTrip || !_groupDeadlinesFit ? null : _createAiGroup) : _launchBlackboardJob),
          ),
        ),
      ],
    );
  }

  /// Resumen arriba del formulario: qué se llenó con la descripción y qué falta revisar.
  Widget _buildIntentSummary({bool showMissing = true}) {
    final it = _intent!;
    final missing = <String>{
      for (final m in it.missing)
        if (!_prefilled.contains(m) && _missingLabels.containsKey(m)) _missingLabels[m]!,
      if (_fixesOrigin && _selectedOriginCoords == null) _missingLabels['origin']!,
      if (_needsDate) _missingLabels['travel_date']!,
    }.toList();
    final got = <String>[
      if (_prefilled.contains('origin')) 'Inicio: $_selectedOriginName',
      if (_prefilled.contains('destination')) 'Final: $_destinationName',
      if (_prefilled.contains('transport_mode'))
        kPlannerModes.firstWhere((m) => m.id == _selectedTransportMode).label,
      if (_prefilled.contains('limit'))
        _limitBy == 'places' ? '$_maxPlaces lugares' : '\$${_budgetMxn.toStringAsFixed(0)} por persona',
      if (_prefilled.contains('travel_date')) _shortDate(_selectedTravelDate),
      if (_scheduleSet) '${_fmtTime(_startTime!)} a ${_fmtTime(_endTime!)}',
      for (final p in _requiredPlaces) p.name,
    ];
    return OhtliSurface(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.auto_awesome_rounded, size: 16, color: OhtliColors.accentText),
            const SizedBox(width: 8),
            Expanded(
              child: Text(got.isEmpty ? 'Usamos tu descripción como estilo del día' : 'Lo llenamos con tu descripción',
                  style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
            ),
            TextButton(
              onPressed: () => setState(() => _currentStep = PlannerStep.describe),
              child: Text('Editar', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: OhtliColors.accentText)),
            ),
          ]),
          if (got.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final g in got)
                Chip(
                  avatar: Icon(Icons.check_rounded, size: 15, color: OhtliColors.accentText),
                  label: Text(g),
                  labelStyle: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: OhtliColors.accentText),
                  backgroundColor: OhtliColors.stormyTeal.withValues(alpha: 0.10),
                  side: BorderSide.none,
                  shape: const StadiumBorder(),
                  visualDensity: VisualDensity.compact,
                ),
            ]),
          ],
          if (showMissing && missing.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('Revisa y completa: ${missing.join(' · ')}', style: OhtliUi.body(size: 12.5)),
          ],
        ],
      ),
    );
  }

  String _shortDate(DateTime d) {
    const days = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
    const months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
    return '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]}';
  }

  // ---------- Horario de la jornada ----------
  bool get _scheduleSet => _startTime != null && _endTime != null;

  String _fmtTime(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  TimeOfDay? _parseHm(String? v) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch((v ?? '').trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!);
    if (h > 23 || mi > 59) return null;
    return TimeOfDay(hour: h, minute: mi);
  }

  TimeOfDay _addMinutes(TimeOfDay t, int minutes) {
    final total = (t.hour * 60 + t.minute + minutes).clamp(0, 23 * 60 + 59);
    return TimeOfDay(hour: total ~/ 60, minute: total % 60);
  }

  static const List<(String, TimeOfDay, TimeOfDay)> _schedulePresets = [
    ('Mañana · 9 a 14', TimeOfDay(hour: 9, minute: 0), TimeOfDay(hour: 14, minute: 0)),
    ('Tarde · 14 a 20', TimeOfDay(hour: 14, minute: 0), TimeOfDay(hour: 20, minute: 0)),
    ('Noche · 18 a 23', TimeOfDay(hour: 18, minute: 0), TimeOfDay(hour: 23, minute: 0)),
    ('Todo el día · 9:30 a 19', TimeOfDay(hour: 9, minute: 30), TimeOfDay(hour: 19, minute: 0)),
  ];

  bool _isPreset(TimeOfDay a, TimeOfDay b) => _scheduleSet && _startTime == a && _endTime == b;

  Future<void> _pickTime({required bool start}) async {
    final initial = (start ? _startTime : _endTime) ??
        (start ? const TimeOfDay(hour: 10, minute: 0) : _addMinutes(_startTime ?? const TimeOfDay(hour: 10, minute: 0), 6 * 60));
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText: start ? '¿A qué hora empiezas?' : '¿A qué hora terminas?',
    );
    if (picked == null || !mounted) return;
    final s = start ? picked : (_startTime ?? const TimeOfDay(hour: 10, minute: 0));
    var e = start ? (_endTime ?? _addMinutes(picked, 6 * 60)) : picked;
    if (e.hour * 60 + e.minute <= s.hour * 60 + s.minute) {
      if (!start) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('La hora de fin debe ser después de la de inicio.', style: GoogleFonts.inter()),
          backgroundColor: OhtliColors.warning,
        ));
        return;
      }
      e = _addMinutes(s, 6 * 60);
    }
    setState(() {
      _startTime = s;
      _endTime = e;
    });
  }

  Widget _buildScheduleSurface() {
    final custom = _scheduleSet && !_schedulePresets.any((p) => _isPreset(p.$2, p.$3));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OhtliChoiceChip(
              label: 'Lo decide el plan',
              icon: Icons.schedule_rounded,
              selected: !_scheduleSet,
              onTap: () => setState(() {
                _startTime = null;
                _endTime = null;
              }),
            ),
            for (final p in _schedulePresets)
              OhtliChoiceChip(
                label: p.$1,
                selected: _isPreset(p.$2, p.$3),
                onTap: () => setState(() {
                  _startTime = p.$2;
                  _endTime = p.$3;
                }),
              ),
            OhtliChoiceChip(
              label: custom ? '${_fmtTime(_startTime!)} a ${_fmtTime(_endTime!)}' : 'Otro horario',
              icon: Icons.edit_calendar_rounded,
              selected: custom,
              onTap: () => _pickTime(start: true),
            ),
          ],
        ),
        if (_scheduleSet) ...[
          const SizedBox(height: 8),
          Row(children: [
            TextButton.icon(
              onPressed: () => _pickTime(start: true),
              icon: const Icon(Icons.login_rounded, size: 16),
              label: Text('Inicio ${_fmtTime(_startTime!)}'),
              style: TextButton.styleFrom(foregroundColor: OhtliColors.accentText),
            ),
            TextButton.icon(
              onPressed: () => _pickTime(start: false),
              icon: const Icon(Icons.logout_rounded, size: 16),
              label: Text('Fin ${_fmtTime(_endTime!)}'),
              style: TextButton.styleFrom(foregroundColor: OhtliColors.accentText),
            ),
          ]),
        ],
        const SizedBox(height: 6),
        _plannerNote(Icons.info_outline_rounded,
            'Las paradas se acomodan al horario de cada lugar ese día. Sin horario, lo tomamos de tu descripción («en la tarde») o del tipo de ruta.'),
      ],
    );
  }

  // ---------- Lugares obligatorios ----------
  Widget _buildRequiredPlacesSurface() {
    return OhtliSurface(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_requiredPlaces.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in _requiredPlaces)
                  InputChip(
                    avatar: Icon(Icons.place_rounded, size: 16, color: OhtliColors.accentText),
                    label: Text(p.name),
                    labelStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: OhtliColors.accentText),
                    backgroundColor: OhtliColors.stormyTeal.withValues(alpha: 0.12),
                    side: BorderSide(color: OhtliColors.stormyTeal.withValues(alpha: 0.35)),
                    shape: const StadiumBorder(),
                    deleteIcon: const Icon(Icons.close_rounded, size: 15),
                    deleteIconColor: OhtliColors.accentText,
                    deleteButtonTooltipMessage: 'Quitar ${p.name}',
                    onDeleted: () => setState(() {
                      _requiredPlaces.remove(p);
                      _dismissedPlaceIds.add(p.poiId);
                    }),
                  ),
              ],
            ),
          if (_requiredPlaces.isNotEmpty) ...[
            const SizedBox(height: 10),
            _plannerNote(Icons.verified_outlined,
                'Van en las tres opciones. Si ese día cierra o no cabe en tu presupuesto, te lo decimos.'),
          ],
          for (final m in _placesNotFound) ...[
            const SizedBox(height: 8),
            _plannerNote(Icons.search_off_rounded,
                'No encontramos «$m» en nuestro catálogo; lo tomamos como idea para tu día.'),
          ],
        ],
      ),
    );
  }

  /// Al llegar las rutas: avisa si un lugar pedido no entró y por qué.
  void _showRequiredPlacesNotice(Map<String, dynamic> res) {
    final notes = <String>[];
    for (final r in (res['required_places'] as List?) ?? const []) {
      if (r is! Map) continue;
      final name = (r['name'] ?? r['mention'] ?? 'Un lugar que pediste').toString();
      if (r['status'] == 'over_budget') {
        final price = r['price_is_estimate'] == false ? (r['price_mxn'] as num?)?.toStringAsFixed(0) : null;
        notes.add(price != null
            ? '$name cuesta \$$price y no cabe en tu presupuesto.'
            : '$name no cabe en tu presupuesto.');
      } else if (r['status'] == 'not_found') {
        notes.add('$name ya no está disponible en el catálogo.');
      }
    }
    final missingIn = <String, Set<String>>{};
    for (final o in _generatedOptions) {
      for (final r in (o['required_places'] as List?) ?? const []) {
        if (r is Map && r['included'] == false) {
          missingIn.putIfAbsent((r['name'] ?? '').toString(), () => {}).add((r['reason'] ?? 'no_fit').toString());
        }
      }
    }
    missingIn.forEach((name, reasons) {
      notes.add(reasons.contains('closed')
          ? '$name no abre en el horario de ese día; cambia la fecha o el horario para incluirlo.'
          : '$name no cupo en alguna opción por tiempo o presupuesto.');
    });
    if (notes.isEmpty || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(notes.join('\n'), style: GoogleFonts.inter()),
      backgroundColor: OhtliColors.warning,
      duration: const Duration(seconds: 9),
      action: SnackBarAction(label: 'Entendido', textColor: Colors.white, onPressed: () {}),
    ));
  }

  /// Medio de traslado (paso de inicio y «Completa tu plan»).
  Widget _buildTransportSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('¿CÓMO TE MUEVES?', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final m in kPlannerModes)
              OhtliChoiceChip(
                label: m.label,
                icon: m.icon,
                selected: _selectedTransportMode == m.id,
                onTap: () => setState(() {
                  _selectedTransportMode = m.id;
                  _transportModeTouched = true;
                }),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(_transportModeHint(_selectedTransportMode), style: OhtliUi.body(size: 12.5)),
      ],
    );
  }

  /// Qué limita el plan: presupuesto o número de lugares (preferencias y «Completa tu plan»).
  Widget _buildLimitSection() {
    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(text, style: OhtliUi.eyebrow(OhtliColors.subtleText)),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        label('¿QUÉ LIMITA TU PLAN?'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OhtliChoiceChip(
              label: 'Presupuesto',
              icon: Icons.payments_outlined,
              selected: _limitBy == 'budget',
              onTap: () => setState(() => _limitBy = 'budget'),
            ),
            OhtliChoiceChip(
              label: 'Número de lugares',
              icon: Icons.place_outlined,
              selected: _limitBy == 'places',
              onTap: () => setState(() => _limitBy = 'places'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_limitBy == 'budget') ...[
          label('PRESUPUESTO POR PERSONA'),
        OhtliSurface(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('¿Cuánto quieres gastar?',
                            style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
                        const SizedBox(height: 2),
                        Text('Escribe el monto o usa la barra', style: OhtliUi.body(size: 12.5)),
                      ],
                    ),
                  ),
                  // Monto libre: cualquier cantidad, sincronizada con la barra
                  Container(
                    width: 150,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: OhtliColors.innerCardBg,
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(color: OhtliColors.cardBorder),
                    ),
                    child: Row(
                      children: [
                        Text('\$', style: GoogleFonts.outfit(fontSize: 20, fontWeight: FontWeight.w800, color: OhtliColors.accentText)),
                        const SizedBox(width: 2),
                        Expanded(
                          child: TextField(
                            controller: _budgetController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                            cursorColor: OhtliColors.stormyTeal,
                            style: GoogleFonts.outfit(fontSize: 20, fontWeight: FontWeight.w800, color: OhtliColors.accentText),
                            decoration: const InputDecoration(border: InputBorder.none, isDense: true, contentPadding: EdgeInsets.symmetric(vertical: 12)),
                            onChanged: (v) {
                              final value = double.tryParse(v);
                              if (value != null && value > 0) {
                                setState(() {
                                  _budgetMxn = value;
                                  _budgetTouched = true;
                                });
                              }
                            },
                          ),
                        ),
                        Text('MXN', style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700, color: OhtliColors.subtleText)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: OhtliColors.stormyTeal,
                  inactiveTrackColor: OhtliColors.stormyTeal.withValues(alpha: 0.15),
                  thumbColor: OhtliColors.stormyTeal,
                  overlayColor: OhtliColors.stormyTeal.withValues(alpha: 0.12),
                  trackHeight: 5,
                ),
                child: Slider(
                  value: _budgetMxn.clamp(150.0, 2000.0),
                  min: 150.0,
                  max: 2000.0,
                  divisions: 37,
                  onChanged: (val) => setState(() {
                    _budgetMxn = val;
                    _budgetTouched = true;
                    _budgetController.text = val.toStringAsFixed(0);
                  }),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Casual · \$150', style: OhtliUi.body(size: 12)),
                  Text('Serio · \$2,000', style: OhtliUi.body(size: 12)),
                ],
              ),
              const SizedBox(height: 10),
              // Modo ahorro: desmarcado, el plan aprovecha entre 80 % y 100 % del presupuesto.
              Semantics(
                checked: _budgetStrategy == 'ahorro',
                label: 'Modo ahorro',
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _budgetStrategy = _budgetStrategy == 'ahorro' ? 'presupuesto' : 'ahorro'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 22,
                          height: 22,
                          child: Checkbox(
                            value: _budgetStrategy == 'ahorro',
                            onChanged: (v) => setState(() => _budgetStrategy = (v ?? false) ? 'ahorro' : 'presupuesto'),
                            activeColor: OhtliColors.stormyTeal,
                            side: BorderSide(color: OhtliColors.onyx.withValues(alpha: 0.45), width: 1.4),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Modo ahorro',
                                  style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
                              const SizedBox(height: 2),
                              Text(
                                _budgetStrategy == 'ahorro'
                                    ? 'Priorizamos lugares gratuitos y económicos sin sacrificar lo que más te interesa.'
                                    : 'Sin marcar, el plan aprovecha entre el 80 % y el 100 % de tu presupuesto, si es posible.',
                                style: OhtliUi.body(size: 12),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        ] else
          _buildPlacesLimitSurface(),
        const SizedBox(height: 10),
        _plannerNote(Icons.traffic_outlined, 'Los tiempos de traslado son aproximados; el tráfico puede alargarlos.'),
      ],
    );
  }

  Widget _buildBifurcationCard({
    required String title,
    required String subtitle,
    String? badge,
    Color? badgeColor,
    required IconData icon,
    required Color accentColor,
    required VoidCallback onTap,
  }) {
    final isDark = OhtliSettings.instance.isDarkMode;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E1E22) : Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: badge != null ? accentColor.withOpacity(0.5) : OhtliColors.cardBorder,
              width: badge != null ? 1.8 : 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.04),
                blurRadius: 18,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: accentColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, color: accentColor, size: 26),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            style: GoogleFonts.outfit(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: OhtliColors.onyx,
                            ),
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: badgeColor ?? accentColor,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              badge,
                              style: GoogleFonts.inter(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: OhtliColors.subtleText,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.arrow_forward_ios_rounded, size: 16, color: OhtliColors.subtleText),
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================
  // PASO 1: PUNTO DE PARTIDA Y DIRECCIONES
  // ==========================================
  // «libre» (solo con descripción): la persona no dijo dónde empieza ni dónde termina; el recorrido
  // empieza en la primera parada y termina en la última (libre criterio del agente).
  bool get _fixesOrigin => !(_selectedTopology == 'radio' && (_openEnds == 'fin' || _openEnds == 'libre'));
  bool get _fixesDestination => _selectedTopology == 'radio' && (_openEnds == 'fin' || _openEnds == 'ambos');

  /// Tipo de ruta (ida y vuelta o abierta) y, en la abierta, qué extremos fija la persona.
  Widget _buildRouteShapeSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('TIPO DE RUTA', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
        const SizedBox(height: 12),
        LayoutBuilder(builder: (context, c) {
          final ring = _buildTopologyOption(
            key: 'anillo',
            title: 'Ida y vuelta',
            desc: 'Empiezas y terminas en el mismo punto',
            icon: Icons.loop_rounded,
          );
          final open = _buildTopologyOption(
            key: 'radio',
            title: 'Abierta',
            desc: 'No vuelves al inicio; tú eliges qué puntos fijar',
            icon: Icons.trending_flat_rounded,
          );
          // En pantallas angostas, una debajo de otra para que se lea completa la descripción
          if (c.maxWidth < 520) {
            return Column(children: [ring, const SizedBox(height: 10), open]);
          }
          return Row(children: [Expanded(child: ring), const SizedBox(width: 14), Expanded(child: open)]);
        }),
        if (_selectedTopology == 'radio') ...[
          const SizedBox(height: 18),
          Text('¿QUÉ PUNTOS QUIERES FIJAR?', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final o in [
                const ('inicio', 'Solo el inicio', Icons.trip_origin_rounded),
                const ('fin', 'Solo el final', Icons.flag_rounded),
                const ('ambos', 'Inicio y final', Icons.route_rounded),
                // Solo con descripción: sin puntos fijos, los elige el agente
                if (_intent != null) const ('libre', 'Ninguno', Icons.shuffle_rounded),
              ])
                OhtliChoiceChip(
                  label: o.$2,
                  icon: o.$3,
                  selected: _openEnds == o.$1,
                  onTap: () => setState(() {
                    _openEnds = o.$1;
                    _editingEndpoint = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _openEnds == 'inicio'
                ? 'Empiezas en tu punto de partida y terminas en la última parada.'
                : (_openEnds == 'fin'
                    ? 'Empiezas en la primera parada y terminas en el punto que elijas.'
                    : (_openEnds == 'libre'
                        ? 'Empiezas en la primera parada y terminas en la última; Ohtli elige la zona.'
                        : 'Empiezas en tu punto de partida y terminas en el punto que elijas.')),
            style: OhtliUi.body(size: 12.5),
          ),
        ],
      ],
    );
  }

  /// Inicio y final del recorrido. Cada punto se puede escribir (con sugerencias) o
  /// elegir entre las tarjetas; con ambos, una línea lateral une el punto 1 con el 2.
  Widget _buildEndpointsSection(bool isMobile) {
    final both = _fixesOrigin && _fixesDestination;
    final hasSaved = _userSavedAddresses.isNotEmpty || _savedPlaces.isNotEmpty;

    Widget marker(IconData icon, bool done) => Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: done ? OhtliColors.stormyTeal : OhtliColors.cardBg,
            shape: BoxShape.circle,
            border: Border.all(color: OhtliColors.stormyTeal, width: 2),
          ),
          child: Icon(icon, size: 15, color: done ? Colors.white : OhtliColors.stormyTeal),
        );

    Widget rail({required Widget mark, bool lineBelow = false}) => SizedBox(
          width: 30,
          child: Column(
            children: [
              mark,
              if (lineBelow)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [OhtliColors.stormyTeal, OhtliColors.stormyTeal.withValues(alpha: 0.45)],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );

    final originDone = _selectedOriginCoords != null && _selectedOriginName.trim().isNotEmpty;
    final destDone = _destinationCoords != null;
    // Solo un punto muestra buscador y opciones: el que se corrige o el primero pendiente.
    final String? active = _editingEndpoint ??
        (_fixesOrigin && !originDone ? 'origin' : (_fixesDestination && !destDone ? 'destination' : null));

    Widget chosen(String name, String key) => Align(
          alignment: Alignment.centerLeft,
          child: OhtliSurface(
            radius: 30,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            onTap: () => setState(() => _editingEndpoint = key),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.place_rounded, size: 18, color: OhtliColors.stormyTeal),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600, color: OhtliColors.onyx)),
                ),
                const SizedBox(width: 14),
                Text('Cambiar',
                    style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: OhtliColors.accentText)),
              ],
            ),
          ),
        );

    Widget point({
      required String key,
      required String title,
      required IconData icon,
      required bool done,
      required String doneName,
      required String pendingHint,
      required bool lineBelow,
      required TextEditingController controller,
      required String hint,
      required void Function(String name, double lat, double lng) onSelected,
      required VoidCallback onCleared,
      required List<Widget> Function() cards,
    }) {
      final isActive = active == key;
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            rail(mark: marker(icon, done), lineBelow: lineBelow),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: lineBelow ? 28 : 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 7, bottom: 12),
                      child: Text(title, style: OhtliUi.eyebrow(OhtliColors.subtleText)),
                    ),
                    if (!isActive)
                      done ? chosen(doneName, key) : Text(pendingHint, style: OhtliUi.body(size: 12.5))
                    else ...[
                      PlaceSearchField(
                        controller: controller,
                        hintText: hint,
                        onSelected: onSelected,
                        onCleared: onCleared,
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                                hasSaved ? 'O elige uno de tus puntos o de los más populares' : 'O elige un punto popular',
                                style: OhtliUi.body(size: 12.5)),
                          ),
                          // Al corregir un punto ya elegido, "Listo" cierra las opciones sin cambiarlo.
                          if (done && _editingEndpoint == key)
                            TextButton.icon(
                              onPressed: () => setState(() => _editingEndpoint = null),
                              icon: const Icon(Icons.check_rounded, size: 16),
                              label: const Text('Listo'),
                              style: TextButton.styleFrom(
                                foregroundColor: OhtliColors.accentText,
                                backgroundColor: OhtliColors.stormyTeal.withValues(alpha: 0.10),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                shape: const StadiumBorder(),
                                textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _buildOriginGrid(isMobile, cards()),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_fixesOrigin)
          point(
            key: 'origin',
            title: both ? '1 · ¿DÓNDE EMPIEZAS?' : '¿DÓNDE EMPIEZAS?',
            icon: Icons.trip_origin_rounded,
            done: originDone,
            doneName: _selectedOriginName,
            pendingHint: 'Elige dónde empiezas.',
            lineBelow: both,
            controller: _originSearchController,
            hint: 'Escribe dónde empiezas: dirección, colonia o lugar…',
            onSelected: (name, lat, lng) => setState(() {
              _selectedOriginName = name;
              _selectedOriginCoords = {'lat': lat, 'lng': lng};
              _editingEndpoint = null;
            }),
            onCleared: () => setState(() {
              _selectedOriginName = '';
              _selectedOriginCoords = null;
            }),
            cards: () => _startPointCards(),
          ),
        if (_fixesDestination)
          point(
            key: 'destination',
            title: both ? '2 · ¿DÓNDE QUIERES TERMINAR?' : '¿DÓNDE QUIERES TERMINAR?',
            icon: Icons.flag_rounded,
            done: destDone,
            doneName: _destinationName,
            pendingHint: 'Cuando elijas el inicio, aquí eliges la llegada.',
            lineBelow: false,
            controller: _destinationSearchController,
            hint: 'Escribe dónde terminas: dirección, colonia o lugar…',
            onSelected: (name, lat, lng) => setState(() {
              _destinationName = name;
              _destinationCoords = {'lat': lat, 'lng': lng};
              _editingEndpoint = null;
            }),
            onCleared: () => setState(() {
              _destinationName = '';
              _destinationCoords = null;
            }),
            cards: () => _startPointCards(forDestination: true),
          ),
      ],
    );
  }

  /// Qué tipo de plan se está armando (con IA o por tu cuenta), con opción de cambiar: los dos
  /// empiezan en el mismo paso y sin esto se veían iguales.
  Widget _buildModeBanner() {
    final ai = !_manualMode;
    return OhtliSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      accent: ai ? OhtliColors.stormyTeal : OhtliColors.accent,
      child: Row(
        children: [
          OhtliServiceIcon(
            icon: ai ? Icons.auto_awesome_rounded : Icons.edit_note_rounded,
            color: ai ? OhtliColors.stormyTeal : OhtliColors.accent,
            size: 40,
            soft: true,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(ai ? 'Plan con IA' : 'Plan por tu cuenta',
                    style: GoogleFonts.outfit(fontSize: 15.5, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
                const SizedBox(height: 2),
                Text(
                  ai
                      ? 'Te proponemos 3 rutas con tus gustos y eliges una.'
                      : 'Fijas el inicio y con quién vas; las paradas las agregas tú en el editor.',
                  style: OhtliUi.body(size: 12.5),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => setState(() => _manualMode = !_manualMode),
            style: TextButton.styleFrom(foregroundColor: OhtliColors.accentText),
            child: Text(ai ? 'Hacerlo yo' : 'Usar IA', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget _buildStartingPointStep(bool isMobile) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildModeBanner(),
        if (!_manualMode && _intent != null) ...[
          const SizedBox(height: 16),
          _buildIntentSummary(),
        ],
        const SizedBox(height: 20),
        Text('¿Desde dónde inicia tu recorrido?', style: OhtliUi.title(size: isMobile ? 24 : 30)),
        const SizedBox(height: 6),
        Text('Elige si vuelves al inicio o terminas en otro lugar, y los puntos de tu recorrido en la Ciudad de México.',
            style: OhtliUi.body(size: 14)),
        const SizedBox(height: 24),
        _buildRouteShapeSection(),
        const SizedBox(height: 28),

        _buildEndpointsSection(isMobile),
        const SizedBox(height: 28),

        // Medio de traslado entre paradas
        _buildTransportSection(),

        const SizedBox(height: 36),

        // Botón Continuar
        Align(
          alignment: Alignment.centerRight,
          child: OhtliPrimaryButton(
            label: 'Continuar',
            icon: Icons.arrow_forward_rounded,
            onPressed: (_fixesOrigin && _selectedOriginName.trim().isEmpty) ||
                    (_fixesDestination && _destinationCoords == null)
                ? null
                : () => setState(() => _currentStep = PlannerStep.companions),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // PASO 1.5: ¿CON QUIÉN VAS?
  // ==========================================
  Widget _buildCompanionOption({
    required String key,
    required IconData icon,
    required String title,
    required String desc,
    bool enabled = true,
    String? badge,
  }) {
    final selected = _companions == key;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: OhtliSurface(
        radius: 20,
        padding: const EdgeInsets.all(16),
        selected: selected,
        accent: selected ? OhtliColors.stormyTeal : null,
        onTap: enabled
            ? () {
                setState(() => _companions = key);
                if (key != 'solo') _loadFriendOptions();
              }
            : null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            OhtliServiceIcon(icon: icon, color: selected ? OhtliColors.stormyTeal : OhtliColors.subtleText, size: 42, soft: true),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(title, style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: OhtliColors.accent.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(badge, style: GoogleFonts.inter(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: OhtliColors.accent)),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(desc, style: OhtliUi.body(size: 12.5)),
                ],
              ),
            ),
            if (selected) const Icon(Icons.check_circle_rounded, color: OhtliColors.stormyTeal, size: 22),
          ],
        ),
      ),
    );
  }

  /// Un amigo como burbuja: su foto (o iniciales) y su nombre; al elegirlo se marca con un
  /// aro y una palomita. Los mejores amigos llevan su estrella, como en Amigos.
  Widget _buildFriendBubble(FriendOption f, {required bool selected, required VoidCallback onTap}) {
    const double size = 62;
    final first = f.name.split(' ').firstWhere((w) => w.isNotEmpty, orElse: () => f.name);
    return Semantics(
      button: true,
      selected: selected,
      label: f.isMutualCloseFriend ? '${f.name}, mejor amigo' : f.name,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        // Solo el aro marca la selección: sin la mancha del foco ni del toque.
        focusColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        splashColor: OhtliColors.stormyTeal.withValues(alpha: 0.12),
        child: SizedBox(
          width: 78,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: size + 8,
                height: size + 8,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: size + 8,
                      height: size + 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: selected ? OhtliColors.stormyTeal : Colors.transparent, width: 3),
                      ),
                    ),
                    CircleAvatar(
                      radius: size / 2,
                      backgroundColor: OhtliColors.stormyTeal.withValues(alpha: 0.15),
                      backgroundImage: f.photoUrl != null ? NetworkImage(f.photoUrl!) : null,
                      child: f.photoUrl == null
                          ? Text(f.initials, style: GoogleFonts.outfit(fontSize: 19, fontWeight: FontWeight.w700, color: OhtliColors.stormyTeal))
                          : null,
                    ),
                    if (f.isMutualCloseFriend)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: OhtliColors.accentFill,
                            shape: BoxShape.circle,
                            border: Border.all(color: OhtliColors.cardBg, width: 2.5),
                          ),
                          child: const Icon(Icons.star_rounded, size: 12, color: Colors.white),
                        ),
                      ),
                    if (selected)
                      Positioned(
                        bottom: 0,
                        right: 0,
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: OhtliColors.stormyTeal,
                            shape: BoxShape.circle,
                            border: Border.all(color: OhtliColors.cardBg, width: 2.5),
                          ),
                          child: const Icon(Icons.check_rounded, size: 14, color: Colors.white),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                first,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? OhtliColors.onyx : OhtliColors.subtleText,
                ),
              ),
              // El @usertag debajo del nombre, para distinguir a dos personas con el mismo nombre
              if (f.usertag != null)
                Text('@${f.usertag}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(fontSize: 10.5, color: OhtliColors.subtleText)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFriendPicker() {
    final surprise = _companions == 'sorpresa';
    final all = _friendOptions;
    if (_friendsLoading || all == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator(color: OhtliColors.stormyTeal)),
      );
    }
    final list = surprise ? all.where((f) => f.isMutualCloseFriend).toList() : all;
    if (list.isEmpty) {
      return OhtliSurface(
        radius: 18,
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(surprise ? Icons.star_outline_rounded : Icons.people_outline_rounded, color: OhtliColors.subtleText),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                surprise
                    ? 'Las sorpresas son solo para mejores amigos mutuos (los dos se tienen como mejor amigo en Amigos).'
                    : 'Aún no tienes amigos en Ohtli. Agrégalos desde Amigos para planear juntos.',
                style: OhtliUi.body(size: 13),
              ),
            ),
          ],
        ),
      );
    }
    return Wrap(
      spacing: 10,
      runSpacing: 14,
      children: [
          for (final f in list)
            _buildFriendBubble(
              f,
              selected: surprise ? _surpriseTargetId == f.uid : _invitedIds.contains(f.uid),
              onTap: () => setState(() {
                if (surprise) {
                  _surpriseTargetId = _surpriseTargetId == f.uid ? null : f.uid;
                } else if (!_invitedIds.remove(f.uid)) {
                  _invitedIds.add(f.uid);
                }
              }),
            ),
      ],
    );
  }

  // --- Plazos del plan con IA en grupo ---
  // Responder y votar tienen que terminar antes del día del plan (a más tardar a las 8:00),
  // si no el plan ocurriría antes de que el grupo vote.
  static const List<int> _deadlineChoices = [1, 6, 24];

  DateTime get _groupCloseLimit => DateTime(_selectedTravelDate.year, _selectedTravelDate.month, _selectedTravelDate.day, 8);

  int get _groupHoursAvailable => _groupCloseLimit.difference(DateTime.now()).inMinutes ~/ 60;

  /// Plazos que sí caben antes del día del plan: si no caben los elegidos, se acorta primero el mayor.
  (int, int) get _groupDeadlines {
    var r = _respondHours;
    var v = _voteHours;
    final avail = _groupHoursAvailable;
    int smaller(int h) => _deadlineChoices.lastWhere((c) => c < h, orElse: () => h);
    while (r + v > avail) {
      final nr = r >= v ? smaller(r) : r;
      final nv = r >= v ? v : smaller(v);
      if (nr == r && nv == v) {
        // El mayor ya es el mínimo: se acorta el otro
        final r2 = smaller(r), v2 = smaller(v);
        if (r2 == r && v2 == v) break;
        r = r2;
        v = v2;
      } else {
        r = nr;
        v = nv;
      }
    }
    return (r, v);
  }

  bool get _groupDeadlinesFit {
    final (r, v) = _groupDeadlines;
    return r + v <= _groupHoursAvailable;
  }

  String _shortWhen(DateTime d) {
    const days = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
    final hh = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return '${days[d.weekday - 1]} ${d.day}, $hh';
  }

  Widget _buildDeadlineRow(String label, int hours, int other, ValueChanged<int> onPick) {
    final avail = _groupHoursAvailable;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        SizedBox(width: 118, child: Text(label, style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: OhtliColors.onyx))),
        for (final o in const [(1, '1 hora'), (6, '6 horas'), (24, '1 día')])
          Opacity(
            // Opción que no cabe antes del día del plan
            opacity: o.$1 + other <= avail ? 1 : 0.4,
            child: OhtliChoiceChip(
              label: o.$2,
              selected: hours == o.$1,
              onTap: () {
                if (o.$1 + other <= avail) onPick(o.$1);
              },
            ),
          ),
      ],
    );
  }

  /// Plazos del plan en grupo, debajo de la fecha: primero el día del plan y luego cuánto tienen
  /// para responder y votar, siempre antes de ese día.
  Widget _buildGroupDeadlines() {
    final (r, v) = _groupDeadlines;
    final fits = _groupDeadlinesFit;
    final now = DateTime.now();
    final respondBy = now.add(Duration(hours: r));
    final voteBy = respondBy.add(Duration(hours: v));
    return OhtliSurface(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildDeadlineRow('Para responder', r, v, (h) => setState(() {
                _respondHours = h;
                _voteHours = v;
              })),
          const SizedBox(height: 10),
          _buildDeadlineRow('Para votar', v, r, (h) => setState(() {
                _voteHours = h;
                _respondHours = r;
              })),
          const SizedBox(height: 12),
          fits
              ? _plannerNote(Icons.event_available_rounded,
                  'Responden hasta el ${_shortWhen(respondBy)} y votan hasta el ${_shortWhen(voteBy)}, antes del día del plan. '
                  'Si todos responden o votan antes, no esperamos al plazo.')
              : _plannerNote(Icons.warning_amber_rounded,
                  'No da tiempo de responder y votar antes del día del plan. Elige una fecha más adelante.'),
        ],
      ),
    );
  }

  Widget _buildCompanionsStep(bool isMobile) {
    final surprise = _companions == 'sorpresa';
    final friends = _companions == 'amigos';
    const groupAvailable = true;
    final options = [
      _buildCompanionOption(key: 'solo', icon: Icons.person_rounded, title: 'Solo yo', desc: 'El plan es para ti.'),
      _buildCompanionOption(
        key: 'amigos',
        icon: Icons.groups_rounded,
        title: 'Con amigos',
        desc: _manualMode
            ? 'Los invitas y quien acepte edita el plan contigo.'
            : 'Cada quien acepta y suma su intención; las rutas salen de los gustos del grupo y votan.',
        enabled: groupAvailable,
      ),
      _buildCompanionOption(
        key: 'sorpresa',
        icon: Icons.card_giftcard_rounded,
        title: 'Sorpresa',
        desc: 'Para una ocasión especial con un mejor amigo: una cita, un cumpleaños…',
      ),
    ];
    final ready = _companions == 'solo' || (friends && _invitedIds.isNotEmpty) || (surprise && _surpriseTargetId != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('¿Con quién vas?', style: OhtliUi.title(size: isMobile ? 24 : 30)),
        const SizedBox(height: 6),
        Text(
          _manualMode
              ? 'Planea solo, con amigos que editen contigo o prepara una sorpresa.'
              : 'Las rutas se arman con tus gustos; en una sorpresa, también con los de tu mejor amigo.',
          style: OhtliUi.body(size: 14),
        ),
        const SizedBox(height: 24),
        for (final o in options) ...[o, const SizedBox(height: 12)],
        if (!_manualMode) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OhtliChoiceChip(
                key: const ValueKey('with_kids_chip'),
                label: 'Van niños',
                icon: Icons.child_care_rounded,
                selected: _withKids,
                onTap: () => setState(() => _withKids = !_withKids),
              ),
              Text(
                _withKids
                    ? 'Sin bares ni cantinas; más parques, museos y helados, de día.'
                    : 'Actívalo si te acompañan niños.',
                style: OhtliUi.body(size: 12.5),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OhtliChoiceChip(
                key: const ValueKey('accessibility_chip'),
                label: 'Accesibilidad',
                icon: Icons.accessible_rounded,
                selected: _accessibility == true,
                onTap: () => setState(() {
                  _accessibility = !(_accessibility == true);
                  _accessibilityTouched = true;
                }),
              ),
              Text(
                _accessibility == true
                    ? 'Fuera lo que no es accesible; primero lo confirmado como accesible.'
                    : 'Actívalo si alguien va en silla de ruedas o con movilidad reducida.',
                style: OhtliUi.body(size: 12.5),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (friends || surprise) ...[
          const SizedBox(height: 12),
          Text(surprise ? '¿PARA QUIÉN ES LA SORPRESA?' : '¿A QUIÉN INVITAS?', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
          const SizedBox(height: 12),
          _buildFriendPicker(),
          if (surprise) ...[
            const SizedBox(height: 10),
            Text(
              'Es una sorpresa: no le avisamos hasta que la publiques. Como son mejores amigos, el plan puede tomar en cuenta sus gustos.',
              style: OhtliUi.body(size: 12.5),
            ),
          ],
        ],
        const SizedBox(height: 32),
        Align(
          alignment: Alignment.centerRight,
          child: OhtliPrimaryButton(
            label: 'Continuar',
            icon: Icons.arrow_forward_rounded,
            onPressed: ready ? () => setState(() => _currentStep = PlannerStep.preferences) : null,
          ),
        ),
      ],
    );
  }

  // ==========================================
  // PASO 2: PREFERENCIAS & PRESUPUESTO
  // ==========================================
  /// Fecha del viaje con atajos (hoy, mañana, fin de semana, en una semana).
  Widget _buildTravelDateSurface() {
    return OhtliSurface(
          radius: 22,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const OhtliServiceIcon(icon: Icons.calendar_today_rounded, color: OhtliColors.stormyTeal, size: 46, soft: true),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_needsDate ? '¿Qué día vas?' : _formatDate(_selectedTravelDate),
                            style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
                        const SizedBox(height: 2),
                        Text(_needsDate ? 'Elige la fecha: los horarios de los lugares dependen del día' : 'Fecha programada para el itinerario',
                            style: OhtliUi.body(size: 12.5)),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _pickTravelDate,
                    icon: const Icon(Icons.edit_calendar_rounded, size: 16),
                    label: const Text('Cambiar'),
                    style: TextButton.styleFrom(
                      foregroundColor: OhtliColors.accentText,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      shape: const StadiumBorder(),
                      textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _buildQuickDateChip('Hoy', DateTime.now()),
                  _buildQuickDateChip('Mañana', DateTime.now().add(const Duration(days: 1))),
                  _buildQuickDateChip('Este fin de semana', _getNextWeekend()),
                  _buildQuickDateChip('En 1 semana', DateTime.now().add(const Duration(days: 7))),
                ],
              ),
            ],
          ),
        );
  }

  /// Plan hecho a mano: solo la fecha; las paradas se agregan en el editor.
  Widget _buildManualDateStep(bool isMobile) {
    final group = _companions == 'amigos' && _invitedIds.isNotEmpty;
    final surprise = _companions == 'sorpresa' ? _surpriseTarget : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('¿Cuándo es tu viaje?', style: OhtliUi.title(size: isMobile ? 24 : 30)),
        const SizedBox(height: 6),
        Text(
          surprise != null
              ? 'Elige la fecha de la sorpresa para ${surprise.name}. Las paradas las agregas tú en el editor.'
              : (group
                  ? 'Elige la fecha. Al crear el plan invitamos a tus amigos; quien acepte podrá editarlo contigo.'
                  : 'Elige la fecha. Las paradas, fotos y notas las agregas tú en el editor.'),
          style: OhtliUi.body(size: 14),
        ),
        const SizedBox(height: 28),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text('FECHA DEL VIAJE', style: OhtliUi.eyebrow(OhtliColors.subtleText)),
        ),
        _buildTravelDateSurface(),
        const SizedBox(height: 36),
        Align(
          alignment: Alignment.centerRight,
          child: OhtliPrimaryButton(
            label: group ? 'Crear plan e invitar' : 'Crear mi plan',
            icon: Icons.edit_note_rounded,
            highlight: true,
            loading: _isSavingTrip,
            onPressed: _isSavingTrip ? null : _createManualPlan,
          ),
        ),
      ],
    );
  }

  Widget _buildPreferencesStep(bool isMobile) {
    if (_manualMode) return _buildManualDateStep(isMobile);
    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(text, style: OhtliUi.eyebrow(OhtliColors.subtleText)),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('¿Cuál es la vibra y el presupuesto de tu día?', style: OhtliUi.title(size: isMobile ? 24 : 30)),
        const SizedBox(height: 6),
        Text('Cuéntanos qué te late hoy y cuánto quieres gastar. Con eso te proponemos varias rutas para elegir.',
            style: OhtliUi.body(size: 14)),
        const SizedBox(height: 28),

        // Fecha del viaje
        label('FECHA DEL VIAJE'),
        _buildTravelDateSurface(),
        const SizedBox(height: 28),
        label('HORARIO'),
        _buildScheduleSurface(),
        const SizedBox(height: 28),
        label('INDICACIONES'),
        _buildDirectionsToggle(),
        if (_requiredPlaces.isNotEmpty || _placesNotFound.isNotEmpty) ...[
          const SizedBox(height: 28),
          label('LUGARES QUE SÍ O SÍ QUIERES VISITAR'),
          _buildRequiredPlacesSurface(),
        ],
        if (_isAiGroup) ...[
          const SizedBox(height: 18),
          label('PLAZOS DEL GRUPO'),
          _buildGroupDeadlines(),
        ],
        const SizedBox(height: 28),

        // Qué limita el plan: presupuesto o número de lugares
        _buildLimitSection(),
        const SizedBox(height: 28),

        // Estilo del día: el texto manda; las etiquetas se suman solas al detectarse o al elegirse
        label('ESTILO DEL DÍA'),
        _buildMoodComposer(isMobile),
        const SizedBox(height: 28),

        // Lanzar generación con IA
        Align(
          alignment: Alignment.centerRight,
          child: OhtliPrimaryButton(
            label: _isAiGroup ? 'Invitar y esperar respuestas' : 'Calcular opciones de viaje',
            icon: _isAiGroup ? Icons.groups_rounded : Icons.auto_awesome_rounded,
            highlight: true,
            loading: _isAiGroup && _isSavingTrip,
            onPressed: _isAiGroup ? (_isSavingTrip || !_groupDeadlinesFit ? null : _createAiGroup) : _launchBlackboardJob,
          ),
        ),
      ],
    );
  }

  Widget _plannerNote(IconData icon, String text) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: OhtliColors.subtleText),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: OhtliUi.body(size: 12))),
        ],
      );

  Widget _buildPlacesLimitSurface() {
    Widget stepButton(IconData icon, VoidCallback? onTap, String semantics) => IconButton.filledTonal(
          onPressed: onTap,
          tooltip: semantics,
          icon: Icon(icon, size: 20),
          style: IconButton.styleFrom(
            backgroundColor: OhtliColors.stormyTeal.withValues(alpha: 0.10),
            foregroundColor: OhtliColors.accentText,
          ),
        );
    return OhtliSurface(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(20, 16, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('¿Cuántos lugares quieres visitar?',
                        style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
                    const SizedBox(height: 2),
                    Text('Sin tope de gasto; el costo estimado se muestra en cada opción.', style: OhtliUi.body(size: 12.5)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              stepButton(Icons.remove_rounded, _maxPlaces > 2 ? () => setState(() => _maxPlaces--) : null, 'Menos lugares'),
              SizedBox(
                width: 40,
                child: Text('$_maxPlaces',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(fontSize: 24, fontWeight: FontWeight.w800, color: OhtliColors.accentText)),
              ),
              stepButton(Icons.add_rounded, _maxPlaces < 8 ? () => setState(() => _maxPlaces++) : null, 'Más lugares'),
            ],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            child: _maxPlaces > 4
                ? Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _plannerNote(Icons.info_outline_rounded, 'Más de 4 lugares puede restar precisión a la recomendación.'),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  /// Estilo del día: un solo campo para escribir la idea; debajo, las etiquetas que se
  /// detectan en el texto (o que se eligen) y sugerencias en una fila que se desliza.
  Widget _buildMoodComposer(bool isMobile) {
    final active = _activeTags;
    final suggestions = [for (final t in _moodTagKeywords.keys) if (!active.contains(t)) t];
    return OhtliSurface(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _customMoodController,
            minLines: isMobile ? 3 : 2,
            maxLines: 6,
            style: GoogleFonts.inter(fontSize: 15, color: OhtliColors.onyx, height: 1.5),
            cursorColor: OhtliColors.stormyTeal,
            decoration: InputDecoration(
              hintText: 'Cuéntanos tu día ideal: qué quieres ver, comer o sentir…',
              hintStyle: GoogleFonts.inter(fontSize: 14.5, color: OhtliColors.subtleText),
              border: InputBorder.none,
              isDense: true,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  active.isEmpty ? 'Las etiquetas aparecen solas al escribir, o elige abajo.' : 'Tu día incluye',
                  style: OhtliUi.body(size: 12),
                ),
              ),
              TextButton.icon(
                onPressed: _ideaLoading ? null : _giveMoodIdea,
                icon: _ideaLoading
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: OhtliColors.stormyTeal))
                    : const Icon(Icons.auto_awesome_rounded, size: 16),
                label: Text(_ideaLoading ? 'Pensando…' : 'Dame una idea'),
                style: TextButton.styleFrom(
                  foregroundColor: OhtliColors.accentText,
                  backgroundColor: OhtliColors.stormyTeal.withValues(alpha: 0.10),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  shape: const StadiumBorder(),
                  textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          if (active.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in active)
                  InputChip(
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    label: Text(t),
                    selected: true,
                    showCheckmark: false,
                    labelStyle: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: OhtliColors.accentText),
                    selectedColor: OhtliColors.stormyTeal.withValues(alpha: 0.14),
                    side: BorderSide(color: OhtliColors.stormyTeal.withValues(alpha: 0.35)),
                    shape: const StadiumBorder(),
                    deleteIcon: const Icon(Icons.close_rounded, size: 15),
                    deleteIconColor: OhtliColors.accentText,
                    deleteButtonTooltipMessage: 'Quitar $t',
                    onDeleted: () => setState(() {
                      _pickedTags.remove(t);
                      _dismissedTags.add(t);
                    }),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          // Sugerencias en una fila que se desliza, recortada al borde de la tarjeta
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.hardEdge,
              itemCount: suggestions.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, i) {
                final t = suggestions[i];
                return ActionChip(
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(Icons.add_rounded, size: 15, color: OhtliColors.subtleText),
                  label: Text(t),
                  labelStyle: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: OhtliColors.onyx),
                  backgroundColor: OhtliColors.innerCardBg,
                  side: BorderSide(color: OhtliColors.cardBorder),
                  shape: const StadiumBorder(),
                  onPressed: () => setState(() {
                    _dismissedTags.remove(t);
                    _pickedTags.add(t);
                  }),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _transportModeHint(String id) {
    switch (id) {
      case 'bike':
        return 'Rutas más amplias pedaleando; los tramos cortos se hacen a pie.';
      case 'transit':
        return 'Metro, Metrobús y otros: llegas más lejos por unos pesos; lo cercano, a pie.';
      case 'mixto':
        return 'Caminas hasta unos 2 km y tomas transporte público para lo más lejano.';
      case 'taxi':
        return 'Traslados rápidos; el costo estimado del taxi se suma aparte.';
      case 'car':
        return 'Contamos tiempo para estacionar en cada parada.';
      default:
        return 'Todo el recorrido a pie, en un radio cercano a tu punto de partida.';
    }
  }

  // Ideas de ejemplo por estilo para "Dame una idea"
  static const Map<String, List<String>> _moodIdeas = {
    'Bohemio y Cafés': [
      'Una mañana tranquila entre cafés de especialidad, librerías de viejo y calles arboladas para caminar sin prisa.',
      'Café de olla para empezar, una galería pequeña y terminar con pan dulce en una terraza con buena vista.',
      'Barrios bohemios, cafeterías con historia y alguna tienda de vinilos para perderme un rato.',
    ],
    'Muralismo e Historia': [
      'Murales de Rivera y Orozco, edificios coloniales y un buen lugar para comer cerca del Centro.',
      'Quiero entender la historia de la ciudad a través de su arte público y sus museos más emblemáticos.',
      'Un recorrido por palacios y murales con pausas para un café y algo típico.',
    ],
    'Cantinas Tradicionales': [
      'Tarde de cantinas clásicas con botana, música en vivo y algo de historia entre una y otra.',
      'Probar pulque y mezcal en lugares de tradición, caminando entre barrios con carácter.',
      'Empezar con una comida corrida y terminar en una cantina con mucho ambiente.',
    ],
    'Senderos Verdes y Calma': [
      'Un día al aire libre entre parques, jardines y lagos, con poco tráfico y ritmo relajado.',
      'Caminar por bosques urbanos, sentarme a leer y comer algo ligero cerca de la naturaleza.',
      'Viveros, jardines botánicos y miradores para desconectarme de la ciudad.',
    ],
    'Gastronomía y Mercados': [
      'Recorrer mercados tradicionales probando antojitos, frutas y dulces mexicanos.',
      'Tacos, tortas y un buen postre, visitando fondas y mercados con historia.',
      'Comer como local: mercado por la mañana, fonda al mediodía y café por la tarde.',
    ],
    'Arquitectura y Museos': [
      'Museos de arte y arquitectura moderna con edificios icónicos y buenas vistas.',
      'Un día de museos con pausas en cafés de diseño y paseos por avenidas emblemáticas.',
      'Ver contrastes entre lo colonial y lo contemporáneo, terminando en un mirador.',
    ],
  };

  bool _ideaLoading = false;
  final List<String> _givenIdeas = [];

  /// Todo lo elegido en el asistente, para que la idea encaje con el plan.
  Map<String, dynamic> _ideaContext() => {
        'origin_name': _fixesOrigin && _selectedOriginName.trim().isNotEmpty ? _selectedOriginName.trim() : null,
        'destination_name': _fixesDestination && _destinationName.trim().isNotEmpty ? _destinationName.trim() : null,
        'topology': _selectedTopology,
        'open_ends': _openEnds,
        'transport_mode': _selectedTransportMode,
        'limit_by': _limitBy == 'places' ? 'places' : 'budget',
        if (_limitBy == 'places') 'max_places': _maxPlaces else 'budget': _budgetMxn,
        'budget_strategy': _budgetStrategy,
        'travel_date': _selectedTravelDate.toIso8601String(),
        'companions': _companions,
        'with_kids': _withKids,
        if (_companions == 'amigos') 'group_size': _invitedIds.length + 1,
        'tags': _activeTags,
        'current_text': _customMoodController.plainText.trim(),
        'previous_ideas': _givenIdeas.length > 6 ? _givenIdeas.sublist(_givenIdeas.length - 6) : _givenIdeas,
      };

  /// Idea del día redactada con Gemini a partir del plan; si el motor no responde, una de respaldo.
  Future<void> _giveMoodIdea() async {
    if (_ideaLoading) return;
    setState(() => _ideaLoading = true);
    final idea = await MoodIdeaService.fetch(_ideaContext());
    if (!mounted) return;
    setState(() {
      _ideaLoading = false;
      _customMoodController.setPlain(idea ?? _fallbackIdea());
      _givenIdeas.add(_customMoodController.plainText);
      _dismissedTags.clear();
    });
  }

  String _fallbackIdea() {
    final all = [for (final l in _moodIdeas.values) ...l];
    // Primero las ideas que hablan de lo que ya marcó la persona
    final related = _activeTags.isEmpty
        ? all
        : all.where((idea) {
            final f = _fold(idea);
            return _activeTags.any((t) => _moodTagKeywords[t]!.any((k) => keywordIn(f, k)));
          }).toList();
    final pool = related.isEmpty ? all : related;
    return pool[_ideaIndex++ % pool.length];
  }



  Widget _buildTopologyOption({
    required String key,
    required String title,
    required String desc,
    required IconData icon,
  }) {
    final isSelected = _selectedTopology == key;
    return OhtliSurface(
      selected: isSelected,
      radius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: () => setState(() => _selectedTopology = key),
      child: Row(
        children: [
          OhtliServiceIcon(icon: icon, color: OhtliColors.stormyTeal, size: 40, soft: !isSelected),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: GoogleFonts.outfit(fontSize: 15.5, fontWeight: FontWeight.w700, color: OhtliColors.onyx)),
                const SizedBox(height: 2),
                Text(desc, maxLines: 2, overflow: TextOverflow.ellipsis, style: OhtliUi.body(size: 12.5)),
              ],
            ),
          ),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: isSelected ? 1 : 0,
            child: const Icon(Icons.check_circle_rounded, color: OhtliColors.stormyTeal, size: 20),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // PASO 3: PROCESAMIENTO SMA (BLACKBOARD)
  // ==========================================
  Widget _buildBlackboardProcessingStep(bool isMobile) {
    if (_jobError != null) {
      return _buildJobErrorState(isMobile);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const SizedBox(height: 30),
        Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 110,
              height: 110,
              child: CircularProgressIndicator(
                value: _blackboardProgress / 100.0,
                strokeWidth: 4,
                valueColor: const AlwaysStoppedAnimation<Color>(OhtliColors.stormyTeal),
                backgroundColor: OhtliColors.stormyTeal.withOpacity(0.12),
              ),
            ),
            Container(
              width: 78,
              height: 78,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: OhtliColors.stormyTeal.withOpacity(0.12),
                shape: BoxShape.circle,
              ),
              child: SvgPicture.asset(
                'assets/icon_isologo.svg',
                colorFilter: const ColorFilter.mode(OhtliColors.stormyTeal, BlendMode.srcIn),
              ),
            ),
          ],
        ),
        const SizedBox(height: 28),
        Text(
          'Estamos armando tus rutas',
          textAlign: TextAlign.center,
          style: GoogleFonts.outfit(
            fontSize: isMobile ? 22 : 26,
            fontWeight: FontWeight.w800,
            color: OhtliColors.onyx,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _currentAgentName == 'Generador'
              ? 'Trazando el recorrido y calculando los traslados ${_selectedTransportMode == 'walking' ? 'a pie' : '(${plannerModeOf(_selectedTransportMode).label.toLowerCase()})'}...'
              : (_currentAgentName == 'Recomendador'
                  ? 'Dando los últimos toques a cada propuesta...'
                  : 'Buscando los lugares que van con tu estilo...'),
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(fontSize: 13, color: OhtliColors.subtleText),
        ),
        const SizedBox(height: 36),

        // Steps Visualization
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: OhtliColors.innerCardBg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: OhtliColors.cardBorder),
          ),
          child: Column(
            children: [
              _buildAgentStateRow(
                agentLabel: 'Entendemos lo que pediste',
                taskDesc: 'El Evaluador prepara los lugares según tu petición, tu estilo y tu presupuesto',
                isActive: _currentAgentName == 'Evaluador',
                isDone: _blackboardProgress > 35,
              ),
              const Divider(height: 24),
              _buildAgentStateRow(
                agentLabel: 'Trazamos el recorrido',
                taskDesc: _selectedTransportMode == 'walking'
                    ? 'Ordenamos las paradas para que camines lo justo'
                    : 'Ordenamos las paradas para que te traslades lo justo',
                isActive: _currentAgentName == 'Generador',
                isDone: _blackboardProgress > 70,
              ),
              const Divider(height: 24),
              _buildAgentStateRow(
                agentLabel: 'Revisamos que cumpla lo que pediste',
                taskDesc: 'Si a una opción le falta algo, el Evaluador corrige y el Generador vuelve a armarla',
                isActive: false,
                isDone: _blackboardProgress > 70,
              ),
              const Divider(height: 24),
              _buildAgentStateRow(
                agentLabel: 'Preparamos cada propuesta',
                taskDesc: 'Descripción de cada parada y costo estimado en MXN',
                isActive: _currentAgentName == 'Recomendador',
                isDone: _blackboardProgress >= 95,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAgentStateRow({
    required String agentLabel,
    required String taskDesc,
    required bool isActive,
    required bool isDone,
  }) {
    Color iconBg = isDone
        ? const Color(0xFF10B981)
        : (isActive ? OhtliColors.stormyTeal : OhtliColors.cardBorder);
    IconData icon = isDone
        ? Icons.check_rounded
        : (isActive ? Icons.sync_rounded : Icons.radio_button_unchecked_rounded);

    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: iconBg.withOpacity(0.15),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: iconBg, size: 18),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                agentLabel,
                style: GoogleFonts.outfit(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: isActive ? OhtliColors.stormyTeal : OhtliColors.onyx,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                taskDesc,
                style: GoogleFonts.inter(fontSize: 11, color: OhtliColors.subtleText),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==========================================
  // PASO 4: SELECTOR CINEMATOGRÁFICO DE OPCIONES DE VIAJE
  // ==========================================

  static String _upgradeImageUrl(String url, {int width = 1200, int quality = 85}) {
    final clean = url.trim();
    if (clean.isEmpty) return clean;
    if (clean.contains('unsplash.com')) {
      final uri = Uri.tryParse(clean);
      if (uri != null) {
        final query = Map<String, String>.from(uri.queryParameters);
        query['auto'] = 'format';
        query['fit'] = 'crop';
        query['w'] = width.toString();
        query['q'] = quality.toString();
        return uri.replace(queryParameters: query).toString();
      }
    }
    return clean;
  }

  /// Foto propia del lugar que trae la parada ('' si no tiene).
  static String _ownStopPhoto(Map<String, dynamic> stop) => ownStopPhoto(stop);

  /// Foto de la parada: solo la del propio lugar, con su crédito. Sin foto propia queda el ícono de
  /// la categoría: la de referencia era de otro lugar (trajineras de Xochimilco en el Hemiciclo a
  /// Juárez y en la Antigua sede de la Inquisición, demo E1 del 24-nov-2026).
  static ({String url, String credit}) _resolveStopPhoto(Map<String, dynamic> stop) {
    final raw = _ownStopPhoto(stop);
    if (raw.isEmpty) return (url: '', credit: '');
    return (url: _upgradeImageUrl(raw, width: 800, quality: 85), credit: (stop['photo_credit'] ?? '').toString());
  }

  static IconData _getStopCategoryIcon(String category) {
    final cat = category.toLowerCase().trim();
    switch (cat) {
      case 'cafe':
      case 'coffee':
        return Icons.local_cafe_rounded;
      case 'restaurant':
      case 'food':
        return Icons.restaurant_rounded;
      case 'fast_food':
        return Icons.fastfood_rounded;
      case 'bakery':
      case 'pastry':
        return Icons.bakery_dining_rounded;
      case 'museum':
        return Icons.museum_rounded;
      case 'park':
      case 'garden':
        return Icons.park_rounded;
      case 'artwork':
      case 'art':
      case 'monument':
        return Icons.palette_rounded;
      case 'bar':
      case 'cantina':
      case 'pub':
        return Icons.local_bar_rounded;
      case 'market':
      case 'marketplace':
      case 'music_store':
      case 'antiques':
      case 'crafts':
      case 'art_design':
      case 'bazaar':
        return Icons.storefront_rounded;
      case 'theatre':
      case 'theater':
      case 'cinema':
        return Icons.theater_comedy_rounded;
      case 'church':
      case 'cathedral':
        return Icons.church_rounded;
      default:
        return Icons.place_rounded;
    }
  }

  static Color _getStopCategoryColor(String category) {
    final cat = category.toLowerCase().trim();
    switch (cat) {
      case 'cafe':
      case 'coffee':
      case 'bakery':
        return const Color(0xFFD97706);
      case 'restaurant':
      case 'food':
        return const Color(0xFFEF4444);
      case 'museum':
      case 'artwork':
      case 'art':
        return OhtliColors.stormyTeal;
      case 'park':
      case 'garden':
        return const Color(0xFF10B981);
      case 'bar':
      case 'cantina':
      case 'pub':
        return const Color(0xFF8B5CF6);
      case 'market':
      case 'marketplace':
      case 'music_store':
      case 'antiques':
      case 'crafts':
      case 'art_design':
      case 'bazaar':
        return OhtliColors.accent;
      default:
        return OhtliColors.stormyTeal;
    }
  }

  // ==========================================
  // SELECTOR DE RUTAS (inspirado en la selección de opciones de Apple TV)
  // - La tarjeta enfocada se eleva y responde al cursor (parallax)
  // - Al abrirla, la misma tarjeta se transforma hasta ocupar toda la pantalla
  //   mientras el carrusel retrocede al fondo
  // ==========================================
  // Alto del encabezado: crece cuando el motor explica por qué hay menos de tres rutas (antes la
  // nota y el botón se salían de los 60 px y quedaban debajo de las tarjetas).
  double get _carouselHeaderHeight => _optionsNote != null ? 104.0 : 60.0;
  static const double _carouselFooterHeight = 52.0;

  /// «Ninguna me convence» va al pie del carrusel, centrado y siempre a la vista.
  bool get _showNoneConvinces => _activeJobId != null && !_isAiGroup;

  Widget _buildNoneConvincesButton() {
    return Center(
      child: OutlinedButton.icon(
        key: const ValueKey('none_convinces'),
        style: OutlinedButton.styleFrom(
          foregroundColor: OhtliColors.onyx.withValues(alpha: 0.82),
          side: BorderSide(color: OhtliColors.onyx.withValues(alpha: 0.2)),
          backgroundColor: OhtliColors.cardBg,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          minimumSize: const Size(0, 44),
          textStyle: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        onPressed: _noneConvinces,
        icon: const Icon(Icons.tune_rounded, size: 18),
        label: const Text('Ninguna me convence'),
      ),
    );
  }

  double _carouselFractionFor(double width, bool isMobile) {
    if (isMobile) return 0.90;
    if (width < 1100) return 0.86;
    if (width < 1500) return 0.82;
    return 0.78;
  }

  Widget _buildRouteTriadCarouselStep(bool isMobile) {
    if (_generatedOptions.isEmpty) {
      return widget.groupTripId != null
          ? const Center(child: CircularProgressIndicator(color: OhtliColors.stormyTeal))
          : const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final screen = MediaQuery.of(context).size;
        final double w = constraints.maxWidth.isFinite ? constraints.maxWidth : screen.width;
        final double h = constraints.maxHeight.isFinite ? constraints.maxHeight : screen.height * 0.85;

        final fraction = _carouselFractionFor(w, isMobile);
        final controller = _getTriadPageController(fraction);
        final double bottomGap = isMobile ? 8 : 20;
        final double footerH = _showNoneConvinces ? _carouselFooterHeight : 0;
        final double pageH = (h - _carouselHeaderHeight - footerH - bottomGap).clamp(240.0, double.infinity);
        final double pageW = w * fraction;
        const double cardMarginH = 10;
        const double cardMarginV = 8;

        // Rectángulo exacto de la tarjeta enfocada dentro del carrusel (punto de partida del morph)
        final compactRect = Rect.fromLTWH((w - pageW) / 2 + cardMarginH, _carouselHeaderHeight + cardMarginV, pageW - cardMarginH * 2, pageH - cardMarginV * 2);
        // Rectángulo final: toda la pantalla disponible
        final double inset = isMobile ? 0 : 12;
        final fullRect = Rect.fromLTWH(inset, 0, w - inset * 2, h - (isMobile ? 0 : inset));

        final headerMaxWidth = isMobile ? double.infinity : pageW;

        // Capa base: encabezado + carrusel. Se construye una vez y se reutiliza en cada frame.
        final baseLayer = Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(height: _carouselHeaderHeight, child: _buildCarouselHeader(controller, headerMaxWidth)),
            SizedBox(height: pageH, child: _buildCarouselPager(controller, isMobile)),
            if (_showNoneConvinces) SizedBox(height: _carouselFooterHeight, child: _buildNoneConvincesButton()),
          ],
        );

        final activeIndex = _activeCarouselIndex.clamp(0, _generatedOptions.length - 1);
        final activeOption = _generatedOptions[activeIndex];
        final detailContent = Padding(padding: EdgeInsets.all(isMobile ? 16 : 28), child: _buildInPageExpandedDetail(activeOption, activeIndex, isMobile, isEmbeddedInCard: true));

        return Focus(
          focusNode: _carouselFocusNode,
          autofocus: true,
          onKeyEvent: _handleCarouselKey,
          child: SizedBox(
            width: w,
            height: h,
            child: AnimatedBuilder(
              animation: _expandCurve,
              child: baseLayer,
              builder: (context, base) {
                final t = _expandCurve.value;
                final showOverlay = _expandController.value > 0.0005;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // El carrusel retrocede (escala + atenuación) como en el home de Apple TV
                    Positioned.fill(
                      child: IgnorePointer(
                        ignoring: showOverlay,
                        child: Opacity(
                          opacity: (1 - t * 1.15).clamp(0.0, 1.0),
                          child: Transform.scale(scale: 1 - 0.06 * t, child: base),
                        ),
                      ),
                    ),
                    if (showOverlay)
                      Positioned.fromRect(
                        rect: Rect.lerp(compactRect, fullRect, t)!,
                        // Durante el morph se ignora la inercia del scroll para que la transición sea estable
                        child: IgnorePointer(
                          ignoring: _expandController.isAnimating,
                          child: _buildExpandedCard(option: activeOption, index: activeIndex, isMobile: isMobile, t: t, startHeight: compactRect.height, detailContent: detailContent),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildCarouselHeader(PageController controller, double headerMaxWidth) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: headerMaxWidth),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.auto_awesome_rounded, size: 13, color: OhtliColors.accentText),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'PROPUESTAS CON IA · ${_activeCarouselIndex + 1} DE ${_generatedOptions.length}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: OhtliUi.eyebrow(OhtliColors.accentText),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _generatedOptions.length == 1 ? 'Tu ruta' : 'Elige tu ruta',
                      maxLines: 1,
                      style: GoogleFonts.outfit(fontSize: 26, fontWeight: FontWeight.w800, color: OhtliColors.onyx, height: 1.05, letterSpacing: -0.5),
                    ),
                    if (_optionsNote != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _optionsNote!,
                        key: const ValueKey('options_note'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(fontSize: 12.5, height: 1.4, color: OhtliColors.subtleText),
                      ),
                    ],
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(_generatedOptions.length, (idx) {
                  final isSelected = _activeCarouselIndex == idx;
                  return InkWell(
                    onTap: () {
                      controller.animateToPage(idx, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
                    },
                    borderRadius: BorderRadius.circular(4),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOutCubic,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: isSelected ? 28 : 10,
                      height: 8,
                      decoration: BoxDecoration(color: isSelected ? OhtliColors.stormyTeal : OhtliColors.onyx.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(4)),
                    ),
                  );
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCarouselPager(PageController controller, bool isMobile) {
    return Stack(
      alignment: Alignment.center,
      children: [
        PageView.builder(
          controller: controller,
          itemCount: _generatedOptions.length,
          onPageChanged: (idx) {
            _hoverTilt.value = Offset.zero;
            setState(() => _activeCarouselIndex = idx);
            _reportOptionShown();
          },
          itemBuilder: (context, index) {
            final isFocused = _activeCarouselIndex == index;
            // Escala/opacidad continuas según la posición real del PageView (sin saltos al soltar)
            return AnimatedBuilder(
              animation: controller,
              builder: (context, child) {
                double distance = (index - _activeCarouselIndex).abs().toDouble();
                if (controller.hasClients && controller.position.haveDimensions) {
                  distance = ((controller.page ?? _activeCarouselIndex.toDouble()) - index).abs();
                }
                final d = distance.clamp(0.0, 1.0);
                return Transform.scale(
                  scale: 1.0 - 0.12 * d,
                  child: Opacity(opacity: 1.0 - 0.48 * d, child: child),
                );
              },
              child: _buildCompactCard(option: _generatedOptions[index], isFocused: isFocused, isMobile: isMobile, index: index),
            );
          },
        ),
        if (!isMobile && _activeCarouselIndex > 0)
          Positioned(
            left: 20,
            child: _buildCarouselArrow(Icons.arrow_back_ios_new_rounded, () => controller.previousPage(duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic)),
          ),
        if (!isMobile && _activeCarouselIndex < _generatedOptions.length - 1)
          Positioned(
            right: 20,
            child: _buildCarouselArrow(Icons.arrow_forward_ios_rounded, () => controller.nextPage(duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic)),
          ),
      ],
    );
  }

  Widget _buildCarouselArrow(IconData icon, VoidCallback onTap) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.6),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white.withOpacity(0.2)),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.3), blurRadius: 10, offset: const Offset(0, 4))],
          ),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
      ),
    );
  }

  ({String title, String summary, String? costLabel, String timeStr, String coverUrl, List<dynamic> stops}) _routeCardData(Map<String, dynamic> option, int index) {
    final title = (option['editorial_headline'] ?? option['theme'] ?? 'Ruta ${index + 1}').toString();
    final pitch = (option['pitch'] ?? '').toString().trim();
    final summary = pitch.isNotEmpty ? pitch : (option['narrative_summary'] ?? '').toString();
    // Solo precios con dato (antes, sin total, se mostraban $250 inventados)
    final costLabel = optionCostLabel(optionKnownCost(option));
    final timeMins = _computeOptionTotalDuration(option);
    final List<dynamic> stops = option['route'] ?? [];

    // La misma portada que tendrá el viaje al elegirla (saveOptionAsTrip): foto propia de una
    // parada o ninguna. Antes aquí salía una postal por posición y al guardar otra foto.
    final coverUrl = _upgradeImageUrl(optionCover(option), width: 1400, quality: 85);

    final int hours = timeMins ~/ 60;
    final int minutes = timeMins % 60;
    final String timeStr = hours > 0 ? '$hours h $minutes min' : '$minutes min';
    return (title: title, summary: summary, costLabel: costLabel, timeStr: timeStr, coverUrl: coverUrl, stops: stops);
  }

  // Portada sin spinner: fondo oscuro estable + aparición suave (evita destellos al cambiar de vista).
  // Sin foto propia de ninguna parada, el fondo liso (ya no una postal de otro lugar).
  Widget _buildCoverImage(String url, {Offset parallax = Offset.zero}) {
    final plain = Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(colors: [Color(0xFF1F2937), Color(0xFF111827)], begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: const Center(child: Icon(Icons.explore_rounded, size: 48, color: Colors.white24)),
    );
    if (url.isEmpty) return plain;
    return Container(
      color: const Color(0xFF1E1E22),
      child: Transform.translate(
        offset: parallax,
        child: Transform.scale(
          scale: 1.0 + (parallax.distance / 12).clamp(0.0, 1.0) * 0.06,
          child: Image.network(
            url,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            gaplessPlayback: true,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded) return child;
              return AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 350), curve: Curves.easeOut, child: child);
            },
            errorBuilder: (context, error, stackTrace) => plain,
          ),
        ),
      ),
    );
  }

  Widget _buildOptionBadges(Map<String, dynamic> option, int index) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF2C666E), Color(0xFF3E8A8F)]),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: Colors.white.withValues(alpha: 0.25), width: 0.8),
          ),
          child: Text(
            'Opción ${index + 1}',
            style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.white),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.38),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: Colors.white.withValues(alpha: 0.18), width: 0.8),
            ),
            child: Text(
              (option['theme'] ?? 'Experiencia').toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white),
            ),
          ),
        ),
        if (_group != null && _group!.votersFor(index).isNotEmpty) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: OhtliColors.accentFill, borderRadius: BorderRadius.circular(30)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.how_to_vote_rounded, size: 13, color: Colors.white),
                const SizedBox(width: 4),
                Text('${_group!.votersFor(index).length}',
                    style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.white)),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildChooseRouteButton(Map<String, dynamic> option, bool isMobile, {bool compact = false}) {
    const fg = Colors.white;
    return ElevatedButton.icon(
      onPressed: _isSavingTrip ? null : () => _chooseRouteAndCreateTrip(option),
      icon: _isSavingTrip
          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
          : Icon(
              widget.groupTripId == null
                  ? Icons.alt_route_rounded
                  : (_myVote != null && _myVote == _generatedOptions.indexOf(option) ? Icons.check_rounded : Icons.how_to_vote_rounded),
              color: fg,
              size: compact ? 17 : 19),
      label: Text(
        _chooseLabel(option, compact: compact),
        style: GoogleFonts.outfit(fontSize: compact ? 13.5 : (isMobile ? 14 : 15), fontWeight: FontWeight.w800, color: fg),
      ),
      style: ElevatedButton.styleFrom(
        backgroundColor: OhtliColors.accentFill,
        foregroundColor: fg,
        disabledBackgroundColor: OhtliColors.accent.withValues(alpha: 0.6),
        padding: compact ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12) : EdgeInsets.symmetric(horizontal: isMobile ? 20 : 26, vertical: isMobile ? 14 : 17),
        shape: const StadiumBorder(),
        elevation: 0,
      ),
    );
  }

  Widget _buildCompactCard({required Map<String, dynamic> option, required bool isFocused, required bool isMobile, required int index}) {
    final data = _routeCardData(option, index);
    double verticalDragDelta = 0;

    Widget card(Offset tilt) {
      final hovering = tilt != Offset.zero;
      // Inclinación 3D sutil + elevación al pasar el cursor (efecto de foco de Apple TV)
      final transform = Matrix4.identity()
        ..setEntry(3, 2, 0.0009)
        ..rotateX(-tilt.dy * 0.06)
        ..rotateY(tilt.dx * 0.06)
        ..scale(hovering ? 1.015 : 1.0);
      return Transform(
        alignment: Alignment.center,
        transform: transform,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: isFocused ? Colors.white.withOpacity(0.35) : Colors.white.withOpacity(0.08), width: isFocused ? 1.8 : 1.0),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity(isFocused ? (hovering ? 0.45 : 0.35) : 0.15), blurRadius: isFocused ? (hovering ? 40 : 28) : 14, offset: Offset(0, hovering ? 18 : 10)),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: Stack(
              children: [
                Positioned.fill(child: _buildCoverImage(data.coverUrl, parallax: Offset(-tilt.dx * 14, -tilt.dy * 10))),
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.black.withOpacity(0.65), Colors.black.withOpacity(0.15), Colors.black.withOpacity(0.70), Colors.black.withOpacity(0.97)],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.28, 0.62, 1.0],
                      ),
                    ),
                  ),
                ),
                // Brillo especular que sigue al cursor
                if (hovering)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(center: Alignment(tilt.dx, tilt.dy), radius: 0.9, colors: [Colors.white.withOpacity(0.14), Colors.white.withOpacity(0.0)]),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: isMobile ? 16 : 22,
                  left: isMobile ? 16 : 24,
                  right: isMobile ? 16 : 24,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(child: _buildOptionBadges(option, index)),
                    ],
                  ),
                ),
                Positioned(
                  left: isMobile ? 16 : 26,
                  right: isMobile ? 16 : 26,
                  bottom: isMobile ? 16 : 24,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _buildMetaPill(Icons.schedule_rounded, data.timeStr),
                          if (data.costLabel != null) _buildMetaPill(Icons.payments_outlined, data.costLabel!),
                          _buildMetaPill(Icons.place_rounded, '${data.stops.length} paradas'),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        data.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.outfit(fontSize: isMobile ? 20 : 26, fontWeight: FontWeight.bold, color: Colors.white, height: 1.2),
                      ),
                      const SizedBox(height: 8),
                      if (data.summary.isNotEmpty)
                        Text(
                          data.summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(fontSize: isMobile ? 12 : 13.5, color: Colors.white.withOpacity(0.88), height: 1.35),
                        ),
                      const SizedBox(height: 14),
                      _buildCardRouteTrail(data.stops, option, index),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          _buildChooseRouteButton(option, isMobile),
                          const Spacer(),
                          if (isFocused && isMobile)
                            const Icon(Icons.keyboard_arrow_up_rounded, color: Colors.white60, size: 22)
                          else if (isFocused)
                            Flexible(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Flexible(
                                    child: Text(
                                      'Desplázate para ver detalles',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(fontSize: 11, color: Colors.white60),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white60, size: 18),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) => Listener(
        onPointerSignal: (event) => _handleCompactWheel(event, isFocused),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onHover: (event) {
            if (!isFocused || isMobile || _isDetailExpanded) return;
            final size = constraints.biggest;
            if (size.isEmpty || !size.isFinite) return;
            final local = event.localPosition;
            _hoverTilt.value = Offset(((local.dx / size.width) * 2 - 1).clamp(-1.0, 1.0), ((local.dy / size.height) * 2 - 1).clamp(-1.0, 1.0));
          },
          onExit: (_) {
            if (isFocused) _hoverTilt.value = Offset.zero;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (!isFocused) {
                _triadPageController?.animateToPage(index, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
              } else {
                _setDetailExpanded(true);
              }
            },
            onVerticalDragUpdate: (details) {
              if (!isFocused) return;
              verticalDragDelta += details.primaryDelta ?? 0;
            },
            onVerticalDragEnd: (details) {
              final velocity = details.primaryVelocity ?? 0;
              // Deslizar hacia arriba abre el detalle a pantalla completa
              if (isFocused && (velocity < -200 || verticalDragDelta < -40)) {
                _setDetailExpanded(true);
              }
              verticalDragDelta = 0;
            },
            child: isFocused
                ? ValueListenableBuilder<Offset>(
                    valueListenable: _hoverTilt,
                    builder: (context, tilt, _) => TweenAnimationBuilder<Offset>(
                      tween: Tween(end: tilt),
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      builder: (context, smoothTilt, _) => card(smoothTilt),
                    ),
                  )
                : card(Offset.zero),
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedCard({required Map<String, dynamic> option, required int index, required bool isMobile, required double t, required double startHeight, required Widget detailContent}) {
    final isDark = OhtliSettings.instance.isDarkMode;
    final data = _routeCardData(option, index);
    final scrollController = _getCardScrollController(index);

    // La portada arranca ocupando toda la tarjeta y se reduce a banner mientras la tarjeta crece
    final double bannerTarget = isMobile ? 300 : 320;
    final double bannerH = lerpDouble(startHeight, bannerTarget, t)!.clamp(bannerTarget, double.infinity);
    final double radius = lerpDouble(28, isMobile ? 0 : 20, t)!;
    final double contentReveal = ((t - 0.35) / 0.65).clamp(0.0, 1.0);

    return Listener(
      onPointerSignal: _handleDetailWheel,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E1E22) : Colors.white,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: Colors.white.withOpacity(0.35 * (1 - t)), width: 1.8),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.35 + 0.1 * t), blurRadius: 28 + 20 * t, offset: const Offset(0, 12))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: NotificationListener<ScrollNotification>(
            onNotification: _handleDetailScrollNotification,
            child: CustomScrollView(
              controller: scrollController,
              physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
              slivers: [
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: bannerH,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _buildCoverImage(data.coverUrl),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [Colors.black.withOpacity(0.60), Colors.black.withOpacity(0.15), Colors.black.withOpacity(0.90)],
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const [0.0, 0.45, 1.0],
                            ),
                          ),
                        ),
                        Positioned(
                          top: isMobile ? 14 : 22,
                          left: isMobile ? 16 : 24,
                          right: isMobile ? 16 : 24,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(child: _buildOptionBadges(option, index)),
                            ],
                          ),
                        ),
                        Positioned(
                          left: isMobile ? 16 : 28,
                          right: isMobile ? 16 : 28,
                          bottom: isMobile ? 16 : 24,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        _buildMetaPill(Icons.schedule_rounded, data.timeStr),
                                        if (data.costLabel != null) _buildMetaPill(Icons.payments_outlined, data.costLabel!),
                                        _buildMetaPill(Icons.place_rounded, '${data.stops.length} paradas'),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      data.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.outfit(fontSize: lerpDouble(isMobile ? 20 : 26, isMobile ? 24 : 32, t), fontWeight: FontWeight.bold, color: Colors.white, height: 1.15),
                                    ),
                                    // En móvil el botón va debajo del título para no comprimirlo
                                    if (isMobile) ...[
                                      const SizedBox(height: 12),
                                      _buildChooseRouteButton(option, isMobile),
                                    ],
                                  ],
                                ),
                              ),
                              if (!isMobile) ...[
                                const SizedBox(width: 12),
                                _buildChooseRouteButton(option, isMobile),
                              ],
                            ],
                          ),
                        ),
                        // Indicador para regresar (arrastrar / desplazar hacia arriba en el tope)
                        Positioned(
                          top: 6,
                          left: 0,
                          right: 0,
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: contentReveal,
                              child: Center(
                                child: Container(
                                  width: 40,
                                  height: 4,
                                  decoration: BoxDecoration(color: Colors.white.withOpacity(0.55), borderRadius: BorderRadius.circular(2)),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Opacity(
                    opacity: contentReveal,
                    child: Transform.translate(offset: Offset(0, 24 * (1 - contentReveal)), child: detailContent),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Trazado visual de la ruta en la tarjeta del carrusel
  Widget _buildCardRouteTrail(List<dynamic> stops, Map<String, dynamic> option, int index) {
    if (stops.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.38),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.route_rounded, color: OhtliColors.stormyTeal, size: 14),
                  const SizedBox(width: 6),
                  Text(
                    'RUTA Y PARADAS',
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.0,
                      color: Colors.white70,
                    ),
                  ),
                ],
              ),
              InkWell(
                onTap: () => _setDetailExpanded(true),
                child: Row(
                  children: [
                    Text(
                      'Ver en Mapa',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: OhtliColors.stormyTeal,
                      ),
                    ),
                    const SizedBox(width: 2),
                    const Icon(Icons.arrow_forward_ios_rounded, color: OhtliColors.stormyTeal, size: 10),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: stops.asMap().entries.map((entry) {
                final i = entry.key;
                final stop = entry.value as Map<String, dynamic>;
                final stopName = (stop['name'] ?? 'Lugar').toString();
                final isLast = i == stops.length - 1;

                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: () {
                        _openStopPoiModal(stop);
                      },
                      borderRadius: BorderRadius.circular(30),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(color: Colors.white.withOpacity(0.12)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 16,
                              height: 16,
                              decoration: const BoxDecoration(
                                color: OhtliColors.stormyTeal,
                                shape: BoxShape.circle,
                              ),
                              child: Center(
                                child: Text(
                                  '${i + 1}',
                                  style: GoogleFonts.inter(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              stopName.length > 20 ? '${stopName.substring(0, 18)}...' : stopName,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!isLast) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          color: Colors.white.withOpacity(0.4),
                          size: 13,
                        ),
                      ),
                    ],
                  ],
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // DETALLE COMPLETO EXPANDIDO EN LA PÁGINA (MAPA + CRONOLOGÍA)
  // ==========================================
  Widget _buildInPageExpandedDetail(
    Map<String, dynamic> option,
    int index,
    bool isMobile, {
    bool isEmbeddedInCard = false,
  }) {
    final isDark = OhtliSettings.instance.isDarkMode;
    final summary = (option['narrative_summary'] ?? '').toString();
    // Solo precios con dato: entradas con precio conocido + traslados, y cuántas paradas no lo tienen
    final knownCost = optionKnownCost(option);
    final List<dynamic> rawStops = option['route'] ?? [];
    _prefetchStopPois(rawStops);

    String fmtMins(int mins) {
      final h = mins ~/ 60;
      final m = mins % 60;
      if (h == 0) return '$m min';
      return m == 0 ? '$h h' : '$h h $m min';
    }

    final int timeMins = _computeOptionTotalDuration(option);
    int totalStayMins = 0;
    int totalWalkMins = 0;
    for (final s in rawStops) {
      if (s is Map) {
        totalStayMins += (s['stay_duration_mins'] as num?)?.toInt() ?? 60;
        totalWalkMins += (s['travel_time_from_prev_mins'] as num?)?.toInt() ?? 0;
      }
    }
    final optionMode = plannerModeOf(option['transport_mode']?.toString());
    final bool onFoot = optionMode.id == 'walking';
    final travelMins = (option['total_travel_mins'] as num?)?.toInt() ?? totalWalkMins;
    final travelKm = (option['total_travel_km'] as num?)?.toDouble();
    final transportCost = (option['total_transport_cost_mxn'] as num?)?.toDouble() ?? 0.0;
    final walkingKm = (option['total_walking_km'] as num?)?.toDouble() ??
        (option['osm_route'] is Map ? (option['osm_route']['total_distance_km'] as num?)?.toDouble() : null) ??
        rawStops.fold<double>(0.0, (acc, s) => acc + (s is Map ? ((s['travel_distance_from_prev_km'] as num?)?.toDouble() ?? 0.0) : 0.0));

    // Enlace opcional a Google Maps con las paradas como waypoints
    final waypointNames = <String>[];
    for (int i = 0; i < rawStops.length; i++) {
      final s = rawStops[i] as Map<String, dynamic>;
      final stopName = (s['name'] ?? 'Parada ${i + 1}').toString();
      double? lat = (s['lat'] as num?)?.toDouble() ?? (s['latitude'] as num?)?.toDouble();
      double? lng = (s['lng'] as num?)?.toDouble() ?? (s['longitude'] as num?)?.toDouble();
      final loc = s['location'] ?? s['coords'] ?? s['coordinates'];
      if (loc != null) {
        if (loc is Map) {
          lat ??= (loc['lat'] as num?)?.toDouble() ?? (loc['latitude'] as num?)?.toDouble();
          lng ??= (loc['lng'] as num?)?.toDouble() ?? (loc['longitude'] as num?)?.toDouble();
        } else {
          try {
            lat ??= (loc as dynamic).latitude as double?;
            lng ??= (loc as dynamic).longitude as double?;
          } catch (_) {}
        }
      }
      waypointNames.add(lat != null && lng != null ? '$lat,$lng' : Uri.encodeComponent('$stopName, CDMX'));
    }
    String googleMapsDirectionsUrl = '';
    if (waypointNames.isNotEmpty) {
      final waypoints = waypointNames.length > 2 ? waypointNames.sublist(1, waypointNames.length - 1).join('|') : '';
      googleMapsDirectionsUrl = 'https://www.google.com/maps/dir/?api=1&origin=${waypointNames.first}'
          '&destination=${waypointNames.last}${waypoints.isNotEmpty ? '&waypoints=$waypoints' : ''}'
          '&travelmode=${optionMode.googleTravelMode}';
    }

    final textPrimary = isDark ? Colors.white : OhtliColors.onyx;
    final textSecondary = isDark ? Colors.white70 : OhtliColors.subtleText;
    final surface = isDark ? const Color(0xFF26262B) : OhtliColors.innerCardBg;
    final hairline = isDark ? Colors.white.withOpacity(0.08) : OhtliColors.cardBorder;

    Widget sectionHeader(String eyebrow, String title, {Widget? trailing}) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  eyebrow,
                  style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.6, color: OhtliColors.stormyTeal),
                ),
                const SizedBox(height: 4),
                Text(
                  title,
                  style: GoogleFonts.outfit(fontSize: isMobile ? 20 : 24, fontWeight: FontWeight.w700, color: textPrimary, height: 1.15),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      );
    }

    Widget statTile(IconData icon, String value, String label, Color accent) {
      return Container(
        padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 16, vertical: isMobile ? 12 : 14),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: hairline),
        ),
        child: Row(
          children: [
            Container(
              width: isMobile ? 30 : 36,
              height: isMobile ? 30 : 36,
              decoration: BoxDecoration(color: accent.withOpacity(0.14), borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: isMobile ? 16 : 18, color: accent),
            ),
            SizedBox(width: isMobile ? 10 : 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.outfit(fontSize: isMobile ? 15 : 17, fontWeight: FontWeight.w700, color: textPrimary),
                  ),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(fontSize: 11, color: textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final stats = [
      statTile(Icons.schedule_rounded, fmtMins(timeMins), 'Duración total', OhtliColors.stormyTeal),
      statTile(
          Icons.payments_outlined,
          knownCost.unknown > 0 && knownCost.known <= 0
              ? 'Sin dato'
              : '${knownCost.unknown > 0 ? 'Desde ' : ''}\$${knownCost.known.toStringAsFixed(0)}',
          knownCost.unknown > 0
              ? (knownCost.unknown == 1 ? '1 parada sin precio con dato' : '${knownCost.unknown} paradas sin precio con dato')
              : (transportCost > 0 ? 'Costo (incl. \$${transportCost.toStringAsFixed(0)} traslados)' : 'Costo (MXN)'),
          OhtliColors.accent),
      statTile(Icons.place_rounded, '${rawStops.length} paradas', '${fmtMins(totalStayMins)} en sitio', OhtliColors.accent),
      onFoot
          ? statTile(Icons.directions_walk_rounded, '${walkingKm.toStringAsFixed(1)} km', '${fmtMins(totalWalkMins)} caminando', const Color(0xFF3F8F5B))
          : statTile(optionMode.icon, '${(travelKm ?? walkingKm).toStringAsFixed(1)} km',
              '${fmtMins(travelMins)} de traslado', const Color(0xFF3F8F5B)),
    ];

    Widget stopCard(int idx) {
      final stop = rawStops[idx] as Map<String, dynamic>;
      final stopName = (stop['name'] ?? 'Parada ${idx + 1}').toString();
      final arrival = stop['arrival_time']?.toString();
      final departure = stop['departure_time']?.toString();
      final stayMins = (stop['stay_duration_mins'] as num?)?.toInt() ?? 60;
      // Precio solo con dato; el estimado del motor es interno (decisión del usuario, 5-dic)
      final stopPrice = stopKnownPrice(stop);
      final photo = _resolveStopPhoto(stop);
      final category = (stop['category'] ?? stop['type'] ?? 'cultural').toString();
      final catIcon = _getStopCategoryIcon(category);
      final catColor = _getStopCategoryColor(category);
      final address = (stop['address'] ?? stop['alcaldia'] ?? 'Ciudad de México').toString();
      // Sin calificación en el catálogo no se muestra ninguna (antes se rellenaba con 4.8)
      final rating = (stop['rating'] as num?)?.toDouble();
      // Lo que escribió el Recomendador para esta parada; si no hay, la descripción del lugar.
      final nar = _stopNarration(option, stop);
      final narText = [nar['highlight'] ?? '', nar['story'] ?? ''].where((t) => t.isNotEmpty).join(' — ');
      final about = narText.isNotEmpty ? null : _stopSourcedDescription(stop);
      final desc = narText.isNotEmpty ? narText : (about?.text ?? '');
      final photoSize = isMobile ? 92.0 : 128.0;
      Widget wrapInfo(Widget c) => isMobile ? c : Expanded(child: c);

      Widget chip(Widget child, Color color) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(20)),
            child: child,
          );

      return Material(
        color: surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: () => _openStopPoiModal(stop),
          borderRadius: BorderRadius.circular(18),
          mouseCursor: SystemMouseCursors.click,
          splashColor: OhtliColors.stormyTeal.withOpacity(0.10),
          highlightColor: OhtliColors.stormyTeal.withOpacity(0.05),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: hairline),
            ),
            // En móvil la foto va arriba a todo lo ancho para dar espacio a la descripción
            child: Flex(
              direction: isMobile ? Axis.vertical : Axis.horizontal,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    width: isMobile ? double.infinity : photoSize,
                    height: isMobile ? 150 : photoSize,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (photo.url.isEmpty)
                          Container(
                            color: catColor.withOpacity(0.10),
                            child: Center(child: Icon(catIcon, size: 30, color: catColor.withOpacity(0.6))),
                          )
                        else
                          Image.network(
                            // Tamaño estándar de Wikimedia justo para la tarjeta (las fotos vienen a 1280 px)
                            CdmxPhotos.sized(photo.url, isMobile ? 420 : photoSize, MediaQuery.devicePixelRatioOf(context)),
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            frameBuilder: (context, child, frame, sync) => sync
                                ? child
                                : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 300), child: child),
                            errorBuilder: (context, error, stackTrace) => Container(
                              color: catColor.withOpacity(0.10),
                              child: Center(child: Icon(catIcon, size: 30, color: catColor.withOpacity(0.6))),
                            ),
                          ),
                        if (photo.credit.isNotEmpty)
                          Positioned(left: 4, right: 4, bottom: 4, child: Align(alignment: Alignment.bottomLeft, child: PhotoCredit(photo.credit, fontSize: 8))),
                      ],
                    ),
                  ),
                ),
                SizedBox(width: 14, height: isMobile ? 12 : 0),
                wrapInfo(Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          chip(
                            Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(catIcon, size: 12, color: catColor),
                              const SizedBox(width: 4),
                              Text(Poi.categoryLabel(category).toUpperCase(),
                                  style: GoogleFonts.inter(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: catColor)),
                            ]),
                            catColor,
                          ),
                          if (rating != null) chip(
                            Row(mainAxisSize: MainAxisSize.min, children: [
                              const Icon(Icons.star_rounded, size: 12, color: OhtliColors.rating),
                              const SizedBox(width: 3),
                              Text(rating.toStringAsFixed(1),
                                  style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w700, color: const Color(0xFFB07E00))),
                            ]),
                            OhtliColors.rating,
                          ),
                          chip(
                            Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(Icons.schedule_rounded, size: 12, color: OhtliColors.accent),
                              const SizedBox(width: 4),
                              Text(
                                arrival != null ? '$arrival${departure != null ? ' – $departure' : ''} · $stayMins min' : '$stayMins min',
                                style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w700, color: OhtliColors.accent),
                              ),
                            ]),
                            OhtliColors.accent,
                          ),
                          // El motor la acomodó con el horario común de su tipo de lugar: no hay
                          // horario registrado (time_window_source del Generador). Al aire libre
                          // (plaza, calle, monumento sin puerta) no hace falta.
                          if (stop['time_window_source'] == 'tipico')
                            Tooltip(
                              message: 'No tenemos el horario registrado de este lugar: lo acomodamos con el horario común de su tipo. Confírmalo antes de ir.',
                              child: chip(
                                Row(key: const ValueKey('hours_unconfirmed'), mainAxisSize: MainAxisSize.min, children: [
                                  Icon(Icons.help_outline_rounded, size: 12, color: textSecondary),
                                  const SizedBox(width: 4),
                                  Text('Horario por confirmar',
                                      style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w700, color: textSecondary)),
                                ]),
                                textSecondary,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        stopName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.outfit(fontSize: isMobile ? 16 : 18, fontWeight: FontWeight.w700, color: textPrimary, height: 1.2),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Icon(Icons.location_on_outlined, size: 13, color: textSecondary),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              address,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(fontSize: 11.5, color: textSecondary),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            stopPrice == null
                                ? 'Precio sin dato'
                                : (stopPrice > 0 ? '\$${stopPrice.toStringAsFixed(0)} MXN' : 'Gratis'),
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: stopPrice == null ? FontWeight.w500 : FontWeight.w700,
                              color: stopPrice == null ? textSecondary : (stopPrice > 0 ? textPrimary : const Color(0xFF3F8F5B)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // Descripción idéntica a la del detalle del lugar, con su fuente; sin texto con
                      // fuente no hay descripción
                      if (desc.isNotEmpty) ...[
                        Text(
                          desc,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(fontSize: 12.5, color: textSecondary, height: 1.5),
                        ),
                        // Fuente, licencia y enlace solo cuando vienen (igual que en la ficha del lugar)
                        if (about != null && about.sourceName.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: PoiSourceLine(about: about, fontSize: 11, showEditorial: false),
                          ),
                        const SizedBox(height: 8),
                      ],
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Ver detalles del lugar',
                            style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700, color: OhtliColors.stormyTeal),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.arrow_forward_rounded, size: 14, color: OhtliColors.stormyTeal),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget walkConnector(int idx) {
      final nextStop = rawStops[idx + 1] as Map<String, dynamic>;
      final nextWalkMins = (nextStop['travel_time_from_prev_mins'] as num?)?.toInt() ?? 10;
      final nextDistKm = (nextStop['travel_distance_from_prev_km'] as num?)?.toDouble() ?? 0.8;
      // Medio de este tramo según el motor (los tramos cortos van a pie aunque el medio sea otro).
      final legMode = plannerModeOf(nextStop['transport_mode']?.toString() ?? 'walking');
      final legCost = (nextStop['transport_cost_mxn'] as num?)?.toDouble() ?? 0.0;
      final legLabel = legMode.id == 'walking' ? 'a pie' : legMode.label.toLowerCase();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(legMode.icon, size: 15, color: OhtliColors.stormyTeal),
            const SizedBox(width: 6),
            Text(
              '$nextWalkMins min · ${nextDistKm.toStringAsFixed(1)} km $legLabel'
              '${legCost > 0 ? ' · ~\$${legCost.toStringAsFixed(0)}' : ''}',
              style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600, color: textSecondary),
            ),
          ],
        ),
      );
    }

    Widget? finalConnector() {
      final leg = option['final_leg'];
      if (leg is! Map) return null;
      final mins = (leg['mins'] as num?)?.toInt() ?? 0;
      final km = (leg['km'] as num?)?.toDouble() ?? 0.0;
      final legMode = plannerModeOf(leg['transport_mode']?.toString() ?? 'walking');
      final cost = (leg['transport_cost_mxn'] as num?)?.toDouble() ?? 0.0;
      final toOrigin = leg['to'] == 'origin';
      final where = toOrigin ? 'Regreso al punto de partida' : 'Llegada al punto final';
      final how = km <= 0.05
          ? 'ya estás ahí'
          : '$mins min · ${km.toStringAsFixed(1)} km ${legMode.id == 'walking' ? 'a pie' : legMode.label.toLowerCase()}'
              '${cost > 0 ? ' · ~\$${cost.toStringAsFixed(0)}' : ''}';
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(toOrigin ? Icons.u_turn_left_rounded : Icons.flag_rounded, size: 15, color: OhtliColors.stormyTeal),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                '$where · $how',
                style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600, color: textSecondary),
              ),
            ),
          ],
        ),
      );
    }

    final timeline = Column(
      children: List.generate(rawStops.length, (idx) {
        final isLast = idx == rawStops.length - 1;
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 32,
                child: Column(
                  children: [
                    const SizedBox(height: 14),
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: OhtliColors.stormyTeal,
                        shape: BoxShape.circle,
                        border: Border.all(color: isDark ? const Color(0xFF1E1E22) : Colors.white, width: 3),
                        boxShadow: [BoxShadow(color: OhtliColors.stormyTeal.withOpacity(0.35), blurRadius: 8, offset: const Offset(0, 2))],
                      ),
                      child: Center(
                        child: Text('${idx + 1}', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white)),
                      ),
                    ),
                    if (!isLast)
                      Expanded(
                        child: Container(
                          width: 2,
                          margin: const EdgeInsets.only(top: 4),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [OhtliColors.stormyTeal.withOpacity(0.45), OhtliColors.stormyTeal.withOpacity(0.15)],
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    stopCard(idx),
                    if (!isLast) walkConnector(idx) else (finalConnector() ?? const SizedBox(height: 4)),
                  ],
                ),
              ),
            ],
          ),
        );
      }),
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Por qué esta alternativa es para la persona y sus puntos fuertes (Recomendador).
        if ((option['pitch'] ?? '').toString().trim().isNotEmpty) ...[
          Text(
            (option['pitch']).toString().trim(),
            style: GoogleFonts.outfit(fontSize: isMobile ? 17 : 20, fontWeight: FontWeight.w700, color: textPrimary, height: 1.35),
          ),
          const SizedBox(height: 12),
        ],
        // Lo que el Agente Evaluador decidió por la persona (lo que no definió) y lo que no pudo
        // resolver: se dice, no se esconde.
        for (final (key, icon, color) in [
          ('choices', Icons.auto_fix_high_rounded, OhtliColors.stormyTeal),
          ('limitations', Icons.info_outline_rounded, OhtliColors.warning),
        ])
          for (final t in ((option[key] as List?) ?? const []).take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 17, color: color)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${t.toString()[0].toUpperCase()}${t.toString().substring(1)}.',
                    style: GoogleFonts.inter(fontSize: 13, color: textSecondary, height: 1.45),
                  ),
                ),
              ]),
            ),
        // Por qué la ruta va en ese orden (Recomendador).
        if ((option['route_rationale'] ?? '').toString().trim().isNotEmpty) ...[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(Icons.alt_route_rounded, size: 18, color: OhtliColors.stormyTeal),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                (option['route_rationale']).toString().trim(),
                style: GoogleFonts.inter(fontSize: 13.5, color: textSecondary, height: 1.5),
              ),
            ),
          ]),
          const SizedBox(height: 12),
        ],
        if (((option['highlights'] as List?) ?? const []).isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final h in (option['highlights'] as List).take(3))
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: OhtliColors.stormyTeal.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.check_circle_rounded, size: 15, color: OhtliColors.stormyTeal),
                    const SizedBox(width: 6),
                    Flexible(child: Text(h.toString(), style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: textPrimary))),
                  ]),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        if (summary.isNotEmpty) ...[
          Text(
            summary,
            style: GoogleFonts.inter(fontSize: isMobile ? 14.5 : 16, color: textPrimary.withOpacity(0.85), height: 1.6),
          ),
          const SizedBox(height: 22),
        ],
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth >= 900 ? 4 : 2;
            const gap = 10.0;
            final tileW = (c.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: stats.map((t) => SizedBox(width: tileW, child: t)).toList(),
            );
          },
        ),
        const SizedBox(height: 36),
        sectionHeader(
          'RECORRIDO',
          'Mapa de la ruta',
          trailing: googleMapsDirectionsUrl.isEmpty
              ? null
              : TextButton.icon(
                  onPressed: () => web.window.open(googleMapsDirectionsUrl, '_blank'),
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: Text('Abrir en Google Maps', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700)),
                  style: TextButton.styleFrom(
                    foregroundColor: OhtliColors.stormyTeal,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  ),
                ),
        ),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: hairline),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(isDark ? 0.3 : 0.06), blurRadius: 18, offset: const Offset(0, 6))],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: OsrmMapWidget(
              stops: rawStops,
              startPoint: _optionEndpoints(option).start,
              endPoint: _optionEndpoints(option).end,
              routeGeometry: (option['osm_route_geometry'] as List<dynamic>?) ??
                  (option['osm_route'] is Map ? (option['osm_route']['coordinates'] as List<dynamic>?) : null),
              // Cada tramo con su medio (a pie, puntos) y unido al inicio, las paradas y el fin.
              routeLegs: optionPieces(option, start: _latLngOf(_optionEndpoints(option).start), end: _latLngOf(_optionEndpoints(option).end)),
              height: isMobile ? 260 : 380,
              isDark: isDark,
              onStopSelected: (stop) => _openStopPoiModal(stop),
              modeIcon: optionMode.icon,
              modeLabel: optionMode.label,
              googleTravelMode: optionMode.googleTravelMode,
            ),
          ),
        ),
        const SizedBox(height: 40),
        sectionHeader(
          'ITINERARIO',
          'Cronología de paradas',
          trailing: isMobile
              ? null
              : Text(
                  '${fmtMins(totalStayMins)} de estancia · ${fmtMins(totalWalkMins)} de traslado',
                  style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
                ),
        ),
        const SizedBox(height: 18),
        timeline,
        const SizedBox(height: 36),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _isSavingTrip ? null : () => _chooseRouteAndCreateTrip(option),
                icon: _isSavingTrip
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check_circle_rounded, color: Colors.white, size: 20),
                label: Text(
                  _chooseLabel(option),
                  style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: 0.3),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: OhtliColors.stormyTeal,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 18),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                  elevation: 6,
                  shadowColor: OhtliColors.stormyTeal.withOpacity(0.5),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );

    // Ancho de lectura cómodo en pantallas amplias
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: content,
      ),
    );
  }

  Widget _buildMetaPill(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white),
          const SizedBox(width: 5),
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

/// Tarjeta de «Ideas para empezar»: un tinte suave del color de acento, el icono en un mosaico con
/// degradado, la idea como cita y «Usar esta idea». Al pasar el puntero se eleva un poco.
class _IdeaCard extends StatefulWidget {
  final IconData icon;
  final String title;
  final String body;
  final Color accent;
  final bool compact;
  final VoidCallback onTap;
  const _IdeaCard({
    required this.icon,
    required this.title,
    required this.body,
    required this.accent,
    required this.compact,
    required this.onTap,
  });

  @override
  State<_IdeaCard> createState() => _IdeaCardState();
}

class _IdeaCardState extends State<_IdeaCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final a = widget.accent;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, _hover ? -4 : 0, 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(a.withValues(alpha: dark ? 0.20 : 0.12), OhtliColors.cardBg),
              OhtliColors.cardBg,
            ],
          ),
          border: Border.all(color: a.withValues(alpha: _hover ? 0.55 : 0.22), width: _hover ? 1.4 : 1),
          boxShadow: [
            BoxShadow(
              color: a.withValues(alpha: _hover ? 0.22 : 0.08),
              blurRadius: _hover ? 26 : 16,
              offset: Offset(0, _hover ? 12 : 6),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: widget.onTap,
            child: Padding(
              padding: EdgeInsets.all(widget.compact ? 14 : 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(13),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [a, Color.lerp(a, OhtliColors.xoconostle, 0.45)!],
                        ),
                        boxShadow: [BoxShadow(color: a.withValues(alpha: 0.35), blurRadius: 10, offset: const Offset(0, 4))],
                      ),
                      child: Icon(widget.icon, size: 21, color: Colors.white),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.w800, color: OhtliColors.onyx)),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  Text(
                    '«${widget.body}»',
                    maxLines: widget.compact ? 3 : 4,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      height: 1.5,
                      fontStyle: FontStyle.italic,
                      color: OhtliColors.onyx.withValues(alpha: 0.78),
                    ),
                  ),
                  if (!widget.compact) const Spacer(),
                  const SizedBox(height: 12),
                  Row(children: [
                    Text('Usar esta idea',
                        style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w800, color: a)),
                    const SizedBox(width: 4),
                    AnimatedSlide(
                      duration: const Duration(milliseconds: 220),
                      offset: Offset(_hover ? 0.3 : 0, 0),
                      child: Icon(Icons.arrow_forward_rounded, size: 16, color: a),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
