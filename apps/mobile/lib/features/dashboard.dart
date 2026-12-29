import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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
        LayoutBuilder(
          builder: (context, box) {
            final two =
                box.maxWidth >=
                MediaQuery.textScalerOf(context).scale(128) * 2 + 12;
            final width = two ? (box.maxWidth - 12) / 2 : box.maxWidth;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final (label, total) in metrics)
                  Container(
                    width: width,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: colors.outlineVariant),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          total,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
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
                  Text('Hall collections', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (summary.returnedToday != null) ...[
                    Text(
                      'Cash received today · ${hallPrice(summary.cashToday! + summary.returnedToday!)}',
                    ),
                    Text(
                      'Cash returned today · ${hallPrice(summary.returnedToday!)}',
                    ),
                  ],
                  Text('Net cash today · ${hallPrice(summary.cashToday!)}'),
                  if (summary.manualToday != null)
                    Text(
                      'Net manual UPI today · ${hallPrice(summary.manualToday!)}',
                    ),
                  if (summary.simulatedToday != null)
                    Text(
                      'Net simulated online today · ${hallPrice(summary.simulatedToday!)}',
                    ),
                  const Divider(),
                  Text('Outstanding · ${hallPrice(summary.outstanding!)}'),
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
