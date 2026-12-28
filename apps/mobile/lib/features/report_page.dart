import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'collection_report.dart';
import 'seats.dart' show dateLabel;
import 'student.dart' show hallPrice;
import 'workspace.dart';

class ReportPage extends ConsumerStatefulWidget {
  const ReportPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends ConsumerState<ReportPage> {
  DateTime get today =>
      DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  late DateTime end = today;
  late DateTime start = end.subtract(const Duration(days: 6));
  CollectionReport? report;
  bool busy = false;
  String? message;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => load());
  }

  Future<void> load({bool export = false}) async {
    if (!mounted || busy) return;
    setState(() {
      busy = true;
      message = null;
      report = null;
    });
    try {
      final data = await ref
          .read(apiProvider)
          .collections(widget.branch.id, dateLabel(start), dateLabel(end));
      if (!mounted) return;
      report = data;
      if (export && data.daily.isNotEmpty) {
        final path = await FilePicker.saveFile(
          dialogTitle: 'Save daily collections',
          fileName: 'lefyi-${widget.branch.id}-${data.from}-${data.to}.csv',
          mimeType: 'text/csv',
          bytes: data.csv(),
        );
        if (mounted && path != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Report saved.')));
        }
      }
    } on DioException catch (e) {
      message = [401, 403, 404].contains(e.response?.statusCode)
          ? 'Report unavailable. Check owner access.'
          : 'Could not load collections. Check your connection and retry.';
    } on Exception {
      message = 'Could not open or save this report. Please try again.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> choose() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: today,
      currentDate: today,
      initialDateRange: DateTimeRange(start: start, end: end),
      helpText: 'Select up to 92 days',
    );
    if (!mounted || range == null) return;
    final a = DateTime.utc(
      range.start.year,
      range.start.month,
      range.start.day,
    );
    final b = DateTime.utc(range.end.year, range.end.month, range.end.day);
    if (b.difference(a).inDays >= 92) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Select 92 days or fewer.')));
      return;
    }
    start = a;
    end = b;
    await load();
  }

  @override
  Widget build(BuildContext context) {
    final data = report;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Collections'),
        actions: [
          IconButton(
            onPressed: busy ? null : () => load(),
            tooltip: 'Refresh report',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(widget.branch.name, style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: busy ? null : choose,
              icon: const Icon(Icons.calendar_month),
              label: Text('${dateLabel(start)} – ${dateLabel(end)}'),
            ),
            if (busy)
              const LinearProgressIndicator(semanticsLabel: 'Loading report'),
            if (message != null) ...[
              Text(message!, style: TextStyle(color: theme.colorScheme.error)),
              TextButton(onPressed: () => load(), child: const Text('Retry')),
            ],
            if (!busy && data != null) ...[
              if (data.daily.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Text('No payments or refunds in this period.'),
                )
              else ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('Net collections'),
                        Text(
                          hallPrice(data.total.net),
                          style: theme.textTheme.headlineMedium,
                        ),
                        const Divider(),
                        ...details(data.total),
                      ],
                    ),
                  ),
                ),
                Text(
                  'Posted in ${data.zone}. Net collections exclude simulated payments.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 20),
                Text('By collector', style: theme.textTheme.titleMedium),
                const Text(
                  'UPI is credited to the reporter when matched. Cash and UPI refunds appear under the person who recorded them.',
                ),
                for (final entry in data.byCollector.entries)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(entry.key.label),
                    subtitle: Text(
                      entry.key.code == null
                          ? 'Simulated · ${hallPrice(entry.value.simulated)}'
                          : 'Net · ${hallPrice(entry.value.net)}',
                    ),
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: details(entry.value),
                      ),
                    ],
                  ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => load(export: true),
                  icon: const Icon(Icons.download),
                  label: const Text('Save daily CSV'),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Saving refreshes the report. Keep the file private.',
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> details(CollectionTotals v) => [
    Text('Cash received · ${hallPrice(v.cash)}'),
    Text('Cash returned · ${hallPrice(v.returned)}'),
    Text('Net manual UPI · ${hallPrice(v.manual)}'),
    Text('Net simulated online · ${hallPrice(v.simulated)}'),
    Text('Ledger entries · ${v.entries}'),
  ];
}
