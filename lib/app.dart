import 'package:flutter/material.dart';

import 'services.dart';
import 'shell/shell.dart';
import 'theme/appearance.dart';
import 'theme/ogram_theme.dart';
import 'theme/palette.dart';

/// The ogram app.
class OgramApp extends StatelessWidget {
  const OgramApp({super.key, required this.services});

  final Services services;

  @override
  Widget build(BuildContext context) {
    return ServicesScope(
      services: services,
      child: ValueListenableBuilder<Appearance>(
        valueListenable: services.appearance,
        builder: (context, a, _) => MaterialApp(
          title: 'ogram',
          debugShowCheckedModeBanner: false,
          theme: ogramTheme(Palette.light),
          // OLED is the dark theme when the user chose it; System follows the
          // platform between Light and Dark.
          darkTheme: ogramTheme(
            a == Appearance.oled ? Palette.oled : Palette.dark,
          ),
          themeMode: switch (a) {
            Appearance.system => ThemeMode.system,
            Appearance.light => ThemeMode.light,
            Appearance.dark || Appearance.oled => ThemeMode.dark,
          },
          home: const Shell(),
        ),
      ),
    );
  }
}
