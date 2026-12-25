import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/config/app_config.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/display.dart';
import '../../../core/widgets/inputs.dart';
import '../../../core/widgets/scaffold.dart';
import '../../account/presentation/account_providers.dart';
import '../../../core/errors/failure.dart';
import '../domain/household.dart';
import 'household_providers.dart';
import '../../guide/guide_spotlight.dart';
import 'package:warrantra/core/l10n/text.dart';
import 'package:warrantra/core/l10n/l10n.dart';

Future<String?> _ask(BuildContext context, String title, String label, {String? hint, TextInputType? type, String? Function(String)? validate, String? initial}) {
  final c = TextEditingController(text: initial);
  String? error;
  // Stay open with an inline error on empty input instead of closing silently.
  return showWSheet<String>(context, builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: ctx.t.titleLarge),
          const SizedBox(height: 10),
          WField(
            label: label,
            controller: c,
            hint: hint,
            keyboardType: type,
            error: error,
            onChanged: (_) => error != null ? set(() => error = null) : null,
          ),
          WButton('Continue', onPressed: () {
            final v = c.text.trim();
            final problem = v.isEmpty ? 'Enter ${'AEIOU'.contains(label[0]) ? 'an' : 'a'} ${label.toLowerCase()} to continue.' : validate?.call(v);
            if (problem != null) return set(() => error = problem);
            Navigator.pop(ctx, v);
          }),
        ]),
      ));
}

String roleLabel(String r) => switch (r) { 'owner' => 'Owner', 'admin' => 'Admin', 'editor' => 'Adds and edits', 'viewer' => 'Views only', _ => titleCase(r) };

class HouseholdScreen extends ConsumerWidget {
  const HouseholdScreen({super.key, this.shareItemId, this.kind = 'household'});
  final String? shareItemId;
  final String kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.w;
    final list = ref.watch(workspacesProvider);
    final me = ref.watch(meProvider).value;
    return WScreen(
      title: kind == 'business' ? 'Properties' : 'Household',
      actions: [
        TextButton(onPressed: () async {
          final t = await _ask(context, 'Join with an invitation code', 'Invitation code');
          if (t == null) return;
          try {
            await ref.read(householdRepositoryProvider).acceptInvite(t);
            ref.invalidate(workspacesProvider);
            if (context.mounted) showToast(context, 'You’ve joined. Shared items will appear here.');
          } catch (e) {
            if (context.mounted) showToast(context, _joinError(e));
          }
        }, child: const Text('Join with code')),
      ],
      children: [
        AsyncBody<List<Workspace>>(
          value: list,
          onRetry: () => ref.invalidate(workspacesProvider),
          data: (all) {
            final ws = all.where((w) => w.kind == kind).toList();
            if (ws.isEmpty) {
              // Households come with Pro; property portfolios are a separate
              // Business pilot that Pro alone doesn't unlock (the server checks).
              final business = kind == 'business';
              final allowed = business ? me?.plan.code == 'business_pilot' : (me?.plan.workspaces ?? false);
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                WEmpty(
                  icon: kind == 'business' ? PhosphorIconsRegular.buildings : PhosphorIconsRegular.usersThree,
                  title: kind == 'business' ? 'Track assets across properties' : 'Share a household vault',
                  message: kind == 'business'
                      ? 'A pilot for landlords and property operators: assets by location, service history and evidence. It is a separate Business pilot, not part of Pro.'
                      : 'Move items into a shared vault so household members see their receipts and coverage. Items you keep private stay private.',
                  action: WButton(
                      allowed ? 'Create ${business ? 'portfolio' : 'household'}' : (business ? 'Ask to join the pilot' : 'Available with Pro'),
                      expand: false, onPressed: () async {
                    if (!allowed) {
                      context.push(business ? '/settings/support' : '/settings/paywall');
                      return;
                    }
                    final name = await _ask(context, 'Name it', 'Name', hint: kind == 'business' ? 'e.g. Rivera Rentals' : 'e.g. Rivera home');
                    if (name == null) return;
                    try {
                      await ref.read(householdRepositoryProvider).create(kind: kind, name: name);
                      final _ = await ref.refresh(workspacesProvider.future);
                    } catch (e) {
                      if (context.mounted) showFailure(context, e);
                    }
                  }),
                ),
              ]);
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final w in ws) _WorkspaceView(id: w.id, shareItemId: shareItemId, myId: me?.profile.id, myName: me?.profile.name)]);
          },
        ),
        const SizedBox(height: 10),
        Text(
            kind == 'business'
                ? 'Each location keeps its own assets, service history and evidence. Team members get their own reminders.'
                : 'Each member gets their own reminders. Items shared here keep their receipts and coverage.',
            style: TextStyle(fontSize: 12.5, color: c.textSubtle)),
      ],
    );
  }
}

