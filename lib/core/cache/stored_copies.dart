import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/offline_error.dart';
import '../supabase/supabase_client_provider.dart';
import 'local_cache_service.dart';

/// Copies of server answers kept on the phone, so the app opens and reads
/// without a connection.
///
/// A read waits for the server only briefly; then the copy is returned and the
/// screen refreshes itself when the late answer lands.
class StoredCopies {
  StoredCopies(this._cache);

  /// `null` when there is no storage (some tests): every read goes to the server.
  final LocalCacheService? _cache;

  /// Wait before showing a copy the server has not confirmed since app start.
  static const Duration firstWait = Duration(seconds: 2);

  /// Wait on later reads, usually a refresh right after saving something.
  static const Duration laterWait = Duration(seconds: 12);

  /// A request that has not answered by now counts as "no connection".
  static const Duration requestLimit = Duration(seconds: 30);

  static const List<String> _prefixes = <String>[
    'copy_',
    'cached_membership',
    'cached_ledger_metadata_',
    'dashboard_',
    'monthly_report_',
    'period_report_',
  ];

  /// Copies now on screen because the server could not be reached, with the
  /// time each was saved (`null` when unknown).
  final ValueNotifier<Map<String, DateTime?>> shown =
      ValueNotifier<Map<String, DateTime?>>(const <String, DateTime?>{});

  /// Whether the server confirmed the family since the app started.
  bool membershipVerified = false;
  Future<void>? membershipCheck;

  final Set<String> _answered = <String>{};
  final Map<String, ({Object? value, DateTime at})> _late =
      <String, ({Object? value, DateTime at})>{};
  String? _userId;
  int _epoch = 0;

  void markShown(String key, [DateTime? savedAt]) {
    shown.value = <String, DateTime?>{...shown.value, key: savedAt};
  }

  void markLive(String key) {
    if (shown.value.containsKey(key)) {
      shown.value = <String, DateTime?>{...shown.value}..remove(key);
    }
  }

  void markAllLive() => shown.value = const <String, DateTime?>{};

  /// Tells the store who is signed in. Signing out, or another person signing
  /// in, removes every copy.
  Future<void> setUser(String? userId) async {
    final String? before = _userId;
    _userId = userId;
    if (before != null && before != userId) {
      await clear();
    }
  }

  Future<void> clear() async {
    _epoch++;
    membershipVerified = false;
    membershipCheck = null;
    _answered.clear();
    _late.clear();
    markAllLive();
    await _cache?.removeByPrefixes(_prefixes);
  }

  ({Object? data, DateTime? savedAt})? _read(String key) {
    final Map<String, dynamic>? raw = _cache?.readJson(key);
    if (raw == null) {
      return null;
    }
    // Copies saved before 1.6.5 are the bare data without a time.
    return raw.containsKey('copy_data')
        ? (
            data: raw['copy_data'],
            savedAt: DateTime.tryParse('${raw['saved_at']}'),
          )
        : (data: raw, savedAt: null);
  }

  /// Runs [fetch] and keeps its answer; falls back to the stored copy when the
  /// server is slow or out of reach. A refusal by the server is passed on,
  /// unless [copyOnAnyError].
  Future<T> load<T>(
    Ref ref,
    String key, {
    required Future<T> Function() fetch,
    required Object? Function(T value) encode,
    required T Function(Object? data) decode,
    bool copyOnAnyError = false,
  }) async {
    final ({Object? value, DateTime at})? late = _late.remove(key);
    if (late != null &&
        DateTime.now().difference(late.at) < const Duration(seconds: 3)) {
      return late.value as T;
    }

    final int epoch = _epoch;
    final LocalCacheService? cache = _cache;
    if (cache == null) {
      return fetch();
    }

    Future<T> live() async {
      final T value = await fetch().timeout(requestLimit);
      if (epoch == _epoch) {
        _answered.add(key);
        markLive(key);
        try {
          await cache.saveJson(key, <String, dynamic>{
            'saved_at': DateTime.now().toIso8601String(),
            'copy_data': encode(value),
          });
        } catch (_) {
          // The copy is a convenience; never fail a read because of it.
        }
      }
      return value;
    }

    final ({Object? data, DateTime? savedAt})? stored = _read(key);
    if (stored == null) {
      return live();
    }
    final T copy;
    try {
      copy = decode(stored.data);
    } catch (_) {
      return live();
    }

    bool useCopy(Object e) => copyOnAnyError || isOfflineError(e);

    final Future<T> request = live();
    final Completer<T> result = Completer<T>();
    final Timer wait = Timer(
      _answered.contains(key) ? laterWait : firstWait,
      () {
        if (!result.isCompleted) {
          result.complete(copy);
        }
      },
    );
    unawaited(
      request.then(
        (T value) {
          wait.cancel();
          if (!result.isCompleted) {
            result.complete(value);
          } else if (epoch == _epoch && ref.mounted) {
            _late[key] = (value: value, at: DateTime.now());
            ref.invalidateSelf();
          }
        },
        onError: (Object e, StackTrace st) {
          wait.cancel();
          final bool fallback = useCopy(e);
          if (fallback && epoch == _epoch) {
            markShown(key, stored.savedAt);
          }
          if (!result.isCompleted) {
            fallback ? result.complete(copy) : result.completeError(e, st);
          }
        },
      ),
    );
    return result.future;
  }

  /// The stored rows for [key], marked as shown, or `null` without a copy.
  List<T>? peekList<T>(
    String key,
    T Function(Map<String, dynamic> row) decode,
  ) {
    final ({Object? data, DateTime? savedAt})? stored = _read(key);
    if (stored == null) {
      return null;
    }
    try {
      final List<T> rows = (stored.data! as List<dynamic>)
          .map((dynamic r) => decode(Map<String, dynamic>.from(r as Map)))
          .toList();
      markShown(key, stored.savedAt);
      return rows;
    } catch (_) {
      return null;
    }
  }

  /// [load] for a list of rows.
  Future<List<T>> loadList<T>(
    Ref ref,
    String key, {
    required Future<List<T>> Function() fetch,
    required Map<String, dynamic> Function(T row) encode,
    required T Function(Map<String, dynamic> row) decode,
  }) => load<List<T>>(
    ref,
    key,
    fetch: fetch,
    encode: (List<T> rows) => rows.map(encode).toList(),
    decode: (Object? data) => (data! as List<dynamic>)
        .map((dynamic r) => decode(Map<String, dynamic>.from(r as Map)))
        .toList(),
  );
}

final Provider<StoredCopies> storedCopiesProvider = Provider<StoredCopies>((
  Ref ref,
) {
  LocalCacheService? cache;
  try {
    cache = ref.watch(localCacheServiceProvider);
  } catch (_) {
    cache = null;
  }
  return StoredCopies(cache);
});
