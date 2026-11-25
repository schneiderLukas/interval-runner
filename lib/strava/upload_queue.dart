import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../run/run_engine.dart';
import 'strava_client.dart';
import 'tcx.dart';

enum UploadState {
  /// Not uploaded yet; will be tried (again) automatically.
  waiting,
  uploading,

  /// Strava has the file and is still processing it.
  processing,
  done,

  /// Strava rejected the file; retrying will not help on its own.
  failed,

  /// No Strava login; uploads start once connected.
  notConnected,

  /// Export mode (free): waiting for the user to export the file, upload it
  /// on strava.com and tap "Uploaded".
  exportReady,
}

/// A finished run waiting to be (or just) uploaded.
class PendingUpload {
  PendingUpload({
    required this.id,
    required this.name,
    required this.description,
    required this.trainer,
    required this.createdAt,
    this.uploadId,
    this.state = UploadState.waiting,
    this.message,
    this.activityId,
  });

  final String id;
  final String name;
  final String description;
  final bool trainer;
  final DateTime createdAt;
  int? uploadId;
  UploadState state;
  String? message;
  int? activityId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'trainer': trainer,
        'createdAt': createdAt.toIso8601String(),
        'uploadId': uploadId,
        'state': state.name,
        'message': message,
      };

  factory PendingUpload.fromJson(Map<String, dynamic> j) => PendingUpload(
        id: j['id'] as String,
        name: j['name'] as String,
        description: j['description'] as String,
        trainer: j['trainer'] as bool,
        createdAt: DateTime.parse(j['createdAt'] as String),
        uploadId: j['uploadId'] as int?,
        state: UploadState.values.byName(j['state'] as String),
        message: j['message'] as String?,
      );
}

/// Where runs wait for upload. Survives app restarts on the phone.
abstract class PendingStore {
  Future<List<PendingUpload>> list();
  Future<String> readTcx(String id);
  Future<void> save(PendingUpload u, {String? tcx});
  Future<void> delete(String id);
}

class FilePendingStore implements PendingStore {
  FilePendingStore(this.dir);
  final Directory dir;

  File _meta(String id) => File('${dir.path}/$id.json');
  File _tcx(String id) => File('${dir.path}/$id.tcx');

  @override
  Future<List<PendingUpload>> list() async {
    if (!await dir.exists()) return [];
    final out = <String, PendingUpload>{};
    final tcxIds = <String>[];
    await for (final f in dir.list()) {
      if (f is! File) continue;
      final name = f.uri.pathSegments.last;
      if (name.endsWith('.tcx')) {
        tcxIds.add(name.substring(0, name.length - 4));
      } else if (name.endsWith('.json')) {
        try {
          final u = PendingUpload.fromJson(
              jsonDecode(await f.readAsString()) as Map<String, dynamic>);
          out[u.id] = u;
        } catch (e) {
          debugPrint('Unreadable pending upload ${f.path}: $e');
        }
      }
    }
    // A run file without readable details (e.g. the app was killed while
    // saving): still upload it rather than lose the run.
    for (final id in tcxIds) {
      out.putIfAbsent(
          id,
          () => PendingUpload(
                id: id,
                name: 'Interval run',
                description: 'Recorded with Interval Runner',
                trainer: false,
                createdAt: DateTime.now(),
              ));
    }
    // Details without a run file cannot be uploaded.
    final list = out.values.where((u) => tcxIds.contains(u.id)).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return list;
  }

  /// Write to a temporary file, then rename: a crash never leaves a
  /// half-written file.
  Future<void> _writeAtomic(File f, String content) async {
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<String> readTcx(String id) => _tcx(id).readAsString();

  @override
  Future<void> save(PendingUpload u, {String? tcx}) async {
    await dir.create(recursive: true);
    if (tcx != null) await _writeAtomic(_tcx(u.id), tcx);
    await _writeAtomic(_meta(u.id), jsonEncode(u.toJson()));
  }

  @override
  Future<void> delete(String id) async {
    for (final f in [_meta(id), _tcx(id)]) {
      if (await f.exists()) await f.delete();
    }
  }
}

class MemoryPendingStore implements PendingStore {
  final _meta = <String, Map<String, dynamic>>{};
  final _tcx = <String, String>{};

