import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'attendance.dart' show visitTime;
import 'ticket_model.dart';
import 'workspace.dart';

class TicketsPage extends ConsumerStatefulWidget {
  const TicketsPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<TicketsPage> createState() => _TicketsState();
}

class _TicketsState extends ConsumerState<TicketsPage> {
  bool closed = false, busy = false;
  bool get student => widget.branch.role == 'student';
  TicketPage? page;
  String? error;
  final cursors = <String?>[null];
  final scroll = ScrollController();
  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> load({
    bool? archive,
    String? next,
    bool back = false,
    bool reset = false,
  }) async {
    if (!mounted || busy) return;
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      if (archive != null || reset) {
        closed = archive ?? closed;
        cursors.length = 1;
      }
      if (next != null) cursors.add(next);
      if (back) cursors.removeLast();
      busy = true;
      error = null;
      page = null;
    });
    try {
      page = await ref
          .read(apiProvider)
          .tickets(widget.branch.id, closed: closed, after: cursors.last);
    } on DioException catch (e) {
      error = [401, 403, 404].contains(e.response?.statusCode)
          ? 'Check your account and branch access.'
          : 'Unable to load service tickets.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> act(String action, [ServiceTicket? item]) async {
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _TicketDialog(widget.branch, action, item),
    );
    if (changed == true) await load(archive: action == 'confirm');
  }

  Widget card(ServiceTicket t) {
    final theme = Theme.of(context);
    final label = switch (t.status) {
      'assigned' => t.mine ? 'Assigned to you' : 'In progress',
      'resolved' => 'Awaiting confirmation',
      'closed' => 'Closed',
      _ => 'Open',
    };
    Widget button(String action) => TextButton(
      onPressed: () => act(action, t),
      child: Text(_labels[action]!),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ticketCategories[t.category] ?? 'Other',
              style: theme.textTheme.titleMedium,
            ),
            Text(
              '$label · ${visitTime(t.created)} IST',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Text(t.detail),
            if (t.resolution != null) ...[
              const Divider(),
              Text('Resolution', style: theme.textTheme.labelLarge),
              Text(t.resolution!),
            ],
            Wrap(
              spacing: 8,
              children: [
                if (student && t.status == 'resolved') ...[
                  button('confirm'),
                  button('reopen'),
                ],
                if (!student && t.status == 'open') button('claim'),
                if (!student && t.status == 'assigned') ...[
                  if (t.mine) button('resolve'),
                  if (t.mine ||
                      ['owner', 'manager'].contains(widget.branch.role))
                    button('release'),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = page;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Service tickets'),
        actions: [
          IconButton(
            tooltip: 'Refresh tickets',
            onPressed: busy ? null : () => load(reset: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          controller: scroll,
          padding: const EdgeInsets.all(18),
          children: [
            Text(
              widget.branch.name,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              student
                  ? 'Only your reports appear here. Branch staff can read and respond.'
                  : 'Branch reports appear oldest first. Claim a ticket to work on it.',
            ),
            const SizedBox(height: 12),
            if (student)
              FilledButton.icon(
                onPressed: busy ? null : () => act('create'),
                icon: const Icon(Icons.add),
                label: const Text('Report a problem'),
              ),
            Wrap(
              spacing: 8,
              children: [
                for (final archive in [false, true])
                  ChoiceChip(
                    label: Text(archive ? 'Closed' : 'Active'),
                    selected: closed == archive,
                    onSelected: busy ? null : (_) => load(archive: archive),
                  ),
              ],
            ),
            if (busy)
              const LinearProgressIndicator(semanticsLabel: 'Loading tickets'),
            if (error != null) ...[
              Text(error!),
              TextButton(
                onPressed: () => load(reset: true),
                child: const Text('Retry'),
              ),
            ],
            if (data != null) ...[
              if (data.items.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 24),
                  child: Text('No tickets here.'),
                )
              else
                Text(
                  '${data.count} ${closed ? "closed" : "active"} · Page ${cursors.length}',
                ),
              for (final ticket in data.items) card(ticket),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  if (cursors.length > 1)
                    TextButton(
                      onPressed: () => load(back: true),
                      child: const Text('Previous'),
                    ),
                  if (data.next != null)
                    TextButton(
                      onPressed: () => load(next: data.next),
                      child: const Text('Next'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

const _labels = {
  'create': 'Submit report',
  'claim': 'Claim ticket',
  'release': 'Release ticket',
  'resolve': 'Mark resolved',
  'confirm': 'Confirm fix',
  'reopen': 'Reopen ticket',
};
const _help = {
  'create':
      'Include the location. Avoid names, phone numbers and payment details.',
  'claim': 'You will be responsible for this ticket.',
  'release': 'Another team member can claim this ticket.',
  'resolve': 'Explain the fix to the student. They can confirm it or reopen the ticket.',
  'confirm':
      'This closes the ticket. Report a new problem if it happens again.',
  'reopen': 'This returns the problem to the branch queue for another look.',
};

class _TicketDialog extends ConsumerStatefulWidget {
  const _TicketDialog(this.branch, this.action, this.item);
  final Branch branch;
  final String action;
  final ServiceTicket? item;
  @override
  ConsumerState<_TicketDialog> createState() => _DialogState();
}

class _DialogState extends ConsumerState<_TicketDialog> {
  final detail = TextEditingController();
  String? category, error;
  bool busy = false, stale = false;
  String nonce = const Uuid().v4();
  bool get create => widget.action == 'create';
  bool get needsText => create || widget.action == 'resolve';
  @override
  void dispose() {
    detail.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (busy) return;
    final message = detail.text.trim();
    if ((create && category == null) ||
        (needsText &&
            (message.length < 3 ||
                message.length > 500 ||
                RegExp(r'\p{Cc}', unicode: true).hasMatch(message)))) {
      setState(
        () => error = 'Choose a category if shown and enter 3–500 characters on one line.',
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref
          .read(apiProvider)
          .updateTicket(
            widget.branch.id,
            nonce,
            create
                ? {'category': category!, 'detail': message}
                : {
                    'action': widget.action,
                    'version': widget.item!.version,
                    if (needsText) 'resolution': message,
                  },
            ticket: widget.item?.id,
          );
      if (mounted) Navigator.pop(context, true);
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        stale = [401, 403, 404, 409].contains(e.response?.statusCode);
        error = stale
            ? 'Ticket unavailable or changed. Check your linked profile and refresh.'
            : 'Could not confirm this action. Retry without changing the details.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(create ? 'Report a problem' : _labels[widget.action]!),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_help[widget.action]!),
          if (create)
            DropdownButtonFormField<String>(
              decoration: const InputDecoration(labelText: 'Category'),
              items: [
                for (final entry in ticketCategories.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: busy || stale
                  ? null
                  : (value) => setState(() {
                      category = value;
                      nonce = const Uuid().v4();
                    }),
            ),
          if (needsText)
            TextField(
              controller: detail,
              enabled: !busy && !stale,
              minLines: 2,
              maxLines: 4,
              maxLength: 500,
              onChanged: (_) => nonce = const Uuid().v4(),
              decoration: InputDecoration(
                labelText: create ? 'Problem and location' : 'Resolution',
              ),
            ),
          if (busy) const LinearProgressIndicator(),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, stale),
          child: Text(stale ? 'Refresh' : 'Cancel'),
        ),
        if (!stale)
          FilledButton(
            onPressed: busy ? null : save,
            child: Text(_labels[widget.action]!),
          ),
      ],
    ),
  );
}
