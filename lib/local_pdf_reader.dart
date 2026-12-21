// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import 'local_pdf_format.dart';
import 'reader_volume_keys.dart';

const maxPdfPages = 2000;

Future<int> validateLocalPdf(Uint8List bytes) async {
  if (!hasLocalPdfHeader(bytes)) {
    throw const FormatException('Escolha um PDF válido.');
  }
  await pdfrxFlutterInitialize();
  final PdfDocument document;
  try {
    document = await PdfDocument.openData(bytes);
  } catch (_) {
    throw const FormatException(
      'Não foi possível abrir o PDF. Verifique se está protegido ou corrompido.',
    );
  }
  try {
    if (document.isEncrypted) {
      throw const FormatException('PDFs protegidos não são aceitos.');
    }
    final count = document.pages.length;
    if (count == 0 || count > maxPdfPages) {
      throw const FormatException('Escolha um PDF de até 2.000 páginas.');
    }
    return count;
  } finally {
    await document.dispose();
  }
}

class LocalPdfReadingPage extends StatefulWidget {
  const LocalPdfReadingPage({
    super.key,
    required this.title,
    required this.bytes,
    required this.sourceId,
    required this.initialLocation,
    required this.onChange,
    required this.onBackground,
    this.volumePreferenceKey,
    this.volumeOwnerRevision,
  });

  final String title;
  final String? volumePreferenceKey;
  final int? volumeOwnerRevision;
  final Uint8List bytes;
  final String sourceId;
  final String? initialLocation;
  final Future<void> Function(String location, int? percent) onChange;
  final Future<void> Function() onBackground;

  @override
  State<LocalPdfReadingPage> createState() => _LocalPdfReadingPageState();
}

class _LocalPdfReadingPageState extends State<LocalPdfReadingPage> {
  final _controller = PdfViewerController();
  int _total = 0;
  int? _page;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onPause: () {
        unawaited(widget.onBackground().catchError((Object _) {}));
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ReaderVolumeKeys(
    preferenceKey: widget.volumePreferenceKey,
    ownerRevision: widget.volumeOwnerRevision,
    onTurn: (delta) {
      final page = _page;
      if (page == null) return;
      final target = page + delta;
      if (target < 1 || target > _total) return;
      unawaited(
        _controller
            .goToPage(pageNumber: target, duration: Duration.zero)
            .catchError((Object _) {}),
      );
    },
    builder: _reader,
  );

  Widget _reader(BuildContext context, Widget? volumeSettings) => Scaffold(
    appBar: AppBar(title: Text(widget.title), actions: [?volumeSettings]),
    body: PdfViewer.data(
      widget.bytes,
      sourceName: widget.sourceId,
      controller: _controller,
      params: PdfViewerParams(
        annotationRenderingMode: PdfAnnotationRenderingMode.none,
        maxImageBytesCachedOnMemory: 32 * 1024 * 1024,
        calculateInitialPageNumber: (document, _) => document.pages.isEmpty
            ? 1
            : localPdfPageAt(widget.initialLocation)
                  .clamp(1, document.pages.length)
                  .toInt(),
        onViewerReady: (document, _) {
          _total = document.pages.length;
          _page = _total == 0
              ? 1
              : localPdfPageAt(widget.initialLocation).clamp(1, _total).toInt();
        },
        onPageChanged: (pageNumber) {
          if (pageNumber == null ||
              _total == 0 ||
              pageNumber == _page ||
              pageNumber < 1 ||
              pageNumber > _total) {
            return;
          }
          _page = pageNumber;
          unawaited(
            widget
                .onChange(
                  'pdf:$pageNumber',
                  (100 * pageNumber / _total).round(),
                )
                .catchError((Object _) {}),
          );
        },
        errorBannerBuilder: (_, _, _, _) => const Center(
          child: Text('Não foi possível ler este PDF neste dispositivo.'),
        ),
      ),
    ),
  );
}
