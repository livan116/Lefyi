import '../app/design.dart' show PageBody;

import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'workspace.dart';

class SeatLayoutPage extends ConsumerStatefulWidget {
  const SeatLayoutPage(this.branch, this.span, {super.key});
  final Branch branch;
  final Map<String, String> span;
  @override
  ConsumerState<SeatLayoutPage> createState() => _LayoutState();
}

class _LayoutState extends ConsumerState<SeatLayoutPage> {
  List<Seat> seats = [];
  bool busy = true;
  bool get owner => widget.branch.role == 'owner';
  String? error;
  String selected = '';
  String get branch => widget.branch.id;
  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  Future<void> load({String? message}) async {
    if (!mounted) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final all = <Seat>[];
    try {
      while (mounted) {
        final page = await ref.read(apiProvider).seats(branch, {
          ...widget.span,
          if (all.isNotEmpty) 'after': all.last.label,
        });
        all.addAll(page);
        if (page.length < 100) {
          break;
        }
      }
      if (!mounted) {
        return;
      }
      setState(() {
        seats = all;
        if (!all.any((s) => s.room.toLowerCase() == selected)) {
          selected =
              all
                  .where((s) => s.layout != null)
                  .firstOrNull
                  ?.room
                  .toLowerCase() ??
              'ground / main';
        }
        error = message;
        busy = false;
      });
    } on DioException {
      if (mounted) {
        setState(() {
          seats = [];
          error = 'Could not load the full map. Refresh to try again.';
          busy = false;
        });
      }
    }
  }

