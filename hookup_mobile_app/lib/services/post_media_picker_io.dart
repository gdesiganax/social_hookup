import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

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

/// Lets the user choose an image from the gallery (Android / iOS).
///
/// Returns null when the picker is dismissed. Large photos are downscaled
/// and re-encoded so uploads stay well under the server's 8MB image limit.
Future<PickedPostImage?> pickPostImage() async {
  final file = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 2048,
    maxHeight: 2048,
    imageQuality: 85,
  );
  if (file == null) {
    return null;
  }

  final bytes = await file.readAsBytes();
  if (bytes.isEmpty) {
    throw 'Could not read the selected image.';
  }

  return PickedPostImage(
    name: file.name,
    bytes: bytes,
    mimeType: _mimeTypeFor(file.name, bytes),
  );
}

/// The server validates the real content type, but the multipart part still
/// needs a sensible Content-Type. Sniff the magic bytes, then fall back to the
/// file extension.
String _mimeTypeFor(String name, Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return 'image/png';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46) {
    return 'image/gif';
  }

  final lower = name.toLowerCase();
  if (lower.endsWith('.png')) {
    return 'image/png';
  }
  if (lower.endsWith('.webp')) {
    return 'image/webp';
  }
  if (lower.endsWith('.gif')) {
    return 'image/gif';
  }
  return 'image/jpeg';
}

/// Largest video the server accepts (save_uploaded_media: 50MB).
const int kMaxVideoBytes = 50 * 1024 * 1024;

/// Lets the user choose a short video from the gallery. Returns null when the
/// picker is dismissed.
Future<PickedPostImage?> pickProfileVideo() async {
  final file = await ImagePicker().pickVideo(
    source: ImageSource.gallery,
    maxDuration: const Duration(minutes: 1),
  );
  if (file == null) {
    return null;
  }
  final bytes = await file.readAsBytes();
  if (bytes.isEmpty) {
    throw 'Could not read the selected video.';
  }
  return PickedPostImage(
    name: file.name,
    bytes: bytes,
    mimeType: videoMimeTypeFor(file.name, bytes),
  );
}

/// MP4 / MOV ("ftyp" box) or WebM (EBML header), else from the extension.
String videoMimeTypeFor(String name, Uint8List bytes) {
  if (bytes.length >= 12 &&
      bytes[4] == 0x66 &&
      bytes[5] == 0x74 &&
      bytes[6] == 0x79 &&
      bytes[7] == 0x70) {
    final brand = String.fromCharCodes(bytes.sublist(8, 12));
    return brand.startsWith('qt') ? 'video/quicktime' : 'video/mp4';
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x1A &&
      bytes[1] == 0x45 &&
      bytes[2] == 0xDF &&
      bytes[3] == 0xA3) {
    return 'video/webm';
  }
  final lower = name.toLowerCase();
  if (lower.endsWith('.webm')) {
    return 'video/webm';
  }
  if (lower.endsWith('.mov')) {
    return 'video/quicktime';
  }
  return 'video/mp4';
}
