import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/utils/mood_tags.dart';

/// Etiquetas de intereses detectadas en el texto (job_768a7414: «Indios Verdes» encendió
/// «Naturaleza» y el plan salió vacío).
void main() {
  const texto = 'quiero iniciar en metro indio verdes para moverme a santa fe, quiero tener una cena con amigos';

  test('por palabra completa: «verde» no se enciende dentro de «Verdes»', () {
    final tags = detectMoodTags(texto);
    expect(tags, isNot(contains('Naturaleza')));
    expect(tags, contains('Restaurantes')); // «cena»
  });

  test('los tramos que nombran un lugar no encienden nada', () {
    const t = 'Empiezo en Lago Algo y luego un parque';
    final start = t.indexOf('Lago Algo');
    expect(detectMoodTags(t), contains('Naturaleza'));
    // Sin el lugar, «parque» la sigue encendiendo
    expect(detectMoodTags(t, skip: [(start, start + 'Lago Algo'.length)]), contains('Naturaleza'));
    const solo = 'Empiezo en Lago Algo';
    expect(detectMoodTags(solo), contains('Naturaleza')); // sin lectura: «lago» es palabra completa
    expect(detectMoodTags(solo, skip: [(11, 20)]), isEmpty);
  });

  test('raíces: plurales y derivados sí cuentan', () {
    expect(detectMoodTags('ver museos y murales'), {'Museos', 'Murales'});
    expect(detectMoodTags('una cafetería con pan dulce'), {'Cafés', 'Postres'});
    expect(detectMoodTags('desayunar y luego cenar'), {'Restaurantes'});
    expect(detectMoodTags('un restaurante bonito'), {'Restaurantes'});
    expect(detectMoodTags('música en vivo en un bar'), {'Música en vivo', 'Vida nocturna'});
  });

  test('una palabra no se enciende dentro de otra', () {
    expect(detectMoodTags('la revista de la parte de atrás'), isEmpty); // «vista», «arte»
    expect(detectMoodTags('barrio de Coyoacán'), isEmpty); // «bar»
    expect(detectMoodTags('recalmado'), isEmpty);
  });

  test('tramos fuera del texto no truenan', () {
    expect(detectMoodTags('museo', skip: [(-3, 2), (4, 99)]), isEmpty);
    expect(detectMoodTags('   '), isEmpty);
  });

  test('foldEs conserva la longitud (los tramos del motor siguen valiendo)', () {
    const s = 'Ñuñoa, café y jardín 🌳';
    expect(foldEs(s).length, s.length);
    expect(foldEs('Jardín Botánico'), 'jardin botanico');
  });

  test('con lectura del motor mandan sus etiquetas; sin lectura, las palabras', () {
    const t = 'Salgo de Indios Verdes a cenar';
    // El motor manda: solo las del catálogo, aunque el texto diga otra cosa
    expect(moodTagsFor(t, engineLabels: ['Restaurantes', 'Inventada']), {'Restaurantes'});
    expect(moodTagsFor(t, engineLabels: const []), isEmpty);
    // Sin lectura (null) o si la llamada falló: respaldo con las palabras
    expect(moodTagsFor(t), {'Restaurantes'});
    expect(moodTagsFor('   ', engineLabels: ['Cafés']), isEmpty);
  });
}
