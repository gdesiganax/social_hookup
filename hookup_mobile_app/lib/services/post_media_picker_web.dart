import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

class PickedPostImage {
  const PickedPostImage({
    required this.name,
    required this.bytes,
    required this.mimeType,
  });

  final String name;
  final Uint8List bytes;
  final String mimeType;
}

Future<PickedPostImage?> pickPostImage() {
  final completer = Completer<PickedPostImage?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'image/jpeg,image/png,image/webp,image/gif'
    ..multiple = false;

  input.onChange.first.then((_) {
    final files = input.files;
    if (files == null || files.length == 0) {
      completer.complete(null);
      return;
    }

    final file = files.item(0)!;
    final reader = web.FileReader();
    web.EventStreamProviders.errorEvent.forTarget(reader).first.then((_) {
      if (!completer.isCompleted) {
        completer.completeError('Could not read the selected image.');
      }
    });
    web.EventStreamProviders.loadEvent.forTarget(reader).first.then((_) {
      final result = reader.result;
      if (result == null || !result.isA<JSArrayBuffer>()) {
        completer.completeError('Could not read the selected image.');
        return;
      }
      final bytes = (result as JSArrayBuffer).toDart.asUint8List();
      completer.complete(
        PickedPostImage(
          name: file.name,
          bytes: bytes,
          mimeType: file.type.isEmpty ? 'application/octet-stream' : file.type,
        ),
      );
    });
    reader.readAsArrayBuffer(file);
  });

  input.click();
  return completer.future;
}
