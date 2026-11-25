import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/models/templates.dart';
import 'package:interval_runner/models/workout.dart';
import 'package:interval_runner/run/run_engine.dart';
import 'package:interval_runner/run/sources.dart';
import 'package:interval_runner/strava/export.dart';
import 'package:interval_runner/strava/strava_client.dart';
import 'package:interval_runner/strava/tcx.dart';
import 'package:interval_runner/strava/upload_queue.dart';
import 'package:xml/xml.dart';

import 'fake_strava.dart';

const secret = 'secret-secret-secret-secret';
final t0 = DateTime.utc(2026, 12, 1, 17);

/// Runs [w] with a virtual runner at target paces and returns the result.
RunResult simulate(Workout w, {bool gps = true}) {
  final e = RunEngine(workout: w, useGps: gps);
  final runner = SimulatedRunner(
    speedFor: () {
      final s = e.current.step;
      if (s.type == StepType.rest) return 1.2;
      return 1000 / (s.pace?.middle ?? defaultPaceFor[s.type]!.toDouble());
    },
    wobble: 0,
  );
  e.start(t0);
  e.onLocation(runner.next(t0));
  for (var sec = 1; sec < 20000 && e.state != RunState.finished; sec++) {
    final now = t0.add(Duration(seconds: sec));
    e.onLocation(runner.next(now));
    e.tick(now);
    if (e.state == RunState.running &&
        e.current.step.endKind == EndKind.manual &&
        now.difference(e.stepStart!).inSeconds >= 20) {
      e.skip(now);
    }
    if (!gps &&
        e.current.step.endKind == EndKind.distance &&
        now.difference(e.stepStart!).inSeconds >= 90) {
      e.skip(now);
    }
  }
  return e.result;
}

Workout template(String title) =>
    builtInTemplates.firstWhere((t) => t.title == title).build();

StravaClient connectedClient(FakeStrava fake) => StravaClient(
      store: MemoryCredentialStore(StravaCredentials(
        clientId: '12345',
        clientSecret: secret,
        accessToken: fake.accessToken,
        refreshToken: fake.refreshToken,
        expiresAt: fake.now + 3600,
        athleteName: 'Lukas Runner',
      )),
      httpClient: fake.client,
      now: () => DateTime.fromMillisecondsSinceEpoch(fake.now * 1000),
      compress: false, // readable bodies in tests; gzip has its own test
    );

