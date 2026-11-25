import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../run/run_controller.dart';
import '../run/run_engine.dart';
import '../services.dart';
import '../strava/export.dart';
import '../strava/strava_client.dart';
import '../strava/upload_queue.dart';
import '../util/format.dart';
import 'step_style.dart';

/// Shown right after a run: totals, one row per step (lap) and the Strava
/// upload status. The run is handed to the upload queue right away.
class RunSummaryScreen extends StatefulWidget {
  const RunSummaryScreen({
    super.key,
    required this.result,
    this.simulated = false,
    this.savedRun,
  });
  final RunResult result;

  /// Simulated test runs are never uploaded.
  final bool simulated;

  /// The run as stored for upload (saved when the workout ended).
  final Future<PendingUpload>? savedRun;

  @override
  State<RunSummaryScreen> createState() => _RunSummaryScreenState();
}

class _RunSummaryScreenState extends State<RunSummaryScreen> {
  String? _uploadId;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    widget.savedRun?.then((u) {
      if (mounted) setState(() => _uploadId = u.id);
    }, onError: (Object e) {
      if (mounted) setState(() => _saveError = 'Could not save the run: $e');
    });
  }

  @override
  Widget build(BuildContext context) {
    final result = widget.result;
    final r = result;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Run complete'),
        automaticallyImplyLeading: false,
        actions: [
          TextButton(
            key: const Key('summary-done'),
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(r.workoutName, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 12),
          Row(children: [
            if (r.usedGps) _Total('Distance', formatDistance(r.meters)),
            _Total('Time', formatDuration(r.active.inSeconds)),
            if (r.avgPace != null)
              _Total('Avg pace', '${formatPace(r.avgPace!)} /km'),
            if (r.avgHeartRate != null) _Total('Avg ♥', '${r.avgHeartRate}'),
          ]),
          const SizedBox(height: 20),
          Text('Steps', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          for (var i = 0; i < r.laps.length; i++) _LapRow(i + 1, r.laps[i]),
          const SizedBox(height: 20),
          _UploadCard(
            uploadId: _uploadId,
            simulated: widget.simulated,
            tooShort: r.active < RunController.minUploadDuration,
            notSaved: widget.savedRun == null,
            saveError: _saveError,
          ),
        ],
      ),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.labelLarge),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value,
                maxLines: 1,
                style:
                    const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
          ),
        ]),
      );
}

class _LapRow extends StatelessWidget {
  const _LapRow(this.number, this.lap);
  final int number;
  final Lap lap;

  @override
  Widget build(BuildContext context) {
    final s = lap.step.step;
    final hit = lap.hitTarget;
    final pace = lap.avgPace;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      child: ListTile(
        dense: true,
        leading: CircleAvatar(
          radius: 14,
          backgroundColor: stepColor(s.type),
          child: Text('$number',
              style: const TextStyle(color: Colors.white, fontSize: 12)),
        ),
        title: Text([
          s.displayName,
          if (lap.step.repeatLabel.isNotEmpty) lap.step.repeatLabel,
          if (lap.skipped) 'ended early',
        ].join(' · ')),
        subtitle: Text([
          if (lap.meters > 0) formatDistance(lap.meters),
          formatDuration(lap.active.inSeconds),
          if (pace != null) '${formatPace(pace)} /km',
          if (lap.avgHeartRate != null) '♥ ${lap.avgHeartRate}',
        ].join(' · ')),
        trailing: hit == null
            ? null
            : Icon(hit ? Icons.check_circle : Icons.cancel,
                color: hit ? const Color(0xFF30D158) : const Color(0xFFFF453A)),
      ),
    );
  }
}

const _stravaOrange = Color(0xFFFC4C02);

class _UploadCard extends StatelessWidget {
  const _UploadCard({
    required this.uploadId,
    required this.simulated,
    required this.tooShort,
    required this.notSaved,
    required this.saveError,
  });
  final String? uploadId;
  final bool simulated;
  final bool tooShort;
  final bool notSaved;
  final String? saveError;