class _WorkspaceView extends ConsumerWidget {
  const _WorkspaceView({required this.id, this.shareItemId, this.myId, this.myName});
  final String id;
  final String? shareItemId, myId;

  /// Shown for your own row when your profile has no display name.
  final String? myName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.w;
    final ws = ref.watch(workspaceProvider(id));
    final repo = ref.read(householdRepositoryProvider);
    Future<void> act(Future<void> Function() f, String done) async {
      try {
        await f();
        ref.invalidate(workspacesProvider);
        // Wait for the fresh copy so the list already matches the toast.
        final _ = await ref.refresh(workspaceProvider(id).future);
        if (context.mounted) showToast(context, done);
      } catch (e) {
        if (context.mounted) showFailure(context, e);
      }
    }

    return AsyncBody<Workspace>(
      value: ws,
      data: (w) {
        final mine = w.ownerId == myId;
        final myRole = w.members.where((m) => m.userId == myId).firstOrNull?.role;
        final isAdmin = mine || myRole == 'owner' || myRole == 'admin';
        // Matches the database rule: the person who shared it, or an owner/admin.
        bool canRemove(SharedItem i) => isAdmin || (i.sharedBy != null && i.sharedBy == myId);
        Future<void> remove(SharedItem i) async {
          final ok = await confirmDialog(
            context,
            title: 'Remove from ${w.name}?',
            message: '${i.name} stops being shared. Nothing is deleted: it stays in its owner\'s items with its receipts and coverage, and other members lose access.',
            confirm: 'Remove',
            destructive: true,
          );
          if (ok) await act(() => repo.unshareItem(w.id, i.itemId), 'Removed from ${w.name}');
        }

        Widget sharedRow(SharedItem i) => WListRow(
              icon: PhosphorIconsRegular.package,
              title: i.name,
              subtitle: [i.brand, i.model].whereType<String>().join(' · '),
              onTap: () => context.push('/items/${i.itemId}'),
              trailing: canRemove(i)
                  ? IconButton(
                      icon: Icon(PhosphorIconsRegular.minusCircle, size: 20, color: c.textMuted),
                      tooltip: tr('Remove from ${w.name}'),
                      onPressed: () => remove(i),
                    )
                  : null,
            );
        final alreadyShared = shareItemId != null && w.items.any((i) => i.itemId == shareItemId);
        final byLoc = <String?, List<SharedItem>>{};
        for (final i in w.items) {
          byLoc.putIfAbsent(i.locationId, () => []).add(i);
        }
        final business = w.kind == 'business';
        Future<void> renamePortfolio() async {
          final n = await _ask(context, 'Rename portfolio', 'Name', initial: w.name);
          if (n != null && n != w.name) await act(() => repo.updateWorkspace(w.id, name: n), 'Renamed to $n');
        }

        Future<void> deletePortfolio() async {
          final ok = await confirmDialog(context,
              title: 'Delete ${w.name}?',
              message: "The portfolio, its locations and member access go away. Everyone's items stay in their own accounts with their receipts and coverage.",
              confirm: 'Delete portfolio',
              destructive: true);
          if (!ok) return;
          try {
            await repo.updateWorkspace(w.id, archived: true);
            final _ = await ref.refresh(workspacesProvider.future);
            if (context.mounted) showToast(context, '${w.name} deleted');
          } catch (e) {
            if (context.mounted) showFailure(context, e);
          }
        }

        Future<void> renameLocation(Location l) async {
          final n = await _ask(context, 'Rename location', 'Name', initial: l.name);
          if (n != null && n != l.name) await act(() => repo.updateLocation(w.id, l.id, name: n), 'Renamed to $n');
        }

        Future<void> removeLocation(Location l) async {
          final count = (byLoc[l.id] ?? const []).length;
          final ok = await confirmDialog(context,
              title: 'Remove ${l.name}?',
              message: count == 0
                  ? 'The location is removed from ${w.name}.'
                  : '${count == 1 ? 'Its item stays' : 'Its $count items stay'} in ${w.name} under "Not at a location". Nothing is deleted.',
              confirm: 'Remove',
              destructive: true);
          if (ok) await act(() => repo.updateLocation(w.id, l.id, archived: true), '${l.name} removed');
        }

        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(w.name, style: context.t.headlineSmall)),
            if (business && isAdmin)
              PopupMenuButton<String>(
                tooltip: tr('Portfolio options'),
                icon: Icon(PhosphorIconsRegular.dotsThreeVertical, color: c.text),
                onSelected: (v) => v == 'rename' ? renamePortfolio() : deletePortfolio(),
                itemBuilder: (ctx) => [
                  wMenuItem(ctx, 'rename', PhosphorIconsRegular.pencilSimple, 'Rename portfolio'),
                  const PopupMenuDivider(),
                  wMenuItem(ctx, 'delete', PhosphorIconsRegular.trash, 'Delete portfolio', danger: true),
                ],
              ),
          ]),
          Text('${w.items.length} ${w.kind == 'business' ? '' : 'shared '}item${w.items.length == 1 ? '' : 's'}${w.kind == 'business' ? ' · ${w.locations.length} location${w.locations.length == 1 ? '' : 's'}' : ''}', style: TextStyle(color: c.textMuted)),
          if (shareItemId != null) ...[
            const SizedBox(height: 12),
            if (alreadyShared)
              Builder(builder: (_) {
                final shared = w.items.firstWhere((i) => i.itemId == shareItemId);
                return canRemove(shared)
                    ? WButton.secondary(w.kind == 'business' ? 'Remove from ${w.name}' : 'Stop sharing here', icon: PhosphorIconsRegular.minusCircle, onPressed: () => remove(shared))
                    : const WButton('Already shared here', icon: PhosphorIconsRegular.shareNetwork, onPressed: null);
              })
            else if (w.kind == 'business') ...[
              // Pick the property it belongs to; it can also sit in the portfolio without one.
              Text('Add this item to', style: TextStyle(color: c.textMuted)),
              const SizedBox(height: 8),
              for (final l in w.locations) ...[
                WButton.secondary(l.name, icon: PhosphorIconsRegular.mapPin,
                    onPressed: () => act(() => repo.shareItem(w.id, shareItemId!, locationId: l.id), 'Added to ${l.name}')),
                const SizedBox(height: 8),
              ],
              WButton(w.locations.isEmpty ? 'Add to ${w.name}' : 'No specific location',
                  icon: PhosphorIconsRegular.buildings, onPressed: () => act(() => repo.shareItem(w.id, shareItemId!), 'Added to ${w.name}')),
              if (w.locations.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Add a location below to file items by property.', style: TextStyle(fontSize: 12.5, color: c.textSubtle)),
                ),
            ] else
              WButton('Share this item here', icon: PhosphorIconsRegular.shareNetwork, onPressed: () => act(() => repo.shareItem(w.id, shareItemId!), 'Shared with ${w.name}')),
          ],
          const WSectionHeader('Members'),
          for (final m in w.members.where((m) => m.state != 'revoked'))
            WListRow(
              leading: WAvatar((m.userId == myId ? (m.name ?? myName) : m.name) ?? '?', size: 36),
              title: '${(m.userId == myId ? (m.name ?? myName) : m.name) ?? tr('Member')}${m.userId == myId ? ' ${tr('(you)')}' : ''}',
              subtitle: '${roleLabel(m.role)}${m.joinedAt == null ? '' : ' · joined ${fmtDate(m.joinedAt)}'}',
              caret: false,
              trailing: mine && m.userId != myId
                  ? TextButton(
                      onPressed: () async {
                        final ok = await confirmDialog(context, title: 'Remove ${m.name ?? 'this member'}?', message: "They lose access to shared items. Their own items aren't affected.", confirm: 'Remove', destructive: true);
                        if (ok) await act(() => repo.updateMember(w.id, m.userId, {'state': 'revoked'}), 'Member removed');
                      },
                      child: const Text('Remove'))
                  : null,
            ),
          if (mine)
            WButton.secondary('Invite a member', icon: PhosphorIconsRegular.userPlus, onPressed: () async {
              final email = await _ask(context, 'Invite a member', 'Email', type: TextInputType.emailAddress,
                  validate: (v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v) ? null : 'Enter a valid email address.');
              if (email == null) return;
              try {
                final r = await repo.invite(w.id, email: email, role: 'editor');
                ref.invalidate(workspaceProvider(id));
                if (!context.mounted) return;
                if (r.code != null) {
                  await _showInviteCode(context, code: r.code!, email: email, household: w.name, mailSent: r.mailSent);
                } else {
                  showToast(context, 'Invitation sent');
                }
              } catch (e) {
                if (context.mounted) showFailure(context, e);
              }
            })
          else
            WButton.ghost('Leave', onPressed: () async {
              final ok = await confirmDialog(context,
                  title: 'Leave ${w.name}?',
                  message: "You lose access to everything shared here. Items you shared stay here for the others; remove them first if you want them back to yourself. You'll need a new invitation to rejoin.",
                  confirm: 'Leave',
                  destructive: true);
              if (ok) await act(() => repo.leave(w.id), 'You left ${w.name}');
            }),
          if (w.kind == 'business') ...[
            WSectionHeader('Locations', action: 'Add', actionIcon: PhosphorIconsRegular.plus, onAction: () async {
              final n = await _ask(context, 'Add a location', 'Name', hint: 'e.g. 12 Oak St, Unit 2');
              if (n != null) await act(() => repo.addLocation(w.id, name: n), 'Location added');
            }),
            if (w.locations.isEmpty) Text('No locations yet. Add each property or unit you manage.', style: TextStyle(color: c.textMuted)),
            for (final l in w.locations) ...[
              Row(children: [
                Icon(PhosphorIconsRegular.mapPin, size: 18, color: c.textMuted),
                const SizedBox(width: 6),
                Expanded(child: Text(l.name, style: TextStyle(fontWeight: FontWeight.w600, color: c.text))),
                Text('${(byLoc[l.id] ?? const []).length} item${(byLoc[l.id] ?? const []).length == 1 ? '' : 's'}', style: TextStyle(fontSize: 12.5, color: c.textMuted)),
                if (isAdmin)
                  PopupMenuButton<String>(
                    tooltip: tr('Location options'),
                    padding: EdgeInsets.zero,
                    icon: Icon(PhosphorIconsRegular.dotsThree, size: 20, color: c.textMuted),
                    onSelected: (v) => v == 'rename' ? renameLocation(l) : removeLocation(l),
                    itemBuilder: (ctx) => [
                      wMenuItem(ctx, 'rename', PhosphorIconsRegular.pencilSimple, 'Rename'),
                      wMenuItem(ctx, 'remove', PhosphorIconsRegular.minusCircle, 'Remove location', danger: true),
                    ],
                  ),
              ]),
              for (final i in byLoc[l.id] ?? const <SharedItem>[]) sharedRow(i),
              const SizedBox(height: 10),
            ],
          ],
          WSectionHeader(w.kind == 'business' ? 'Not at a location' : 'Shared items'),
          if (w.kind == 'business' ? (byLoc[null] ?? const []).isEmpty : w.items.isEmpty)
            Text(
                w.kind == 'business'
                    ? (w.items.isEmpty ? 'Nothing added yet. Open an item and choose "Add to a property".' : 'Every item is filed under a location.')
                    : 'Nothing shared yet. Open an item and choose "Share with household".',
                style: TextStyle(color: c.textMuted)),
          for (final i in w.kind == 'business' ? (byLoc[null] ?? const <SharedItem>[]) : w.items) sharedRow(i),
          const SizedBox(height: 16),
        ]);
      },
    );
  }
}

