import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Decode the first frame at a bounded size, including its display orientation.
Future<ui.Image> decodeSceneImage(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final scale = math.min(
        1.0,
        1600 / math.max(descriptor.width, descriptor.height),
      );
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<Uint8List> cropSceneImage(ui.Image image, ui.Rect region) async {
  final width = region.width.round();
  final height = region.height.round();
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    image,
    region,
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint(),
  );
  final picture = recorder.endRecording();
  try {
    final cropped = await picture.toImage(width, height);
    try {
      final png = await cropped.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw StateError('无法读取选区');
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      cropped.dispose();
    }
  } finally {
    picture.dispose();
  }
}

Future<Uint8List?> findEmbeddedScene(Uint8List source) async {
  final image = await decodeSceneImage(source);
  try {
    final width = image.width;
    final height = image.height;
    if (width < 96 || height < width * .9) return null;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    final pixels = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final region = _fullWidthFrame(pixels, width, height);
    return region == null ? null : await cropSceneImage(image, region);
  } finally {
    image.dispose();
  }
}

/// A full-width video usually has texture across several parts of each row.
/// Status bars and lines of comments are short runs separated by flat space.
ui.Rect? _fullWidthFrame(Uint8List rgba, int width, int height) {
  ui.Rect? candidate;
  var start = -1;
  var lastDetailed = -1;
  var detailedRows = 0;
  final gap = math.max(2, width ~/ 70);
  for (var y = 0; y <= height; y++) {
    if (y < height && _hasHorizontalDetail(rgba, width, y)) {
      if (start < 0) start = y;
      lastDetailed = y;
      detailedRows++;
      continue;
    }
    if (start < 0 || (y < height && y - lastDetailed <= gap)) continue;
    final bandHeight = lastDetailed + 1 - start;
    final aspect = width / bandHeight;
    if (aspect >= 1.25 &&
        aspect <= 2.55 &&
        detailedRows >= bandHeight * .70 &&
        bandHeight < height * .85) {
      // Two plausible panels require the user's choice.
      if (candidate != null) return null;
      candidate = ui.Rect.fromLTWH(
        0,
        start.toDouble(),
        width.toDouble(),
        bandHeight.toDouble(),
      );
    }
    start = -1;
    detailedRows = 0;
  }
  return candidate;
}

bool _hasHorizontalDetail(Uint8List pixels, int width, int y) {
  final row = y * width * 4;
  var edges = 0;
  var firstGroup = -1;
  var spansGroups = false;
  var previous = row;
  for (var sample = 1; sample <= 40; sample++) {
    final current = row + (sample * (width - 1) ~/ 40) * 4;
    var delta = 0;
    for (var channel = 0; channel < 3; channel++) {
      delta += (pixels[current + channel] - pixels[previous + channel]).abs();
    }
    previous = current;
    if (delta < 48) continue;
    edges++;
    final group = (sample - 1) ~/ 10;
    if (firstGroup < 0) firstGroup = group;
    if (group != firstGroup) spansGroups = true;
    if (edges >= 4 && spansGroups) return true;
  }
  return false;
}
