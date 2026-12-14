import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;

import 'home_shell.dart';

/// Разрешает прокручивать списки перетаскиванием мышью (на десктопе).
class _AppScroll extends CupertinoScrollBehavior {
  const _AppScroll();

  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();
}

class OilProApp extends StatelessWidget {
  const OilProApp({super.key});

  @override
  Widget build(BuildContext context) {
    return CupertinoApp(
      title: 'OilPro',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const _AppScroll(),
      theme: const CupertinoThemeData(
        primaryColor: CupertinoColors.systemBlue,
        scaffoldBackgroundColor: CupertinoColors.transparent,
        barBackgroundColor: CupertinoDynamicColor.withBrightness(
          color: Color(0xDDF7FAFF),
          darkColor: Color(0xCC101927),
        ),
      ),
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru'), Locale('en')],
      localizationsDelegates: const [GlobalCupertinoLocalizations.delegate],
      builder: (context, child) {
        // Крупный системный шрифт поддерживаем, но до предела: иначе
        // фиксированные высоты и ширины в интерфейсе ломаются.
        final scaler = MediaQuery.textScalerOf(
          context,
        ).clamp(minScaleFactor: 1.0, maxScaleFactor: 1.4);
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: scaler),
          child: child!,
        );
      },
      home: const HomeShell(),
    );
  }
}
