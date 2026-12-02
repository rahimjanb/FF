import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/nutrition_models.dart';
import '../../data/nutrition_repository.dart';
import '../../data/repositories.dart';
import '../../l10n/gen/app_localizations.dart';
import '../formatters.dart';
import '../theme.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';
import '../widgets/membership_view.dart';
import 'banners.dart';
import 'face_access_screen.dart';
import 'notifications_screen.dart';
import 'nutrition/nutrition_hub_screen.dart';
import 'qr_pass_sheet.dart';

class _HomeData {
  _HomeData(this.dashboard, this.visitTimes, this.banners, this.face, this.nutrition, this.profile, this.ended);
  final ClientDashboard dashboard;
  final List<DateTime> visitTimes;
  final List<PromoBanner> banners;

  /// Entry by face; null when it could not be loaded.
  final FaceAccess? face;

  /// Today's calories; null when they could not be loaded (the card still opens the scanner).
  final NutritionDaily? nutrition;

  /// For the initials of the avatar; null when it could not be loaded (the first name of the dashboard is used).
  final ClientProfile? profile;

  /// The latest ended sessions, for the sessions held this week; null when they could not be loaded.
  final List<TrainingSession>? ended;
}

/// The client's week for the activity rings and the visits chart of «Сводка», from the visit history and the latest
/// ended sessions. The API has no weekly goals, so the rings use the constants below; it does not record when a
/// client leaves the club either, so the third ring counts the days in the club instead of the time there.
@immutable
class SummaryWeek {
  const SummaryWeek({required this.monday, required this.visitsByDay, required this.sessions});

  /// Current week, Monday to Sunday in club time: visits per day and the sessions held — marked completed by the
  /// trainer, or scheduled and already over; never cancelled ones. [ended] null (not loaded) leaves [sessions]
  /// unknown. [today] is the club date; days are counted on UTC dates, so no daylight saving shift of the phone can
  /// move a visit to another day.
  factory SummaryWeek.from({
    required DateTime today,
    required List<DateTime> visits,
    required List<TrainingSession>? ended,
    required DateTime Function(DateTime instant) toClub,
    DateTime? now,
  }) {
    final day = DateTime.utc(today.year, today.month, today.day);
    final monday = day.subtract(Duration(days: day.weekday - 1));
    int? index(DateTime instant) {
      final c = toClub(instant);
      final i = DateTime.utc(c.year, c.month, c.day).difference(monday).inDays;
      return i >= 0 && i < 7 ? i : null;
    }

    final byDay = List.filled(7, 0);
    for (final v in visits) {
      if (index(v) case final int i) byDay[i]++;
    }
    final at = now ?? DateTime.now();
    bool held(TrainingSession s) => switch (s.status) {
      TrainingSessionStatus.completed => true,
      TrainingSessionStatus.scheduled => !s.endsAt.isAfter(at),
      TrainingSessionStatus.cancelled => false,
    };
    final sessions = ended?.where((s) => held(s) && index(s.startsAt) != null).length;
    return SummaryWeek(monday: monday, visitsByDay: List.unmodifiable(byDay), sessions: sessions);
  }

  static const visitsGoal = 8;
  static const sessionsGoal = 5;
  static const daysGoal = 5;

  final DateTime monday;
  final List<int> visitsByDay;
  final int? sessions;

  int get visits => visitsByDay.fold(0, (a, b) => a + b);
  int get daysVisited => visitsByDay.where((n) => n > 0).length;

  @override
  bool operator ==(Object other) =>
      other is SummaryWeek &&
      other.monday == monday &&
      listEquals(other.visitsByDay, visitsByDay) &&
      other.sessions == sessions;

  @override
  int get hashCode => Object.hash(monday, Object.hashAll(visitsByDay), sessions);
}