class EmailForwardingScreen extends ConsumerWidget {
  const EmailForwardingScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.w;
    final addr = ref.watch(forwardingProvider);
    final log = ref.watch(inboundLogProvider).value ?? const <InboundEmail>[];
    final me = ref.watch(meProvider).value;
    final repo = ref.read(householdRepositoryProvider);
    Future<void> rotate() async {
      try {
        await repo.rotateAddress();
        ref.invalidate(forwardingProvider);
      } catch (e) {
        if (context.mounted) showFailure(context, e);
      }
    }

    if (!AppConfig.emailForwardingLive) {
      return WScreen(title: 'Email forwarding', children: [
        WEmpty(
          icon: PhosphorIconsRegular.envelopeSimple,
          title: 'Coming soon',
          message: "You'll get a private address to forward e-receipts to. Each one becomes a draft you review. Until then, share a receipt PDF to Warrantra or upload it.",
        ),
      ]);
    }
    if (me != null && !me.plan.emailForwarding) {
      return WScreen(title: 'Email forwarding', children: [
        WEmpty(
          icon: PhosphorIconsRegular.envelopeSimple,
          title: 'Forward receipts by email',
          message: 'Pro gives you a private address. Each forward becomes a draft you review. We never read your inbox.',
          action: WButton('See Pro', expand: false, onPressed: () => context.push('/settings/paywall')),
        ),
      ]);
    }
    return WScreen(title: 'Email forwarding', children: [
      Text('Your forwarding address', style: context.t.titleLarge),
      const SizedBox(height: 4),
      Text(
        '1. Copy the address below.\n'
        '2. In your email app, forward a receipt with its PDF or photo attached.\n'
        '3. About a minute later it’s in Drafts as its own draft, and we’ll notify you.\n'
        'We only see emails you send to this address, never your inbox.',
        style: TextStyle(fontSize: 13.5, height: 1.5, color: c.textMuted),
      ),
      const SizedBox(height: 14),
      AsyncBody<ForwardingAddress?>(
        value: addr,
        data: (a) => a == null
            ? WButton('Create my address', onPressed: rotate)
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                // Long random addresses shrink to one line instead of breaking mid-word.
                GuideTarget(
                  id: 'forwarding.address',
                  child: WCard(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: SelectableText(a.address, maxLines: 1, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: c.text)),
                  ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: WButton('Copy', icon: PhosphorIconsRegular.copy, onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: a.address));
                    if (context.mounted) showToast(context, 'Copied');
                  })),
                  const SizedBox(width: 8),
                  Expanded(child: WButton.secondary('New address', icon: PhosphorIconsRegular.arrowsClockwise, onPressed: () async {
                    final ok = await confirmDialog(context, title: 'Get a new address?', message: 'The old address stops accepting email immediately.', confirm: 'New address');
                    if (ok) await rotate();
                  })),
                ]),
                WButton.ghost('Turn off forwarding', onPressed: () async {
                  await repo.disableAddress();
                  ref.invalidate(forwardingProvider);
                }),
              ]),
      ),
      if (me != null) ...[const SizedBox(height: 14), _ForwardingStorage(used: me.usage.storageUsed, limit: me.usage.storageLimit)],
      GuideTarget(id: 'forwarding.recent', child: WSectionHeader('Emails received', action: 'All drafts', onAction: () => context.push('/drafts'))),
      if (log.isEmpty) Text('Nothing received yet. Each email you forward shows here on its own line.', style: TextStyle(color: c.textMuted)),
      for (final e in log)
        WListRow(
          icon: _forwardOk(e) ? PhosphorIconsRegular.envelopeOpen : PhosphorIconsRegular.envelopeSimpleOpen,
          // One row per email: what it was, when it came, and where it went.
          title: _forwardOk(e) ? (e.draftTitle ?? 'Forwarded email') : _forwardProblem(e),
          subtitle: [
            'Received ${fmtDateTime(e.receivedAt)}',
            if (_forwardOk(e)) '${e.attachments} file${e.attachments == 1 ? '' : 's'}',
            if (_forwardOk(e)) _draftStatus(e.draftState),
          ].join(' · '),
          onTap: e.draftId == null || !_forwardOk(e) ? null : () => context.push('/drafts?open=${e.draftId}'),
        ),
      const SizedBox(height: 10),
      Text('Up to 5 PDF or photo attachments per email, 10 MB each, counted in your storage. Mail that fails the sender checks stores use (SPF/DKIM) is ignored, and so is anything without an attachment.', style: TextStyle(fontSize: 12.5, height: 1.4, color: c.textSubtle)),
    ]);
  }
}

