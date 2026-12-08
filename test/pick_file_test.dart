// Elegir un archivo en la web: el <input> vive en la página mientras se elige y se quita al terminar.
// Safari en iPhone/iPad no avisa del archivo elegido si el input no está en el documento (8-dic-2026).
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/utils/web_helpers.dart';
import 'package:web/web.dart' as web;

web.Element? _pickerInput() => web.document.querySelector('[$kFilePickerAttribute]');

void main() {
  test('el input está en la página mientras se elige y se quita al cancelar', () async {
    expect(_pickerInput(), isNull);
    final picking = pickFile(accept: 'image/*');
    final input = _pickerInput();
    expect(input, isNotNull, reason: 'Safari necesita el input dentro del documento');
    expect((input as web.HTMLInputElement).accept, 'image/*');
    input.dispatchEvent(web.Event('cancel'));
    expect(await picking, isNull);
    expect(_pickerInput(), isNull);
  });

  test('si se cierra sin elegir nada, devuelve null y no deja el input', () async {
    final picking = pickFile();
    final input = _pickerInput()!;
    input.dispatchEvent(web.Event('change'));
    expect(await picking, isNull);
    expect(_pickerInput(), isNull);
  });
}
