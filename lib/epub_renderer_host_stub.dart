import 'package:flutter/widgets.dart';

import 'epub_renderer_snapshot.dart';

Widget buildIsolatedEpubWebSection(
  BuildContext context,
  EpubRendererSnapshot snapshot,
  Widget fallback,
  VoidCallback onUserScroll,
  ValueChanged<Offset> _,
) => fallback;
