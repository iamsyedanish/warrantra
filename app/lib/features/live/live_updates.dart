import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:realtime_client/realtime_client.dart';

import '../../core/config/app_config.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/secure_store.dart';
import '../account/presentation/account_providers.dart';
import '../auth/presentation/session_controller.dart';
import '../capture/presentation/capture_providers.dart';
import '../cards/presentation/cards_providers.dart';
import '../claims/presentation/claims_providers.dart';
import '../home/presentation/home_providers.dart';
import '../household/presentation/household_providers.dart';
import '../items/presentation/items_providers.dart';
import '../maintenance/presentation/maintenance_providers.dart';
import '../settings/presentation/settings_providers.dart';
import '../vault/presentation/vault_providers.dart';

/// Live updates: listens to Supabase Realtime for changes to the signed-in
/// person's data (row-level security decides what they receive) and reloads
/// the screens that show it. Changes made on another phone, by a household
/// member, or by the server (a finished receipt read, a reminder) appear
/// without pulling to refresh.
///
/// Events are only a nudge to reload through the API; their contents are not
/// used. A burst of changes is gathered into one reload.
class LiveUpdates with WidgetsBindingObserver {
  LiveUpdates(this._ref);
  final Ref _ref;

  static const _prefKey = 'live_updates_v1';
  static const _tables = [
    'items', 'warranties', 'return_windows', 'registrations', 'claims', 'outcomes', 'attachments', 'item_attachments',
    'maintenance_tasks', 'service_records', 'payment_cards', 'workspace_items', 'workspace_members', 'capture_drafts',
    'entitlements', 'profiles',
  ];

  /// Whether the connection is up, for the small status line in Settings.
  final connected = ValueNotifier<bool>(false);

  RealtimeClient? _client;
  Timer? _debounce, _tokenTimer;
  final _pending = <String>{};
  bool _observing = false, _inBackground = false, _missedWhileAway = false;

  bool get enabled {
    try {
      return _ref.read(sharedPrefsProvider).getBool(_prefKey) ?? true;
    } catch (_) {
      return false;
    }
  }

  /// Bumped when the switch changes, so Settings redraws.
  final changes = ValueNotifier<int>(0);

  Future<void> setEnabled(bool on) async {
    await _ref.read(sharedPrefsProvider).setBool(_prefKey, on);
    changes.value++;
    on ? await start() : await stop();
  }

  Future<void> start() async {
    if (!AppConfig.liveUpdatesConfigured || !enabled || _client != null) return;
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    final store = _ref.read(secureStoreProvider);
    final client = _client = RealtimeClient(
      '${AppConfig.supabaseUrl.replaceFirst('https://', 'wss://')}/realtime/v1',
      params: {'apikey': AppConfig.supabaseAnonKey},
      customAccessToken: store.accessToken,
    );
    await client.setAuth(null);
    var channel = client.channel('warrantra-live');
    for (final t in _tables) {
      channel = channel.onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: t, callback: (_) => _changed(t));
    }
    channel.subscribe((status, error) {
      if (kDebugMode) debugPrint('live status: $status ${error ?? ''}');
      connected.value = status == RealtimeSubscribeStatus.subscribed;
    });
    // Access tokens last an hour: refresh before they lapse and hand the new
    // one to the open connection.
    _tokenTimer = Timer.periodic(const Duration(minutes: 4), (_) => _keepTokenFresh());
  }

  Future<void> stop() async {
    _tokenTimer?.cancel();
    _debounce?.cancel();
    _pending.clear();
    connected.value = false;
    final client = _client;
    _client = null;
    if (client != null) {
      await client.removeAllChannels();
      await client.disconnect();
    }
  }

  Future<void> _keepTokenFresh() async {
    final client = _client;
    if (client == null) return;
    final token = await _ref.read(secureStoreProvider).accessToken();
    final exp = _expiry(token);
    if (exp != null && exp.difference(DateTime.now()) < const Duration(minutes: 8)) {
      await _ref.read(apiClientProvider).refreshSession();
    }
    await client.setAuth(await _ref.read(secureStoreProvider).accessToken());
  }

  static DateTime? _expiry(String? jwt) {
    try {
      final part = jwt!.split('.')[1];
      final json = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(part)))) as Map<String, dynamic>;
      return DateTime.fromMillisecondsSinceEpoch((json['exp'] as int) * 1000);
    } catch (_) {
      return null;
    }
  }

  void _changed(String table) {
    if (kDebugMode) debugPrint('live update: $table');
    if (_inBackground) {
      _missedWhileAway = true;
      return;
    }
    _pending.add(table);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _reload);
  }

  /// Reloads every screen's data (after reconnecting or sending changes).
  void reloadAll() {
    _pending.addAll(_tables);
    _reload();
  }

  void _reload() {
    final t = Set.of(_pending);
    _pending.clear();
    bool any(List<String> names) => names.any(t.contains);
    final r = _ref;
    if (any(['items', 'warranties', 'return_windows', 'registrations', 'item_attachments', 'workspace_items'])) {
      r.invalidate(itemsListProvider);
      r.invalidate(recentItemsProvider);
      r.invalidate(itemDetailProvider);
      r.invalidate(actionCenterProvider);
      r.invalidate(annualProvider);
    }
    if (any(['claims', 'outcomes'])) {
      r.invalidate(claimsProvider);
      r.invalidate(claimProvider);
      r.invalidate(outcomesProvider);
      r.invalidate(outcomeSummaryProvider);
      r.invalidate(itemDetailProvider);
      r.invalidate(actionCenterProvider);
    }
    if (any(['attachments', 'item_attachments'])) {
      r.invalidate(vaultProvider);
      r.invalidate(vaultDocProvider);
      r.invalidate(docImpactProvider);
    }
    if (any(['maintenance_tasks', 'service_records'])) {
      r.invalidate(tasksProvider);
      r.invalidate(serviceRecordsProvider);
      r.invalidate(actionCenterProvider);
    }
    if (any(['payment_cards'])) r.invalidate(paymentCardsProvider);
    if (any(['workspace_items', 'workspace_members'])) {
      r.invalidate(workspacesProvider);
      r.invalidate(workspaceProvider);
    }
    if (any(['capture_drafts'])) {
      r.invalidate(captureDraftsProvider);
      // A forwarded email creates a draft, so its "Recent" list changes too.
      r.invalidate(inboundLogProvider);
    }
    // Plan, usage and profile: items and files count towards usage too.
    if (any(['entitlements', 'profiles', 'items', 'attachments'])) r.invalidate(meProvider);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _inBackground = true;
    } else if (state == AppLifecycleState.resumed) {
      _inBackground = false;
      unawaited(_keepTokenFresh());
      if (_missedWhileAway) {
        _missedWhileAway = false;
        _pending.addAll(_tables);
        _reload();
      }
    }
  }
}

final liveUpdatesProvider = Provider<LiveUpdates>((ref) {
  final live = LiveUpdates(ref);
  // Connect while signed in; drop the connection on sign-out.
  ref.listen<SessionStatus>(sessionProvider, (_, s) => s == SessionStatus.signedIn ? live.start() : live.stop(), fireImmediately: true);
  ref.onDispose(live.stop);
  return live;
});