  @override
  Future<List<PendingUpload>> list() async =>
      _meta.values.map(PendingUpload.fromJson).toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  @override
  Future<String> readTcx(String id) async => _tcx[id]!;
  @override
  Future<void> save(PendingUpload u, {String? tcx}) async {
    if (tcx != null) _tcx[u.id] = tcx;
    _meta[u.id] = u.toJson();
  }

  @override
  Future<void> delete(String id) async {
    _meta.remove(id);
    _tcx.remove(id);
  }
}

/// Uploads finished runs to Strava, one after another, and retries
/// automatically (every few minutes, and when the app comes back to the
/// foreground) until Strava has them. Uploaded runs are deleted from the
/// phone (Strava is the history, SPEC 4.1).
class UploadQueue extends ChangeNotifier {
  UploadQueue({
    required this.store,
    required this.strava,
    this.pollEvery = const Duration(seconds: 2),
    this.pollTimes = 15,
    this.retryEvery = const Duration(minutes: 2),
    bool Function()? autoUpload,
  }) : autoUpload = autoUpload ?? _always {
    strava.addListener(_onStravaChanged);
  }

  final PendingStore store;
  final StravaClient strava;
  final Duration pollEvery;
  final int pollTimes;
  final Duration retryEvery;

  /// Whether runs go to Strava automatically (needs a Strava subscription).
  /// When false, runs wait in [UploadState.exportReady].
  final bool Function() autoUpload;
  static bool _always() => true;

  final List<PendingUpload> _items = [];
  List<PendingUpload> get items => List.unmodifiable(_items);
  Future<void>? _running;
  bool _again = false;
  Timer? _retryTimer;
  bool _wasConnected = false;
  bool _disposed = false;

  /// Runs not on Strava yet.
  List<PendingUpload> get open =>
      _items.where((u) => u.state != UploadState.done).toList();

  PendingUpload? byId(String id) {
    for (final u in _items) {
      if (u.id == id) return u;
    }
    return null;
  }

  Future<void> init() async {
    _items
      ..clear()
      ..addAll(await store.list());
    for (final u in _items) {
      if (u.state == UploadState.uploading) u.state = UploadState.waiting;
    }
    _wasConnected = strava.isConnected;
    _notify();
    unawaited(processAll());
  }

  /// Saves a finished run and starts uploading it.
  Future<PendingUpload> add(RunResult r) async {
    final u = PendingUpload(
      id: 'run-${r.start.toUtc().millisecondsSinceEpoch}',
      name: r.workoutName,
      description: buildDescription(r),
      trainer: !r.usedGps,
      createdAt: DateTime.now(),
    );
    await store.save(u, tcx: buildTcx(r));
    _items.removeWhere((x) => x.id == u.id);
    _items.add(u);
    _notify();
    unawaited(processAll());
    return u;
  }

  Future<void> retry(String id) async {
    final u = byId(id);
    if (u == null || u.state == UploadState.done) return;
    if (u.state == UploadState.failed) u.uploadId = null;
    u
      ..state = UploadState.waiting
      ..message = null;
    _notify();
    await processAll();
  }

  /// Tries all open uploads again, including failed ones (banner "Retry").
  Future<void> retryAll() async {
    for (final u in _items) {
      if (u.state == UploadState.failed) u.uploadId = null;
      if (u.state == UploadState.failed ||
          u.state == UploadState.notConnected) {
        u
          ..state = UploadState.waiting
          ..message = null;
      }
    }
    _notify();
    await processAll();
  }

  /// Call after switching between automatic upload and export.
  Future<void> modeChanged() async {
    final auto = autoUpload();
    for (final u in _items) {
      if (auto && u.state == UploadState.exportReady) {
        u.state = UploadState.waiting;
      }
    }
    _notify();
    await processAll();
  }

  /// Export mode: the user uploaded the file on strava.com. The run is
  /// removed from the phone (Strava is the history).
  Future<void> markUploaded(String id) async {
    final u = byId(id);
    if (u == null) return;
    u
      ..state = UploadState.done
      ..message = 'Uploaded by hand';
    await store.delete(id);
    _notify();
  }

  /// The TCX file of a waiting run (for exporting).
  Future<String> tcxOf(String id) => store.readTcx(id);

