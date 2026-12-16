import 'package:flutter/material.dart';
import 'package:r2drive_core/r2drive_core.dart';

extension Look on Style {
  String get label => ['Shad', 'Retro', 'Comic'][index];
  ThemeData theme(Brightness brightness, [String? palette]) {
    final dark = brightness == Brightness.dark;
    final comic = this == Style.comic, retro = this == Style.retro;
    final swatch = palettes[this]![selectedPalette(this, palette)]!;
    final source = dark ? swatch.dark : swatch.light;
    final accent = Color(source.primary);
    final paper = retro
        ? (dark ? const Color(0xff222222) : Colors.white)
        : Color(source.paper);
    final panel = this == Style.shad
        ? Color.lerp(paper, Color(source.panel), dark ? .95 : .20)!
        : Color(source.panel);
    final ink = Color(source.ink);
    final line = this == Style.shad
        ? Color.lerp(paper, Color(source.line), dark ? .76 : .45)!
        : Color(source.line);
    final contrast =
        (accent.computeLuminance() + 0.05) / (paper.computeLuminance() + 0.05);
    final action = contrast >= 4.5 || contrast <= 1 / 4.5 ? accent : ink;
    final radius = BorderRadius.circular(
      retro
          ? 0
          : comic
          ? 4
          : 7,
    );
    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
        ).copyWith(
          surface: paper,
          surfaceContainerLow: panel,
          primary: action,
          onPrimary: action == ink ? paper : Color(source.onPrimary),
          onSurface: ink,
          outlineVariant: line,
          secondaryContainer: accent.withValues(alpha: dark ? .24 : .12),
        );
    final base = ThemeData(
      colorScheme: scheme,
      fontFamily: comic
          ? 'Comic Neue'
          : retro
          ? 'Tahoma'
          : null,
      visualDensity: VisualDensity.compact,
    );
    final shape = RoundedRectangleBorder(borderRadius: radius);
    final border = OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: line, width: comic ? 2 : 1),
    );
    final style = ButtonStyle(
      backgroundColor: WidgetStatePropertyAll(accent),
      foregroundColor: WidgetStatePropertyAll(Color(source.onPrimary)),
      shape: WidgetStatePropertyAll(shape),
      minimumSize: const WidgetStatePropertyAll(Size(36, 38)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 14),
      ),
      backgroundBuilder: (context, states, button) {
        if (this == Style.shad) return button!;
        final pressed = states.contains(WidgetState.pressed);
        final hi = BorderSide(
              color: pressed ? Colors.black : Colors.white,
              width: 2,
            ),
            lo = BorderSide(
              color: pressed ? Colors.white : Colors.black,
              width: 2,
            );
        return DecoratedBox(
          decoration: BoxDecoration(
            border: retro
                ? Border(top: hi, left: hi, bottom: lo, right: lo)
                : Border.all(color: ink, width: 2),
            borderRadius: retro ? null : radius,
            boxShadow: comic && !pressed
                ? [BoxShadow(color: ink, offset: const Offset(3, 3))]
                : null,
            color: states.contains(WidgetState.disabled) ? panel : accent,
          ),
          child: button,
        );
      },
    );
    return base.copyWith(
      scaffoldBackgroundColor: paper,
      dividerColor: line,
      dividerTheme: DividerThemeData(
        color: line,
        space: 1,
        thickness: comic ? 2 : 1,
      ),
      textTheme: base.textTheme.copyWith(
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontFamily: comic ? 'Bangers' : null,
          fontSize: comic ? 28 : 21,
          fontWeight: FontWeight.w700,
        ),
        labelMedium: base.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      dialogTheme: DialogThemeData(
        insetPadding: const EdgeInsets.all(12),
        shape: shape.copyWith(
          side: BorderSide(color: line, width: comic ? 3 : 1),
        ),
        backgroundColor: retro ? panel : paper,
      ),
      filledButtonTheme: FilledButtonThemeData(style: style),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: shape,
          minimumSize: const Size(36, 38),
          side: BorderSide(color: line, width: comic ? 2 : 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: paper,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 13,
        ),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: accent, width: 2),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(shape: shape),
      listTileTheme: ListTileThemeData(
        shape: shape,
        selectedTileColor: Color.alphaBlend(
          accent.withValues(alpha: .2),
          panel,
        ),
        selectedColor: ink,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10),
        dense: true,
      ),
    );
  }
}

String bytes(num n) {
  if (n < 0) return '—';
  var value = n.toDouble();
  var i = 0;
  while (value >= 1024 && i < 4) {
    i++;
    value /= 1024;
  }
  return '${value.toStringAsFixed(i == 0 ? 0 : 1)} ${['B', 'KiB', 'MiB', 'GiB', 'TiB'][i]}';
}

String remaining(num? seconds) {
  if (seconds == null || seconds < 0 || !seconds.isFinite) return '';
  final time = Duration(seconds: seconds.ceil());
  if (time.inHours >= 1) return ' · ${time.inHours}h ${time.inMinutes % 60}m';
  if (time.inMinutes >= 1) {
    return ' · ${time.inMinutes}m ${time.inSeconds % 60}s';
  }
  return ' · ${time.inSeconds}s';
}
