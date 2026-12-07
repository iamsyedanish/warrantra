import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../auth/presentation/session_controller.dart';
import '../data/recalls_repository_impl.dart';
import '../domain/recalls.dart';

final recallsRepositoryProvider = Provider<RecallsRepository>((ref) => RecallsRepositoryImpl(ref.watch(apiClientProvider)));

/// Recalls that may affect one item (open or confirmed).
final itemRecallsProvider = FutureProvider.autoDispose.family<List<RecallMatch>, String>((ref, itemId) {
  ref.watch(sessionEpochProvider);
  return ref.watch(recallsRepositoryProvider).list(itemId: itemId);
});

final recallMatchProvider = FutureProvider.autoDispose.family<RecallMatch, String>((ref, id) {
  ref.watch(sessionEpochProvider);
  return ref.watch(recallsRepositoryProvider).get(id);
});
