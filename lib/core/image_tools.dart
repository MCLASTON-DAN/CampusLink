import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute, Uint8List;
import 'package:image/image.dart' as img;

/// Lets the person choose a photo, then makes it small enough to upload fast:
/// longest side at most 1600 px, JPEG, under [maxBytes]. Returns null if they
/// cancel. Throws a readable message if the file is not a picture.
Future<Uint8List?> pickAndShrinkImage({int maxBytes = 900 * 1024, int maxSide = 1600}) async {
  final res = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
  final bytes = res?.files.single.bytes;
  if (bytes == null) return null;
  // In the background: shrinking a camera photo takes seconds of work, and
  // doing it on the screen's own thread froze the app meanwhile.
  return compute(_shrinkJob, (bytes, maxBytes, maxSide));
}

Uint8List _shrinkJob((Uint8List, int, int) job) => shrinkImage(job.$1, maxBytes: job.$2, maxSide: job.$3);

/// Longest side of the small copy used in lists: sharp on a phone-wide card.
const thumbSide = 640;

/// The small copy for lists, or null when the picture is already small.
Uint8List? makeThumb(Uint8List bytes) {
  final image = img.decodeImage(bytes);
  if (image == null || (image.width <= thumbSide && image.height <= thumbSide)) return null;
  final wide = image.width >= image.height;
  final small = img.copyResize(image,
      width: wide ? thumbSide : null, height: wide ? null : thumbSide, interpolation: img.Interpolation.average);
  return img.encodeJpg(small, quality: 72);
}

/// The address of the small copy, when this picture has one.
String thumbUrl(String url) => url.replaceFirstMapped(RegExp(r'_t\.(jpeg|png|webp)$'), (m) => '_ts.${m[1]}');

Uint8List shrinkImage(Uint8List bytes, {int maxBytes = 900 * 1024, int maxSide = 1600}) {
  var image = img.decodeImage(bytes);
  if (image == null) throw const FormatException('That file is not a picture we can read');
  image = img.bakeOrientation(image); // keep phone photos the right way up
  var side = maxSide;
  while (true) {
    final resized = (image.width > side || image.height > side)
        ? img.copyResize(image, width: image.width >= image.height ? side : null, height: image.height > image.width ? side : null)
        : image;
    for (final q in [85, 75, 65, 55]) {
      final out = img.encodeJpg(resized, quality: q);
      if (out.length <= maxBytes) return out;
    }
    if (side <= (maxSide < 480 ? maxSide ~/ 2 : 480)) throw const FormatException('Could not make this picture small enough');
    side = (side * 0.75).round();
  }
}
