import '../app/design.dart' show PageBody;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'workspace.dart';

class CheckinCode extends ConsumerStatefulWidget {
  const CheckinCode(this.branch, this.student, {super.key});
  final String branch, student;
  @override
  ConsumerState<CheckinCode> createState() => _CodeState();
}

class _CodeState extends ConsumerState<CheckinCode> {
  String? code, error;
  Timer? timer;
  bool loading = false;
  @override
  void initState() {
    super.initState();
    issue();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> issue() async {
    timer?.cancel();
    final started = Stopwatch()..start();
    setState(() {
      code = null;
      error = null;
      loading = true;
    });
    try {
      final value = await ref
          .read(apiProvider)
          .checkinCode(widget.branch, widget.student);
      if (!mounted) return;
      code = value;
      timer = Timer(const Duration(seconds: 60) - started.elapsed, () {
        if (mounted) {
          setState(() {
            code = null;
            error = 'Code expired. Request a new one.';
          });
        }
      });
    } on DioException catch (e) {
      error = e.response?.statusCode == 409
          ? 'A current booking and no open visit are required.'
          : 'Could not get a code. Check your connection or ask staff to check you in.';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Check-in QR'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (loading)
          const LinearProgressIndicator(semanticsLabel: 'Creating code'),
        if (error != null) Semantics(liveRegion: true, child: Text(error!)),
        if (code != null) ...[
          SizedBox.square(
            dimension: 220,
            child: QrImageView(
              data: 'lefyi:checkin:$code',
              backgroundColor: Colors.white,
              semanticsLabel: 'Single-use check-in QR for reception',
            ),
          ),
          const Text(
            'Show reception within 60 seconds. Generating a new code replaces this one.',
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      TextButton(
        onPressed: loading ? null : issue,
        child: const Text('New code'),
      ),
    ],
  );
}

class ScanCode extends StatefulWidget {
  const ScanCode({super.key});
  @override
  State<ScanCode> createState() => _ScanState();
}

class _ScanState extends State<ScanCode> {
  bool done = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan check-in QR')),
    body: PageBody(
      child: Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Scan the code shown on this student’s phone. Go back for manual entry.',
            ),
          ),
          Expanded(
            child: MobileScanner(
              errorBuilder: (context, error) => const Center(
                child: Text('Camera unavailable. Go back for manual check-in.'),
              ),
              onDetect: (capture) {
                if (!mounted ||
                    done ||
                    ModalRoute.of(context)?.isCurrent != true) {
                  return;
                }
                for (final item in capture.barcodes) {
                  final match = RegExp(r'^lefyi:checkin:([A-Za-z0-9_-]{43})$')
                      .firstMatch(item.rawValue ?? '');
                  if (match != null) {
                    done = true;
                    Navigator.pop(context, match.group(1));
                    return;
                  }
                }
              },
            ),
          ),
        ],
      ),
    ),
  );
}
