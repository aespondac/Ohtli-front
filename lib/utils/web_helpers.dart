import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Ayudas sobre `package:web` (la API del navegador que reemplaza a `dart:html`, que no
/// compila a WebAssembly) para los patrones que la app repite.

extension OhtliStorage on web.Storage {
  /// Lee y borra una clave en un paso (lo que hacía `storage.remove(key)` en dart:html).
  String? takeItem(String key) {
    final value = getItem(key);
    removeItem(key);
    return value;
  }
}

/// Agrega al `<head>` un `<script>` con [id] si todavía no existe. Con [src] lo descarga; con
/// [text], lo ejecuta en línea. Devuelve el elemento (nuevo o el que ya estaba).
web.HTMLScriptElement ensureScript({required String id, String? src, String? text, bool async = true}) {
  final existing = web.document.getElementById(id);
  if (existing != null) return existing as web.HTMLScriptElement;
  final script = web.HTMLScriptElement()
    ..id = id
    ..async = async;
  if (src != null) script.src = src;
  if (text != null) script.text = text;
  web.document.head?.append(script);
  return script;
}

/// Descarga [bytes] como un archivo llamado [fileName].
void downloadBytes(Uint8List bytes, String fileName, String mimeType) {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = fileName;
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  web.URL.revokeObjectURL(url);
}

/// Archivo elegido por la persona: nombre, tipo MIME y contenido.
class PickedFile {
  PickedFile(this.name, this.mimeType, this.bytes);
  final String name;
  final String mimeType;
  final Uint8List bytes;
}

/// Abre el selector de archivos del navegador. Devuelve null si se cancela.
///
/// - El `<input>` se agrega a la página (oculto) mientras se elige: Safari en iPhone y iPad no avisa
///   del archivo elegido («change») si el input no está en el documento, y la foto se perdía sin
///   ningún mensaje (donaciones de fotos, 8-dic-2026). Se quita al terminar.
/// - Hay que llamarla dentro del mismo toque, antes de cualquier `await` (p. ej. cargar una biblioteca
///   diferida): pasado ese momento, Safari ya no abre la galería.
Future<PickedFile?> pickFile({String accept = '*/*'}) {
  final completer = Completer<PickedFile?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = accept
    ..setAttribute(kFilePickerAttribute, '');
  input.style
    ..position = 'fixed'
    ..left = '-10000px'
    ..top = '0'
    ..width = '1px'
    ..height = '1px'
    ..opacity = '0';
  void finish(PickedFile? file, [Object? error]) {
    input.remove();
    if (completer.isCompleted) return;
    if (error != null) {
      completer.completeError(error);
    } else {
      completer.complete(file);
    }
  }

  input.onchange = ((web.Event _) {
    final file = input.files?.item(0);
    if (file == null) {
      finish(null);
      return;
    }
    final reader = web.FileReader();
    reader.onload = ((web.Event _) {
      final result = reader.result;
      final bytes = result == null ? Uint8List(0) : (result as JSArrayBuffer).toDart.asUint8List();
      finish(PickedFile(file.name, file.type, bytes));
    }).toJS;
    reader.onerror = ((web.Event _) {
      finish(null, StateError('No se pudo leer el archivo'));
    }).toJS;
    reader.readAsArrayBuffer(file);
  }).toJS;
  // Si la persona cierra el selector sin elegir, algunos navegadores avisan con "cancel"
  input.addEventListener(
    'cancel',
    ((web.Event _) {
      finish(null);
    }).toJS,
  );
  web.document.body?.append(input);
  input.click();
  return completer.future;
}

/// Atributo del `<input>` que agrega [pickFile] a la página mientras se elige (para las pruebas).
const String kFilePickerAttribute = 'data-ohtli-picker';
