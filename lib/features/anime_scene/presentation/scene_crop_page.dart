import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../application/scene_image.dart';

class SceneCropPage extends StatefulWidget {
  const SceneCropPage({super.key, required this.bytes});
  final Uint8List bytes;

  @override
  State<SceneCropPage> createState() => _SceneCropPageState();
}

class _SceneCropPageState extends State<SceneCropPage> {
  ui.Image? _image;
  Offset? _anchor;
  Rect? _selection;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final image = await decodeSceneImage(widget.bytes);
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() => _image = image);
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开这张图片，请换一张截图。');
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final image = _image;
    final area = _selection;
    if (_saving || image == null || area == null) return;
    setState(() => _saving = true);
    try {
      final bytes = await cropSceneImage(image, area);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, bytes);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '无法读取选区，请重新框选。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final selection = _selection;
    return Scaffold(
      appBar: AppBar(title: const Text('框选动画画面')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('从一个角拖到对角，框住完整的动画画面，避开评论区和播放器控件。'),
              const SizedBox(height: 12),
              Expanded(
                child: image == null
                    ? Center(
                        child: _error == null
                            ? const CircularProgressIndicator()
                            : Text(_error!),
                      )
                    : Center(
                        child: AspectRatio(
                          aspectRatio: image.width / image.height,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final scale = constraints.maxWidth / image.width;
                              Offset imagePoint(Offset point) => Offset(
                                (point.dx / scale).clamp(
                                  0.0,
                                  image.width.toDouble(),
                                ),
                                (point.dy / scale).clamp(
                                  0.0,
                                  image.height.toDouble(),
                                ),
                              );
                              return GestureDetector(
                                dragStartBehavior: DragStartBehavior.down,
                                onPanStart: _saving
                                    ? null
                                    : (event) {
                                        _anchor = imagePoint(
                                          event.localPosition,
                                        );
                                        setState(() {
                                          _selection = null;
                                          _error = null;
                                        });
                                      },
                                onPanUpdate: _saving
                                    ? null
                                    : (event) {
                                        if (_anchor != null) {
                                          setState(
                                            () => _selection = Rect.fromPoints(
                                              _anchor!,
                                              imagePoint(event.localPosition),
                                            ),
                                          );
                                        }
                                      },
                                child: CustomPaint(
                                  foregroundPainter: _CropOverlay(
                                    selection,
                                    scale,
                                  ),
                                  child: RawImage(
                                    image: image,
                                    fit: BoxFit.fill,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
              ),
              if (_error != null && image != null) Text(_error!),
              const SizedBox(height: 12),
              FilledButton(
                onPressed:
                    selection != null &&
                        selection.shortestSide >= 16 &&
                        !_saving
                    ? _apply
                    : null,
                child: const Text('用选区识别'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CropOverlay extends CustomPainter {
  const _CropOverlay(this.rect, this.scale);
  final Rect? rect;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final region = rect;
    if (region == null || region.isEmpty) return;
    final selected = Rect.fromPoints(
      region.topLeft * scale,
      region.bottomRight * scale,
    );
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(selected);
    canvas.drawPath(mask, Paint()..color = Colors.black54);
    canvas.drawRect(
      selected,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_CropOverlay old) =>
      rect != old.rect || scale != old.scale;
}
