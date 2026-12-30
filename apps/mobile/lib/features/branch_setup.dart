import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'workspace.dart';

class BranchSetup extends ConsumerStatefulWidget {
  const BranchSetup(this.source, {super.key});
  final Branch source;
  @override
  ConsumerState<BranchSetup> createState() => _BranchSetupState();
}

class _BranchSetupState extends ConsumerState<BranchSetup> {
  final form = GlobalKey<FormState>();
  final clock = RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$');
  String name = '', opens = '', closes = '', count = '0';
  String key = const Uuid().v4();
  String? error;
  bool busy = false;

  void change(void Function() update) => setState(() {
    update();
    error = null;
    key = const Uuid().v4();
  });

  Future<void> save() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final id = await ref.read(apiProvider).createBranch(
        widget.source.organizationId,
        {
          'name': name.trim(),
          'opens': opens,
          'closes': closes,
          'seats': int.parse(count, radix: 10),
        },
        key,
      );
      if (mounted) Navigator.pop(context, id);
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = switch (e.response?.statusCode) {
          409 => 'Check for an existing branch with this name or a full branch directory.',
          401 ||
          403 ||
          404 => 'Return to your workspace and refresh your access.',
          400 => 'Check the name, hours and seat count.',
          _ => 'Creation unconfirmed. Retry without changing the form to check the same request.',
        };
      });
    }
  }

  Widget time(String title, bool start) => TextFormField(
    enabled: !busy,
    decoration: InputDecoration(
      labelText: title,
      hintText: 'HH:mm',
      errorMaxLines: 3,
    ),
    keyboardType: TextInputType.datetime,
    onChanged: (v) => change(() {
      if (start) {
        opens = v;
      } else {
        closes = v;
      }
    }),
    validator: (v) {
      if (!clock.hasMatch(v ?? '')) return 'Use 24-hour time, e.g. 08:30.';
      if (!start && v == opens) return 'Choose a different closing time.';
      return null;
    },
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seats = int.tryParse(count, radix: 10) ?? 0;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Add branch')),
        body: PageBody(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Form(
                  key: form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        widget.source.organization,
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Only you will have access to this branch. Staff and students stay at their current branches.',
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        enabled: !busy,
                        decoration: const InputDecoration(
                          labelText: 'Branch name',
                          errorMaxLines: 3,
                        ),
                        maxLength: 60,
                        onChanged: (v) => change(() => name = v),
                        validator: (v) =>
                            !RegExp(
                              r'[\p{L}\p{N}]',
                              unicode: true,
                            ).hasMatch(v ?? '')
                            ? 'Enter a branch name.'
                            : null,
                      ),
                      const SizedBox(height: 16),
                      Text('Daily hours', style: theme.textTheme.titleMedium),
                      const Text('Asia/Kolkata · IST'),
                      time('Opens', true),
                      time('Closes', false),
                      if (clock.hasMatch(opens) &&
                          clock.hasMatch(closes) &&
                          opens.compareTo(closes) > 0)
                        const Text('Closes the following day.'),
                      const SizedBox(height: 24),
                      TextFormField(
                        enabled: !busy,
                        initialValue: count,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Number of seats',
                          errorMaxLines: 3,
                        ),
                        onChanged: (v) => change(() => count = v),
                        validator: (v) =>
                            !RegExp(r'^[0-9]{1,3}$').hasMatch(v ?? '') ||
                                seats > 100
                            ? 'Choose 0 to 100 seats.'
                            : null,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        seats > 0 && seats <= 100
                            ? 'Seat labels start at A-001 and end at A-${seats.toString().padLeft(3, "0")}.'
                            : 'Use 0 to add custom seat labels later.',
                      ),
                      if (error != null)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            error!,
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                        ),
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: busy ? null : save,
                        child: Text(busy ? 'Creating…' : 'Create branch'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
