import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/services/friend_options.dart';
import 'package:othli_front/services/prompt_people.dart';

void main() {
  const ian = FriendOption(uid: 'ian', name: 'Ian Carlo Carmona Serrano');
  const sarahi = FriendOption(uid: 'sarahi', name: 'Sarahi Esponda', isMutualCloseFriend: true, isCloseFriend: true);
  const marisol = FriendOption(uid: 'marisol', name: 'Marisol Rodríguez Ordaz', isMutualCloseFriend: true);
  const friends = [ian, sarahi, marisol];

  test('acompañante y destinataria: «Voy con Ian y es Sorpresa para Sarahi»', () {
    const text = 'Un dom 6 dic a las 7:00 am quiero ir tranquilo en Bici / Ecobici por Coyoacán: la Museo "Frida Kahlo", '
        'un mercado y un helado. Voy con Ian y es Sorpresa para Sarahi';
    final p = detectPeople(text, friends);
    expect(p.isSurprise, isTrue);
    expect(p.targets.map((f) => f.uid), ['sarahi']);
    expect(p.companions.map((f) => f.uid), ['ian']);
    expect(p.surpriseValid, isTrue);
    expect(p.conflicts, isEmpty);
    expect(text.substring(p.friends.first.start, p.friends.first.end), 'Ian');
  });

  test('la destinataria tiene que ser mejor amigo mutuo; el acompañante no', () {
    final p = detectPeople('Voy con Sarahi y es una sorpresa para Ian', friends);
    expect(p.targets.map((f) => f.uid), ['ian']);
    expect(p.companions.map((f) => f.uid), ['sarahi']);
    expect(p.surpriseValid, isFalse);
    expect(p.conflicts.single, contains('no es tu mejor amigo mutuo'));
  });

  test('sorpresa sin destinataria, para dos personas y «X no sabe»', () {
    expect(detectPeople('Una sorpresa en Coyoacán con Ian', friends).conflicts.single, contains('¿Para quién es la sorpresa?'));
    final dos = detectPeople('Sorpresa para Sarahi y Marisol', friends);
    expect(dos.targets.length, 2);
    expect(dos.conflicts.single, contains('una sola persona'));
    final noSabe = detectPeople('Quiero llevar a Marisol al Soumaya, Marisol no sabe nada', friends);
    expect(noSabe.isSurprise, isTrue);
    expect(noSabe.targets.map((f) => f.uid), ['marisol']);
    expect(noSabe.conflicts, isEmpty);
  });

  test('sin sorpresa, todos son acompañantes', () {
    final p = detectPeople('Mañana con Ian y Sarahi por el Centro', friends);
    expect(p.isSurprise, isFalse);
    expect(p.companions.map((f) => f.uid), ['ian', 'sarahi']);
    expect(p.conflicts, isEmpty);
  });
}
