import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'workspace.dart';

class StaffPage extends ConsumerStatefulWidget {
  const StaffPage({super.key, this.branch});
  final Branch? branch;
  @override
  ConsumerState<StaffPage> createState() => _StaffState();
}

class _StaffState extends ConsumerState<StaffPage> {
  List<StaffInvite> items = [];
  bool busy = false;
  String? error;
  String key = const Uuid().v4();
  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh([String? action, StaffInvite? item]) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final api = ref.read(apiProvider);
    try {
      if (action == 'invite') {
        await api.invite(widget.branch!.id, key);
      } else if (action != null) {
        await api.respond(item!.id, action);
        if (action == 'accept') {
          if (mounted) Navigator.pop(context, item.branchId);
          return;
        }
      }
      final latest = await api.invitations(widget.branch?.id);
      if (mounted) {
        setState(() {
          items = latest;
          key = const Uuid().v4();
        });
      }
    } on DioException catch (e) {
      if (mounted) {
        setState(() {
          error = switch (e.response?.statusCode) {
            401 ||
            403 ||
            404 => 'Return to your workspace and refresh your access.',
            409 => 'This invitation changed or expired. Refresh to see current access.',
            _ =>
              'Unable to confirm the latest status. Refresh before continuing.',
          };
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm(StaffInvite item, String action, String title) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('$title?'),
        content: Text(
          action == 'revoke'
              ? 'New hire will immediately lose staff access to ${item.branch}. Existing records will be kept.'
              : '${item.organization} · ${item.branch}\nThis ends the pending invitation.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(title),
          ),
        ],
      ),
    );
    if (approved == true && mounted) await refresh(action, item);
  }

  String expiry(DateTime date) {
    final ist = date.toUtc().add(const Duration(hours: 5, minutes: 30));
    return '${ist.toIso8601String().substring(0, 16).replaceFirst("T", " ")} IST';
  }

  @override
  Widget build(BuildContext context) {
    final branch = widget.branch;
    final theme = Theme.of(context);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(branch == null ? 'My invitations' : 'Staff invitations'),
          actions: [
            IconButton(
              onPressed: busy ? null : () => refresh(),
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh invitations',
            ),
          ],
        ),
        body: PageBody(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (branch != null) ...[
                    Text(
                      branch.organization,
                      style: theme.textTheme.labelLarge,
                    ),
                    Text(branch.name, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 12),
                    const Text(
                      'New hire is a local demo account. Invitations appear in the app and expire after 24 hours.',
                    ),
                  ],
                  const SizedBox(height: 12),
                  const Text(
                    'Staff can manage student records, hold seats and record attendance in this branch.',
                  ),
                  const SizedBox(height: 20),
                  if (busy)
                    const LinearProgressIndicator(
                      semanticsLabel: 'Checking staff access',
                    )
                  else if (error != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                    TextButton(
                      onPressed: () => refresh(),
                      child: const Text('Refresh status'),
                    ),
                  ] else if (items.isEmpty) ...[
                    if (branch != null)
                      FilledButton.icon(
                        icon: const Icon(Icons.person_add_alt),
                        label: const Text('Invite new hire'),
                        onPressed: () => refresh('invite'),
                      )
                    else
                      const Text('No pending invitations.'),
                  ] else
                    for (final item in items)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (branch == null) Text(item.organization),
                              Text(
                                branch == null ? item.branch : 'New hire',
                                style: theme.textTheme.titleLarge,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                item.active
                                    ? 'Staff access active'
                                    : 'Pending · Expires ${expiry(item.expires)}',
                              ),
                              const SizedBox(height: 12),
                              if (branch == null) ...[
                                FilledButton(
                                  onPressed: () => refresh('accept', item),
                                  child: const Text('Accept invitation'),
                                ),
                                TextButton(
                                  onPressed: () => confirm(
                                    item,
                                    'decline',
                                    'Decline invitation',
                                  ),
                                  child: const Text('Decline invitation'),
                                ),
                              ] else if (item.active)
                                OutlinedButton(
                                  onPressed: () =>
                                      confirm(item, 'revoke', 'Revoke access'),
                                  child: const Text('Revoke access'),
                                )
                              else
                                OutlinedButton(
                                  onPressed: () => confirm(
                                    item,
                                    'cancel',
                                    'Cancel invitation',
                                  ),
                                  child: const Text('Cancel invitation'),
                                ),
                            ],
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
