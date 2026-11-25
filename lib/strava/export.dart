import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'upload_queue.dart';

/// Shares a file via the iPhone share menu ("Save to Files", AirDrop, …).
/// Replaceable in tests.
typedef FileSharer = Future<void> Function(
    {required List<int> bytes,
    required String fileName,
    required String title,
    Rect? origin});

Future<void> _shareWithPlugin(
    {required List<int> bytes,
    required String fileName,
    required String title,
    Rect? origin}) async {
  await SharePlus.instance.share(ShareParams(
    files: [
      XFile.fromData(Uint8List.fromList(bytes),
          name: fileName, mimeType: 'application/vnd.garmin.tcx+xml'),
    ],
    fileNameOverrides: [fileName],
    title: title,
    sharePositionOrigin: origin,
  ));
}

/// Free way to Strava (no API subscription): export the run file and upload
/// it by hand on strava.com, which keeps one lap per step.
class RunExport {
  RunExport._();

  static FileSharer share = _shareWithPlugin;

  /// Strava's file upload page.
  static final uploadPage = Uri.parse('https://www.strava.com/upload/select');

  /// "2026-12-01 18.05 6 × 400 m.tcx"
  static String fileNameFor(PendingUpload u) {
    final t = u.createdAt;
    String two(int n) => n.toString().padLeft(2, '0');
    final safe = u.name
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '-')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}.${two(t.minute)} ${safe.isEmpty ? 'Run' : safe}.tcx';
  }

  /// Opens the share menu with the run file and copies the description.
  static Future<void> export(
      BuildContext context, UploadQueue uploads, PendingUpload u) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final box = context.findRenderObject() as RenderBox?;
    final origin =
        box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    // Copying the description is a bonus; it must never block the export.
    var copied = false;
    try {
      await Clipboard.setData(ClipboardData(text: u.description));
      copied = true;
    } catch (e) {
      debugPrint('Could not copy the description: $e');
    }
    try {
      final tcx = await uploads.tcxOf(u.id);
      await share(
        bytes: utf8.encode(tcx),
        fileName: fileNameFor(u),
        title: u.name,
        origin: origin,
      );
      if (copied) {
        messenger?.showSnackBar(const SnackBar(
            content: Text('Description copied: paste it on Strava.')));
      }
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
  }

  static Future<void> openUploadPage() =>
      launchUrl(uploadPage, mode: LaunchMode.externalApplication);

  /// Asks, then removes the run from the phone.
  static Future<void> confirmUploaded(
      BuildContext context, UploadQueue uploads, String id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Uploaded to Strava?'),
        content: const Text(
            'Only confirm once you see the run on Strava. It is then removed '
            'from this phone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Not yet')),
          FilledButton(
              key: const Key('confirm-uploaded'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Yes, it is on Strava')),
        ],
      ),
    );
    if (ok == true) await uploads.markUploaded(id);
  }
}