/// «Сводка» (the client's home) in the Apple Fitness style. Tabs: 1 membership, 2 trainers, 3 workouts, 4 profile.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.onNavigate});
  final void Function(int tab) onNavigate;

  @override
  Widget build(BuildContext context) {
    final repo = context.read<ClientRepository>();
    final nutritionRepo = context.read<NutritionRepository>();
    Future<_HomeData> load() async {
      // Banners are advertising: if they fail to load, Home still shows everything else.
      final banners = repo.banners().then<List<PromoBanner>>((b) => b, onError: (Object _) => <PromoBanner>[]);
      // Likewise the face entry state: without it Home just does not offer to add a photo.
      final face = repo.faceAccess().then<FaceAccess?>((f) => f, onError: (Object _) => null);
      // And today's calories: the nutrition card opens the scanner either way.
      final nutrition = nutritionRepo.daily().then<NutritionDaily?>((d) => d, onError: (Object _) => null);
      // The avatar falls back to the first name, the sessions ring to «—».
      final profile = repo.profile().then<ClientProfile?>((p) => p, onError: (Object _) => null);
      final ended = repo.sessionHistory().then<List<TrainingSession>?>((p) => p.items, onError: (Object _) => null);
      final r = await Future.wait<Object?>([
        repo.dashboard(),
        repo.recentVisitTimes(),
        banners,
        face,
        nutrition,
        profile,
        ended,
      ]);
      return _HomeData(
        r[0] as ClientDashboard,
        r[1] as List<DateTime>,
        r[2] as List<PromoBanner>,
        r[3] as FaceAccess?,
        r[4] as NutritionDaily?,
        r[5] as ClientProfile?,
        r[6] as List<TrainingSession>?,
      );
    }

    return AfBackground(
      child: SafeArea(
        bottom: false,
        child: AsyncView<_HomeData>(
          load: load,
          loading: (_) => const _HomeSkeleton(),
          builder: (context, d, reload) => RefreshIndicator(
            color: AF.exercise,
            backgroundColor: AF.card,
            onRefresh: reload,
            child: _HomeContent(data: d, onNavigate: onNavigate, reload: reload),
          ),
        ),
      ),
    );
  }
}

String _capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// «ПЯТНИЦА, 24 ОКТ.» over the large title.
String _overline(BuildContext context) {
  final locale = Localizations.localeOf(context).languageCode;
  return DateFormat('EEEE, d MMM', locale).format(Fmt(locale).clubToday());
}

String _initials(String first, String last) {
  String letter(String s) => s.trim().isEmpty ? '' : s.trim().characters.first.toUpperCase();
  return '${letter(first)}${letter(last)}';
}

/// The page under the floating tab bar: the large title, then the blocks with the side insets.
class _Page extends StatelessWidget {
  const _Page({required this.header, required this.children, this.physics});
  final Widget header;
  final List<Widget> children;
  final ScrollPhysics? physics;

  @override
  Widget build(BuildContext context) {
    // Bottom padding keeps the last block above the floating tab bar.
    final bottom = MediaQuery.paddingOf(context).bottom + AF.tabBarReserve + 8;
    return ListView(
      physics: physics,
      padding: EdgeInsets.only(bottom: bottom),
      children: [
        header,
        for (final c in children)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AF.side),
            child: c,
          ),
      ],
    );
  }
}

class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return _Page(
      physics: const NeverScrollableScrollPhysics(),
      header: LargeTitleHeader(overline: _overline(context), title: t.tabHome),
      children: const [
        AfSkeleton(height: 230),
        SizedBox(height: AF.gap),
        AfSkeleton(height: 150),
        SizedBox(height: AF.gap),
        AfSkeleton(height: 26, width: 220, radius: 8),
        SizedBox(height: 10),
        AfSkeleton(height: 76, radius: AF.radiusList),
        SizedBox(height: AF.gap),
        AfSkeleton(height: 26, width: 160, radius: 8),
        SizedBox(height: 10),
        AfSkeleton(height: 76, radius: AF.radiusList),
      ],
    );
  }
}