  @override
  Widget build(BuildContext context) {
    if (simulated) {
      return const _Info(
          Icons.science_outlined, 'Simulated run: not uploaded to Strava.');
    }
    if (tooShort) {
      return const _Info(Icons.timer_off_outlined,
          'Shorter than a minute: not uploaded to Strava.');
    }
    if (saveError != null) return _Info(Icons.error_outline, saveError!);
    final services = Services.maybeOf(context);
    if (services == null || notSaved) {
      return const _Info(
          Icons.cloud_off, 'Strava upload is not available here.');
    }
    final id = uploadId;
    if (id == null) {
      return const _Info(Icons.cloud_upload_outlined, 'Saving the run…');
    }
    return ListenableBuilder(
      listenable: services.uploads,
      builder: (context, _) {
        final u = services.uploads.byId(id);
        if (u == null) {
          return const _Info(Icons.delete_outline, 'Not uploaded (discarded).');
        }
        if (u.state == UploadState.exportReady) {
          return ExportCard(upload: u, uploads: services.uploads);
        }
        final (icon, text) = switch (u.state) {
          UploadState.waiting => (
              Icons.cloud_queue,
              u.message ?? 'Waiting to upload…'
            ),
          UploadState.uploading => (Icons.cloud_upload, 'Uploading to Strava…'),
          UploadState.processing => (
              Icons.hourglass_top,
              u.message ?? 'Strava is processing…'
            ),
          UploadState.done => (
              Icons.check_circle,
              u.activityId == null
                  ? 'Marked as uploaded to Strava'
                  : 'Uploaded to Strava'
            ),
          UploadState.exportReady => (Icons.upload_file, 'Ready to export'),
          UploadState.failed => (
              Icons.error_outline,
              u.message ?? 'Upload failed'
            ),
          UploadState.notConnected => (
              Icons.link_off,
              u.message ?? 'Not connected to Strava'
            ),
        };
        final scheme = Theme.of(context).colorScheme;
        return Card(
          key: const Key('upload-card'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(icon,
                    color: switch (u.state) {
                      UploadState.done => const Color(0xFF30D158),
                      UploadState.failed => scheme.error,
                      _ => _stravaOrange,
                    }),
                const SizedBox(width: 10),
                Expanded(child: Text(text, key: const Key('upload-status'))),
              ]),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                if (u.state == UploadState.done && u.activityId != null)
                  FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: _stravaOrange,
                        foregroundColor: Colors.white),
                    onPressed: () => launchUrl(
                        StravaClient.activityUrl(u.activityId!),
                        mode: LaunchMode.externalApplication),
                    child: const Text('Open in Strava'),
                  ),
                if (u.state == UploadState.failed ||
                    u.state == UploadState.waiting)
                  OutlinedButton(
                    onPressed: () => services.uploads.retry(u.id),
                    child: const Text('Retry now'),
                  ),
                if (u.uploadId == null &&
                    u.state != UploadState.done &&
                    u.state != UploadState.uploading)
                  TextButton(
                    key: const Key('upload-discard'),
                    onPressed: () =>
                        confirmDiscard(context, services.uploads, u.id),
                    child: const Text("Don't upload"),
                  ),
              ]),
            ]),
          ),
        );
      },
    );
  }
}

class _Info extends StatelessWidget {
  const _Info(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, size: 20),
        const SizedBox(width: 8),
        Expanded(
            child: Text(text,
                key: const Key('upload-status'),
                style: Theme.of(context).textTheme.bodyMedium)),
      ]);
}

/// Asks before deleting a run that is not on Strava yet (there is no other
/// copy of it: no in-app history).
Future<void> confirmDiscard(
    BuildContext context, UploadQueue uploads, String id) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Delete this run?'),
      content: const Text('It is not on Strava yet and will be gone for good.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep')),
        FilledButton(
            key: const Key('confirm-discard'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete')),
      ],
    ),
  );
  if (ok == true) await uploads.discard(id);
}

/// Export mode (free): the steps to get the run onto Strava by hand.
class ExportCard extends StatelessWidget {
  const ExportCard({super.key, required this.upload, required this.uploads});
  final PendingUpload upload;
  final UploadQueue uploads;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget step(String n, String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
                width: 22,
                child: Text('$n.', style: theme.textTheme.bodyMedium)),
            Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
          ]),
        );
    return Card(
      key: const Key('export-card'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.upload_file, color: _stravaOrange),
            const SizedBox(width: 10),
            Expanded(
                child: Text('Put this run on Strava',
                    key: const Key('upload-status'),
                    style: theme.textTheme.titleMedium)),
          ]),
          const SizedBox(height: 8),
          step(
              '1',
              'Export the file and choose "Save to Files" '
                  '(or AirDrop it to your computer).'),
          step(
              '2',
              'Open strava.com/upload and select the file. In Safari: '
                  'tap "aA" → "Request Desktop Website" first.'),
          step('3', 'Paste the description (copied when you export).'),
          step('4', 'Tap "Uploaded" here once it is on Strava.'),
          const SizedBox(height: 10),
          Builder(
            builder: (buttonContext) => FilledButton.icon(
              key: const Key('export-file'),
              style: FilledButton.styleFrom(
                  backgroundColor: _stravaOrange,
                  foregroundColor: Colors.white),
              icon: const Icon(Icons.ios_share),
              label: const Text('Export file'),
              onPressed: () => RunExport.export(buttonContext, uploads, upload),
            ),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            key: const Key('open-strava-upload'),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open strava.com/upload'),
            onPressed: RunExport.openUploadPage,
          ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: FilledButton.tonalIcon(
                key: const Key('mark-uploaded'),
                icon: const Icon(Icons.check),
                label: const Text('Uploaded'),
                onPressed: () =>
                    RunExport.confirmUploaded(context, uploads, upload.id),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              key: const Key('upload-discard'),
              onPressed: () => confirmDiscard(context, uploads, upload.id),
              child: const Text("Don't upload"),
            ),
          ]),
          const SizedBox(height: 4),
          Text('The run stays on this phone until you tap "Uploaded".',
              style: theme.textTheme.bodySmall),
        ]),
      ),
    );
  }
}