  /// Deletes a run without uploading it.
  Future<void> discard(String id) async {
    _items.removeWhere((u) => u.id == id);
    await store.delete(id);
    _notify();
  }

  /// Tries every open upload once. Safe to call any time: if a round is
  /// already running, another round is added and the returned future
  /// completes when both are done.
  Future<void> processAll() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    // Set the marker before starting: a round with nothing to do finishes
    // synchronously and must not clear a marker that is set afterwards.
    final done = Completer<void>();
    _running = done.future;
    _runRounds().whenComplete(() {
      _running = null;
      _scheduleRetry();
      done.complete();
    });
    return done.future;
  }

  Future<void> _runRounds() async {
    try {
      do {
        _again = false;
        for (final u in List.of(_items)) {
          if (_disposed) return;
          if (u.state == UploadState.done || u.state == UploadState.failed) {
            continue;
          }
          await _process(u);
        }
      } while (_again && !_disposed);
    } catch (e) {
      debugPrint('Upload round failed: $e');
    }
  }

  bool _gone(PendingUpload u) => _disposed || !_items.contains(u);

  Future<void> _process(PendingUpload u) async {
    if (u.state == UploadState.exportReady && !autoUpload()) return;
    if (!autoUpload() && u.uploadId == null) {
      await _set(u, UploadState.exportReady, null);
      return;
    }
    if (!strava.isConnected) {
      await _set(u, UploadState.notConnected,
          'Connect Strava in Settings to upload this run.');
      return;
    }
    try {
      UploadStatus status;
      if (u.uploadId == null) {
        await _set(u, UploadState.uploading, null);
        status = await strava.upload(
          tcx: await store.readTcx(u.id),
          name: u.name,
          description: u.description,
          externalId: u.id,
          trainer: u.trainer,
        );
        if (_gone(u)) return;
        u.uploadId = status.id;
        await _set(u, UploadState.processing, 'Strava is processing the run…');
      } else {
        status = await strava.uploadStatus(u.uploadId!);
      }
      for (var i = 0; i < pollTimes && !_finished(status); i++) {
        await Future<void>.delayed(pollEvery);
        if (_gone(u)) return;
        status = await strava.uploadStatus(u.uploadId!);
      }
      if (_gone(u)) return;
      if (status.isDone) {
        await _done(u, status.activityId!);
      } else if (status.duplicateOf != null) {
        await _done(u, status.duplicateOf!);
      } else if (status.isError) {
        await _set(
            u, UploadState.failed, 'Strava rejected the run: ${status.error}');
      } else {
        // Still processing: check again on the next round.
        await _set(
            u, UploadState.processing, 'Strava is still processing the run…');
      }
    } on StravaException catch (e) {
      if (e.authFailed) {
        await _set(u, UploadState.notConnected, e.message);
      } else if (e.retryable) {
        await _set(
            u, UploadState.waiting, '${e.message} Will retry automatically.');
      } else {
        await _set(u, UploadState.failed, e.message);
      }
    } catch (e) {
      // Unexpected (e.g. a strange answer): keep the run and try again later.
      await _set(u, UploadState.waiting, 'Upload problem: $e. Will retry.');
    }
  }

  bool _finished(UploadStatus s) => s.isDone || s.isError;

  Future<void> _done(PendingUpload u, int activityId) async {
    if (_gone(u)) return;
    u
      ..state = UploadState.done
      ..activityId = activityId
      ..message = null;
    await store.delete(u.id);
    _notify();
  }

  Future<void> _set(PendingUpload u, UploadState state, String? message) async {
    if (_gone(u)) return; // discarded meanwhile: do not write it back
    u
      ..state = state
      ..message = message;
    await store.save(u);
    _notify();
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (_disposed) return;
    final needsRetry = _items.any((u) =>
        u.state == UploadState.waiting || u.state == UploadState.processing);
    if (needsRetry) _retryTimer = Timer(retryEvery, processAll);
  }

  void _onStravaChanged() {
    final connected = strava.isConnected;
    if (connected && !_wasConnected) {
      // Just connected: upload everything that was waiting for a login.
      for (final u in _items) {
        if (u.state == UploadState.notConnected) u.state = UploadState.waiting;
      }
      unawaited(processAll());
    }
    _wasConnected = connected;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    strava.removeListener(_onStravaChanged);
    super.dispose();
  }
}
