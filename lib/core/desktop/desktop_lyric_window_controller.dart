// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';

import '../../features/lyric/domain/lyric.dart';
import '../../features/lyric/presentation/lyric_effects.dart';
import '../logging/app_log.dart';
import 'desktop_lyric_visuals.dart';
import '../storage/storage_service.dart';
import 'desktop_lyric_window_channel.dart';

final class DesktopLyricWindowController with WidgetsBindingObserver {
  DesktopLyricWindowController({
    required this._channel,
    required this._storage,
    required this._lyrics,
    required this._position,
    this._showWords,
    this._onSettings,
    this._playbackRate,
    required this._onEnabledChanged,
    required this._onFontSizeChanged,
    required this._onLockedChanged,
    this._refreshInterval = const Duration(milliseconds: 200),
  });

  static const String _xKey = 'desktop_lyric_x';
  static const String _yKey = 'desktop_lyric_y';
  static const int minFontSize = 16;
  static const int maxFontSize = 72;
  static const int baseFontSize = 28;

  final DesktopLyricWindowChannel _channel;
  final StorageLoader _storage;
  final Lyrics Function() _lyrics;
  final Duration Function() _position;
  final bool Function()? _showWords;
  final VoidCallback? _onSettings;
  Locale? _language;
  AppLocalizations? _menu;
  bool _followingLocale = false;

  Future<void> updateMenuLanguage(Locale? language) {
    if (_disposed) return Future.value();
    _language = language;
    if (!_followingLocale) {
      WidgetsBinding.instance.addObserver(this);
      _followingLocale = true;
    }
    final locale = language ?? WidgetsBinding.instance.platformDispatcher.locale;
    final code = locale.languageCode == 'en' ? 'en' : 'zh';
    return _serialize(() async {
      if (_menu?.localeName == code) return;
      _menu = lookupAppLocalizations(Locale(code));
      _lastFontSize = null;
      await _pushStyle();
    });
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (_language == null) unawaited(updateMenuLanguage(null));
  }

  final double Function()? _playbackRate;
  final Stopwatch _sampleAge = Stopwatch();
  Duration? _lastSample;
  final Future<void> Function(bool enabled) _onEnabledChanged;
  final Future<void> Function(int fontSize) _onFontSizeChanged;
  final void Function(bool locked) _onLockedChanged;
  final Duration _refreshInterval;

  Timer? _timer;
  bool _initialized = false;
  bool _disposed = false;
  bool _enabled = false;
  bool _locked = false;
  int _fontSize = baseFontSize;
  int? _x;
  int? _y;
  int? _lastFontSize;
  LyricVisuals? _visuals;
  final _entranceAge = Stopwatch();
  ({
    String current,
    String next,
    _Highlight? highlight,
    LyricVisuals? visual,
    int progress,
    int index,
  })?
  _lastFrame;
  Future<void> _tail = Future<void>.value();

  Future<void> init({
    required bool enabled,
    required bool locked,
    required int fontSize,
  }) async {
    if (_initialized || _disposed) return;
    _initialized = true;
    _locked = locked;
    _fontSize = fontSize.clamp(minFontSize, maxFontSize);
    _lastFontSize = null;
    _channel.setEventHandler(_handleEvent);
    await _serialize(() async {
      try {
        final storage = await _storage();
        _x = storage.getInt(_xKey);
        _y = storage.getInt(_yKey);
      } on Object catch (error) {
        AppLog.instance.record(
          'desktop.lyric',
          'position restore failed: $error',
          level: AppLogLevel.warning,
        );
      }
      await _setEnabled(enabled);
    });
  }

  Future<void> setEnabled(bool enabled) =>
      _serialize(() => _setEnabled(enabled));

  Future<void> _setEnabled(bool enabled) async {
    if (_disposed || !_initialized || _enabled == enabled) return;
    _enabled = enabled;
    _timer?.cancel();
    _timer = null;
    _sampleAge.stop();
    _lastSample = null;
    if (!enabled) {
      await _invokeQuietly('hide');
      _lastFrame = null;
      _entranceAge
        ..stop()
        ..reset();
      _lastFontSize = null;
      _lastLocked = null;
      return;
    }
    final args = <String, Object?>{};
    if (_x != null && _y != null) {
      args['x'] = _x;
      args['y'] = _y;
    }
    await _invokeQuietly('show', args);
    await _pushStyle();
    await _syncLyrics();
  }

