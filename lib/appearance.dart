import 'package:material_ui/material_ui.dart';

import 'design.dart';

Color skyText(String phase) => ink;

ThemeData creatorTheme() {
  final colors =
      ColorScheme.fromSeed(
        seedColor: ink,
        brightness: Brightness.light,
        surface: Colors.white,
      ).copyWith(
        primary: ink,
        onPrimary: Colors.white,
        primaryContainer: studioCard,
        onPrimaryContainer: ink,
        secondary: ink,
        onSecondary: Colors.white,
        secondaryContainer: const Color(0xFFECEDEF),
        onSecondaryContainer: ink,
        outline: const Color(0xFFAAAEB4),
        outlineVariant: line,
        surfaceTint: Colors.transparent,
        onSurface: ink,
        onSurfaceVariant: muted,
        error: coral,
        surfaceContainerHighest: studioCard,
      );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    fontFamily: 'Inter',
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd));
  final inputShape = OutlineInputBorder(
    borderRadius: BorderRadius.circular(radiusMd),
    borderSide: const BorderSide(color: line),
  );
  return base.copyWith(
    scaffoldBackgroundColor: studioBg,
    canvasColor: studioBg,
    cardColor: shade,
    iconTheme: const IconThemeData(color: ink, size: 21),
    dividerTheme: const DividerThemeData(color: line, thickness: 1),
    textTheme: base.textTheme.copyWith(
      bodyLarge: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 16,
        letterSpacing: -.28,
        height: 1.36,
        color: ink,
      ),
      bodyMedium: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 14.5,
        letterSpacing: -.22,
        height: 1.4,
        color: ink,
      ),
      labelLarge: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 14.5,
        fontWeight: FontWeight.w500,
        letterSpacing: -.25,
        color: ink,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFFF5F5F6),
      hintStyle: const TextStyle(
        color: dim,
        fontSize: 14.5,
        letterSpacing: -.2,
      ),
      border: inputShape,
      enabledBorder: inputShape,
      focusedBorder: inputShape.copyWith(
        borderSide: const BorderSide(color: iris, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: ink,
        foregroundColor: Colors.white,
        minimumSize: const Size(68, 43),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 11),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: const BorderSide(color: Color(0x33191A1C)),
        minimumSize: const Size(64, 41),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: ink,
        shape: shape,
        minimumSize: const Size(42, 38),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: const StadiumBorder(),
      side: const BorderSide(color: line),
      backgroundColor: studioBg,
      selectedColor: const Color(0xFFE3E5E8),
      showCheckmark: false,
      labelStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 13.5,
        color: ink,
        letterSpacing: -.22,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
      contentTextStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 14,
        color: Colors.white,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
    ),
  );
}
