import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/offline/offline_store.dart';
import '../account/presentation/account_providers.dart';
import '../cards/presentation/cards_providers.dart';
import '../claims/presentation/claims_providers.dart';
import '../home/presentation/home_providers.dart';
import '../household/presentation/household_providers.dart';
import '../items/domain/items.dart';
import '../items/presentation/items_providers.dart';
import '../maintenance/presentation/maintenance_providers.dart';
import '../vault/presentation/vault_providers.dart';

/// Fills the offline copy ahead of time, so screens someone hasn't opened
/// lately still work without a connection. Reading through the repositories
/// means the API client saves each answer exactly as the screens ask for it.
class OfflineSync {
  OfflineSync(this._ref);
  final Ref _ref;

  static const every = Duration(hours: 6);

  /// What the sync is doing right now, for the Offline access screen.
  final status = ValueNotifier<String?>(null);
  bool get running => status.value != null;

  Future<void> run({bool force = false}) async {
    final store = _ref.read(offlineStoreProvider);
    if (!store.active || running) return;
    final last = store.syncedAt;
    if (!force && last != null && DateTime.now().difference(last) < every) return;
    status.value = 'Saving your items…';
    try {
      Future<void> quietly(Future<Object?> Function() f) async {
        try {
          await f();
        } catch (_) {}
      }

      // One section failing (say, households on a plan without them) mustn't
      // stop the rest from being saved.
      Future<List<T>> listOf<T>(Future<List<T>> Function() f) async {
        try {
          return await f();
        } catch (_) {
          return <T>[];
        }
      }

      await quietly(() => _ref.read(accountRepositoryProvider).me());
      final itemsRepo = _ref.read(itemsRepositoryProvider);
      final items = await listOf(() => itemsRepo.list(const ItemQuery()));
      await quietly(() => itemsRepo.categories());
      await _inBatches(items.map((i) => i.id).toList(), (id) => quietly(() => itemsRepo.detail(id)));
      await quietly(() => _ref.read(actionCenterRepositoryProvider).load());
      await quietly(() => _ref.read(maintenanceRepositoryProvider).tasks());

      status.value = 'Saving claims and cards…';
      final claimsRepo = _ref.read(claimsRepositoryProvider);
      final claims = await listOf(claimsRepo.list);
      await _inBatches(claims.map((c) => c.id).toList(), (id) => quietly(() => claimsRepo.get(id)));
      await quietly(() => claimsRepo.outcomes());
      await quietly(() => claimsRepo.outcomeSummary());
      await quietly(() => _ref.read(cardsRepositoryProvider).list());
      await quietly(() => _ref.read(cardsRepositoryProvider).benefits());
      final houseRepo = _ref.read(householdRepositoryProvider);
      final houses = await listOf(houseRepo.list);
      for (final w in houses) {
        await quietly(() => houseRepo.get(w.id));
      }

      final vaultRepo = _ref.read(vaultRepositoryProvider);
      final docs = await listOf(() => vaultRepo.list());
      status.value = 'Saving document details…';
      await _inBatches(docs.map((d) => d.id).toList(), (id) async {
        await quietly(() => vaultRepo.get(id));
        await quietly(() => vaultRepo.impact(id));
      });
      if (store.keepFiles) {
        final ready = docs.where((d) => !d.held && d.state == 'ready').toList();
        var done = 0;
        for (final d in ready) {
          done++;
          status.value = 'Saving receipts and documents ($done of ${ready.length})…';
          final target = await store.fileTarget(d.id);
          if (await target.exists() && (d.size == null || await target.length() == d.size)) continue;
          await quietly(() async {
            final url = await vaultRepo.url(d.id, download: true);
            final tmp = File('${target.path}.part');
            await Dio().download(url, tmp.path);
            await tmp.rename(target.path);
            return null;
          });
        }
        // Files deleted from the vault leave the device too.
        await store.removeFilesExcept(ready.map((d) => d.id).toSet());
      }
      await store.markSynced();
    } catch (_) {
      // Offline or a server hiccup: try again on the next chance.
    } finally {
      status.value = null;
    }
  }

  Future<void> _inBatches(List<String> ids, Future<void> Function(String) f) async {
    for (var i = 0; i < ids.length; i += 4) {
      await Future.wait(ids.skip(i).take(4).map(f));
    }
  }
}

final offlineSyncProvider = Provider<OfflineSync>((ref) => OfflineSync(ref));
