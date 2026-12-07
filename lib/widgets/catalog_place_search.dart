import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/poi_model.dart';
import '../services/trip_intent_service.dart';
import '../theme/colors.dart';
import 'ohtli_ui.dart';

typedef CatalogSearch = Future<List<PlaceHit>> Function(String q, {Map<String, double>? near});

/// Buscador de lugares del catálogo de Ohtli (/v1/places-search), no de Google: sirve para decir con
/// qué otro lugar del catálogo es el mismo («Está repetido»).
class CatalogPlaceSearch extends StatefulWidget {
  final String hintText;

  /// Lugar que no se ofrece: el mismo que se está reportando.
  final String? excludePoiId;

  /// Otros que tampoco se ofrecen (los que ya se eligieron).
  final Set<String> exclude;

  /// Al elegir, el campo se vacía para buscar otro (si no, queda el nombre del elegido).
  final bool clearOnSelect;

  /// Para ordenar por cercanía.
  final Map<String, double>? near;
  final ValueChanged<PlaceHit> onSelected;

  /// Por defecto, [searchCatalogPlaces] (las pruebas pasan otra).
  final CatalogSearch? search;

  const CatalogPlaceSearch({
    super.key,
    required this.onSelected,
    this.hintText = 'Busca el otro lugar por su nombre',
    this.excludePoiId,
    this.exclude = const {},
    this.clearOnSelect = false,
    this.near,
    this.search,
  });

  @override
  State<CatalogPlaceSearch> createState() => _CatalogPlaceSearchState();
}

class _CatalogPlaceSearchState extends State<CatalogPlaceSearch> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  List<PlaceHit> _results = const [];
  bool _loading = false;
  bool _searched = false;
  int _requestId = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    if (value.trim().length < 2) {
      setState(() {
        _results = const [];
        _searched = false;
        _loading = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final id = ++_requestId;
      setState(() => _loading = true);
      final search = widget.search ?? searchCatalogPlaces;
      final found = await search(value, near: widget.near);
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _searched = true;
        _results = [
          for (final p in found)
            if (p.poiId != widget.excludePoiId && !widget.exclude.contains(p.poiId)) p,
        ];
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const ValueKey('catalog_place_search_field'),
          controller: _controller,
          onChanged: _onChanged,
          style: GoogleFonts.inter(fontSize: 14.5, color: OhtliColors.onyx),
          decoration: InputDecoration(
            hintText: widget.hintText,
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _loading
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: OhtliColors.stormyTeal),
                    ),
                  )
                : null,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            isDense: true,
          ),
        ),
        if (_searched && !_loading && _results.isEmpty) ...[
          const SizedBox(height: 8),
          Text('No encontramos ese lugar en el catálogo de Ohtli.', style: OhtliUi.body(size: 13)),
        ],
        if (_results.isNotEmpty) ...[
          const SizedBox(height: 8),
          OhtliSurface(
            radius: 16,
            padding: const EdgeInsets.symmetric(vertical: 4),
            // Las filas pintan su toque en un Material propio, no detrás del fondo de la tarjeta
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final p in _results.take(6))
                    ListTile(
                      key: ValueKey('catalog_place_${p.poiId}'),
                      dense: true,
                      leading: Icon(Icons.place_outlined, color: OhtliColors.accentText),
                      title: Text(
                        p.name,
                        style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600, color: OhtliColors.onyx),
                      ),
                      subtitle: Text(catalogPlaceDetail(p), style: OhtliUi.body(size: 12.5)),
                      onTap: () {
                        _controller.text = widget.clearOnSelect ? '' : p.name;
                        setState(() {
                          _results = const [];
                          _searched = false;
                        });
                        widget.onSelected(p);
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// «Cafetería · Coyoacán»: tipo y alcaldía, lo que haya.
String catalogPlaceDetail(PlaceHit p) => [
  if ((p.category ?? '').isNotEmpty) Poi.categoryLabel(p.category),
  if ((p.alcaldia ?? '').trim().isNotEmpty) p.alcaldia!.trim(),
].join(' · ');
