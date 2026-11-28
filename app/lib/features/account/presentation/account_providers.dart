import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/offline/offline_store.dart';
import '../../offline/offline_sync.dart';
import '../../auth/presentation/session_controller.dart';
import '../data/account_repository_impl.dart';
import '../domain/account.dart';

final accountRepositoryProvider = Provider<AccountRepository>((ref) => AccountRepositoryImpl(ref.watch(apiClientProvider)));

/// The signed-in user's profile, plan and usage. Rebuilt on every session change.
final meProvider = FutureProvider<Me>((ref) async {
  ref.watch(sessionEpochProvider);
  final me = await ref.watch(accountRepositoryProvider).me();
  // Keep Pro offline access in step with the plan the server just confirmed
  // (not when this came from the saved copy), then top the copy up.
  final store = ref.read(offlineStoreProvider);
  if (!store.wasServedFromCopy('/me')) {
    await store.confirmPlan(userId: me.profile.id, isPro: me.plan.isPro);
    unawaited(ref.read(offlineSyncProvider).run());
  }
  return me;
});

final offerProvider = FutureProvider<PriceOffer>((ref) {
  ref.watch(sessionEpochProvider);
  return ref.watch(accountRepositoryProvider).offer();
});

/// Human-readable plan usage lines shared by Settings, Plan and Items.
extension UsageText on Me {
  String get itemsLine => '${usage.itemsUsed} of ${usage.itemsLimit} items';
  String get aiLine => usage.aiPeriod == 'lifetime'
      ? '${usage.aiLeft} of ${usage.aiLimit} trial AI reads left'
      : '${usage.aiLeft} of ${usage.aiLimit} AI reads left this month';
}
