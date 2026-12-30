import '../app/design.dart' show PageBody;

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'workspace.dart';

List<String> _fields(String line) {
  final values = <String>[];
  var field = StringBuffer();
  bool quoted = false, closed = false;
  for (int i = 0; i < line.length; i++) {
    final c = line[i];
    if (quoted) {
      if (c != '"') {
        field.write(c);
      } else if (i + 1 < line.length && line[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = false;
        closed = true;
      }
    } else if (c == ',') {
      values.add(field.toString().trim());
      field = StringBuffer();
      closed = false;
    } else if (c == '"' && field.isEmpty && !closed) {
      quoted = true;
    } else if (closed || c == '"') {
      throw const FormatException('Check CSV quoting.');
    } else {
      field.write(c);
    }
  }
  if (quoted) {
    throw const FormatException(
      'Use one line per student. Check quotation marks.',
    );
  }
  return [...values, field.toString().trim()];
}

List<String> _rosterLines(String text) {
  if (utf8.encode(text).length > 49152) {
    throw const FormatException('Choose a CSV up to 48 KiB.');
  }
  final lines = const LineSplitter().convert(
    text.replaceFirst(RegExp(r'^\uFEFF'), ''),
  );
  if (lines.length < 2 || lines.length > 101) {
    throw const FormatException('Include a header and 1 to 100 students.');
  }
  return lines;
}

List<String> _headers(List<String> lines) {
  final headers = _fields(lines.first);
  if (headers.length < 2 ||
      headers.length > 100 ||
      headers.any((h) => h.isEmpty) ||
      headers.map((h) => h.toLowerCase()).toSet().length != headers.length) {
    throw const FormatException(
      'Use 2–100 distinct, non-empty column headers.',
    );
  }
  return headers;
}

const _targets = ['code', 'name', 'phone'];
Map<String, int> _defaults(List<String> headers) => {
  for (final entry in headers.asMap().entries)
    if (_targets.contains(entry.value.toLowerCase()))
      entry.value.toLowerCase(): entry.key,
};

bool _valid(Map<String, int> mapping, int length) =>
    mapping.containsKey('code') &&
    mapping.containsKey('name') &&
    mapping.keys.every(_targets.contains) &&
    mapping.values.toSet().length == mapping.length &&
    mapping.values.every((i) => i >= 0 && i < length);

List<Map<String, String>> parseRoster(
  String text, {
  Map<String, int>? mapping,
}) {
  final lines = _rosterLines(text);
  final columns = _headers(lines);
  final fields = mapping ?? _defaults(columns);
  if (!_valid(fields, columns.length) ||
      (mapping == null && fields.length != columns.length)) {
    throw const FormatException(
      'Use code, name and optional phone headers in any order.',
    );
  }
  final rows = <Map<String, String>>[];
  for (int i = 1; i < lines.length; i++) {
    final values = _fields(lines[i]);
    if (values.length != columns.length) {
      throw FormatException('Row ${i + 1} has the wrong number of columns.');
    }
    final row = {
      for (final entry in fields.entries) entry.key: values[entry.value],
    };
    row['code'] = row['code']!.toUpperCase();
    if (row['phone'] == '') row.remove('phone');
    rows.add(row);
  }
  if (utf8.encode(jsonEncode(rows)).length > 64000) {
    throw const FormatException('Split the file into smaller batches.');
  }
  return rows;
}

class RosterMappingDialog extends StatefulWidget {
  const RosterMappingDialog(this.headers, {super.key});
  final List<String> headers;
  @override
  State<RosterMappingDialog> createState() => _RosterMappingState();
}

class _RosterMappingState extends State<RosterMappingDialog> {
  late final fields = _defaults(widget.headers);
  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Match CSV columns'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Select a different column for each field. Only the selected values will be sent for validation.',
          ),
          for (final field in _targets)
            DropdownButtonFormField<int>(
              isExpanded: true,
              decoration: InputDecoration(
                labelText: switch (field) {
                  'code' => 'Student code',
                  'name' => 'Full name',
                  _ => 'Phone (optional)',
                },
              ),
              initialValue: fields[field] ?? -1,
              items: [
                DropdownMenuItem(
                  value: -1,
                  child: Text(
                    field == 'phone' ? 'Skip phone' : 'Select column',
                  ),
                ),
                for (final entry in widget.headers.asMap().entries)
                  DropdownMenuItem(
                    value: entry.key,
                    child: Text(entry.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (i) => setState(() {
                if (i == null || i < 0) {
                  fields.remove(field);
                } else {
                  fields[field] = i;
                }
              }),
            ),
          if (fields.values.toSet().length != fields.length)
            const Text('A column can only be used once.'),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _valid(fields, widget.headers.length)
            ? () => Navigator.pop(context, fields)
            : null,
        child: const Text('Preview'),
      ),
    ],
  );
}

