import 'package:material_ui/material_ui.dart';

typedef Tool = ({String label, IconData icon, VoidCallback run});
Tool tool(String label, IconData icon, VoidCallback run) =>
    (label: label, icon: icon, run: run);

class ToolGroup extends StatelessWidget {
  const ToolGroup(this.title, this.tools, {super.key});
  final String title;
  final List<Tool> tools;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 6),
          child: Text(title, style: t.textTheme.titleMedium),
        ),
        Card(
          child: Column(
            children: [
              for (final (i, item) in tools.indexed) ...[
                if (i > 0) const Divider(height: 1, indent: 58),
                ListTile(
                  minTileHeight: 56,
                  leading: Icon(item.icon, size: 22),
                  title: Text(item.label, style: t.textTheme.labelLarge),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: c.onSurfaceVariant,
                    size: 18,
                  ),
                  onTap: item.run,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class HomeFrame extends StatelessWidget {
  const HomeFrame({
    super.key,
    required this.content,
    required this.logout,
    this.navigation = const [],
    this.top,
  });
  final Widget content;
  final VoidCallback logout;
  final List<Tool> navigation;
  final ScrollController? top;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final size = MediaQuery.sizeOf(context);
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 18;
    final rail =
        size.width >= 740 &&
        size.height > 530 &&
        !largeText &&
        navigation.isNotEmpty;
    final full = size.width >= 1120;
    final items = [
      tool('Home', Icons.home_outlined, () {
        if (top?.hasClients ?? false) {
          top!.animateTo(
            0,
            duration: Duration(
              milliseconds: MediaQuery.disableAnimationsOf(context) ? 1 : 260,
            ),
            curve: Curves.easeOutCubic,
          );
        }
      }),
      ...navigation,
    ];
    final bar = Material(
      color: c.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 14,
                children: [
                  Text(
                    'Lefyi',
                    style: t.textTheme.headlineSmall!.copyWith(
                      color: c.primary,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1,
                    ),
                  ),
                  if (size.width >= 370 && !largeText)
                    Text('Local demo', style: t.textTheme.bodySmall),
                ],
              ),
            ),
            TextButton.icon(
              onPressed: logout,
              icon: const Icon(Icons.logout, size: 18),
              label: const Text('Sign out'),
            ),
          ],
        ),
      ),
    );
    return SafeArea(
      child: Column(
        children: [
          bar,
          const Divider(height: 1),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (rail) ...[
                  Material(
                    color: c.surface,
                    child: SizedBox(
                      width: full ? 216 : 96,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 24,
                        ),
                        child: Column(
                          children: [
                            for (final (i, item) in items.indexed)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Material(
                                  color: i == 0
                                      ? c.primaryContainer
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(12),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: item.run,
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(
                                        vertical: 14,
                                        horizontal: full ? 16 : 0,
                                      ),
                                      child: Flex(
                                        direction: full
                                            ? Axis.horizontal
                                            : Axis.vertical,
                                        children: [
                                          Icon(
                                            item.icon,
                                            color: i == 0
                                                ? c.primary
                                                : c.onSurfaceVariant,
                                            size: 22,
                                          ),
                                          SizedBox(
                                            width: full ? 14 : double.infinity,
                                            height: full ? 0 : 6,
                                          ),
                                          Text(
                                            item.label,
                                            style: full
                                                ? t.textTheme.labelLarge
                                                : t.textTheme.labelMedium,
                                            textAlign: TextAlign.center,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1),
                ],
                Expanded(child: content),
              ],
            ),
          ),
          if (!rail && navigation.isNotEmpty) ...[
            const Divider(height: 1),
            NavigationBar(
              labelBehavior: largeText || size.width < 355
                  ? NavigationDestinationLabelBehavior.alwaysHide
                  : NavigationDestinationLabelBehavior.alwaysShow,
              onDestinationSelected: (i) => items[i].run(),
              destinations: [
                for (final item in items)
                  NavigationDestination(
                    icon: Icon(item.icon),
                    label: item.label,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
