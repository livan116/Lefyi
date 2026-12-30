import 'package:material_ui/material_ui.dart';

import 'design.dart';
import 'reading_room.dart';

class Entry extends StatelessWidget {
  const Entry({super.key, required this.onLogin, this.error});
  final ValueChanged<String> onLogin;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final t = theme.textTheme;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final mast = Container(
      decoration: BoxDecoration(
        color: ink,
        borderRadius: BorderRadius.circular(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              wide ? 36 : 20,
              wide ? 32 : 16,
              wide ? 36 : 20,
              0,
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 18,
              children: [
                Text(
                  'Lefyi',
                  style: t.headlineLarge!.copyWith(
                    color: Colors.white,
                    letterSpacing: -1.6,
                  ),
                ),
                Text('Local demo', style: t.labelLarge!.copyWith(color: honey)),
              ],
            ),
          ),
          if (wide)
            Padding(
              padding: const EdgeInsets.fromLTRB(36, 56, 32, 28),
              child: Text(
                'Your study hall,\nin one place.',
                style: t.displayMedium!.copyWith(color: Colors.white),
              ),
            ),
          const ReadingRoom(),
        ],
      ),
    );
    final roles = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Choose a demo role', style: t.headlineMedium),
        const SizedBox(height: 6),
        Text(
          'Explore Lefyi with a sample account.',
          style: t.bodyLarge!.copyWith(color: c.onSurfaceVariant),
        ),
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Text(error!, style: TextStyle(color: c.error)),
          ),
        const SizedBox(height: 18),
        for (final (index, (name, icon, hint)) in const [
          (
            'Owner',
            Icons.storefront_outlined,
            'Manage branches, seats and collections',
          ),
          ('Staff', Icons.badge_outlined, 'Handle admissions and attendance'),
          (
            'Student',
            Icons.menu_book_outlined,
            'View your seat and track study time',
          ),
        ].indexed)
          Reveal(
            delay: 45 * index,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Material(
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: c.outlineVariant),
                  borderRadius: BorderRadius.circular(16),
                ),
                color: c.surface,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onLogin(name.toLowerCase()),
                  hoverColor: c.primaryContainer.withValues(alpha: .5),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: index == 0 ? c.primary : c.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            icon,
                            color: index == 0
                                ? c.onPrimary
                                : c.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, style: t.titleMedium),
                              Text(hint, style: t.bodySmall),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          Icons.chevron_right,
                          color: c.onSurfaceVariant,
                          size: 20,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 14),
        Text('First time setup', style: t.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => onLogin('recruit'),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('New hire'),
            ),
            OutlinedButton.icon(
              onPressed: () => onLogin('founder'),
              icon: const Icon(Icons.add_business_outlined),
              label: const Text('New owner'),
            ),
          ],
        ),
      ],
    );
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1152),
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.all(wide ? 40 : 18),
            children: [
              if (wide)
                Row(
                  children: [
                    Expanded(flex: 11, child: mast),
                    const SizedBox(width: 64),
                    Expanded(flex: 9, child: roles),
                  ],
                )
              else
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 500),
                    child: Column(
                      children: [mast, const SizedBox(height: 24), roles],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
