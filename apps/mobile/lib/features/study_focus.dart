import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'workspace.dart';

String focusTime(int seconds) => [
  seconds ~/ 3600,
  seconds ~/ 60 % 60,
  seconds % 60,
].map((n) => n.toString().padLeft(2, '0')).join(':');
String _date(DateTime day) => day.toIso8601String().substring(0, 10);

class StudyFocusPage extends ConsumerStatefulWidget {
  const StudyFocusPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<StudyFocusPage> createState() => _FocusState();
}

class _FocusState extends ConsumerState<StudyFocusPage>
    with WidgetsBindingObserver {
  final subject = TextEditingController();
  final watch = Stopwatch();
  Timer? ticker;
  bool busy = false;
  Map<String, dynamic>? report;
  String? error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(() => sync());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ticker?.cancel();
    subject.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      sync();
    }
  }

  Future<void> sync([
    String? action,
    Map<String, Object?> values = const {},
  ]) async {
    if (!mounted || busy) {
      return;
    }
    ticker?.cancel();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await ref
          .read(apiProvider)
          .focus(
            widget.branch.id,
            key: action == null ? null : const Uuid().v4(),
            body: action == null
                ? null
                : {
                    'action': action,
                    'revision': report!['revision'],
                    ...values,
                  },
          );
      if (!mounted) {
        return;
      }
      report = result;
      watch
        ..reset()
        ..start();
      if (result['state'] != 'idle') {
        ticker = Timer.periodic(const Duration(seconds: 1), (_) {
          if (watch.elapsed.inSeconds >= 60) {
            sync();
          } else {
            setState(() {});
          }
        });
      }
    } on DioException catch (e) {
      if (!mounted) {
        return;
      }
      error = switch (e.response?.statusCode) {
        409 => 'The timer changed on another screen. Refresh to see its current state.',
        400 => 'Check the subject or goal, then refresh.',
        403 => 'Study tracking is only available to students at this branch.',
        _ => 'Could not confirm the latest timer state. Refresh before continuing.',
      };
      report = null;
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> settings() async {
    final data = report!;
    String minutes = data['goal'].toString();
    String? exam = data['exam'] as String?;
    final form = GlobalKey<FormState>();
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Study goal'),
          scrollable: true,
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: minutes,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Daily minutes'),
                  onChanged: (v) => minutes = v,
                  validator: (v) {
                    final n = int.tryParse(v ?? '') ?? 0;
                    return n < 1 || n > 1440 ? 'Enter 1 to 1440 minutes' : null;
                  },
                ),
                TextButton(
                  onPressed: () async {
                    final today = DateTime.parse(data['today'] as String);
                    final day = await showDatePicker(
                      context: ctx,
                      firstDate: today,
                      lastDate: DateTime(2099, 12, 31),
                      initialDate: today,
                    );
                    if (ctx.mounted && day != null) {
                      update(() => exam = _date(day));
                    }
                  },
                  child: Text(exam ?? 'Set exam date'),
                ),
                if (exam != null)
                  TextButton(
                    onPressed: () => update(() => exam = null),
                    child: const Text('Clear exam date'),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) {
                  Navigator.pop(ctx, true);
                }
              },
              child: const Text('Save goal'),
            ),
          ],
        ),
      ),
    );
    if (save == true) {
      await sync('settings', {'goal': int.parse(minutes), 'exam': exam});
    }
  }

  Widget timer(Map<String, dynamic> data) {
    final idle = data['state'] == 'idle';
    final running = data['state'] == 'running';
    final extra = watch.elapsed.inSeconds;
    final focused = (data['elapsed'] as int) + (running ? extra : 0);
    final breaks = (data['breaks'] as int) + (!idle && !running ? extra : 0);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            if (idle) ...[
              TextField(
                controller: subject,
                enabled: !busy,
                maxLength: 50,
                decoration: const InputDecoration(labelText: 'Subject'),
                onChanged: (_) => setState(() {}),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.play_arrow),
                onPressed: busy || subject.text.trim().isEmpty
                    ? null
                    : () => sync('start', {'subject': subject.text.trim()}),
                label: const Text('Start focus'),
              ),
              TextButton(
                onPressed: busy ? null : settings,
                child: const Text('Edit goal and exam'),
              ),
            ] else ...[
              Text("${data['subject']} · ${running ? 'Studying' : 'On break'}"),
              FittedBox(
                child: Text(
                  focusTime(focused),
                  style: Theme.of(context).textTheme.displayMedium,
                ),
              ),
              Text('Breaks · ${focusTime(breaks)}'),
              Wrap(
                spacing: 10,
                children: [
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => sync(running ? 'pause' : 'resume'),
                    child: Text(running ? 'Take a break' : 'Resume'),
                  ),
                  OutlinedButton(
                    onPressed: busy ? null : () => sync('stop'),
                    child: const Text('Finish session'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget history(Map<String, dynamic> data) {
    final today = DateTime.parse("${data['today']}T00:00Z");
    final daily = <String, int>{}, subjects = <String, int>{};
    for (final item in data['days'] as List) {
      final day = item['day'] as String, name = item['subject'] as String;
      final seconds = item['seconds'] as int;
      daily[day] = (daily[day] ?? 0) + seconds;
      subjects[name] = (subjects[name] ?? 0) + seconds;
    }
    final goal = (data['goal'] as int) * 60;
    final total = daily[_date(today)] ?? 0;
    final exam = data['exam'] == null
        ? null
        : DateTime.parse("${data['exam']}T00:00Z").difference(today).inDays;
    final days = List.generate(
      28,
      (i) => _date(today.subtract(Duration(days: 27 - i))),
    );
    int streak = 0;
    for (final d in days.reversed) {
      if ((daily[d] ?? 0) < goal) {
        if (d == days.last) {
          continue;
        }
        break;
      }
      streak++;
    }
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          "Today · ${total ~/ 60} of ${data['goal']} minutes",
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(value: (total / goal).clamp(0.0, 1.0)),
        if (exam != null)
          Text(
            exam < 0
                ? 'Exam date passed'
                : exam == 0
                ? 'Exam today'
                : 'Days until exam · $exam',
          ),
        const SizedBox(height: 16),
        Text(
          'Last 28 days · IST',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text('Current goal streak · $streak days within this period'),
        const Text(
          'Oldest first. A check marks days meeting your current goal.',
        ),
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: 7,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
          children: [
            for (final date in days)
              Builder(
                builder: (_) {
                  final n = daily[date] ?? 0;
                  final label = '$date · ${focusTime(n)}';
                  return Tooltip(
                    message: label,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        color: n >= goal
                            ? colors.primaryContainer
                            : n > 0
                            ? colors.secondaryContainer
                            : colors.surfaceContainerHighest,
                      ),
                      child: Center(
                        child: n >= goal
                            ? const Icon(Icons.check)
                            : FittedBox(
                                child: Text(n == 0 ? '–' : '${n ~/ 60}m'),
                              ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
        ExpansionTile(
          title: const Text('Daily totals'),
          children: [
            for (final d in days.reversed)
              ListTile(
                title: Text(d),
                subtitle: Text(focusTime(daily[d] ?? 0)),
              ),
          ],
        ),
        Text('By subject', style: Theme.of(context).textTheme.titleMedium),
        if (subjects.isEmpty)
          const Text('Start a session to track study time.'),
        for (final entry in subjects.entries)
          ListTile(
            title: Text(entry.key),
            subtitle: Text(focusTime(entry.value)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Study focus'),
      actions: [
        IconButton(
          tooltip: 'Refresh timer',
          onPressed: busy ? null : () => sync(),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Private to you at ${widget.branch.name}. Attendance is separate. Timers continue until paused or finished. Totals refresh each minute.',
              ),
              if (busy) const LinearProgressIndicator(),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (report != null) ...[
                timer(report!),
                const SizedBox(height: 16),
                history(report!),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
