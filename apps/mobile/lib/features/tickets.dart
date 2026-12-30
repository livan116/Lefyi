import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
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
  String queue = 'active';
  bool busy = false;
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
    String? archive,
    String? next,
    bool back = false,
    bool reset = false,
  }) async {
    if (!mounted || busy) return;
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      if (archive != null || reset) {
        queue = archive ?? queue;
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
          .tickets(widget.branch.id, status: queue, after: cursors.last);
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
    if (changed == true) {
      await load(archive: action == 'confirm' ? 'closed' : 'active');
    }
  }

  Future<void> photo(ServiceTicket t) async {
    if (busy) return;
    setState(() => busy = true);
    var reload = false;
    try {
      final api = ref.read(apiProvider);
      if (t.hasPhoto) {
        final image = await api.ticketPhoto(widget.branch.id, t.id);
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Ticket photo'),
            content: InteractiveViewer(
              child: Image.memory(image, semanticLabel: 'Reported issue'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          ),
        );
      } else {
        final files = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['jpeg', 'jpg', 'png'],
        );
        if (!mounted || files.isEmpty) return;
        final file = files.single;
        final length = await file.length();
        if (length == null || length > 2097152) {
          throw const FormatException();
        }
        final bytes = await file.readAsBytes();
        if (bytes.length < 10 || bytes.length > 2097152) {
          throw const FormatException();
        }
        if (!mounted) return;
        final consent = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: const Text('Share with branch staff?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Attach one photo. Avoid faces and personal details. The photo cannot be replaced.',
                ),
                Image.memory(
                  bytes,
                  height: 160,
                  cacheWidth: 480,
                  errorBuilder: (_, _, _) => const Text('Preview unavailable'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Attach photo'),
              ),
            ],
          ),
        );
        if (!mounted || consent != true) return;
        await api.attachPhoto(
          widget.branch.id,
          t.id,
          bytes,
          bytes.first == 137 ? 'image/png' : 'image/jpeg',
        );
        reload = true;
      }
    } catch (e) {
      if (!mounted) return;
      final code = e is DioException ? e.response?.statusCode : null;
      final message = e is FormatException || code == 400 || code == 413
          ? 'Choose a JPEG or PNG up to 2 MiB and 16 megapixels.'
          : code == 503
          ? 'Photo verification unavailable. Please retry later.'
          : 'Unable to confirm photo. Refresh the ticket before retrying.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted && reload) await load();
  }

  Widget card(ServiceTicket t) {
    final theme = Theme.of(context);
    final label = switch (t.status) {
      'assigned' =>
        t.started
            ? 'In progress'
            : t.mine
            ? 'Assigned to you'
            : 'Assigned',
      'resolved' => 'Awaiting confirmation',
      'closed' => 'Closed',
      _ => 'Open',
    };
    Widget button(String action) => TextButton(
      onPressed: busy ? null : () => act(action, t),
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
            if (t.due != null && ['open', 'assigned'].contains(t.status))
              Text(
                '${t.urgent ? "Urgent · " : ""}${t.overdue ? "Overdue" : "Target"} · ${visitTime(t.due!)} IST',
                style: TextStyle(
                  color: t.overdue ? theme.colorScheme.error : null,
                ),
              ),
            if (t.hasPhoto || (student && t.status == 'open'))
              TextButton.icon(
                onPressed: busy ? null : () => photo(t),
                icon: const Icon(Icons.photo_outlined),
                label: Text(t.hasPhoto ? 'View photo' : 'Add photo'),
              ),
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
                  if (t.mine && !t.started) button('start'),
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
      body: PageBody(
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
                for (final archive in [
                  'active',
                  if (!student) ...['maintenance', 'overdue'],
                  'closed',
                ])
                  ChoiceChip(
                    label: Text(
                      archive[0].toUpperCase() + archive.substring(1),
                    ),
                    selected: queue == archive,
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
                Text('${data.count} $queue · Page ${cursors.length}'),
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
  'start': 'Start work',
  'create': 'Submit report',
  'claim': 'Claim ticket',
  'release': 'Release ticket',
  'resolve': 'Mark resolved',
  'confirm': 'Confirm fix',
  'reopen': 'Reopen ticket',
};
const _help = {
  'start': 'The resolution target starts when the student reports the issue. Standard tickets have 24 hours. Urgent tickets have 4 hours.',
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
  bool urgent = false;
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
                    if (widget.action == 'start') 'urgent': urgent,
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
          if (widget.action == 'start')
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Urgent'),
              value: urgent,
              onChanged: busy || stale
                  ? null
                  : (value) => setState(() {
                      urgent = value;
                      nonce = const Uuid().v4();
                    }),
            ),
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
