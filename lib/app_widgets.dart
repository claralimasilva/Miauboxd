part of 'main.dart';

class AppVersion extends StatefulWidget {
  const AppVersion({super.key});
  @override
  State<AppVersion> createState() => _AppVersionState();
}

class _AppVersionState extends State<AppVersion> {
  late final info = PackageInfo.fromPlatform();
  @override
  Widget build(BuildContext context) => FutureBuilder<PackageInfo>(
    future: info,
    builder: (context, snapshot) => Text(
      '${snapshot.hasData ? 'Versão ${snapshot.data!.version}' : 'Versão indisponível'}\nDesenvolvido por: Clara Cavalcante',
    ),
  );
}

class MiauSlideTransitions extends PageTransitionsBuilder {
  const MiauSlideTransitions();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 250);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final incoming = Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).chain(CurveTween(curve: Curves.easeOutCubic));
    final outgoing = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(-1, 0),
    ).chain(CurveTween(curve: Curves.easeOutCubic));
    return SlideTransition(
      position: secondaryAnimation.drive(outgoing),
      child: SlideTransition(position: animation.drive(incoming), child: child),
    );
  }
}