class _HomeContent extends StatelessWidget {
  const _HomeContent({required this.data, required this.onNavigate, required this.reload});
  final _HomeData data;
  final void Function(int) onNavigate;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final fmt = Fmt(locale);
    final d = data.dashboard;
    final today = fmt.clubToday();
    final week = SummaryWeek.from(today: today, visits: data.visitTimes, ended: data.ended, toClub: fmt.toClub);
    final p = data.profile;
    final membership = d.currentMembership ?? d.nextMembership;
    return _Page(
      physics: const AlwaysScrollableScrollPhysics(),
      header: LargeTitleHeader(
        overline: _overline(context),
        title: t.tabHome,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AfCircleButton(
              icon: CupertinoIcons.bell,
              tooltip: t.notifications,
              dot: d.unreadNotifications > 0,
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()));
                await reload();
              },
            ),
            _AvatarButton(
              initials: _initials(p?.firstName ?? d.firstName, p?.lastName ?? ''),
              label: t.tabProfile,
              onTap: () => onNavigate(4),
            ),
          ],
        ),
      ),
      children: [
        if (data.banners.isNotEmpty) ...[BannerCarousel(banners: data.banners), const SizedBox(height: AF.gap)],
        // A client with a membership but no face photo is invited to enter by face.
        if (data.face?.status == FaceAccessStatus.none && membership != null) ...[
          FaceHomePrompt(
            onTap: () async {
              await openFaceAccess(context);
              await reload();
            },
          ),
          const SizedBox(height: AF.gap),
        ],
        _ActivityCard(week: week),
        const SizedBox(height: AF.gap),
        _MembershipCard(membership: membership, onOpen: () => onNavigate(1)),
        const SizedBox(height: AF.gap),
        SectionHeader(t.nextWorkout, action: t.schedule, onAction: () => onNavigate(3)),
        _NextWorkoutCard(dashboard: d, fmt: fmt, onNavigate: onNavigate),
        const SizedBox(height: AF.gap),
        SectionHeader(t.yourTrainer),
        _TrainerCard(dashboard: d, onTap: () => onNavigate(2)),
        const SizedBox(height: AF.gap),
        SectionHeader(t.nutritionTitle),
        NutritionHomeCard(
          daily: data.nutrition,
          onOpen: () async {
            await openNutritionHub(context);
            await reload();
          },
        ),
        const SizedBox(height: AF.gap),
        SectionHeader(
          t.summaryTrends,
          trailing: Flexible(
            child: Text(
              '${_capitalize(DateFormat('LLLL', locale).format(today))} · ${t.visitsCount(d.visits.thisMonth)}',
              style: AF.rowValue,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
            ),
          ),
        ),
        _Trends(week: week, stats: d.visits, fmt: fmt, locale: locale),
      ],
    );
  }
}

