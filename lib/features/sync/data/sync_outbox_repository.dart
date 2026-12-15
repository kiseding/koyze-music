import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/sync_event.dart';
import '../../../core/logging/app_log.dart';

final class SyncOutboxRepository {
  SyncOutboxRepository({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;

  static const _key = 'sync_outbox_v1';
  static const _checkpoint = 'sync_outbox_prefix_v1';
  final Future<SharedPreferences> Function() _preferences;
  Future<void> _writeTail = Future.value();

  Future<List<SyncEvent>> load() async {
    final prefs = await _preferences();
    final raw = prefs.getStringList(_key) ?? const [];
    return _decode(raw.skip(_offset(prefs, raw)));
  }

  // Bind the offset to the last acknowledged ID. A stale checkpoint after a
  // queue rewrite must never skip events in the new queue.
  int _offset(SharedPreferences prefs, List<String> raw) {
    final marker = prefs.getString(_checkpoint);
    if (marker == null) return 0;
    final colon = marker.indexOf(':');
    if (colon < 1) return 0;
    final end = int.tryParse(marker.substring(0, colon)) ?? 0;
    if (end <= 0 || end > raw.length) return 0;
    final last = _decode([raw[end - 1]]).firstOrNull;
    return last?.eventId == marker.substring(colon + 1) ? end : 0;
  }

  List<SyncEvent> _decode(Iterable<String> raw) {
    final events = <SyncEvent>[];
    for (final value in raw) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is Map) {
          events.add(SyncEvent.fromJson(Map<String, dynamic>.from(decoded)));
        }
      } catch (error) {
        AppLog.instance.record(
          'sync',
          'corrupted event skipped: $error',
          level: AppLogLevel.warning,
        );
        // Ignore one corrupted event without losing the remaining queue.
      }
    }
    return events;
  }

  Future<void> append(SyncEvent event) => appendAll([event]);

  // Replace only the history captured before reading the playlist. Edits
  // recorded during preparation must follow the snapshot, even on restart.
  Future<void> prependBaseline(
    List<SyncEvent> baseline, {
    required Set<String> superseded,
  }) async {
    if (baseline.isEmpty && superseded.isEmpty) return;
    await _enqueue(() async {
      final pending = await load();
      final ids = <String>{};
      await _save([
        for (final event in baseline)
          if (ids.add(event.eventId)) event,
        for (final event in pending)
          if (!superseded.contains(event.eventId) && ids.add(event.eventId))
            event,
      ]);
    });
  }

  Future<void> appendAll(List<SyncEvent> batch) async {
    if (batch.isEmpty) return;
    await _enqueue(() async {
      final events = await load();
      final ids = events.map((item) => item.eventId).toSet();
      final before = events.length;
      events.addAll(batch.where((event) => ids.add(event.eventId)));
      if (events.length != before) await _save(events);
    });
  }

  Future<void> removeProcessed(Iterable<String> eventIds) async {
    await _enqueue(() async {
      final ids = eventIds.toSet();
      if (ids.isEmpty) return;
      final prefs = await _preferences();
      final raw = prefs.getStringList(_key) ?? const [];
      final start = _offset(prefs, raw);
      final end = start + ids.length;
      // Normal batch confirmations consume a contiguous prefix. Persist only
      // that boundary, then compact on the last batch or a concurrent append.
      if (end < raw.length) {
        final prefix = _decode(raw.getRange(start, end));
        if (prefix.length == ids.length &&
            prefix.every((event) => ids.contains(event.eventId))) {
          if (!await prefs.setString(
            _checkpoint,
            '$end:${prefix.last.eventId}',
          )) {
            throw StateError('Unable to persist sync outbox checkpoint');
          }
          return;
        }
      }
      // Partial, out-of-order and cross-account acknowledgements need filtering.
      final events = _decode(raw.skip(start));
      await _save(
        events.where((event) => !ids.contains(event.eventId)).toList(),
      );
    });
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    final next = _writeTail.catchError((_) {}).then((_) => operation());
    _writeTail = next.catchError((_) {});
    return next;
  }

  Future<void> _save(List<SyncEvent> events) async {
    final prefs = await _preferences();
    final ok = await prefs.setStringList(
      _key,
      events.map((event) => event.encode()).toList(growable: false),
    );
    if (!ok) throw StateError('Unable to persist sync outbox');
    if (prefs.containsKey(_checkpoint) && !await prefs.remove(_checkpoint)) {
      throw StateError('Unable to clear sync outbox checkpoint');
    }
  }
}
