import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../notifications/push_notification_service.dart';
import '../onboarding/onboarding_repository.dart';
import 'receipt_models.dart';

class ReceiptRepository {
  ReceiptRepository(this._client);

  final SupabaseClient? _client;
  static const Uuid _uuid = Uuid();
  static const String bucketName = 'receipts';

  final List<EntryReceipt> _demoReceipts = <EntryReceipt>[];
  final Map<String, String> _signedUrlCache = <String, String>{};

  Future<List<EntryReceipt>> fetchReceipts(String familyId) async {
    if (_client == null) {
      return List<EntryReceipt>.unmodifiable(_demoReceipts);
    }
    final List<dynamic> rows = await _client
        .from('entry_receipts')
        .select()
        .eq('family_id', familyId)
        .order('entry_date', ascending: false)
        .order('created_at', ascending: false);

    return rows
        .map(
          (dynamic r) =>
              EntryReceipt.fromJson(Map<String, dynamic>.from(r as Map)),
        )
        .toList(growable: false);
  }

  Future<EntryReceipt> uploadAndSaveReceipt({
    required String familyId,
    String? entryId,
    required Uint8List imageBytes,
    String? merchantName,
    required int amountPaisa,
    required DateTime entryDate,
    int? warrantyMonths,
    String? note,
  }) async {
    final DateTime? expiresOn =
        (warrantyMonths != null && warrantyMonths > 0)
            ? computeWarrantyExpiry(entryDate, warrantyMonths)
            : null;
    final String fileId = _uuid.v4();
    final String storagePath = '$familyId/$fileId.jpg';
    final String? cleanMerchant =
        (merchantName != null && merchantName.trim().isNotEmpty)
            ? merchantName.trim()
            : null;
    final String? cleanNote =
        (note != null && note.trim().isNotEmpty) ? note.trim() : null;

    if (_client == null) {
      final EntryReceipt created = EntryReceipt(
        id: fileId,
        familyId: familyId,
        entryId: entryId,
        storagePath: storagePath,
        merchantName: cleanMerchant,
        amountPaisa: amountPaisa,
        entryDate: DateTime(entryDate.year, entryDate.month, entryDate.day),
        warrantyMonths:
            (warrantyMonths != null && warrantyMonths > 0) ? warrantyMonths : null,
        warrantyExpiresOn: expiresOn,
        note: cleanNote,
        createdBy: 'demo-user-head',
        localBytes: imageBytes,
      );
      _demoReceipts.insert(0, created);
      return created;
    }

    await _client.storage.from(bucketName).uploadBinary(
          storagePath,
          imageBytes,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: false,
          ),
        );

    final String isoDate =
        '${entryDate.year.toString().padLeft(4, '0')}-'
        '${entryDate.month.toString().padLeft(2, '0')}-'
        '${entryDate.day.toString().padLeft(2, '0')}';
    final String? isoExpiry = expiresOn == null
        ? null
        : '${expiresOn.year.toString().padLeft(4, '0')}-'
            '${expiresOn.month.toString().padLeft(2, '0')}-'
            '${expiresOn.day.toString().padLeft(2, '0')}';

    final String userId = _client.auth.currentUser?.id ?? '';
    final Map<String, dynamic> row = await _client
        .from('entry_receipts')
        .insert(<String, dynamic>{
          'family_id': familyId,
          'entry_id': entryId,
          'storage_path': storagePath,
          'merchant_name': cleanMerchant,
          'amount_paisa': amountPaisa,
          'entry_date': isoDate,
          'warranty_months': (warrantyMonths != null && warrantyMonths > 0)
              ? warrantyMonths
              : null,
          'warranty_expires_on': isoExpiry,
          'note': cleanNote,
          'created_by': userId,
        })
        .select()
        .single();
    return EntryReceipt.fromJson(row);
  }

  Future<String?> getSignedUrl(String storagePath) async {
    if (_client == null || storagePath.isEmpty) return null;
    if (_signedUrlCache.containsKey(storagePath)) {
      return _signedUrlCache[storagePath];
    }
    try {
      final String url =
          await _client.storage.from(bucketName).createSignedUrl(storagePath, 3600);
      _signedUrlCache[storagePath] = url;
      return url;
    } catch (_) {
      return null;
    }
  }

  Future<void> deleteReceipt(EntryReceipt receipt) async {
    if (_client == null) {
      _demoReceipts.removeWhere((EntryReceipt r) => r.id == receipt.id);
      return;
    }
    try {
      await _client.storage.from(bucketName).remove(<String>[receipt.storagePath]);
    } catch (_) {
      // Best-effort storage cleanup.
    }
    await _client.from('entry_receipts').delete().eq('id', receipt.id);
    _signedUrlCache.remove(receipt.storagePath);
  }
}

final Provider<ReceiptRepository> receiptRepositoryProvider =
    Provider<ReceiptRepository>((Ref ref) {
  return ReceiptRepository(ref.watch(supabaseClientProvider));
});

final FutureProvider<List<EntryReceipt>> familyReceiptsProvider =
    FutureProvider<List<EntryReceipt>>((Ref ref) async {
  final ActiveFamilyContext? membership =
      await ref.watch(currentMembershipProvider.future);
  if (membership == null) {
    return const <EntryReceipt>[];
  }
  final List<EntryReceipt> receipts =
      await ref.watch(receiptRepositoryProvider).fetchReceipts(membership.family.id);

  // Best-effort local notification sync on Android for upcoming warranty expiry.
  final AppLocale locale = ref.read(appLocaleProvider);
  final bool bn = locale == AppLocale.bn;
  final List<({DateTime date, String title, String body})> reminders =
      <({DateTime date, String title, String body})>[];

  for (final EntryReceipt r in receipts) {
    final DateTime? exp = r.warrantyExpiresOn;
    if (exp == null) continue;
    final String label = (r.merchantName?.trim().isNotEmpty == true)
        ? r.merchantName!.trim()
        : (r.note?.trim().isNotEmpty == true
            ? r.note!.trim()
            : (bn ? 'ওয়ারেন্টি রিসিট' : 'Warranty receipt'));

    reminders.add((
      date: exp.subtract(const Duration(days: 30)),
      title: bn ? 'ওয়ারেন্টি মেয়াদ আসন্ন: $label' : 'Warranty expiring soon: $label',
      body: bn
          ? '$label-এর ওয়ারেন্টি ৩০ দিন পর শেষ হবে। রিসিট ভল্টে ছবি সংরক্ষিত আছে।'
          : 'Warranty for $label expires in 30 days. Receipt is saved in your vault.',
    ));
    reminders.add((
      date: exp.subtract(const Duration(days: 1)),
      title: bn ? 'আগামীকাল ওয়ারেন্টি শেষ: $label' : 'Warranty expires tomorrow: $label',
      body: bn
          ? '$label-এর ওয়ারেন্টি আগামীকাল শেষ হচ্ছে!'
          : 'Warranty for $label expires tomorrow!',
    ));
  }

  unawaited(
    ref
        .read(pushNotificationServiceProvider)
        .scheduleWarrantyReminders(reminders),
  );

  return receipts;
});