/// 38 avatar with initials on the brand gradient in a 44×44 touch target; opens the profile.
class _AvatarButton extends StatelessWidget {
  const _AvatarButton({required this.initials, required this.label, required this.onTap});
  final String initials, label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: GestureDetector(
      key: const Key('home-avatar'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox.square(
        dimension: 44,
        child: Center(
          child: PressScale(
            child: AfAvatar(size: 38, initials: initials, icon: initials.isEmpty ? CupertinoIcons.person_fill : null),
          ),
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------------------------------------------
// Activity

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({required this.week});
  final SummaryWeek week;

  static double _progress(int? value, int goal) => value == null ? 0 : value / goal;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return AfCard(
      key: const Key('home-activity'),
      radius: AF.radiusCard,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.summaryActivity, style: AF.cardTitle),
          const SizedBox(height: 18),
          Row(
            children: [
              ExcludeSemantics(
                child: SizedBox.square(
                  dimension: 150,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      ActivityRing(
                        progress: _progress(week.visits, SummaryWeek.visitsGoal),
                        color: AF.move,
                        size: 150,
                        thickness: 19,
                      ),
                      ActivityRing(
                        progress: _progress(week.sessions, SummaryWeek.sessionsGoal),
                        color: AF.exercise,
                        size: 106,
                        thickness: 19,
                      ),
                      ActivityRing(
                        progress: _progress(week.daysVisited, SummaryWeek.daysGoal),
                        color: AF.stand,
                        size: 62,
                        thickness: 19,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 22),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _RingMetric(
                      key: const Key('home-ring-visits'),
                      label: t.summaryRingVisits,
                      value: week.visits,
                      goal: SummaryWeek.visitsGoal,
                      unit: t.summaryUnitTimes,
                      color: AF.move,
                    ),
                    const SizedBox(height: 12),
                    _RingMetric(
                      key: const Key('home-ring-sessions'),
                      label: t.summaryRingSessions,
                      value: week.sessions,
                      goal: SummaryWeek.sessionsGoal,
                      unit: t.summaryUnitSessions,
                      color: AF.exercise,
                    ),
                    const SizedBox(height: 12),
                    _RingMetric(
                      key: const Key('home-ring-days'),
                      label: t.summaryRingDays,
                      value: week.daysVisited,
                      goal: SummaryWeek.daysGoal,
                      unit: t.summaryUnitDays,
                      color: AF.stand,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// «Посещения» over «5/8 РАЗ» in the color of its ring; [value] null (not loaded) shows «—».
class _RingMetric extends StatelessWidget {
  const _RingMetric({
    super.key,
    required this.label,
    required this.value,
    required this.goal,
    required this.unit,
    required this.color,
  });
  final String label, unit;
  final int? value;
  final int goal;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: AF.text, fontSize: 15, fontWeight: FontWeight.w600),
      ),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '${value ?? '—'}/$goal',
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3),
              ),
              TextSpan(
                text: ' ${unit.toUpperCase()}',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          style: TextStyle(color: color, height: 1.2),
        ),
      ),
    ],
  );
}

// ---------------------------------------------------------------------------------------------------------------
// Membership

class _MembershipCard extends StatelessWidget {
  const _MembershipCard({required this.membership, required this.onOpen});
  final Membership? membership;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final m = membership;
    return AfCard(
      key: const Key('home-membership'),
      radius: AF.radiusCard,
      padding: const EdgeInsets.all(20),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (m == null)
            Row(
              children: [
                const IconBadge(icon: CupertinoIcons.creditcard, color: AF.warning, size: 44, radius: 12),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t.noMembership,
                        style: const TextStyle(color: AF.text, fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 3),
                      Text(t.summaryNoMembershipHint, style: AF.caption.copyWith(height: 1.3)),
                    ],
                  ),
                ),
              ],
            )
          else
            _MembershipState(membership: m),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: PrimaryButton(
                  key: const Key('home-membership-open'),
                  label: m == null ? t.summaryChoosePlan : t.myMembership,
                  onPressed: onOpen,
                  height: 46,
                ),
              ),
              const SizedBox(width: 10),
              SecondaryButton(
                key: const Key('home-qr-pass'),
                label: t.qrEntry,
                icon: Icons.qr_code_2_rounded,
                onPressed: () => showQrPass(context, membership: m),
                height: 46,
                expand: false,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Plan name, its status and term on the left; a small ring of the days left on the right.
class _MembershipState extends StatelessWidget {
  const _MembershipState({required this.membership});
  final Membership membership;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final m = membership;
    final color = membershipColor(m.effectiveStatus);
    final total = m.totalDays;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StatusChip(label: membershipStatusText(t, m.effectiveStatus), color: color),
              const SizedBox(height: 10),
              Text(
                m.planName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AF.text, fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3),
              ),
              const SizedBox(height: 3),
              Text(
                m.effectiveStatus == MembershipEffectiveStatus.upcoming
                    ? t.startsOn(fmt.date(m.startDate))
                    : t.validUntil(fmt.date(m.endDate)),
                style: AF.caption,
              ),
              if (m.visitLimit != null) ...[
                const SizedBox(height: 2),
                Text(t.visitsUsed(m.visitsUsed, m.visitLimit!), style: AF.caption),
              ],
            ],
          ),
        ),
        const SizedBox(width: 14),
        Semantics(
          label: t.daysLeft(m.daysLeft),
          excludeSemantics: true,
          child: ActivityRing(
            key: const Key('home-membership-ring'),
            progress: total <= 0 ? 0 : m.daysLeft / total,
            color: color,
            size: 72,
            thickness: 8,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${m.daysLeft}',
                  style: const TextStyle(
                    color: AF.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    height: 1.1,
                    letterSpacing: -0.3,
                  ),
                ),
                Text(t.summaryUnitDays, style: const TextStyle(color: AF.textSecondary, fontSize: 10, height: 1.1)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Next workout and trainer

/// Row card (radius 18, padding 16): a leading badge, a title and a subtitle, a chevron or an action.
class _RowCard extends StatelessWidget {
  const _RowCard({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    required this.onTap,
    this.action,
  });
  final Widget leading;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  /// Shown instead of the chevron.
  final Widget? action;

  @override
  Widget build(BuildContext context) => AfCard(
    radius: AF.radiusList,
    padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
    onTap: onTap,
    child: Row(
      children: [
        leading,
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AF.text, fontSize: 17, fontWeight: FontWeight.w600, height: 1.25),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AF.caption.copyWith(fontSize: 14, height: 1.3),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        action ?? const Icon(Icons.chevron_right_rounded, color: AF.textTertiary, size: 24),
      ],
    ),
  );
}

class _NextWorkoutCard extends StatelessWidget {
  const _NextWorkoutCard({required this.dashboard, required this.fmt, required this.onNavigate});
  final ClientDashboard dashboard;
  final Fmt fmt;
  final void Function(int) onNavigate;

  String _day(AppLocalizations t, DateTime instant) {
    final club = fmt.toClub(instant);
    final day = DateTime(club.year, club.month, club.day);
    final today = fmt.clubToday();
    if (day == today) return t.todayLabel;
    if (day == today.add(const Duration(days: 1))) return t.tomorrowLabel;
    return _capitalize(fmt.weekdayDate(instant));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final s = dashboard.nextSession;
    final noTrainer = dashboard.trainer == null;
    final solo = noTrainer && dashboard.withoutTrainer;
    final title = s == null
        ? (solo ? t.withoutTrainerHome : t.noWorkoutsYet)
        : '${_day(t, s.startsAt)}, ${fmt.time(s.startsAt)}';
    final subtitle = s != null
        ? '${t.personalWorkout} · ${s.trainer.fullName}'
        : (solo ? t.soloNextWorkoutHint : (noTrainer ? t.chooseTrainerForWorkoutsHint : t.workoutsByTrainerHint));
    return _RowCard(
      key: const Key('home-next-workout'),
      leading: IconBadge(icon: s == null ? CupertinoIcons.calendar_badge_plus : CupertinoIcons.calendar, circle: true),
      title: title,
      subtitle: subtitle,
      onTap: () => onNavigate(3),
      // Training alone starts with the QR pass at the desk; without a trainer the next step is choosing one;
      // with a trainer it is the schedule.
      action: s != null
          ? null
          : solo
          ? _RoundAction(
              key: const Key('home-solo-qr'),
              icon: Icons.qr_code_2_rounded,
              tooltip: t.startWorkout,
              onTap: () => showQrPass(context, membership: dashboard.currentMembership ?? dashboard.nextMembership),
            )
          : noTrainer
          ? _RoundAction(icon: Icons.add_rounded, tooltip: t.chooseTrainer, onTap: () => onNavigate(2))
          : null,
    );
  }
}

/// 34 Exercise circle with a black icon inside a 44×44 touch target.
class _RoundAction extends StatelessWidget {
  const _RoundAction({super.key, required this.icon, required this.onTap, required this.tooltip});
  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox.square(
          dimension: 44,
          child: Center(
            child: PressScale(
              child: Container(
                width: 34,
                height: 34,
                decoration: const BoxDecoration(color: AF.exercise, shape: BoxShape.circle),
                child: Icon(icon, color: AF.onAccent, size: 21),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _TrainerCard extends StatelessWidget {
  const _TrainerCard({required this.dashboard, required this.onTap});
  final ClientDashboard dashboard;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final trainer = dashboard.trainer;
    final pending = dashboard.pendingTrainerRequest;
    final solo = trainer == null && pending == null && dashboard.withoutTrainer;
    // With an assigned trainer only their specialization is shown; a pending request matters only without one.
    final String? subtitle = trainer != null
        ? trainer.specialization
        : (pending != null
              ? t.pendingRequestTo(pending.trainer.fullName)
              : (solo ? t.withoutTrainerHome : t.findYourTrainer));
    return _RowCard(
      key: const Key('home-trainer'),
      leading: trainer != null
          ? AfAvatar(size: 44, photoUrl: trainer.photoUrl, initials: _initials(trainer.firstName, trainer.lastName))
          : IconBadge(
              icon: solo ? Icons.directions_run_rounded : Icons.person_search_outlined,
              color: AF.stand,
              circle: true,
            ),
      title: trainer?.fullName ?? (solo ? t.withoutTrainerTitle : t.noTrainer),
      subtitle: subtitle,
      onTap: onTap,
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Trends

class _Trends extends StatelessWidget {
  const _Trends({required this.week, required this.stats, required this.fmt, required this.locale});
  final SummaryWeek week;
  final VisitStats stats;
  final Fmt fmt;
  final String locale;

  String _last(AppLocalizations t) {
    final at = stats.lastVisitAt;
    if (at == null) return '—';
    final club = fmt.toClub(at);
    final day = DateTime(club.year, club.month, club.day);
    final today = fmt.clubToday();
    if (day == today) return t.todayLabel;
    if (day == today.subtract(const Duration(days: 1))) return t.yesterday;
    return fmt.shortDate(day);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    // At least 184 high; larger text makes the cards grow instead of overflowing.
    return IntrinsicHeight(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 184),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: AfCard(
                key: const Key('home-week-visits'),
                radius: AF.radiusCard,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.summaryWeekVisits,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AF.caption.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '${week.visits}',
                            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: -0.5),
                          ),
                          TextSpan(
                            text: ' ${t.summaryUnitTimes.toUpperCase()}',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      style: const TextStyle(color: AF.text, height: 1.1),
                    ),
                    const Spacer(),
                    const SizedBox(height: 10),
                    _WeekBars(week: week, locale: locale),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 132,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _MiniStat(
                      key: const Key('home-visits-total'),
                      icon: Icons.emoji_events_outlined,
                      color: AF.exercise,
                      value: '${stats.total}',
                      label: t.visitsTotal,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: _MiniStat(
                      key: const Key('home-visits-last'),
                      icon: Icons.history_rounded,
                      color: AF.stand,
                      value: _last(t),
                      label: t.lastVisit,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Seven bars Monday to Sunday, up to 78 high: white for days with visits (taller with more of them), a stub on
/// [AF.card2] for the others.
class _WeekBars extends StatelessWidget {
  const _WeekBars({required this.week, required this.locale});
  final SummaryWeek week;
  final String locale;

  static const _height = 78.0;

  @override
  Widget build(BuildContext context) {
    final most = week.visitsByDay.fold(1, (a, b) => a > b ? a : b);
    return ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOut,
        builder: (context, grow, _) => Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: _height,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            height: week.visitsByDay[i] == 0
                                ? 4
                                : 4 + (_height - 4) * grow * (0.35 + 0.65 * week.visitsByDay[i] / most),
                            decoration: BoxDecoration(
                              color: week.visitsByDay[i] > 0 ? AF.move : AF.card2,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        DateFormat('EEEEE', locale).format(week.monday.add(Duration(days: i))).toUpperCase(),
                        style: const TextStyle(color: AF.textSecondary, fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({super.key, required this.icon, required this.color, required this.value, required this.label});
  final IconData icon;
  final Color color;
  final String value, label;

  @override
  Widget build(BuildContext context) => AfCard(
    radius: AF.radiusList + 2,
    padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 20),
        const Spacer(),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
              height: 1.15,
            ),
          ),
        ),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AF.textSecondary, fontSize: 12),
        ),
      ],
    ),
  );
}
