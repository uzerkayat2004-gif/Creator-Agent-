import 'package:material_ui/material_ui.dart';

import 'design.dart';

ThemeData creatorTheme() {
  final colors =
      ColorScheme.fromSeed(
        seedColor: ink,
        brightness: darkMode ? Brightness.dark : Brightness.light,
        surface: shade,
      ).copyWith(
        primary: ink,
        onPrimary: onInk,
        primaryContainer: studioCard,
        onPrimaryContainer: ink,
        secondary: ink,
        onSecondary: onInk,
        secondaryContainer: studioCard,
        onSecondaryContainer: ink,
        outline: tone(0xFFAAAEB4, 0xFF5A5E68),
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
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  final inputShape = OutlineInputBorder(
    borderRadius: BorderRadius.circular(15),
    borderSide: BorderSide(color: line),
  );
  return base.copyWith(
    scaffoldBackgroundColor: studioBg,
    canvasColor: studioBg,
    cardColor: shade,
    iconTheme: IconThemeData(color: ink, size: 21),
    dividerTheme: DividerThemeData(color: line, thickness: 1),
    textTheme: base.textTheme.copyWith(
      bodyLarge: TextStyle(
        fontFamily: 'Inter',
        fontSize: 16,
        letterSpacing: -.28,
        height: 1.36,
        color: ink,
      ),
      bodyMedium: TextStyle(
        fontFamily: 'Inter',
        fontSize: 14.5,
        letterSpacing: -.22,
        height: 1.4,
        color: ink,
      ),
      labelLarge: TextStyle(
        fontFamily: 'Inter',
        fontSize: 14.5,
        fontWeight: FontWeight.w500,
        letterSpacing: -.25,
        color: ink,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: studioCard,
      hintStyle: TextStyle(
        color: dim,
        fontSize: 14.5,
        letterSpacing: -.2,
      ),
      border: inputShape,
      enabledBorder: inputShape,
      focusedBorder: inputShape.copyWith(
        borderSide: BorderSide(color: ink),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: ink,
        foregroundColor: onInk,
        minimumSize: const Size(68, 43),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 11),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: BorderSide(color: tone(0x33191A1C, 0x3DFFFFFF)),
        minimumSize: const Size(64, 41),
        shape: const StadiumBorder(),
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
      side: BorderSide(color: line),
      backgroundColor: studioBg,
      selectedColor: tone(0xFFE3E5E8, 0xFF3A3C43),
      showCheckmark: false,
      labelStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 13.5,
        color: ink,
        letterSpacing: -.22,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
      contentTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 14,
        color: onInk,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );
}
