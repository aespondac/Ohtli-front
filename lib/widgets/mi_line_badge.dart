import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/cdmx_transit.dart';
import '../services/mi_signage.dart';

/// Insignia de una línea como en la señalética de Movilidad Integrada: el logotipo del
/// organismo y, junto, el identificador de la línea (oficial del manual si existe; si no, su
/// número en un cuadro del color de la línea, como las rutas de RTP en los letreros).
/// Fuera de MI (Suburbano, El Insurgente, Pumabús) queda un cuadro con sigla y número.
class MiLineBadge extends StatelessWidget {
  final TransitLineStyle style;
  final bool large;
  const MiLineBadge(this.style, {super.key, this.large = false});

  double get size => large ? 30 : 22;

  @override
  Widget build(BuildContext context) {
    final logo = miSystemLogo(style.system);
    return Semantics(
      label: style.longLabel,
      excludeSemantics: true,
      child: logo == null
          ? _drawn(withPrefix: true)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _asset(logo),
                SizedBox(width: large ? 3 : 2),
                if (miLineTile(style.system, style.line) case final tile?) _asset(tile) else _drawn(withPrefix: false),
              ],
            ),
    );
  }

  Widget _asset(String path) => Image.asset(path, width: size, height: size, filterQuality: FilterQuality.medium);

  /// Cuadro del color de la línea con su número (y la sigla del sistema si va sin logotipo).
  Widget _drawn({required bool withPrefix}) {
    final ink = Color(style.textColor);
    return Container(
      constraints: BoxConstraints(minWidth: size, minHeight: size),
      padding: EdgeInsets.symmetric(horizontal: large ? 6 : 4),
      decoration: BoxDecoration(color: Color(style.color), borderRadius: BorderRadius.circular(large ? 7 : 5)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (style.system == null) ...[
            Icon(Icons.directions_transit_rounded, size: large ? 14 : 11, color: ink),
            const SizedBox(width: 2),
          ],
          if (withPrefix && style.prefix.isNotEmpty) ...[
            Text(style.prefix, style: GoogleFonts.inter(fontSize: large ? 10.5 : 8.5, fontWeight: FontWeight.w800, height: 1, color: ink)),
            const SizedBox(width: 2),
          ],
          Text(style.badgeText, style: GoogleFonts.inter(fontSize: large ? 15 : 12, fontWeight: FontWeight.w900, height: 1, color: ink)),
        ],
      ),
    );
  }
}
