import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../supabase/supabase_client_provider.dart';
import 'app_theme.dart';

/// The "theme" choice of this phone: like the phone, light or dark.
class ThemeChoiceNotifier extends Notifier<ThemeMode> {
  static const String _key = 'app_theme';

  @override
  ThemeMode build() {
    final Object? saved = ref
        .read(localCacheServiceProvider)
        .readJson(_key)?['mode'];
    return ThemeMode.values.asNameMap()[saved] ?? ThemeMode.system;
  }

  Future<void> choose(ThemeMode mode) async {
    state = mode;
    await ref.read(localCacheServiceProvider).saveJson(_key, <String, dynamic>{
      'mode': mode.name,
    });
  }
}

final NotifierProvider<ThemeChoiceNotifier, ThemeMode> themeChoiceProvider =
    NotifierProvider<ThemeChoiceNotifier, ThemeMode>(ThemeChoiceNotifier.new);

/// Points [AppColors] at the light or dark set and repaints everything below
/// when that changes. Screens keep their state.
class AppearanceScope extends ConsumerStatefulWidget {
  const AppearanceScope({required this.builder, super.key});

  final WidgetBuilder builder;

  @override
  ConsumerState<AppearanceScope> createState() => _AppearanceScopeState();
}

class _AppearanceScopeState extends ConsumerState<AppearanceScope>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppColors.dark = _wantsDark(ref.read(themeChoiceProvider));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() => _apply(ref.read(themeChoiceProvider));

  static bool _wantsDark(ThemeMode choice) => switch (choice) {
    ThemeMode.dark => true,
    ThemeMode.light => false,
    ThemeMode.system =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark,
  };

  void _apply(ThemeMode choice) {
    final bool dark = _wantsDark(choice);
    if (dark == AppColors.dark || !mounted) {
      return;
    }
    AppColors.dark = dark;
    // `const` widgets do not rebuild on their own, so mark every one of them.
    void repaint(Element element) {
      element.markNeedsBuild();
      element.visitChildren(repaint);
    }

    setState(() {});
    (context as Element).visitChildren(repaint);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ThemeMode>(
      themeChoiceProvider,
      (ThemeMode? _, ThemeMode next) => _apply(next),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.systemBars,
      child: Builder(builder: widget.builder),
    );
  }
}

/// Settings row: ফোনের মতো / লাইট / ডার্ক.
class ThemeChoiceTile extends ConsumerWidget {
  const ThemeChoiceTile({required this.isBengali, super.key});

  final bool isBengali;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeMode choice = ref.watch(themeChoiceProvider);
    final Map<ThemeMode, String> names = <ThemeMode, String>{
      ThemeMode.system: isBengali ? 'ফোনের মতো' : 'Like phone',
      ThemeMode.light: isBengali ? 'লাইট' : 'Light',
      ThemeMode.dark: isBengali ? 'ডার্ক' : 'Dark',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.purpleSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.dark_mode_outlined,
                  color: AppColors.purpleText,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  isBengali ? 'থিম' : 'Theme',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SegmentedButton<ThemeMode>(
            key: const Key('settings_theme_choice'),
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              selectedBackgroundColor: AppColors.brandFill,
              selectedForegroundColor: Colors.white,
              foregroundColor: AppColors.textPrimary,
              side: BorderSide(color: AppColors.borderSubtle),
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              textStyle: const TextStyle(
                fontFamily: 'NotoSansBengali',
                fontSize: AppText.label,
                fontWeight: FontWeight.w600,
              ),
            ),
            segments: <ButtonSegment<ThemeMode>>[
              for (final MapEntry<ThemeMode, String> e in names.entries)
                ButtonSegment<ThemeMode>(value: e.key, label: Text(e.value)),
            ],
            selected: <ThemeMode>{choice},
            onSelectionChanged: (Set<ThemeMode> s) =>
                ref.read(themeChoiceProvider.notifier).choose(s.first),
          ),
        ],
      ),
    );
  }
}