class StudentImportPage extends ConsumerStatefulWidget {
  const StudentImportPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<StudentImportPage> createState() => _ImportState();
}

class _ImportState extends ConsumerState<StudentImportPage> {
  List<Map<String, String>> rows = [];
  List<Map<String, dynamic>> issues = [];
  String? error;
  bool busy = false, checked = false;
  String key = '';
  Future<void> choose() async {
    setState(() {
      busy = true;
      checked = false;
      error = null;
      rows = [];
      issues = [];
    });
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
      );
      if (!mounted || files.isEmpty) return;
      final file = files.single;
      if ((await file.length() ?? 49153) > 49152) {
        throw const FormatException('Choose a CSV up to 48 KiB.');
      }
      final bytes = await file.readAsBytes();
      final text = utf8.decode(bytes);
      final headers = _headers(_rosterLines(text));
      if (!mounted) {
        return;
      }
      final mapping = await showDialog<Map<String, int>>(
        context: context,
        builder: (_) => RosterMappingDialog(headers),
      );
      if (!mounted || mapping == null) {
        return;
      }
      rows = parseRoster(text, mapping: mapping);
      key = const Uuid().v4();
    } on FormatException catch (e) {
      error = e.message.contains('byte') ? 'Save the CSV in UTF-8.' : e.message;
    } catch (_) {
      error = 'Could not read this file. Choose a UTF-8 CSV.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit(bool commit) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await ref
          .read(apiProvider)
          .importStudents(widget.branch.id, key, rows, commit: commit);
      if (!mounted) return;
      issues = (result['errors'] as List).cast<Map<String, dynamic>>();
      checked = issues.isEmpty;
      if (commit && checked) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "${result['created']} students imported into ${widget.branch.name}.",
            ),
          ),
        );
        Navigator.pop(context, true);
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 409) {
        checked = false;
        error = 'Student records changed. Check the file again.';
      } else if ([401, 403, 404].contains(e.response?.statusCode)) {
        error = 'Check your owner access to this branch.';
      } else {
        error = commit
            ? 'Could not confirm the import. Retry here using the same batch.'
            : 'Could not check this file. Please retry.';
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Import students')),
    body: PageBody(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            widget.branch.name,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          const Text(
            'Choose a UTF-8 CSV with 1–100 students, up to 48 KiB. Include code and name. Use +91 for optional phone numbers.',
          ),
          const SizedBox(height: 8),
          const SelectableText('code,name,phone\nS-001,Example Student,'),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: busy ? null : choose,
            icon: const Icon(Icons.upload_file),
            label: Text(rows.isEmpty ? 'Choose CSV' : 'Change file'),
          ),
          if (busy) const LinearProgressIndicator(),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (rows.isNotEmpty) ...[
            Text(
              '${rows.length} students · ${widget.branch.name}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (issues.isNotEmpty)
              const Text(
                'No records added. Fix these rows and choose the revised file.',
              ),
            if (checked)
              const Text(
                'Checks passed. Import creates new student profiles only. Existing students stay unchanged.',
              ),
            FilledButton(
              onPressed: busy || issues.isNotEmpty
                  ? null
                  : () => submit(checked),
              child: Text(
                checked
                    ? 'Import ${rows.length} students'
                    : 'Check for conflicts',
              ),
            ),
            for (final entry in rows.asMap().entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  "${entry.key + 2}. ${entry.value['code']} · ${entry.value['name']}",
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (entry.value['phone'] != null)
                      Text(entry.value['phone']!),
                    for (final issue in issues.where(
                      (e) => e['row'] == entry.key + 2,
                    ))
                      Text(
                        issue['message'] as String,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ],
      ),
    ),
  );
}
