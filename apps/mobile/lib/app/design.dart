import 'package:material_ui/material_ui.dart';

const ink = Color(0xff102a2b);
const mint = Color(0xff97ebd6);
const honey = Color(0xfff2d092);
const brand = Color(0xff0f766e);

ThemeData theme(bool dark) {
  final light = !dark;
  final paper = light ? Colors.white : const Color(0xff163334);
  final canvas = light ? const Color(0xfff5f7f6) : const Color(0xff0b2021);
  final text = light ? const Color(0xff142b2a) : const Color(0xffedf8f5);
  final muted = light ? const Color(0xff526764) : const Color(0xffbfd4cf);
  final line = light ? const Color(0xffd9e3e0) : const Color(0xff365052);
  final action = light ? brand : mint;
  final tint = light ? const Color(0xffdbf3ec) : const Color(0xff194a45);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: brand,
        brightness: light ? Brightness.light : Brightness.dark,
      ).copyWith(
        primary: action,
        onPrimary: light ? Colors.white : ink,
        primaryContainer: tint,
        onPrimaryContainer: light ? const Color(0xff115e59) : mint,
        secondaryContainer: tint,
        onSecondaryContainer: light ? ink : mint,
        surface: paper,
        onSurface: text,
        onSurfaceVariant: muted,
        outlineVariant: line,
        outline: muted,
        surfaceContainerLow: canvas,
        surfaceContainer: light
            ? const Color(0xffeaf1ee)
            : const Color(0xff214041),
        surfaceContainerHighest: light
            ? const Color(0xffe1ebe7)
            : const Color(0xff305153),
        error: light ? const Color(0xffb42318) : const Color(0xffffb4ab),
      );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'Instrument Sans',
    fontFamilyFallback: const ['Noto Sans', 'Noto Sans Devanagari'],
    scaffoldBackgroundColor: canvas,
  );
  final t = base.textTheme;
  TextStyle type(double size, int weight, {double spacing = 0, Color? color}) =>
      TextStyle(
        fontFamily: 'Instrument Sans',
        fontFamilyFallback: const ['Noto Sans', 'Noto Sans Devanagari'],
        fontSize: size,
        fontWeight: FontWeight.values[weight ~/ 100 - 1],
        letterSpacing: spacing,
        height: size >= 22 ? 1.2 : 1.4,
        color: color ?? text,
      );
  final typography = t.copyWith(
    displayMedium: type(46, 600, spacing: -1.6),
    headlineLarge: type(35, 700, spacing: -1.1),
    headlineMedium: type(30, 700, spacing: -.85),
    headlineSmall: type(24, 600, spacing: -.55),
    titleLarge: type(21, 600, spacing: -.35),
    titleMedium: type(17, 600, spacing: -.15),
    titleSmall: type(15, 600),
    bodyLarge: type(16, 400),
    bodyMedium: type(15, 400),
    bodySmall: type(13, 400, color: muted),
    labelLarge: type(15, 600),
    labelMedium: type(13, 600),
  );
  RoundedRectangleBorder shape(double radius, {bool border = false}) =>
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: border ? BorderSide(color: line) : BorderSide.none,
      );
  OutlineInputBorder field(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width),
      );
  final button = ButtonStyle(
    foregroundBuilder: (context, states, child) {
      final reduce = MediaQuery.disableAnimationsOf(context);
      return AnimatedScale(
        scale: reduce
            ? 1
            : states.contains(WidgetState.pressed)
            ? 0.965
            : 1,
        duration: const Duration(milliseconds: 120),
        child: child,
      );
    },
    minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
    animationDuration: const Duration(milliseconds: 150),
    shape: WidgetStatePropertyAll(shape(12)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    ),
    textStyle: WidgetStatePropertyAll(
      typography.labelLarge!.copyWith(color: null),
    ),
  );
  return base.copyWith(
    textTheme: typography,
    appBarTheme: AppBarThemeData(
      backgroundColor: paper,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 1,
      shadowColor: line,
      centerTitle: false,
      titleSpacing: 8,
      toolbarHeight: 68,
      titleTextStyle: typography.titleLarge,
      iconTheme: IconThemeData(color: text, size: 22),
      actionsPadding: const EdgeInsets.only(right: 8),
      shape: Border(bottom: BorderSide(color: line)),
    ),
    cardTheme: CardThemeData(
      color: paper,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: shape(16, border: true),
      clipBehavior: Clip.antiAlias,
    ),
    dividerTheme: DividerThemeData(color: line, space: 24, thickness: 1),
    filledButtonTheme: FilledButtonThemeData(style: button),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: button.copyWith(
        side: WidgetStatePropertyAll(
          BorderSide(color: action.withValues(alpha: .52)),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: button.copyWith(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: paper,
      shape: shape(20),
      titleTextStyle: typography.headlineSmall,
      contentTextStyle: typography.bodyMedium,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: paper,
      showDragHandle: true,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: paper,
      border: field(line),
      enabledBorder: field(muted.withValues(alpha: .58)),
      focusedBorder: field(action, 2),
      errorBorder: field(scheme.error),
      focusedErrorBorder: field(scheme.error, 2),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      labelStyle: TextStyle(color: muted),
      floatingLabelStyle: TextStyle(color: action, fontWeight: FontWeight.w600),
      prefixIconColor: muted,
    ),
    listTileTheme: ListTileThemeData(
      titleTextStyle: typography.titleMedium,
      subtitleTextStyle: typography.bodyMedium!.copyWith(color: muted),
      iconColor: action,
      shape: shape(12),
      minVerticalPadding: 12,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: paper,
      selectedColor: tint,
      checkmarkColor: action,
      side: BorderSide(color: line),
      shape: shape(12),
      labelStyle: typography.labelLarge,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: action,
      linearTrackColor: tint,
      borderRadius: BorderRadius.circular(10),
      linearMinHeight: 6,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
      contentTextStyle: typography.bodyMedium!.copyWith(color: Colors.white),
      actionTextColor: mint,
      shape: shape(12),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: paper,
      indicatorColor: tint,
      height: 76,
      labelTextStyle: WidgetStatePropertyAll(type(12, 600)),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: shape(12),
      collapsedShape: shape(12),
      iconColor: action,
    ),
  );
}

class Reveal extends StatelessWidget {
  const Reveal({super.key, required this.child, this.delay = 0});
  final Widget child;
  final int delay;
  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 320 + delay),
      curve: Interval(delay / (320 + delay), 1, curve: Curves.easeOutCubic),
      builder: (_, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, 12 * (1 - v)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// Keeps fields and action rows readable on tablet and desktop routes.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.child, this.width = 820});
  final Widget child;
  final double width;
  @override
  Widget build(BuildContext context) => SafeArea(
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: Reveal(child: child),
      ),
    ),
  );
}

class PersonHeader extends StatelessWidget {
  const PersonHeader(this.name, this.subtitle, {super.key});
  final String name, subtitle;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Row(
      children: [
        PersonMark(name),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: t.headlineSmall),
              Text(
                subtitle,
                style: t.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class PersonMark extends StatelessWidget {
  const PersonMark(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .take(2)
        .map((word) => word.characters.first)
        .join()
        .toUpperCase();
    return ExcludeSemantics(
      child: CircleAvatar(
        backgroundColor: colors.primaryContainer,
        foregroundColor: colors.onPrimaryContainer,
        child: Text(
          initials,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
    );
  }
}
