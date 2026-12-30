import '../app/design.dart' show PageBody, PersonMark;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'student.dart';
import 'memberships.dart';
import 'attendance.dart';
import 'workspace.dart';
import 'student_import.dart';

class StudentsPage extends ConsumerStatefulWidget {
  const StudentsPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<StudentsPage> createState() => _StudentsPageState();
}

class _StudentsPageState extends ConsumerState<StudentsPage> {
  final search = TextEditingController();
  bool archived = false, busy = true;
  String? next, error;
  String query = '';
  final entries = <Student>[];
  bool get self => widget.branch.role == 'student';
  @override
  void initState() {
    super.initState();
    Future.microtask(() => load());
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> load({bool more = false}) async {
    if (!mounted) return;
    final api = ref.read(apiProvider);
    setState(() {
      busy = true;
      error = null;
      if (!more) {
        entries.clear();
        next = null;
      }
    });
    try {
      if (self) {
        final student = await api.myProfile(widget.branch.id);
        if (student != null) entries.add(student);
      } else {
        final page = await api.students(
          widget.branch.id,
          query: query,
          archived: archived,
          after: next,
        );
        entries.addAll(page.items);
        next = page.next;
      }
    } on DioException catch (e) {
      if (!mounted) return;
      if ([401, 403, 404].contains(e.response?.statusCode)) {
        ref.read(sessionProvider.notifier).open();
        Navigator.pop(context);
        return;
      }
      error = e.response?.statusCode == 429
          ? 'Wait a minute before retrying.'
          : 'Could not load profiles. Check your connection.';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> edit([Student? current]) async {
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StudentEditor(widget.branch, current),
    );
    if (!mounted || result == null) return;
    if (result == 'session') {
      ref.read(sessionProvider.notifier).open();
      Navigator.pop(context);
      return;
    }
    if (result != 'refresh') {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(result)));
      if (current == null) {
        archived = false;
        query = '';
        search.clear();
      }
    }
    await load();
  }

  void submit() {
    if (busy) return;
    query = search.text.trim();
    FocusScope.of(context).unfocus();
    load();
  }

