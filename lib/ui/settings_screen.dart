import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../calendar/training_plan.dart';
import '../data/settings.dart';
import '../strava/strava_client.dart';
import '../strava/upload_queue.dart';

const _stravaOrange = Color(0xFFFC4C02);

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.strava,
    required this.uploads,
    required this.settings,
    this.plan,
  });
  final StravaClient strava;
  final UploadQueue uploads;
  final AppSettings settings;
  final TrainingPlan? plan;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late bool _auto = widget.settings.stravaAutoUpload;

  Future<void> _setAuto(bool v) async {
    setState(() => _auto = v);
    widget.settings.stravaAutoUpload = v;
    await widget.uploads.modeChanged();
  }

  @override
  Widget build(BuildContext context) {
    final strava = widget.strava;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: strava,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.plan != null) ...[
              _CalendarSection(plan: widget.plan!),
              const Divider(height: 32),
            ],
            Text('Strava', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              key: const Key('strava-mode'),
              segments: const [
                ButtonSegment(
                    value: false,
                    icon: Icon(Icons.ios_share),
                    label: Text('Export (free)')),
                ButtonSegment(
                    value: true,
                    icon: Icon(Icons.sync),
                    label: Text('Automatic')),
              ],
              selected: {_auto},
              onSelectionChanged: (v) => _setAuto(v.first),
            ),
            const SizedBox(height: 12),
            if (!_auto)
              const Text(
                'After each run you export the file and upload it on '
                'strava.com/upload. Free, and every step becomes its own lap.\n\n'
                'Automatic upload needs your own Strava API app, which Strava '
                'only allows with a paid Strava subscription (since June 2026).',
              )
            else ...[
              Text(
                'Needs a Strava subscription: Strava only allows API apps for '
                'subscribers (since June 2026).',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              if (strava.isConnected)
                _Connected(strava: strava)
              else
                _Setup(strava: strava),
            ],
          ],
        ),
      ),
    );
  }
}

class _Connected extends StatelessWidget {
  const _Connected({required this.strava});
  final StravaClient strava;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        child: ListTile(
          leading: const Icon(Icons.check_circle, color: Color(0xFF30D158)),
          title: Text(
              'Connected${strava.athleteName?.isNotEmpty == true ? ' as ${strava.athleteName}' : ''}'),
          subtitle: const Text('Every finished run is uploaded automatically, '
              'with one lap per step.'),
        ),
      ),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const Key('strava-disconnect'),
        onPressed: () async {
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Disconnect Strava?'),
              content: const Text(
                  'Runs will no longer be uploaded until you connect again.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Disconnect')),
              ],
            ),
          );
          if (ok == true) await strava.disconnect();
        },
        child: const Text('Disconnect'),
      ),
    ]);
  }
}

