import 'package:material_ui/material_ui.dart';

const appName = 'Paper Notes';

ThemeData paperTheme({required bool dark}) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF315A4A),
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: dark ? const Color(0xFFAAD5BF) : const Color(0xFF244D3E),
        onPrimary: dark ? const Color(0xFF13382B) : Colors.white,
        surface: dark ? const Color(0xFF202923) : const Color(0xFFFFFEFC),
        surfaceContainerLow: dark
            ? const Color(0xFF19211D)
            : const Color(0xFFF7F7F2),
        surfaceContainer: dark
            ? const Color(0xFF252F29)
            : const Color(0xFFEFEFE8),
        outlineVariant: dark
            ? const Color(0xFF414C44)
            : const Color(0xFFE2E5DD),
        onSurface: dark ? const Color(0xFFEBF1E9) : const Color(0xFF202A24),
        onSurfaceVariant: dark
            ? const Color(0xFFBAC6BC)
            : const Color(0xFF54625A),
        primaryContainer: dark
            ? const Color(0xFF2A493A)
            : const Color(0xFFE3EEE7),
        onPrimaryContainer: dark
            ? const Color(0xFFD0E9DA)
            : const Color(0xFF234C3D),
      );
  final theme = ThemeData(colorScheme: scheme, useMaterial3: true);
  final outline = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: scheme.outlineVariant),
  );
  return theme.copyWith(
    scaffoldBackgroundColor: scheme.surfaceContainerLow,
    appBarTheme: AppBarTheme(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    textTheme: theme.textTheme.copyWith(
      headlineLarge: theme.textTheme.headlineLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -1.1,
      ),
      headlineMedium: theme.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
      ),
      titleMedium: theme.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      border: outline,
      enabledBorder: outline,
      focusedBorder: outline.copyWith(
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
      ),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant),
  );
}

class PaperBrand extends StatelessWidget {
  const PaperBrand({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: colors.primary,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.article_outlined,
            size: 21,
            color: colors.onPrimary,
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            appName,
            style: theme.textTheme.titleMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
