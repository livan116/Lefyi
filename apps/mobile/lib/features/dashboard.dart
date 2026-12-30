import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/design.dart';
import 'workspace.dart';
import 'admissions.dart';
import 'report_page.dart';
import 'comparison.dart';
import 'dues.dart';
import 'renewals.dart';
import 'student.dart' show hallPrice;

final dashboardProvider = FutureProvider.autoDispose
    .family<BranchSummary, Branch>(
      (ref, branch) => ref.watch(apiProvider).dashboard(branch.id),
      retry: (_, _) => null,
    );

class Dashboard extends ConsumerWidget {
  const Dashboard(this.branch, {super.key});
  final Branch branch;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = dashboardProvider(branch);
    final value = ref.watch(provider);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (value.isLoading) {
      return const LinearProgressIndicator(
        semanticsLabel: 'Refreshing branch totals',
      );
    }
    if (value.hasError) {
      final error = value.error;
      final denied =
          error is DioException &&
          [401, 403, 404].contains(error.response?.statusCode);
      return Column(
        children: [
          Text(
            denied
                ? 'Your access may have changed.'
                : 'Cannot refresh branch totals. Check your connection.',
          ),
          TextButton(
            onPressed: () {
              if (denied) {
                ref.read(sessionProvider.notifier).open();
              } else {
                ref.invalidate(provider);
              }
            },
            child: Text(denied ? 'Check access' : 'Retry totals'),
          ),
        ],
      );
    }
    final summary = value.requireValue;
    final metrics = [
      ('Reserved now', '${summary.reserved} / ${summary.seats}'),
      ('Checked in', '${summary.present}'),
      ('Active students', '${summary.active}'),
      ('Entries today', '${summary.entries}'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (ref.read(apiProvider).founder &&
            branch.role == 'owner' &&
            (branch.opens == null || summary.seats == 0))
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Finish setup', style: theme.textTheme.titleMedium),
                  if (branch.opens == null)
                    const Text('Set daily hours to unlock the seat list.'),
                  if (summary.seats == 0)
                    const Text('Add seats before your first admission.'),
                  const Text(
                    'Your progress is saved. Staff invitations are optional.',
                  ),
                ],
              ),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Text('Branch overview', style: theme.textTheme.titleLarge),
            ),
            IconButton(
              tooltip: 'Refresh totals',
              icon: const Icon(Icons.refresh),
              onPressed: () => ref.invalidate(provider),
            ),
          ],
        ),

        _Capacity(summary, metrics),
        const SizedBox(height: 8),
        if (branch.role == 'owner' &&
            summary.cashToday != null &&
            summary.outstanding != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.account_balance_wallet_outlined,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Hall collections',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const Divider(),
                  for (final (label, amount) in [
                    if (summary.returnedToday != null) ...[
                      (
                        'Cash received today',
                        summary.cashToday! + summary.returnedToday!,
                      ),
                      ('Cash returned today', summary.returnedToday!),
                    ],
                    ('Net cash today', summary.cashToday!),
                    if (summary.manualToday != null)
                      ('Net manual UPI today', summary.manualToday!),
                    if (summary.simulatedToday != null)
                      ('Net simulated online today', summary.simulatedToday!),
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Wrap(
                        spacing: 12,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            label,
                            style: theme.textTheme.bodyMedium!.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            hallPrice(amount),
                            style: theme.textTheme.titleSmall!.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  const Divider(),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('Outstanding', style: theme.textTheme.titleMedium),
                      Text(
                        hallPrice(summary.outstanding!),
                        style: theme.textTheme.headlineSmall!.copyWith(
                          color: summary.outstanding! > 0
                              ? colors.error
                              : colors.primary,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    'Includes scheduled memberships',
                    style: theme.textTheme.bodySmall,
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('View outstanding invoices'),
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => DuesPage(branch),
                        ),
                      );
                      if (context.mounted) ref.invalidate(provider);
                    },
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.event_repeat),
                    label: const Text('Upcoming renewals'),
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => RenewalsPage(branch),
                        ),
                      );
                      if (context.mounted) ref.invalidate(provider);
                    },
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.compare_arrows),
                    label: const Text('Compare branches'),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => ComparisonPage(branch),
                      ),
                    ),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.calendar_month),
                    label: const Text('Collections by date and staff'),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => ReportPage(branch),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Wrap(
          spacing: 8,
          children: [
            for (final (filter, label, count) in [
              ('new', 'New enquiries', summary.enquiries),
              ('due', 'Follow-ups due', summary.followUps),
              ('waiting', 'Waiting', summary.waiting),
            ])
              if (count > 0)
                ActionChip(
                  label: Text('$label · $count'),
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            AdmissionsPage(branch, initialView: filter),
                      ),
                    );
                    if (context.mounted) {
                      ref.invalidate(provider);
                    }
                  },
                ),
          ],
        ),
        Text(
          'Updated ${summary.updated} · ${branch.zone}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _Capacity extends StatelessWidget {
  const _Capacity(this.summary, this.metrics);
  final BranchSummary summary;
  final List<(String, String)> metrics;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final share = summary.seats == 0
        ? 0.0
        : (summary.reserved / summary.seats).clamp(0.0, 1.0);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Reveal(
      child: Card(
        color: ink,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow =
                  box.maxWidth < MediaQuery.textScalerOf(context).scale(236);
              final count = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.event_seat_outlined,
                        color: mint,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          metrics.first.$1,
                          style: t.labelLarge!.copyWith(color: mint),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    metrics.first.$2,
                    style: t.headlineLarge!.copyWith(color: Colors.white),
                  ),
                ],
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: count),
                      if (!narrow)
                        TweenAnimationBuilder<double>(
                          tween: Tween(begin: reduced ? share : 0, end: share),
                          duration: Duration(milliseconds: reduced ? 0 : 680),
                          curve: Curves.easeOutCubic,
                          builder: (_, v, _) => SizedBox.square(
                            dimension: 76,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Positioned.fill(
                                  child: CircularProgressIndicator(
                                    strokeWidth: 7,
                                    strokeCap: StrokeCap.round,
                                    value: v,
                                    backgroundColor: const Color(0xff325050),
                                    color: honey,
                                    semanticsLabel: 'Reserved seats',
                                  ),
                                ),
                                Text(
                                  summary.seats == 0
                                      ? '–'
                                      : '${(share * 100).round()}%',
                                  style: t.titleMedium!.copyWith(
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  const Divider(color: Color(0xff365354), height: 32),
                  Wrap(
                    spacing: 8,
                    runSpacing: 12,
                    children: [
                      for (final (label, total) in metrics.skip(1))
                        SizedBox(
                          width: narrow
                              ? box.maxWidth
                              : (box.maxWidth - 16) / 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                total,
                                style: t.headlineSmall!.copyWith(
                                  color: Colors.white,
                                ),
                              ),
                              Text(
                                label,
                                style: t.bodySmall!.copyWith(
                                  color: const Color(0xffc7dfd9),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
