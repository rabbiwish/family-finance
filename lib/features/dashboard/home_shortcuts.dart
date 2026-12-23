import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/cache/local_cache_service.dart';
import '../../core/supabase/supabase_client_provider.dart';

/// Home shows the first seven of these until the user arranges their own.
const List<String> kDefaultShortcutOrder = <String>[
  'quick_action_budgets',
  'quick_action_shopping',
  'quick_action_projects',
  'quick_action_reconcile',
  'quick_action_dues',
  'quick_action_loans',
  'quick_action_ai_assistant',
];

/// Saved keys first, then the defaults, then anything new, each once.
List<T> orderedByKeys<T>(
  List<T> items,
  List<String> saved,
  String Function(T) keyOf,
) {
  final Map<String, T> byKey = <String, T>{
    for (final T i in items) keyOf(i): i,
  };
  return <T>[
    for (final String k in <String>{...saved, ...kDefaultShortcutOrder})
      if (byKey.containsKey(k)) byKey.remove(k) as T,
    ...byKey.values,
  ];
}

/// The order the user dragged the shortcuts into, kept on this phone.
class HomeShortcutOrder extends Notifier<List<String>> {
  static const String _key = 'home_shortcut_order';

  @override
  List<String> build() {
    try {
      final LocalCacheService cache = ref.read(localCacheServiceProvider);
      final Object? keys = cache.readJson(_key)?['keys'];
      return keys is List ? keys.whereType<String>().toList() : <String>[];
    } catch (_) {
      return <String>[]; // no local storage (some widget tests)
    }
  }

  Future<void> save(List<String> keys) async {
    state = keys;
    await ref.read(localCacheServiceProvider).saveJson(_key, <String, dynamic>{
      'keys': keys,
    });
  }
}

final NotifierProvider<HomeShortcutOrder, List<String>>
homeShortcutOrderProvider = NotifierProvider<HomeShortcutOrder, List<String>>(
  HomeShortcutOrder.new,
);