  Future<void> edit(Seat seat, {int? row, int? column}) async {
    if (!owner || busy) {
      return;
    }
    final current = seat.layout;
    final room =
        (seats
                    .where((s) => s.room.toLowerCase() == selected)
                    .firstOrNull
                    ?.room ??
                'Ground / Main')
            .split(' / ');
    final names = <String, String>{
      'Floor': row != null || current == null
          ? room.first
          : current['floor'] as String,
      'Room': row != null || current == null
          ? room.last
          : current['room'] as String,
      'Row': (row ?? current?['row'] ?? 1).toString(),
      'Column': (column ?? current?['column'] ?? 1).toString(),
    };
    final tags = (current?['attributes'] as List? ?? []).cast<String>().toSet();
    final form = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text('Position ${seat.label}'),
          scrollable: true,
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Moving a map marker keeps all bookings on the same seat.',
                ),
                for (final field in names.keys)
                  TextFormField(
                    initialValue: names[field],
                    keyboardType: ['Row', 'Column'].contains(field)
                        ? TextInputType.number
                        : TextInputType.text,
                    decoration: InputDecoration(labelText: field),
                    onChanged: (v) => names[field] = v.trim(),
                    validator: (v) {
                      final value = v?.trim() ?? '';
                      if (field == 'Row' || field == 'Column') {
                        final n = int.tryParse(value) ?? 0;
                        return n >= 1 && n <= 30 ? null : 'Enter 1 to 30';
                      }
                      return RegExp(
                                r'^[\p{L}\p{N}][\p{L}\p{N}\p{M} ._-]{0,31}$',
                                unicode: true,
                              ).hasMatch(value) &&
                              !value.contains('  ')
                          ? null
                          : 'Use a short name starting with a letter or number';
                    },
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final tag in [
                      'AC',
                      'Window',
                      'Socket',
                      'Private cabin',
                    ])
                      FilterChip(
                        label: Text(tag),
                        selected: tags.contains(tag),
                        onSelected: (on) => update(() {
                          if (on) {
                            tags.add(tag);
                          } else {
                            tags.remove(tag);
                          }
                        }),
                      ),
                  ],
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
              child: const Text('Save position'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || confirmed != true) {
      return;
    }
    final body = <String, Object>{
      'version': current?['version'] as int? ?? 0,
      'floor': names['Floor']!,
      'room': names['Room']!,
      'row': int.parse(names['Row']!),
      'column': int.parse(names['Column']!),
      'attributes': tags.toList(),
    };
    setState(() => busy = true);
    try {
      await ref
          .read(apiProvider)
          .placeSeat(branch, seat.id, const Uuid().v4(), body);
      if (!mounted) {
        return;
      }
      selected = "${names['Floor']} / ${names['Room']}".toLowerCase();
      await load();
    } on DioException catch (e) {
      await load(
        message: switch (e.response?.statusCode) {
          409 =>
            'That cell is taken or the seat changed. Review the latest map.',
          400 => 'Check the floor, room and coordinates.',
          _ => 'Save unconfirmed. Check the refreshed seat position.',
        },
      );
    }
  }

  String status(Seat s) => s.available
      ? 'Available'
      : switch (s.state) {
          'reserved' => 'Reserved',
          'hold' => 'On hold',
          'blocked' => 'Blocked',
          _ => 'Unavailable',
        };
  Widget draggable(Seat seat, Widget child) => owner
      ? LongPressDraggable<Seat>(
          data: seat,
          feedback: Material(child: Chip(label: Text(seat.label))),
          child: child,
        )
      : child;

  Widget grid(List<Seat> placed) {
    final positions = <(int, int), Seat>{};
    int height = 3, width = 3;
    for (final seat in placed) {
      final row = seat.layout!['row'] as int,
          col = seat.layout!['column'] as int;
      positions[(row, col)] = seat;
      height = math.max(height, math.min(row + 1, 30));
      width = math.max(width, math.min(col + 1, 30));
    }
    final colors = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: width * 100.0,
        child: Column(
          children: [
            for (int y = 1; y <= height; y++)
              Row(
                children: [
                  for (int x = 1; x <= width; x++)
                    SizedBox(
                      width: 100,
                      height: 80,
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Builder(
                          builder: (_) {
                            final s = positions[(y, x)];
                            if (s == null) {
                              return DragTarget<Seat>(
                                onWillAcceptWithDetails: (_) => owner && !busy,
                                onAcceptWithDetails: (details) =>
                                    edit(details.data, row: y, column: x),
                                builder: (_, candidates, _) => ExcludeSemantics(
                                  child: AnimatedContainer(
                                    duration: Duration(
                                      milliseconds:
                                          MediaQuery.disableAnimationsOf(
                                            context,
                                          )
                                          ? 0
                                          : 160,
                                    ),
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: candidates.isEmpty
                                            ? colors.outlineVariant
                                            : colors.primary,
                                      ),
                                      color: candidates.isEmpty
                                          ? colors.surfaceContainerLow
                                          : colors.primaryContainer,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Center(child: Text('$y, $x')),
                                  ),
                                ),
                              );
                            }
                            return draggable(
                              s,
                              Material(
                                color: s.available
                                    ? colors.primaryContainer
                                    : colors.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(12),
                                child: InkWell(
                                  onTap: owner
                                      ? () => edit(s)
                                      : () => showDetails(s),
                                  child: Semantics(
                                    label: s.details,
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          s.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall,
                                        ),
                                        FittedBox(child: Text(status(s))),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  void showDetails(Seat seat) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(seat.label),
        content: Text('${seat.details}\n${status(seat)}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rooms = {
      for (final s in seats)
        if (s.layout != null) s.room.toLowerCase(): s.room,
    };
    final placed = seats
        .where((s) => s.layout != null && s.room.toLowerCase() == selected)
        .toList();
    final unplaced = seats.where((s) => s.layout == null).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Seat map'),
        actions: [
          IconButton(
            onPressed: busy ? null : () => load(),
            tooltip: 'Refresh map',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: PageBody(
        width: 1120,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              "${widget.span['start']} – ${widget.span['end']} IST"
                  .replaceAllMapped(RegExp('T(?=[0-9])'), (_) => ' '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (!busy && seats.isEmpty && error == null)
              const Text('Add a seat in the seat list first.'),
            if (!busy && seats.isNotEmpty) ...[
              Text(
                '${seats.where((s) => s.available).length} available of ${seats.length} in this branch',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (owner)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    'Tap a seat to edit it or hold and drag it to an empty cell.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              if (rooms.isNotEmpty)
                DropdownButtonFormField<String>(
                  key: ValueKey(selected),
                  initialValue: selected,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Floor / room'),
                  items: [
                    for (final entry in rooms.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(
                          entry.value,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => selected = v!),
                ),
              const SizedBox(height: 12),
              if (rooms.isEmpty) const Text('Ground / Main'),
              Text(
                '${placed.where((s) => s.available).length} available of ${placed.length} placed in this room',
              ),
              const SizedBox(height: 10),
              AnimatedSwitcher(
                duration: Duration(
                  milliseconds: MediaQuery.disableAnimationsOf(context)
                      ? 0
                      : 200,
                ),
                child: Align(
                  key: ValueKey(selected),
                  alignment: Alignment.centerLeft,
                  child: grid(placed),
                ),
              ),
              if (unplaced.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Unplaced · ${unplaced.length}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final s in unplaced)
                      draggable(
                        s,
                        ActionChip(
                          label: Text('${s.label} · ${status(s)}'),
                          onPressed: owner
                              ? () => edit(s)
                              : () => showDetails(s),
                        ),
                      ),
                  ],
                ),
              ],
              if (placed.isNotEmpty)
                ExpansionTile(
                  title: const Text('Room list'),
                  children: [
                    for (final s in placed)
                      ListTile(
                        title: Text('${s.label} · ${status(s)}'),
                        subtitle: Text(s.details),
                        onTap: () => owner ? edit(s) : showDetails(s),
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
