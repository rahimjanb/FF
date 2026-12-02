import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../l10n/gen/app_localizations.dart';
import '../formatters.dart';
import '../theme.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';

/// The notifications the club sent to the client, newest first, as graphite cards with a colored icon per kind;
/// unread ones are bold with an accent dot.
class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final repo = context.read<NotificationRepository>();
    final bottom = MediaQuery.paddingOf(context).bottom + 24;
    return Scaffold(
      backgroundColor: AF.bg,
      appBar: AppBar(toolbarHeight: 44),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LargeTitleHeader(title: t.notifications),
          Expanded(
            child: AsyncView<Paged<AppNotification>>(
              load: repo.list,
              loading: (_) => ListView(
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: AF.side),
                children: [
                  for (var i = 0; i < 5; i++)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: AfSkeleton(height: 76, radius: AF.radiusList),
                    ),
                ],
              ),
              builder: (context, page, reload) {
                if (page.items.isEmpty) {
                  // Still pull-to-refresh: a notification may arrive while the screen is open.
                  return RefreshIndicator(
                    color: AF.exercise,
                    backgroundColor: AF.card,
                    onRefresh: reload,
                    child: LayoutBuilder(
                      builder: (context, box) => ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [SizedBox(height: box.maxHeight, child: const _Empty())],
                      ),
                    ),
                  );
                }
                return RefreshIndicator(
                  color: AF.exercise,
                  backgroundColor: AF.card,
                  onRefresh: reload,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(AF.side, 0, AF.side, bottom),
                    children: [
                      if (page.items.any((n) => !n.isRead))
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            key: const Key('mark-all-read'),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 40),
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                            ),
                            icon: const Icon(Icons.done_all_rounded, size: 18),
                            label: Text(t.markAllRead, style: AF.link),
                            onPressed: () async {
                              HapticFeedback.selectionClick();
                              try {
                                await repo.markAllRead();
                              } catch (e) {
                                // No connection: say so instead of failing silently.
                                if (context.mounted) showSnack(context, errorText(t, e));
                                return;
                              }
                              await reload();
                            },
                          ),
                        ),
                      LoadMoreList<AppNotification>(
                        key: ObjectKey(page),
                        first: page,
                        loadPage: (p) => repo.list(page: p),
                        idOf: (n) => n.id,
                        itemBuilder: (context, n) =>
                            Padding(padding: const EdgeInsets.only(bottom: 8), child: _NotificationCard(n)),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard(this.n);
  final AppNotification n;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final (icon, color) = _look(n.type);
    return AfCard(
      radius: AF.radiusList,
      padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconBadge(icon: icon, color: color, size: 40, circle: true),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  notificationText(t, n),
                  style: TextStyle(
                    color: AF.text,
                    fontSize: 15,
                    height: 1.3,
                    fontWeight: n.isRead ? FontWeight.w400 : FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(fmt.dateTime(n.createdAt), style: AF.caption),
              ],
            ),
          ),
          if (!n.isRead)
            Padding(
              padding: const EdgeInsets.only(left: 10, top: 6),
              child: Semantics(
                label: t.profileUnread,
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: const BoxDecoration(color: AF.exercise, shape: BoxShape.circle),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static (IconData, Color) _look(NotificationType type) => switch (type) {
    NotificationType.trainerRequestReceived => (Icons.person_add_alt_outlined, AF.exercise),
    NotificationType.trainerRequestAccepted => (Icons.how_to_reg_outlined, AF.green),
    NotificationType.trainerRequestRejected => (Icons.person_off_outlined, AF.danger),
    NotificationType.trainingSessionScheduled => (Icons.event_available_outlined, AF.exercise),
    NotificationType.trainingSessionCancelled => (Icons.event_busy_outlined, AF.danger),
    NotificationType.membershipAssigned => (Icons.card_membership_outlined, AF.warning),
    NotificationType.membershipFrozen => (Icons.ac_unit_rounded, AF.stand),
    NotificationType.membershipUnfrozen => (Icons.wb_sunny_outlined, AF.warning),
    NotificationType.membershipRequestRejected => (Icons.cancel_outlined, AF.danger),
    NotificationType.unknown => (Icons.notifications_none_rounded, AF.gray),
  };
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 80),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const IconBadge(icon: Icons.notifications_none_rounded, color: AF.exercise, size: 72, circle: true),
            const SizedBox(height: 16),
            Text(t.noNotifications, textAlign: TextAlign.center, style: AF.cardTitle),
            const SizedBox(height: 6),
            Text(
              t.profileNotificationsEmptyHint,
              textAlign: TextAlign.center,
              style: AF.caption.copyWith(fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}

String notificationText(AppLocalizations t, AppNotification n) => switch (n.type) {
  NotificationType.trainerRequestReceived => t.notifTrainerRequestReceived,
  NotificationType.trainerRequestAccepted => t.notifTrainerRequestAccepted(n.payload ?? ''),
  NotificationType.trainerRequestRejected => t.notifTrainerRequestRejected(n.payload ?? ''),
  NotificationType.trainingSessionScheduled => t.notifTrainingSessionScheduled,
  NotificationType.trainingSessionCancelled => t.notifTrainingSessionCancelled,
  NotificationType.membershipAssigned => t.notifMembershipAssigned(n.payload ?? ''),
  NotificationType.membershipFrozen => t.notifMembershipFrozen(
    _isoDate((n.payload ?? '').split('/').first),
    _isoDate((n.payload ?? '').split('/').last),
  ),
  NotificationType.membershipUnfrozen => t.notifMembershipUnfrozen(_isoDate(n.payload ?? '')),
  NotificationType.membershipRequestRejected => t.notifMembershipRequestRejected(n.payload ?? ''),
  NotificationType.unknown => '',
};

/// Payload dates come as yyyy-MM-dd; shown as dd.MM.yyyy like everywhere in the app.
String _isoDate(String v) {
  final p = v.split('-');
  return p.length == 3 ? '${p[2]}.${p[1]}.${p[0]}' : v;
}
