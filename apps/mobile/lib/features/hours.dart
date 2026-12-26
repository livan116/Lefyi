import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'workspace.dart';

class HoursDialog extends ConsumerStatefulWidget {
  const HoursDialog(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<HoursDialog> createState() => _HoursDialogState();
}

class _HoursDialogState extends ConsumerState<HoursDialog> {
  final form = GlobalKey<FormState>();
  late final opens = TextEditingController(text: widget.branch.opens);
  late final closes = TextEditingController(text: widget.branch.closes);
  bool busy = false;
  String? error;
  static final clock = RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$');
  @override
  void dispose() {
    opens.dispose();
    closes.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref
          .read(apiProvider)
          .saveHours(widget.branch, opens.text, closes.text);
      if (mounted) Navigator.pop(context, true);
    } on DioException catch (e) {
      if (!mounted) return;
      if ([401, 403, 404].contains(e.response?.statusCode)) {
        Navigator.pop(context, true);
        return;
      }
      setState(() {
        busy = false;
        error = e.response?.statusCode == 409
            ? 'Hours changed or seats are held. Cancel to refresh and check active holds.'
            : 'Save unconfirmed. Check your connection and refresh to verify.';
      });
    }
  }

  Widget field(String title, TextEditingController controller) => TextFormField(
    controller: controller,
    enabled: !busy,
    keyboardType: TextInputType.datetime,
    decoration: InputDecoration(
      labelText: title,
      hintText: 'HH:mm',
      errorMaxLines: 3,
    ),
    onChanged: (_) => setState(() {}),
    validator: (v) {
      if (!clock.hasMatch(v ?? '')) return 'Use 24-hour time, e.g. 08:30.';
      if (controller == closes && v == opens.text) {
        return 'Choose a different closing time.';
      }
      return null;
    },
  );

  @override
  Widget build(BuildContext context) {
    final overnight =
        clock.hasMatch(opens.text) &&
        clock.hasMatch(closes.text) &&
        opens.text.compareTo(closes.text) > 0;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Daily hours'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${widget.branch.name} · ${widget.branch.zone}'),
              const SizedBox(height: 8),
              field('Opens', opens),
              field('Closes', closes),
              if (overnight) const Text('Closes the following day.'),
              if (error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy
                ? null
                : () => Navigator.pop(context, error != null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: busy ? null : save,
            child: Text(busy ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    );
  }
}
