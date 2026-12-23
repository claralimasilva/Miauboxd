import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'miau_spacing.dart';
import 'social_profile_photo.dart';

class ProfilePhotoCropDialog extends StatefulWidget {
  const ProfilePhotoCropDialog({super.key, required this.image});

  final ui.Image image;

  @override
  State<ProfilePhotoCropDialog> createState() => _ProfilePhotoCropDialogState();
}

class _ProfilePhotoCropDialogState extends State<ProfilePhotoCropDialog> {
  late final _image = widget.image.clone();
  double _x = .5;
  double _y = .5;
  double _zoom = 1;

  ProfilePhotoCrop get _crop => ProfilePhotoCrop(x: _x, y: _y, zoom: _zoom);

  @override
  void dispose() {
    _image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rect = _crop.sourceRect(_image);
    return AlertDialog(
      title: const Text('Ajustar foto'),
      scrollable: true,
      content: SizedBox(
        width: 250,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: SizedBox(
                width: 180,
                child: AspectRatio(
                  aspectRatio: 1,
                  child: LayoutBuilder(
                    builder: (context, constraints) => GestureDetector(
                      onPanUpdate: (details) {
                        final factor = rect.width / constraints.maxWidth;
                        final dx = _image.width - rect.width;
                        final dy = _image.height - rect.height;
                        setState(() {
                          if (dx > 0) {
                            _x = (_x - details.delta.dx * factor / dx)
                                .clamp(0.0, 1.0)
                                .toDouble();
                          }
                          if (dy > 0) {
                            _y = (_y - details.delta.dy * factor / dy)
                                .clamp(0.0, 1.0)
                                .toDouble();
                          }
                        });
                      },
                      child: ClipOval(
                        child: Semantics(
                          image: true,
                          label: 'Prévia circular da foto',
                          child: CustomPaint(
                            painter: _CropPreview(_image, rect),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text('Arraste a foto para ajustar o enquadramento.'),
            const Text('Zoom'),
            Slider(
              value: _zoom,
              min: 1,
              max: 4,
              semanticFormatterCallback: (value) =>
                  'Zoom: ${(value * 100).round()}%',
              onChanged: (value) => setState(() => _zoom = value),
            ),
            if (_image.width > rect.width) ...[
              const Text('Posição horizontal'),
              Slider(
                value: _x,
                semanticFormatterCallback: (value) =>
                    'Posição horizontal: ${(value * 100).round()}%',
                onChanged: (value) => setState(() => _x = value),
              ),
            ],
            if (_image.height > rect.height) ...[
              const Text('Posição vertical'),
              Slider(
                value: _y,
                semanticFormatterCallback: (value) =>
                    'Posição vertical: ${(value * 100).round()}%',
                onChanged: (value) => setState(() => _y = value),
              ),
            ],
          ],
        ),
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _crop),
          child: const Text('Usar foto'),
        ),
      ],
    );
  }
}

class _CropPreview extends CustomPainter {
  _CropPreview(this.image, this.source);

  final ui.Image image;
  final Rect source;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xffffffff), BlendMode.srcOver);
    canvas.drawImageRect(
      image,
      source,
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_CropPreview oldDelegate) =>
      image != oldDelegate.image || source != oldDelegate.source;
}