class _Setup extends StatefulWidget {
  const _Setup({required this.strava});
  final StravaClient strava;

  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  late final _id =
      TextEditingController(text: widget.strava.credentials?.clientId ?? '');
  late final _secret = TextEditingController(
      text: widget.strava.credentials?.clientSecret ?? '');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _id.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.strava.setApp(_id.text, _secret.text);
      if (kIsWeb) {
        throw const StravaException(
            'Saved. Connecting works in the iPhone app, not in the browser.');
      }
      await widget.strava.connect();
    } on StravaException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = 'Something went wrong: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text(
          'To upload runs, the app needs your own (free) Strava API app. '
          'You set this up once:'),
      const SizedBox(height: 12),
      _stepText(context, '1', 'Open the Strava API settings and log in.'),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          icon: const Icon(Icons.open_in_new),
          label: const Text('strava.com/settings/api'),
          onPressed: () => launchUrl(
              Uri.parse('https://www.strava.com/settings/api'),
              mode: LaunchMode.externalApplication),
        ),
      ),
      _stepText(
          context,
          '2',
          'Create an app: any name (e.g. "Interval Runner"), category '
              '"Training", website e.g. "https://github.com", and as '
              'Authorization Callback Domain enter exactly:'),
      const Padding(
        padding: EdgeInsets.only(left: 32, top: 4, bottom: 8),
        child: SelectableText('localhost',
            style: TextStyle(
                fontFamily: 'monospace', fontWeight: FontWeight.bold)),
      ),
      _stepText(context, '3',
          'Copy the Client ID and the Client Secret into these fields:'),
      const SizedBox(height: 8),
      TextField(
        key: const Key('strava-client-id'),
        controller: _id,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
            labelText: 'Client ID', border: OutlineInputBorder()),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('strava-client-secret'),
        controller: _secret,
        obscureText: true,
        autocorrect: false,
        decoration: const InputDecoration(
            labelText: 'Client Secret', border: OutlineInputBorder()),
      ),
      const SizedBox(height: 4),
      Text('Stored only on this iPhone (keychain).',
          style: theme.textTheme.bodySmall),
      const SizedBox(height: 12),
      _stepText(
          context, '4', 'Connect and tap "Authorize" on the Strava page.'),
      const SizedBox(height: 8),
      FilledButton(
        key: const Key('strava-connect'),
        style: FilledButton.styleFrom(
            backgroundColor: _stravaOrange,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(52)),
        onPressed: _busy ? null : _connect,
        child: _busy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    strokeWidth: 2.5, color: Colors.white))
            : const Text('Connect with Strava'),
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        Text(_error!,
            key: const Key('strava-error'),
            style: TextStyle(color: theme.colorScheme.error)),
      ],
      const SizedBox(height: 24),
      Text(
        'Friends: a new Strava API app allows only very few connected '
        'athletes (often just you). Each friend can create their own API app '
        'the same way, or you can ask Strava for a higher limit.',
        style: theme.textTheme.bodySmall,
      ),
    ]);
  }

  Widget _stepText(BuildContext context, String n, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(
              radius: 11, child: Text(n, style: const TextStyle(fontSize: 12))),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ]),
      );
}

/// Which iPhone calendar holds the training plan.
class _CalendarSection extends StatelessWidget {
  const _CalendarSection({required this.plan});
  final TrainingPlan plan;

  Future<void> _choose(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final all = await plan.availableCalendars();
    if (!context.mounted) return;
    if (all == null) {
      messenger.showSnackBar(const SnackBar(
          content: Text('No calendar access. Allow it in the iPhone '
              'Settings → Apps → Interval Runner → Calendars.')));
      return;
    }
    final suggested = suggestTrainingCalendar(all);
    final ordered = [
      if (suggested != null) suggested,
      ...all.where((c) => c != suggested),
    ];
    final chosen = await showDialog<CalendarInfo>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Training calendar'),
        children: [
          if (ordered.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No calendars found on this iPhone.'),
            ),
          for (final c in ordered)
            SimpleDialogOption(
              key: Key('calendar-${c.id}'),
              onPressed: () => Navigator.pop(ctx, c),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(c == suggested
                    ? Icons.star
                    : Icons.calendar_today_outlined),
                title: Text(c.name),
                subtitle: c.account == null ? null : Text(c.account!),
              ),
            ),
        ],
      ),
    );
    if (chosen != null) await plan.choose(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: plan,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Training calendar', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          if (plan.calendarName != null) ...[
            Card(
              child: ListTile(
                leading: const Icon(Icons.event_available),
                title: Text('Reading from "${plan.calendarName}"'),
                subtitle: Text(plan.state == PlanState.calendarMissing
                    ? 'Not found on this iPhone any more. Choose it again.'
                    : 'Runs (🏃 / 🏁) appear on the home screen on their day.'),
              ),
            ),
            Row(children: [
              TextButton(
                  key: const Key('calendar-change'),
                  onPressed: () => _choose(context),
                  child: const Text('Change')),
              TextButton(onPressed: plan.forget, child: const Text('Remove')),
            ]),
          ] else ...[
            const Text('Shows the run planned for today from one of your '
                'iPhone calendars (e.g. your Google "Training" calendar). '
                'The app only reads it, never changes it.'),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                key: const Key('calendar-choose'),
                onPressed: () => _choose(context),
                child: const Text('Choose calendar'),
              ),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            'Calendar missing? Add your Google account on the iPhone: '
            'Settings → Apps → Calendar → Calendar Accounts.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
