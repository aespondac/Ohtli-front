import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

/// Una zona de la CDMX a la que la persona quiere ir: colonia, alcaldía o código postal, con su
/// centro y un radio que cubre su área (de la caja que da OpenStreetMap).
class ZoneResult {
  final String name;

  /// Colonia, Alcaldía o CP
  final String kind;

  /// Dónde queda (alcaldía), para distinguir colonias con el mismo nombre
  final String detail;
  final double lat;
  final double lng;
  final double radiusKm;
  const ZoneResult(this.name, this.kind, this.detail, this.lat, this.lng, this.radiusKm);

  Map<String, dynamic> toData() => {
        'zone': name,
        'center': {'lat': lat, 'lng': lng},
        'radius_km': radiusKm,
        'zone_kind': kind,
      };
}

/// Busca colonias, alcaldías y códigos postales dentro de la CDMX con Nominatim (OpenStreetMap).
/// Pocas consultas (con espera al escribir) y caché en memoria, como pide su política de uso.
class ZoneSearch {
  static final Map<String, List<ZoneResult>> _cache = {};
  // Caja de la CDMX (oeste, norte, este, sur)
  static const _viewbox = '-99.37,19.60,-98.94,19.04';
  static const _areaTypes = {
    'neighbourhood': 'Colonia',
    'suburb': 'Colonia',
    'quarter': 'Colonia',
    'residential': 'Colonia',
    'borough': 'Alcaldía',
    'city_district': 'Alcaldía',
    'postcode': 'CP',
  };

  static Future<List<ZoneResult>> search(String query) async {
    final q = query.trim();
    if (q.length < 3) return const [];
    final key = q.toLowerCase();
    if (_cache.containsKey(key)) return _cache[key]!;
    final isCp = RegExp(r'^\d{5}$').hasMatch(q);
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': '$q, Ciudad de México',
      'format': 'jsonv2',
      'countrycodes': 'mx',
      'viewbox': _viewbox,
      'bounded': '1',
      'limit': '12',
      'addressdetails': '1',
      'accept-language': 'es',
    });
    try {
      final r = await http.get(uri).timeout(const Duration(seconds: 8));
      if (r.statusCode != 200) return const [];
      final out = <ZoneResult>[];
      final seen = <String>{};
      for (final it in (jsonDecode(r.body) as List)) {
        if (it is! Map) continue;
        final kind = _areaTypes[(it['addresstype'] ?? it['type'] ?? '').toString()];
        if (kind == null) continue;
        final bb = (it['boundingbox'] as List?)?.map((v) => double.tryParse(v.toString())).toList();
        final lat = double.tryParse('${it['lat']}');
        final lng = double.tryParse('${it['lon']}');
        if (lat == null || lng == null) continue;
        final addr = (it['address'] as Map?) ?? const {};
        final borough = (addr['borough'] ?? addr['city_district'] ?? '').toString();
        final name = kind == 'CP'
            ? 'CP ${addr['postcode'] ?? it['name'] ?? q}'
            : (it['name'] ?? '').toString();
        if (name.isEmpty) continue;
        final detail = kind == 'Alcaldía' ? 'Alcaldía de la CDMX' : [if (borough.isNotEmpty) borough, 'CDMX'].join(', ');
        if (!seen.add('$kind|$name|$borough')) continue;
        out.add(ZoneResult(name, kind, detail, lat, lng, _radius(bb, lat, lng)));
      }
      // Un CP escrito tal cual: primero el CP
      if (isCp) out.sort((a, b) => (a.kind == 'CP' ? 0 : 1).compareTo(b.kind == 'CP' ? 0 : 1));
      _cache[key] = out;
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Media diagonal de la caja, entre 0.6 y 4 km (una alcaldía grande no debe abarcar media ciudad).
  static double _radius(List<double?>? bb, double lat, double lng) {
    if (bb == null || bb.length < 4 || bb.any((v) => v == null)) return 1.2;
    final dLat = (bb[1]! - bb[0]!) * 111.0;
    final dLng = (bb[3]! - bb[2]!) * 111.0 * math.cos(lat * math.pi / 180);
    final r = math.sqrt(dLat * dLat + dLng * dLng) / 2;
    return double.parse(r.clamp(0.6, 4.0).toStringAsFixed(2));
  }
}
