import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/poi_model.dart';

/// Lugares afines a los que la persona va eligiendo en el onboarding, calculados por el motor
/// con los vectores de los lugares (la app no los descarga). Vacío si el motor no responde.
class OnboardingAfines {
  OnboardingAfines._();

  static const String _apiUrl =
      String.fromEnvironment('yollotlApiUrl', defaultValue: 'https://api.ohtli.quest');

  /// [chosenIds] del más reciente al primero; [excludeIds] ya mostrados.
  static Future<List<Poi>> fetch(List<String> chosenIds, Set<String> excludeIds, {int limit = 8}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || chosenIds.isEmpty) return const [];
    try {
      final token = await user.getIdToken();
      final response = await http
          .post(
            Uri.parse('$_apiUrl/v1/onboarding/afines'),
            headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
            body: jsonEncode({'chosen_ids': chosenIds, 'exclude_ids': excludeIds.toList(), 'limit': limit}),
          )
          .timeout(const Duration(seconds: 45));
      if (response.statusCode != 200) {
        debugPrint('[OnboardingAfines] HTTP ${response.statusCode}');
        return const [];
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map || decoded['pois'] is! List) return const [];
      final out = <Poi>[];
      for (final m in decoded['pois'] as List) {
        if (m is! Map) continue;
        final poi = Poi.fromMap(Map<String, dynamic>.from(m));
        if (poi.hasOwnPhoto && !excludeIds.contains(poi.poiId)) out.add(poi);
      }
      return out;
    } catch (e) {
      debugPrint('[OnboardingAfines] no disponible: $e');
      return const [];
    }
  }
}
