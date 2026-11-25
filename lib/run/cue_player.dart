import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'announcer.dart';

abstract class CuePlayer {
  Future<void> init();

  /// Queues cues; they play one after another.
  void play(List<Cue> cues);
  Future<void> dispose();
}

/// Records cues instead of playing them (tests).
class RecordingCuePlayer implements CuePlayer {
  final List<Cue> played = [];
  @override
  Future<void> init() async {}
  @override
  void play(List<Cue> cues) => played.addAll(cues);
  @override
  Future<void> dispose() async {}
}

/// Speaks with the phone's voice and plays beeps over music.
///
/// iOS audio session: everything uses "playback" + mix-with-others, so music
/// from other apps keeps playing. Only speech ducks the music; flutter_tts
/// deactivates the session after each utterance, which brings the music back.
/// Beeps never duck, so music cannot get stuck quiet after a countdown.
class DeviceCuePlayer implements CuePlayer {
  DeviceCuePlayer({this.beepVolume = 0.25});

  /// 0..1; beeps are played this loud (speech is unaffected).
  final double beepVolume;

  final _tts = FlutterTts();
  AudioPlayer? _beep;
  AudioPlayer? _beepGo;
  Future<void> _queue = Future.value();

  /// A cue that waits longer than this would be confusing: drop beeps that
  /// are late (e.g. stuck behind speech), and never block the queue forever.
  static const _beepMaxDelay = Duration(milliseconds: 1500);
  static const _cueTimeout = Duration(seconds: 12);

  static final _beepContext = AudioContext(
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playback,
      options: const {AVAudioSessionOptions.mixWithOthers},
    ),
    android: const AudioContextAndroid(
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.assistanceNavigationGuidance,
      audioFocus: AndroidAudioFocus.gainTransientMayDuck,
    ),
  );

  bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> _setSpeechCategory() => _tts.setIosAudioCategory(
        IosTextToSpeechAudioCategory.playback,
        [
          IosTextToSpeechAudioCategoryOptions.mixWithOthers,
          IosTextToSpeechAudioCategoryOptions.duckOthers,
        ],
        IosTextToSpeechAudioMode.voicePrompt,
      );

  @override
  Future<void> init() async {
    try {
      // Mix-with-others must be set before anything activates the session,
      // otherwise starting a run stops the user's music.
      await AudioPlayer.global.setAudioContext(_beepContext);
      if (_isIos) {
        await _setSpeechCategory();
        await _tts.autoStopSharedSession(true); // un-duck music after speaking
      }
      final beep = _beep = AudioPlayer();
      final beepGo = _beepGo = AudioPlayer();
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(kIsWeb ? 1.0 : 0.5);
      await _tts.awaitSpeakCompletion(true);
      for (final p in [beep, beepGo]) {
        await p.setAudioContext(_beepContext);
        await p.setReleaseMode(ReleaseMode.stop);
        await p.setVolume(beepVolume);
      }
      await beep.setSource(AssetSource('sounds/beep.wav'));
      await beepGo.setSource(AssetSource('sounds/beep_go.wav'));
    } catch (e) {
      debugPrint('Cue player init failed: $e');
    }
  }

  @override
  void play(List<Cue> cues) {
    final queuedAt = DateTime.now();
    for (final c in cues) {
      _queue = _queue
          .then((_) => _playOne(c, queuedAt).timeout(_cueTimeout))
          .catchError((Object e) {
        debugPrint('Cue failed: $e');
      });
    }
  }

  Future<void> _playOne(Cue c, DateTime queuedAt) async {
    final isLate = DateTime.now().difference(queuedAt) > _beepMaxDelay;
    switch (c.kind) {
      case CueKind.beep:
        final beep = _beep;
        if (isLate || beep == null) return; // late beep would be confusing
        await beep.stop();
        await beep.resume();
        await Future<void>.delayed(const Duration(milliseconds: 160));
      case CueKind.beepGo:
        final beepGo = _beepGo;
        if (beepGo == null) return;
        await beepGo.stop();
        await beepGo.resume();
        await Future<void>.delayed(const Duration(milliseconds: 450));
      case CueKind.speak:
        // audioplayers may have switched the session options for a beep;
        // set the ducking category again right before speaking.
        if (_isIos) await _setSpeechCategory();
        await _tts.speak(c.text!);
    }
  }

  /// Does not call `_tts.stop()`: the speech engine is shared, and a delayed
  /// dispose must not cut off the next run's announcements.
  @override
  Future<void> dispose() async {
    await _beep?.dispose();
    await _beepGo?.dispose();
  }
}