  Future<void> details(Widget page) async {
    final refresh = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => page),
    );
    if (refresh == true && mounted) {
      ref.read(sessionProvider.notifier).open();
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(self ? 'My profile' : 'Students'),
        actions: [
          if (widget.branch.role == 'owner')
            IconButton(
              tooltip: 'Import students',
              icon: const Icon(Icons.upload_file),
              onPressed: busy
                  ? null
                  : () async {
                      final changed = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => StudentImportPage(widget.branch),
                        ),
                      );
                      if (mounted && changed == true) {
                        search.clear();
                        archived = false;
                        query = '';
                        await load();
                      }
                    },
            ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: busy ? null : () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: PageBody(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  widget.branch.organization,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
                Text(widget.branch.name, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 16),
                if (!self) ...[
                  TextField(
                    controller: search,
                    enabled: !busy,
                    maxLength: 100,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => submit(),
                    decoration: InputDecoration(
                      labelText: 'Name or student code',
                      counterText: '',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        onPressed: busy ? null : submit,
                        tooltip: 'Search',
                        icon: const Icon(Icons.search),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: busy ? null : () => edit(),
                        icon: const Icon(Icons.person_add_alt),
                        label: const Text('Add student'),
                      ),
                      FilterChip(
                        label: const Text('Archived'),
                        selected: archived,
                        onSelected: busy
                            ? null
                            : (v) {
                                archived = v;
                                submit();
                              },
                      ),
                      if (query.isNotEmpty)
                        TextButton(
                          onPressed: busy
                              ? null
                              : () {
                                  search.clear();
                                  submit();
                                },
                          child: const Text('Clear search'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
                if (!busy && entries.isEmpty && error == null)
                  Text(
                    self
                        ? 'No linked profile at this branch. Ask reception for help.'
                        : query.isNotEmpty
                        ? 'No matching students.'
                        : archived
                        ? 'No archived students.'
                        : 'No students yet. Add a student to get started.',
                  ),
                for (final s in entries)
                  Card(
                    elevation: 0,
                    color: theme.colorScheme.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: theme.colorScheme.outlineVariant),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ListTile(
                          leading: PersonMark(s.name),
                          title: Text(s.name),
                          subtitle: Text(
                            [
                              s.code,
                              if (s.archived) 'Archived',
                              if (s.phone != null) '${s.phone} · Unverified',
                            ].join('\n'),
                          ),
                          onTap: self || busy ? null : () => edit(s),
                          trailing: self
                              ? null
                              : const Icon(
                                  Icons.chevron_right,
                                  semanticLabel: 'Manage student',
                                ),
                        ),
                        const Divider(height: 1),
                        Wrap(
                          alignment: WrapAlignment.spaceEvenly,
                          children: [
                            TextButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => details(
                                      MembershipsPage(widget.branch, s),
                                    ),
                              icon: const Icon(Icons.badge_outlined),
                              label: Text(
                                self ? 'My membership' : 'Memberships',
                              ),
                            ),
                            TextButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => details(
                                      AttendancePage(widget.branch, s),
                                    ),
                              icon: const Icon(Icons.schedule),
                              label: const Text('Attendance'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                if (busy)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Loading profiles',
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
                    onPressed: () => load(more: next != null),
                    child: const Text('Retry'),
                  ),
                ] else if (next != null)
                  TextButton(
                    onPressed: () => load(more: true),
                    child: const Text('Load more'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class StudentEditor extends ConsumerStatefulWidget {
  const StudentEditor(this.branch, this.student, {super.key});
  final Branch branch;
  final Student? student;
  @override
  ConsumerState<StudentEditor> createState() => _StudentEditorState();
}

class _StudentEditorState extends ConsumerState<StudentEditor> {
  final form = GlobalKey<FormState>();
  final key = const Uuid().v4();
  late final name = TextEditingController(text: widget.student?.name);
  late final code = TextEditingController(text: widget.student?.code);
  late final phone = TextEditingController(
    text: widget.student?.phone?.substring(3),
  );
  bool busy = false, stale = false;
  String? error;
  @override
  void dispose() {
    name.dispose();
    code.dispose();
    phone.dispose();
    super.dispose();
  }

  Future<void> save({bool toggle = false}) async {
    if (busy || stale) return;
    final s = widget.student;
    if (!toggle && !form.currentState!.validate()) return;
    if (toggle && s != null) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(s.archived ? 'Restore student?' : 'Archive student?'),
          content: Text(
            s.archived
                ? 'Return ${s.code} to the active list?'
                : 'Move ${s.code} to the archive? Their history stays available. Unsaved edits will be discarded.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.archived ? 'Restore' : 'Archive'),
            ),
          ],
        ),
      );
      if (!mounted || proceed != true) return;
    }
    final mobile = phone.text.trim().isEmpty ? null : '+91${phone.text.trim()}';
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final api = ref.read(apiProvider);
      if (s == null) {
        await api.createStudent(
          widget.branch.id,
          code.text.trim(),
          name.text.trim(),
          mobile,
          key,
        );
      } else {
        await api.updateStudent(
          widget.branch.id,
          s,
          toggle ? s.name : name.text.trim(),
          toggle ? s.phone : mobile,
          toggle ? !s.archived : s.archived,
        );
      }
      if (mounted) {
        Navigator.pop(
          context,
          toggle
              ? (s!.archived ? 'Student restored' : 'Student archived')
              : s == null
              ? 'Student added'
              : 'Changes saved',
        );
      }
    } on DioException catch (e) {
      if (!mounted) return;
      final status = e.response?.statusCode;
      if ([401, 403, 404].contains(status)) {
        Navigator.pop(context, 'session');
        return;
      }
      setState(() {
        busy = false;
        stale = status == 409 && s != null;
        error = switch (status) {
          409 =>
            stale
                ? 'Profile changed or has an active or upcoming membership. Refresh to check.'
                : 'This code is already in use. Check active and archived students.',
          400 => 'Check the profile details.',
          429 => 'Wait a minute before retrying.',
          _ => 'Could not confirm the save. Check your connection and retry.',
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.student;
    final writable = !busy && !stale && s?.archived != true;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          s == null
              ? 'Add student'
              : s.archived
              ? 'Archived student'
              : 'Edit student',
        ),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.branch.name),
              const SizedBox(height: 8),
              TextFormField(
                controller: code,
                enabled: s == null && writable,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Student code',
                  hintText: 'S-001',
                  errorMaxLines: 4,
                ),
                validator: (v) =>
                    RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9-]{0,19}$')
                        .hasMatch(v?.trim() ?? '')
                    ? null
                    : 'Use 1–20 letters, digits or hyphens. Start with a letter or digit.',
              ),
              TextFormField(
                controller: name,
                enabled: writable,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Full name',
                  errorMaxLines: 3,
                ),
                validator: (v) =>
                    v == null || v.trim().isEmpty || v.trim().length > 100
                    ? 'Enter a name up to 100 characters.'
                    : null,
              ),
              TextFormField(
                controller: phone,
                enabled: writable,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Mobile (optional)',
                  prefixText: '+91 ',
                  errorMaxLines: 3,
                ),
                validator: (v) =>
                    v == null ||
                        v.trim().isEmpty ||
                        RegExp(r'^[6-9]\d{9}$').hasMatch(v.trim())
                    ? null
                    : 'Enter a 10-digit Indian mobile number.',
              ),
              const SizedBox(height: 12),
              const Text(
                'Local demo. Use sample details only. This does not activate a membership.',
              ),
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
          if (s != null && !stale)
            TextButton(
              onPressed: busy ? null : () => save(toggle: true),
              child: Text(s.archived ? 'Restore' : 'Archive'),
            ),
          TextButton(
            onPressed: busy
                ? null
                : () => Navigator.pop(context, stale ? 'refresh' : null),
            child: Text(stale ? 'Refresh' : 'Cancel'),
          ),
          if (s?.archived != true && !stale)
            FilledButton(
              onPressed: busy ? null : () => save(),
              child: Text(busy ? 'Saving…' : 'Save'),
            ),
        ],
      ),
    );
  }
}