/// How much room is left for forwarded files, so a big attachment isn't a surprise.
class _ForwardingStorage extends StatelessWidget {
  const _ForwardingStorage({required this.used, required this.limit});
  final int used, limit;
  @override
  Widget build(BuildContext context) {
    final c = context.w;
    final free = (limit - used).clamp(0, limit);
    final full = limit > 0 && free < 1024 * 1024; // under 1 MB left
    return WCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(PhosphorIconsRegular.hardDrives, size: 18, color: full ? c.danger : c.accent),
          const SizedBox(width: 8),
          Expanded(child: Text('${fmtBytes(free)} free for forwarded files', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: full ? c.danger : c.text))),
        ]),
        const SizedBox(height: 8),
        WProgressBar(limit == 0 ? 0 : (used / limit).clamp(0, 1).toDouble()),
        const SizedBox(height: 6),
        Text(
          full
              ? 'Your storage is full, so new attachments can’t be kept. Delete files in the Vault or upgrade.'
              : '${fmtBytes(used)} of ${fmtBytes(limit)} used. Each file can be up to 10 MB.',
          style: TextStyle(fontSize: 12.5, height: 1.35, color: c.textMuted),
        ),
      ]),
    );
  }
}

String _draftStatus(String? s) => switch (s) {
      'ready_for_review' || 'pending' => 'Waiting for you in Drafts',
      'processing' => 'Being read',
      'confirmed' || 'converted' => 'Saved as an item',
      'discarded' => 'Dismissed',
      'failed' => "Couldn't be read",
      _ => 'In Drafts',
    };