void main() {
  group('TCX', () {
    test('one lap per step, valid XML, distances add up', () {
      final r = simulate(template('6 × 400 m'));
      final doc = XmlDocument.parse(buildTcx(r));
      final laps = doc.findAllElements('Lap').toList();
      expect(laps.length, 14);
      final lapMeters = laps
          .map((l) => double.parse(l.getElement('DistanceMeters')!.innerText))
          .toList();
      expect(lapMeters[1], closeTo(400, 0.1));
      expect(lapMeters[2], closeTo(200, 0.1));
      expect(lapMeters.reduce((a, b) => a + b), closeTo(r.meters, 1));
      expect(laps[1].getElement('Notes')!.innerText, 'Fast · Rep 1/6');
      expect(laps[1].getElement('Intensity')!.innerText, 'Active');
      expect(laps[2].getElement('Intensity')!.innerText, 'Resting');

      // Track points: GPS positions, time and distance never go backwards.
      final pts = doc.findAllElements('Trackpoint').toList();
      expect(pts.length, greaterThan(1000));
      DateTime? lastT;
      var lastD = -1.0;
      for (final p in pts) {
        final t = DateTime.parse(p.getElement('Time')!.innerText);
        final d = double.parse(p.getElement('DistanceMeters')!.innerText);
        expect(p.getElement('Position'), isNotNull);
        if (lastT != null) expect(t.isBefore(lastT), isFalse);
        expect(d, greaterThanOrEqualTo(lastD));
        lastT = t;
        lastD = d;
      }
      expect(lastD, closeTo(r.meters, 1));
    });

    test('treadmill run has time-only points and still one lap per step', () {
      final r = simulate(
          Workout(name: 'Treadmill 4×4', items: [
            RepeatBlock(count: 4, items: [
              WorkoutStep.time(StepType.fast, 240),
              WorkoutStep.time(StepType.jog, 120),
            ]),
          ]),
          gps: false);
      final doc = XmlDocument.parse(buildTcx(r));
      expect(doc.findAllElements('Lap').length, 8);
      expect(doc.findAllElements('Position'), isEmpty);
      final firstLap = doc.findAllElements('Lap').first;
      expect(firstLap.getElement('TotalTimeSeconds')!.innerText, '240.0');
      expect(firstLap.findAllElements('Trackpoint').length, 25); // every 10 s
    });

    test('special characters in names are escaped', () {
      final w = Workout(name: 'Hills & <fun>', items: [
        WorkoutStep.time(StepType.fast, 90, name: 'Up "steep" & fast'),
      ]);
      final xml = buildTcx(simulate(w));
      final doc = XmlDocument.parse(xml); // throws if not valid
      expect(
          doc.findAllElements('Notes').single.innerText, 'Up "steep" & fast');
    });

    test('description lists the fast reps with pace and target check', () {
      final d = buildDescription(simulate(template('4 × 1 km')));
      final lines = d.split('\n');
      expect(lines.first, startsWith('Rep 1/4: 1 km in 5:20 (5:20 /km) ✓'));
      expect(lines.where((l) => l.startsWith('Rep ')).length, 4);
      expect(lines.last, 'Recorded with Interval Runner');
    });
  });

  group('Strava login', () {
    test('connect stores tokens and athlete name', () async {
      final fake = FakeStrava();
      final store = MemoryCredentialStore();
      String? openedUrl;
      final client = StravaClient(
        store: store,
        httpClient: fake.client,
        authenticate: (url) async {
          openedUrl = url;
          return 'intervalrunner://localhost?state=&code=abc&scope=read,activity:write';
        },
      );
      await client.setApp(' 12345 ', secret);
      await client.connect();

      final u = Uri.parse(openedUrl!);
      expect(u.host, 'www.strava.com');
      expect(u.queryParameters['client_id'], '12345');
      expect(u.queryParameters['redirect_uri'], 'intervalrunner://localhost');
      expect(u.queryParameters['scope'], contains('activity:write'));
      expect(client.isConnected, isTrue);
      expect(client.athleteName, 'Lukas Runner');
      expect((await store.load())!.refreshToken, 'refresh-1');
    });

    test('denied access, missing upload permission, wrong secret', () async {
      final fake = FakeStrava();
      Future<String> Function() answer =
          () async => 'intervalrunner://localhost?error=access_denied';
      final client = StravaClient(
          store: MemoryCredentialStore(),
          httpClient: fake.client,
          authenticate: (_) => answer());
      await client.setApp('12345', secret);

      await expectLater(
          client.connect(),
          throwsA(isA<StravaException>()
              .having((e) => e.message, 'message', contains('did not allow'))));

      answer = () async => 'intervalrunner://localhost?code=abc&scope=read';
      await expectLater(
          client.connect(),
          throwsA(isA<StravaException>().having((e) => e.message, 'message',
              contains('Upload your activities'))));

      await client.setApp('12345', 'wrong-secret-wrong-secret');
      answer = () async =>
          'intervalrunner://localhost?code=abc&scope=read,activity:write';
      await expectLater(
          client.connect(),
          throwsA(isA<StravaException>().having((e) => e.message, 'message',
              contains('Check the Client ID and Secret'))));
      expect(client.isConnected, isFalse);
    });

    test('invalid client id / secret are caught before going online', () async {
      final client = StravaClient(store: MemoryCredentialStore());
      expect(
          () => client.setApp('abc', secret), throwsA(isA<StravaException>()));
      expect(
          () => client.setApp('123', 'short'), throwsA(isA<StravaException>()));
    });
  });

  group('Strava upload', () {
    test('expired token is refreshed before uploading', () async {
      final fake = FakeStrava();
      final client = connectedClient(fake);
      await client.load();
      fake.now += 2 * 3600; // token expired meanwhile
      final status = await client.upload(
          tcx: '<x/>',
          name: 'Run',
          description: 'd',
          externalId: 'run-1',
          trainer: false);
      expect(fake.refreshCount, 1);
      expect(status.id, 100);
      expect(fake.uploadBodies.single, contains('name="data_type"'));
      expect(fake.uploadBodies.single, contains('tcx'));
    });

    test('a 401 triggers one refresh and a retry', () async {
      final fake = FakeStrava();
      final client = connectedClient(fake);
      await client.load();
      fake.accessToken = 'revoked-on-server'; // our token is no longer valid
      final status = await client.upload(
          tcx: '<x/>',
          name: 'Run',
          description: 'd',
          externalId: 'run-1',
          trainer: false);
      expect(fake.refreshCount, 1);
      expect(status.id, 100);
    });

    test('offline is a retryable error', () async {
      final fake = FakeStrava()..online = false;
      final client = connectedClient(fake);
      await client.load();
      await expectLater(
          client.upload(
              tcx: '<x/>',
              name: 'Run',
              description: 'd',
              externalId: 'run-1',
              trainer: false),
          throwsA(isA<StravaException>()
              .having((e) => e.retryable, 'retryable', isTrue)));
    });

    test('duplicate error points to the existing activity', () {
      const s = UploadStatus(
          id: 1,
          error: "run-1.tcx duplicate of <a href='/activities/4242' "
              "target='_blank'>Run</a>");
      expect(s.duplicateOf, 4242);
      expect(
          const UploadStatus(id: 2, error: 'Invalid file').duplicateOf, isNull);
    });
  });

  group('Upload queue', () {
    Future<UploadQueue> queue(FakeStrava fake, StravaClient client,
        {PendingStore? store}) async {
      await client.load();
      final q = UploadQueue(
        store: store ?? MemoryPendingStore(),
        strava: client,
        pollEvery: Duration.zero,
        retryEvery: const Duration(hours: 1),
      );
      await q.init();
      return q;
    }

    test('finished run is uploaded and removed from the phone', () async {
      final fake = FakeStrava()..processingPolls = 2;
      final store = MemoryPendingStore();
      final q = await queue(fake, connectedClient(fake), store: store);
      final u = await q.add(simulate(template('6 × 400 m')));
      await q.processAll();

      expect(u.state, UploadState.done);
      expect(u.activityId, 9100);
      expect(await store.list(), isEmpty);
      expect(q.open, isEmpty);
      final body = fake.uploadBodies.single;
      expect(body, contains('6 × 400 m'));
      expect(body, contains('Rep 1/6: 400 m'));
      expect(body, contains('<Lap StartTime='));
      q.dispose();
    });

    test('offline: kept and uploaded later', () async {
      final fake = FakeStrava()..online = false;
      final q = await queue(fake, connectedClient(fake));
      final u = await q.add(simulate(template('Easy run')));
      await q.processAll();
      expect(u.state, UploadState.waiting);
      expect(u.message, contains('Will retry'));
      expect(q.open.length, 1);

      fake.online = true;
      await q.processAll();
      expect(u.state, UploadState.done);
      q.dispose();
    });

    test('not connected: waits, then uploads right after connecting', () async {
      final fake = FakeStrava();
      final client = StravaClient(
        store: MemoryCredentialStore(),
        httpClient: fake.client,
        authenticate: (_) async =>
            'intervalrunner://localhost?code=abc&scope=read,activity:write',
      );
      final q = await queue(fake, client);
      final u = await q.add(simulate(template('Easy run')));
      await q.processAll();
      expect(u.state, UploadState.notConnected);

      await client.setApp('12345', secret);
      await client.connect();
      // Connecting starts the upload by itself.
      for (var i = 0; i < 20 && u.state != UploadState.done; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      await q.processAll();
      expect(u.state, UploadState.done);
      q.dispose();
    });

    test('same run uploaded twice counts as done (duplicate)', () async {
      final fake = FakeStrava();
      final run = simulate(template('Easy run'));
      final q1 = await queue(fake, connectedClient(fake));
      final first = await q1.add(run);
      await q1.processAll();
      final q2 = await queue(fake, connectedClient(fake));
      final second = await q2.add(run);
      await q2.processAll();
      expect(second.state, UploadState.done);
      expect(second.activityId, first.activityId);
      q1.dispose();
      q2.dispose();
    });

    test('rejected file fails and can be discarded', () async {
      final fake = FakeStrava()
        ..nextUploadError = 'Invalid file: unexpected end';
      final q = await queue(fake, connectedClient(fake));
      final u = await q.add(simulate(template('Easy run')));
      await q.processAll();
      expect(u.state, UploadState.failed);
      expect(u.message, contains('Invalid file'));
      await q.discard(u.id);
      expect(q.items, isEmpty);
      q.dispose();
    });

    test('pending runs survive an app restart (files)', () async {
      final dir = await Directory.systemTemp.createTemp('pending');
      addTearDown(() => dir.delete(recursive: true));
      final fake = FakeStrava()..online = false;

      final q1 = await queue(fake, connectedClient(fake),
          store: FilePendingStore(dir));
      await q1.add(simulate(template('Easy run')));
      await q1.processAll();
      q1.dispose();

      // "Restart": a new queue reads the files.
      fake.online = true;
      final q2 = await queue(fake, connectedClient(fake),
          store: FilePendingStore(dir));
      await q2.processAll();
      expect(q2.items.single.state, UploadState.done);
      expect(dir.listSync(), isEmpty);
      q2.dispose();
    });
  });

  group('Review fixes', () {
    Future<UploadQueue> queue(StravaClient client,
        {PendingStore? store}) async {
      await client.load();
      final q = UploadQueue(
        store: store ?? MemoryPendingStore(),
        strava: client,
        pollEvery: Duration.zero,
        retryEvery: const Duration(hours: 1),
      );
      await q.init();
      return q;
    }

    test('Wi-Fi login page is temporary: run waits, then uploads', () async {
      final fake = FakeStrava()..captivePortal = true;
      final q = await queue(connectedClient(fake));
      final u = await q.add(simulate(template('Easy run')));
      await q.processAll();
      expect(u.state, UploadState.waiting);
      expect(u.message, contains('Wi-Fi'));
      fake.captivePortal = false;
      await q.processAll();
      expect(u.state, UploadState.done);
      q.dispose();
    });

    test('retryAll gives failed uploads another chance', () async {
      final fake = FakeStrava()..nextUploadError = 'Processing error';
      final q = await queue(connectedClient(fake));
      final u = await q.add(simulate(template('Easy run')));
      await q.processAll();
      expect(u.state, UploadState.failed);
      await q.retryAll();
      expect(u.state, UploadState.done);
      q.dispose();
    });

    test('revoked access logs out, and reconnecting uploads the run', () async {
      final fake = FakeStrava();
      final client = StravaClient(
        store: MemoryCredentialStore(StravaCredentials(
            clientId: '12345',
            clientSecret: secret,
            accessToken: fake.accessToken,
            refreshToken: fake.refreshToken,
            expiresAt: fake.now + 3600)),
        httpClient: fake.client,
        now: () => DateTime.fromMillisecondsSinceEpoch(fake.now * 1000),
        compress: false,
        authenticate: (_) async =>
            'intervalrunner://localhost?code=x&scope=read,activity:write',
      );
      final q = await queue(client);
      fake.now += 7 * 3600; // token expired
      final validRefresh = fake.refreshToken;
      fake.refreshToken = 'revoked-by-user'; // our refresh token is refused
      final u = await q.add(simulate(template('Easy run')));
      await q.processAll();
      expect(u.state, UploadState.notConnected);
      expect(client.isConnected, isFalse,
          reason: 'Settings must offer Connect');

      fake.refreshToken = validRefresh;
      await client.connect(); // starts the waiting upload by itself
      await q.processAll();
      expect(u.state, UploadState.done);
      q.dispose();
    });

    test('disconnect revokes with a fresh token', () async {
      final fake = FakeStrava();
      final client = connectedClient(fake);
      await client.load();
      fake.now += 7 * 3600; // stored token is expired
      await client.disconnect();
      expect(client.isConnected, isFalse);
      expect(fake.refreshCount, 1);
      expect(fake.deauthorizedWith.single, 'Bearer ${fake.accessToken}');
    });

    test('gzip upload sends tcx.gz', () async {
      final fake = FakeStrava();
      final client = StravaClient(
        store: MemoryCredentialStore(StravaCredentials(
            clientId: '1',
            clientSecret: secret,
            accessToken: fake.accessToken,
            refreshToken: fake.refreshToken,
            expiresAt: fake.now + 3600)),
        httpClient: fake.client,
        now: () => DateTime.fromMillisecondsSinceEpoch(fake.now * 1000),
        compress: true,
      );
      await client.load();
      await client.upload(
          tcx: buildTcx(simulate(template('Easy run'))),
          name: 'Run',
          description: 'd',
          externalId: 'run-gz',
          trainer: false);
      expect(fake.uploadBodies.single, contains('tcx.gz'));
      expect(fake.uploadBodies.single, contains('run-gz.tcx.gz'));
    });

    test('a run file without details is recovered, not lost', () async {
      final dir = await Directory.systemTemp.createTemp('orphan');
      addTearDown(() => dir.delete(recursive: true));
      await File('${dir.path}/run-123.tcx').writeAsString('<x/>');
      await File('${dir.path}/run-123.json').writeAsString('{"broken');
      final list = await FilePendingStore(dir).list();
      expect(list.single.id, 'run-123');
      expect(list.single.state, UploadState.waiting);
    });

    test('treadmill pause is a gap in the TCX, not running time', () {
      final e = RunEngine(
          workout:
              Workout(name: 'T', items: [WorkoutStep.time(StepType.fast, 240)]),
          useGps: false);
      e.start(t0);
      for (var sec = 1; e.state != RunState.finished; sec++) {
        final now = t0.add(Duration(seconds: sec));
        if (sec == 60) e.pause(now);
        if (sec == 180) e.resume(now);
        e.tick(now);
      }
      final r = e.result;
      expect(r.pauses.single.$2.difference(r.pauses.single.$1).inSeconds, 120);
      final pts = XmlDocument.parse(buildTcx(r))
          .findAllElements('Time')
          .map((t) => DateTime.parse(t.innerText))
          .toList();
      final inPause = pts.where((t) =>
          t.isAfter(t0.add(const Duration(seconds: 60))) &&
          t.isBefore(t0.add(const Duration(seconds: 180))));
      expect(inPause, isEmpty);
      expect(pts.last.difference(pts.first).inSeconds, 360);
    });

    test('standing rest lap keeps a point every 10 s', () {
      final e = RunEngine(
          workout: Workout(name: 'R', items: [
        WorkoutStep.distance(StepType.fast, 400),
        WorkoutStep.time(StepType.rest, 90),
        WorkoutStep.distance(StepType.fast, 400),
      ]));
      var standing = false;
      final runner =
          SimulatedRunner(speedFor: () => standing ? 0 : 4, wobble: 0);
      e.start(t0);
      e.onLocation(runner.next(t0));
      for (var sec = 1; e.state != RunState.finished; sec++) {
        final now = t0.add(Duration(seconds: sec));
        standing = e.current.step.type == StepType.rest;
        e.onLocation(runner.next(now));
        e.tick(now);
      }
      final restPts = e.result.track
          .where((p) => p.lapIndex == 1)
          .map((p) => p.sample.time)
          .toList();
      expect(restPts.last.difference(restPts.first).inSeconds,
          greaterThanOrEqualTo(80));
      for (var i = 1; i < restPts.length; i++) {
        expect(restPts[i].difference(restPts[i - 1]).inSeconds,
            lessThanOrEqualTo(11));
      }
    });
  });

  group('Export mode (no Strava subscription)', () {
    test('runs wait for export and are removed after "Uploaded"', () async {
      final fake = FakeStrava();
      final client = connectedClient(fake);
      await client.load();
      final store = MemoryPendingStore();
      final q =
          UploadQueue(store: store, strava: client, autoUpload: () => false);
      await q.init();
      final u = await q.add(simulate(template('Easy run')));
      await q.processAll();
      expect(u.state, UploadState.exportReady);
      expect(fake.requests, isEmpty);
      expect(await q.tcxOf(u.id), contains('<TrainingCenterDatabase'));

      await q.markUploaded(u.id);
      expect(q.open, isEmpty);
      expect(await store.list(), isEmpty);
      q.dispose();
    });

    test('switching to automatic uploads the waiting runs', () async {
      final fake = FakeStrava();
      final client = connectedClient(fake);
      await client.load();
      var auto = false;
      final q = UploadQueue(
          store: MemoryPendingStore(),
          strava: client,
          pollEvery: Duration.zero,
          autoUpload: () => auto);
      await q.init();
      final u = await q.add(simulate(template('Easy run')));
      await q.processAll();
      expect(u.state, UploadState.exportReady);
      auto = true;
      await q.modeChanged();
      expect(u.state, UploadState.done);
      q.dispose();
    });

    test('export file name is readable and safe', () {
      final u = PendingUpload(
          id: 'run-1',
          name: '6 × 400 m: fast/slow',
          description: '',
          trainer: false,
          createdAt: DateTime(2026, 12, 1, 18, 5));
      expect(RunExport.fileNameFor(u),
          '2026-12-01 18.05 6 × 400 m- fast-slow.tcx');
    });
  });
}
