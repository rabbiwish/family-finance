import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'share_intent_service.dart';
import 'shared_payment_review_sheet.dart';

/// Listens for incoming Android Share Sheet intents (bKash, Nagad, BRAC,
/// Pubali, UCB, Gallery screenshots or shared text) and opens the Option 1
/// [SharedPaymentReviewSheet] automatically.
class ShareIntentHost extends ConsumerStatefulWidget {
  const ShareIntentHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ShareIntentHost> createState() => _ShareIntentHostState();
}

class _ShareIntentHostState extends ConsumerState<ShareIntentHost> {
  StreamSubscription<SharedCapturePayload>? _sub;
  bool _sheetOpen = false;

  @override
  void initState() {
    super.initState();
    _sub = ShareIntentService.stream.listen(_handlePayload);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final SharedCapturePayload? initial =
          await ShareIntentService.initAndConsumeInitial();
      if (initial != null && mounted) {
        await _handlePayload(initial);
      }
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  Future<void> _handlePayload(SharedCapturePayload payload) async {
    if (!mounted || !payload.isValid || _sheetOpen) return;
    _sheetOpen = true;
    try {
      await showSharedPaymentReviewSheet(context, payload: payload);
    } finally {
      _sheetOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