bool _forwardOk(InboundEmail e) => e.state == 'processed' || e.state == 'accepted';

/// Why a forwarded email wasn't kept, in plain words.
String _forwardProblem(InboundEmail e) => switch (e.reason ?? e.state) {
      'too_large' => 'Not saved · attachment over 10 MB',
      'storage_full' => 'Not saved · your storage is full',
      'daily_limit' => 'Not saved · daily limit of 30 emails reached',
      'plan_feature_unavailable' => 'Not saved · forwarding is a Pro feature',
      'sender_not_authenticated' => "Not saved · the sender couldn't be verified",
      'no_supported_attachments' || 'no_attachments' => 'Not saved · no PDF or photo attached',
      'same_message_id' || 'duplicate' => 'Already received',
      'received' => 'Received · processing',
      _ => "Not saved · the attachment couldn't be used",
    };

/// Plain-English reasons a join code didn't work.
String _joinError(Object e) {
  final code = e is Failure ? e.code : '';
  return switch (code) {
    'validation_failed' || 'invitation_invalid' || 'not_found' =>
      'That code didn’t work. Check you copied all of it, or ask for a new invite (codes last 7 days).',
    'invitation_email_mismatch' => 'This invite was sent to a different email. Sign in with the email it was sent to.',
    _ => e is Failure ? e.message : 'Something went wrong. Please try again.',
  };
}