  Future<void> updateStyle({required bool locked, required int fontSize}) =>
      _serialize(() async {
        if (_disposed) return;
        _locked = locked;
        _fontSize = fontSize.clamp(minFontSize, maxFontSize);
        if (_enabled) await _pushStyle();
      });

  ({String directory, String path, String family})? _font;

  Future<void> updateFont({
    required String directory,
    required String path,
    required String family,
  }) => _serialize(() async {
    final next = (directory: directory, path: path, family: family);
    if (_font == next) return;
    _font = next;
    _lastFontSize = null;
    await _pushStyle();
  });

  Future<void> updateVisuals(LyricVisuals visuals) => _serialize(() async {
    _visuals = visuals;
    await _syncLyrics();
  });

  Future<void> refresh() => _serialize(_syncLyrics);

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (_followingLocale) WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _timer = null;
    _sampleAge.stop();
    _lastSample = null;
    _channel.setEventHandler(null);
    await _serialize(() => _invokeQuietly('hide'), allowDisposed: true);
  }

  Future<void> _serialize(
    Future<void> Function() action, {
    bool allowDisposed = false,
  }) {
    final next = _tail.then((_) async {
      if (!_disposed || allowDisposed) await action();
    });
    _tail = next.catchError((Object _) {});
    return next;
  }

  Future<void> _syncLyrics() async {
    if (!_enabled || _disposed) return;
    final lyrics = _lyrics();
    final position = _position();
    // 窗口已有独立的下一句预告，主行只在时间戳到达时切换。
    final index = lyrics.getTimedLineIndex(position);
    final line = index < 0 ? null : lyrics.lines[index];
    final next = index + 1 < lyrics.lines.length
        ? lyrics.lines[index + 1].text
        : '';
    final words =
        line != null && line.hasWordTiming && (_showWords?.call() ?? true);
    final rate = words ? _playbackRate?.call() ?? 0.0 : 0.0;
    // 引擎的进度事件通常相隔约 100ms。只在当前句内插值，切句仍以实测
    // 时间为准。新采样（含 seek）立即校准，暂停、缓冲时不外推。
    if (rate <= 0 || position != _lastSample) {
      _sampleAge
        ..stop()
        ..reset();
      _lastSample = position;
    }
    if (rate > 0) _sampleAge.start();
    const cap = Duration(milliseconds: 150);
    final age = _sampleAge.elapsed;
    final wordPosition = position + (age > cap ? cap : age) * rate;
    final highlight = words ? _highlight(lyrics, index, wordPosition) : null;
    final current = line?.text ?? '';
    final visual = _visuals;
    final previous = _lastFrame;
    if (visual != null &&
        !visual.reduced &&
        current.isNotEmpty &&
        previous != null &&
        (previous.index != index || previous.current != current)) {
      _entranceAge
        ..reset()
        ..start();
    }
    final duration = lyricLineDuration.inMilliseconds;
    if (visual == null ||
        visual.reduced ||
        current.isEmpty ||
        _entranceAge.elapsedMilliseconds >= duration) {
      _entranceAge.stop();
    }
    final progress = _entranceAge.isRunning
        ? _entranceAge.elapsedMilliseconds.clamp(0, duration)
        : duration;
    final frame = (
      current: current,
      next: next,
      highlight: highlight,
      visual: visual,
      progress: progress,
      index: index,
    );

    // 单次定时器避免原生窗口忙时积压帧。暂停、间奏和普通行用低频刷新。
    _timer?.cancel();
    final sweeping =
        highlight != null &&
        (highlight.fill < 1000 || highlight.end < frame.current.length) &&
        rate > 0;
    _timer = Timer(
      sweeping || _entranceAge.isRunning
          ? const Duration(milliseconds: 33)
          : _refreshInterval,
      () => unawaited(refresh()),
    );
    if (_lastFrame == frame) return;
    _lastFrame = frame;
    await _invokeQuietly('update', {
      'current': frame.current,
      'next': frame.next,
      if (visual != null)
        ...lyricVisualFrame(visual, highlight?.fill ?? 0, progress / duration),
      if (highlight != null) ...{
        'wordStart': highlight.start,
        'wordEnd': highlight.end,
        'fill': highlight.fill,
      },
    });
  }

  // 与 KtvLyricLine 共用时间轴和填充算法。传 UTF-16 边界，让各端按
  // 实际字形宽度定位扫光，混排时不能按字符数量等分整行。
  static _Highlight? _highlight(Lyrics lyrics, int index, Duration position) {
    final line = lyrics.lines[index];
    final words = line.words!;
    final active = lyrics.getCurrentWordIndex(position, index);
    if (active < 0) return (start: 0, end: 0, fill: 0);
    var start = 0;
    for (var i = 0; i < active; i++) {
      start += words[i].text.length;
    }
    final end = start + words[active].text.length;
    if (end > line.text.length ||
        !line.text.startsWith(words[active].text, start)) {
      return null;
    }
    final fill = lyrics.getWordFillProgress(position, index, active);
    return (start: start, end: end, fill: (fill * 1000).round());
  }

  Future<void> _pushStyle() async {
    if (!_enabled || _disposed) return;
    final fontSize = _fontSize;
    if (_lastFontSize == fontSize && _locked == _lastLocked) return;
    _lastFontSize = fontSize;
    _lastLocked = _locked;
    await _invokeQuietly('setStyle', {
      'fontSize': fontSize,
      'opacity': 0.9,
      'locked': _locked,
      if (_font case final font?) ...{
        'fontDirectory': font.directory,
        'fontPath': font.path,
        'fontFamily': font.family,
      },
      if (_menu case final menu?) ...{
        'increaseLabel': menu.lyricsLarger,
        'decreaseLabel': menu.lyricsSmaller,
        'settingsLabel': menu.lyricsSettings,
        'lockLabel': menu.desktopLyricsLock,
        'closeLabel': menu.desktopLyricsClose,
      },
    });
  }

  bool? _lastLocked;

  void _handleEvent(String event, Map<Object?, Object?> payload) {
    if (_disposed) return;
    switch (event) {
      case 'position':
        final x = _integer(payload['x']);
        final y = _integer(payload['y']);
        if (x == null || y == null) return;
        _x = x;
        _y = y;
        unawaited(_persistPosition(x, y));
      case 'style':
        final fontSize = _integer(payload['fontSize']);
        if (fontSize == null) return;
        _fontSize = fontSize.clamp(minFontSize, maxFontSize);
        _lastFontSize = _fontSize;
        unawaited(_onFontSizeChanged(_fontSize));
      case 'settings':
        if (_enabled && !_locked) _onSettings?.call();
      case 'lock':
        if (_enabled && !_locked) _onLockedChanged(true);
      case 'closed':
        if (_enabled) unawaited(_onEnabledChanged(false));
    }
  }

  Future<void> _persistPosition(int x, int y) async {
    try {
      final storage = await _storage();
      await storage.setInt(_xKey, x);
      await storage.setInt(_yKey, y);
    } on Object catch (error) {
      AppLog.instance.record(
        'desktop.lyric',
        'position save failed: $error',
        level: AppLogLevel.warning,
      );
    }
  }

  static int? _integer(Object? value) => switch (value) {
    int v => v,
    double v => v.round(),
    _ => null,
  };

  Future<void> _invokeQuietly(String method, [Object? arguments]) async {
    try {
      await _channel.invoke(method, arguments);
    } on MissingPluginException {
      _timer?.cancel();
      _timer = null;
    } on Object catch (error) {
      AppLog.instance.record(
        'desktop.lyric',
        '$method failed: $error',
        level: AppLogLevel.warning,
      );
    }
  }
}

typedef _Highlight = ({int start, int end, int fill});
