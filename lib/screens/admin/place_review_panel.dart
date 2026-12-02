import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/place_review_service.dart';
import '../../theme/colors.dart';
import '../../utils/friendly_errors.dart';
import '../../widgets/ohtli_ui.dart';

/// Lugares en revisión por ráfagas de señales negativas (protección contra review bombing).
/// Va arriba de los reportes de lugares en la bandeja de administración; si no hay ninguno, no
/// ocupa espacio. El motor congela el multiplicador del lugar hasta que se decide aquí.
class PlaceReviewPanel extends StatefulWidget {
  const PlaceReviewPanel({super.key});

  @override
  State<PlaceReviewPanel> createState() => _PlaceReviewPanelState();
}

class _PlaceReviewPanelState extends State<PlaceReviewPanel> {
  List<PlaceUnderReview> _places = const [];
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final places = await PlaceReviewService.list();
      if (mounted) setState(() => _places = places);
    } catch (_) {
      // Sin conexión con el motor: el panel simplemente no aparece
    }
  }

  Future<void> _decide(PlaceUnderReview p, {required bool attack}) async {
    setState(() => _busy.add(p.poiId));
    try {
      String done;
      if (attack) {
        final n = await PlaceReviewService.discard(p.poiId);
        done = 'Se descartaron $n señales de ${p.name}.';
      } else {
        await PlaceReviewService.release(p.poiId);
        done = 'Las señales de ${p.name} contarán desde el próximo recálculo.';
      }
      if (!mounted) return;
      setState(() => _places = _places.where((x) => x.poiId != p.poiId).toList());
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e, fallback: 'No se pudo guardar la decisión. Intenta de nuevo.')),
          backgroundColor: OhtliColors.warning,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(p.poiId));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_places.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: OhtliColors.cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: OhtliColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, size: 20, color: OhtliColors.warningText),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Lugares en revisión (${_places.length})',
                  style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: OhtliColors.onyx),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Recibieron de golpe muchas señales negativas, sobre todo de cuentas nuevas. Su posición en '
            'las recomendaciones quedó congelada hasta que decidas.',
            style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText),
          ),
          for (final p in _places) _row(p),
        ],
      ),
    );
  }

  Widget _row(PlaceUnderReview p) {
    final busy = _busy.contains(p.poiId);
    final share = (p.newAccountsShare * 100).round();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            p.name,
            style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w600, color: OhtliColors.onyx),
          ),
          const SizedBox(height: 2),
          Text(
            '${p.recentNegatives} señales negativas en 48 h (lo normal es ${p.baseline.toStringAsFixed(1)}); '
            '$share % de cuentas nuevas.',
            style: GoogleFonts.inter(fontSize: 12.5, color: OhtliColors.subtleText),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OhtliPrimaryButton(
                compact: true,
                label: 'Es un ataque: descartar',
                icon: Icons.block,
                loading: busy,
                onPressed: busy ? null : () => _decide(p, attack: true),
              ),
              OhtliSecondaryButton(compact: true, label: 'Son legítimas', icon: Icons.check, onPressed: busy ? null : () => _decide(p, attack: false)),
            ],
          ),
        ],
      ),
    );
  }
}
