import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'workspace.dart';

class FirstHall extends ConsumerStatefulWidget {
  const FirstHall({super.key});
  @override
  ConsumerState<FirstHall> createState() => _FirstHallState();
}

class _FirstHallState extends ConsumerState<FirstHall> {
  final form = GlobalKey<FormState>();
  String hall = '', branch = '', key = const Uuid().v4();
  String? error;
  bool saving = false;
  Future<void> submit() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final id = await ref
          .read(apiProvider)
          .registerHall(hall.trim(), branch.trim(), key);
      if (mounted) Navigator.pop(context, id);
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = switch (e.response?.statusCode) {
          409 => 'A hall already exists for this account. Go back and refresh access.',
          400 => 'Check both names and try again.',
          401 || 404 => 'Sign in with the New owner account.',
          _ => 'Setup unconfirmed. Retry without changing the names.',
        };
      });
    }
  }

  Widget field(String label, ValueChanged<String> update) => TextFormField(
    enabled: !saving,
    maxLength: 60,
    textCapitalization: TextCapitalization.words,
    decoration: InputDecoration(labelText: label, errorMaxLines: 3),
    onChanged: (value) {
      update(value);
      key = const Uuid().v4();
    },
    validator: (v) => RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(v ?? '')
        ? null
        : 'Enter a name.',
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: Scaffold(
      appBar: AppBar(title: const Text('Set up your hall')),
      body: PageBody(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Your first branch',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Use fictional names in this local demo. You can add hours, seats and staff after saving.',
                    ),
                    const SizedBox(height: 20),
                    field('Organization name', (v) => hall = v),
                    field('Branch name', (v) => branch = v),
                    const Text('Asia/Kolkata · Free demo · No card needed'),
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
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: saving ? null : submit,
                      child: Text(saving ? 'Saving…' : 'Create hall'),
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