/// After inviting: show the code so it can be sent any way the owner likes.
Future<void> _showInviteCode(BuildContext context, {required String code, required String email, required String household, required bool mailSent}) {
  final message = 'Join "$household" on Warrantra: open the app, go to Settings → Household → Join with code, and paste this code:\n\n$code\n\n'
      'Sign in with $email. The code lasts 7 days.';
  return showWSheet<void>(context, builder: (ctx) {
    final c = ctx.w;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Invite ready', style: ctx.t.titleLarge),
      const SizedBox(height: 6),
      Text(
        mailSent
            ? 'We emailed the code to $email. You can also send it yourself by message or WhatsApp.'
            : 'Send this code to $email by message or WhatsApp. They paste it in Join with code.',
        style: TextStyle(fontSize: 14, height: 1.4, color: c.textMuted),
      ),
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: c.surfaceRaised, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.divider)),
        child: SelectableText(code, style: TextStyle(fontFamily: 'monospace', fontSize: 14, color: c.text)),
      ),
      const SizedBox(height: 14),
      WButton('Share invite', icon: PhosphorIconsRegular.shareNetwork, onPressed: () => SharePlus.instance.share(ShareParams(text: message, subject: 'Join $household on Warrantra'))),
      const SizedBox(height: 6),
      WButton.secondary('Copy code', icon: PhosphorIconsRegular.copy, onPressed: () async {
        await Clipboard.setData(ClipboardData(text: code));
        if (ctx.mounted) showToast(ctx, 'Code copied');
      }),
    ]);
  });
}
