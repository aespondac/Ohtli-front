import 'friend_options.dart';

/// Un amigo mencionado en «Cuéntanos tu viaje» y dónde está en el texto.
class MentionedFriend {
  final FriendOption friend;
  final int start;
  final int end;

  /// Ligado a la sorpresa («sorpresa para X», «sorprender a X», «X no sabe»).
  final bool isSurpriseTarget;
  const MentionedFriend(this.friend, this.start, this.end, {this.isSurpriseTarget = false});
}

/// Personas en la descripción del viaje: la destinataria de la sorpresa (si la hay) y los
/// acompañantes. Igual que en «¿Con quién vas?»: solo la destinataria tiene que ser mejor amigo
/// mutuo; los demás amigos mencionados («voy con Ian») van como acompañantes.
class PeopleDetection {
  final List<MentionedFriend> friends;

  /// Dónde está la palabra «sorpresa» (o «sorprender…»); null si no se menciona.
  final (int, int)? surpriseWord;
  final List<String> conflicts;

  const PeopleDetection({this.friends = const [], this.surpriseWord, this.conflicts = const []});

  bool get isSurprise => surpriseWord != null || friends.any((f) => f.isSurpriseTarget);

  /// Un mismo amigo puede mencionarse varias veces: es destinataria si alguna mención la liga.
  Set<String> get _targetIds => {for (final f in friends) if (f.isSurpriseTarget) f.friend.uid};
  List<FriendOption> get targets => _unique([for (final f in friends) if (_targetIds.contains(f.friend.uid)) f.friend]);
  List<FriendOption> get companions => _unique([for (final f in friends) if (!_targetIds.contains(f.friend.uid)) f.friend]);

  static List<FriendOption> _unique(List<FriendOption> list) {
    final seen = <String>{};
    return [for (final f in list) if (seen.add(f.uid)) f];
  }

  /// La sorpresa se puede preparar: una sola destinataria y es mejor amigo mutuo.
  bool get surpriseValid => isSurprise && targets.length == 1 && targets.first.isMutualCloseFriend;

  /// La etiqueta de este amigo lleva aviso (destinataria que no puede recibir la sorpresa).
  bool warnFor(MentionedFriend f) => _targetIds.contains(f.friend.uid) && !surpriseValid;
}

String foldText(String s) {
  const from = 'áéíóúüñÁÉÍÓÚÜÑ';
  const to = 'aeiouunaeiouun';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString();
}

final RegExp _surpriseWord = RegExp(r'\b(sorpresa|sorprender(la|lo|le)?)\b');
// Lo que liga a la persona que sigue con la sorpresa: «sorpresa para», «sorprender a»,
// «sorpresa para mi mejor amiga»…
final RegExp _boundBefore = RegExp(
    r'(sorpresa|sorprender(la|lo|le)?)\s+(para|a)\s+((mi|mis)\s+((mejor(es)?\s+)?amig[oa]s?|novi[oa]|pareja|esposo|esposa)\s+)?$');
final RegExp _boundAfter = RegExp(r'^\s+(no\s+sabe|no\s+se\s+lo\s+espera|no\s+tiene\s+idea)\b');
final RegExp _listJoin = RegExp(r'^\s*(,|y|e)\s*$');

/// Busca a los amigos por su nombre completo o de pila y decide quién es la destinataria.
/// [ignored]: tramos que la persona dejó como texto («Dejar como texto»), que no cuentan.
PeopleDetection detectPeople(String plain, List<FriendOption> friendOptions,
    {bool Function(int start, int end, String kind)? ignored}) {
  final folded = foldText(plain);
  final found = <(FriendOption, int, int)>[];
  for (final f in friendOptions) {
    final full = foldText(f.name.trim());
    final first = full.split(' ').first;
    // Nombre completo primero; luego el de pila en lo que quede libre (todas las menciones)
    for (final cand in {full, if (first.length >= 3) first}) {
      if (cand.isEmpty) continue;
      for (final m in RegExp('(?<![a-z0-9])${RegExp.escape(cand)}(?![a-z0-9])').allMatches(folded)) {
        // Dos amigos con el mismo nombre de pila: gana la mención más larga
        if (found.any((x) => x.$2 < m.end && x.$3 > m.start)) continue;
        if (ignored != null && ignored(m.start, m.end, 'friend')) continue;
        found.add((f, m.start, m.end));
      }
    }
  }
  found.sort((a, b) => a.$2.compareTo(b.$2));

  // Destinatarias: la que sigue a «sorpresa para…» (y las que se enumeran junto a ella) o la que
  // va antes de «no sabe».
  final bound = List<bool>.filled(found.length, false);
  for (var i = 0; i < found.length; i++) {
    final (_, start, end) = found[i];
    final before = folded.substring((start - 60).clamp(0, start), start);
    final after = folded.substring(end, (end + 30).clamp(end, folded.length));
    if (_boundBefore.hasMatch(before) || _boundAfter.hasMatch(after)) bound[i] = true;
  }
  for (var i = 1; i < found.length; i++) {
    if (bound[i - 1] && !bound[i] && _listJoin.hasMatch(folded.substring(found[i - 1].$3, found[i].$2))) {
      bound[i] = true;
    }
  }
  final wordMatch = _surpriseWord.firstMatch(folded);
  final word = wordMatch != null && ignored != null && ignored(wordMatch.start, wordMatch.end, 'surprise') ? null : wordMatch;
  // Sorpresa dejada como texto: nadie queda ligado a ella
  if (wordMatch != null && word == null) {
    for (var i = 0; i < bound.length; i++) {
      bound[i] = false;
    }
  }
  final friends = [
    for (var i = 0; i < found.length; i++)
      MentionedFriend(found[i].$1, found[i].$2, found[i].$3, isSurpriseTarget: bound[i]),
  ];
  final detection = PeopleDetection(friends: friends, surpriseWord: word != null ? (word.start, word.end) : null);

  final conflicts = <String>[];
  if (detection.isSurprise) {
    final targets = detection.targets;
    if (targets.isEmpty) {
      conflicts.add('¿Para quién es la sorpresa? Escribe «sorpresa para» y el nombre de tu mejor amigo.');
    } else if (targets.length > 1) {
      conflicts.add('La sorpresa es para una sola persona: ${targets.map((f) => f.name.split(' ').first).join(' y ')} '
          'están ligados a la sorpresa.');
    } else if (!targets.first.isMutualCloseFriend) {
      conflicts.add('${targets.first.name} no es tu mejor amigo mutuo: la sorpresa solo se puede preparar entre mejores amigos.');
    }
  }
  return PeopleDetection(friends: friends, surpriseWord: detection.surpriseWord, conflicts: conflicts);
}
