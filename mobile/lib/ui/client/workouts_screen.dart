import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../l10n/gen/app_localizations.dart';
import '../formatters.dart';
import '../theme.dart';
import '../upcoming.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';
import 'qr_pass_sheet.dart';
import 'trainers_screen.dart' show showTrainerSheet;

class _WorkoutsData {
  _WorkoutsData(this.upcoming, this.history, this.trainer, this.usableMembership, {this.withoutTrainer = false});
  final List<TrainingSession> upcoming;
  final Paged<TrainingSession> history;
  final Trainer? trainer;
  final Membership? usableMembership;

  /// The client trains on their own: «Начать тренировку» opens the QR pass instead of asking for a trainer.
  final bool withoutTrainer;

  bool get hasUsableMembership => usableMembership != null;
  bool get solo => trainer == null && withoutTrainer;
}

/// Client's training sessions in the «Apple Fitness» style: the month and a week strip that filters the list, the
/// nearest session on a gradient card, the rest as an inset list, the trainer and the booking button, then history.
/// Sessions are created by the assigned trainer; the client views them. Actions without a backend go through
/// [Upcoming].
class WorkoutsScreen extends StatelessWidget {
  const WorkoutsScreen({super.key, this.onNavigate});
  final void Function(int tab)? onNavigate;

  static const membershipTab = 1;
  static const trainersTab = 2;

  @override
  Widget build(BuildContext context) {
    final repo = context.read<ClientRepository>();
    Future<_WorkoutsData> load() async {
      final r = await Future.wait([repo.upcomingSessions(), repo.sessionHistory(), repo.profile(), repo.memberships()]);
      final profile = r[2] as ClientProfile;
      return _WorkoutsData(
        r[0] as List<TrainingSession>,
        r[1] as Paged<TrainingSession>,
        profile.assignedTrainer,
        (r[3] as List<Membership>).where((m) => m.isUsable).firstOrNull,
        withoutTrainer: profile.withoutTrainer,
      );
    }

    return AfBackground(
      child: SafeArea(
        bottom: false,
        child: AsyncView<_WorkoutsData>(
          load: load,
          loading: (_) => const _LoadingSkeleton(),
          builder: (context, d, reload) => RefreshIndicator(
            color: AF.exercise,
            onRefresh: reload,
            child: _WorkoutsContent(data: d, onNavigate: onNavigate, reload: reload),
          ),
        ),
      ),
    );
  }
}

double _listBottom(BuildContext context) => MediaQuery.paddingOf(context).bottom + AF.tabBarReserve + 8;

/// Content inset from the screen edges (the large title pads itself).
Widget _side(Widget child) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: AF.side),
  child: child,
);

String _capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Short weekday without the trailing dot: «Ср», «Chor».
String _weekday(String locale, DateTime day) => _capitalize(DateFormat('EEE', locale).format(day).replaceAll('.', ''));

/// Calendar day of an instant in club time.
DateTime _clubDay(Fmt fmt, DateTime instant) {
  final c = fmt.toClub(instant);
  return DateTime(c.year, c.month, c.day);
}

/// «Сегодня», «Завтра» or «Ср, 28 окт» for a club calendar [day].
String _dayTitle(AppLocalizations t, Fmt fmt, DateTime day) {
  final today = fmt.clubToday();
  if (day == today) return t.todayLabel;
  if (day == DateTime(today.year, today.month, today.day + 1)) return t.tomorrowLabel;
  final month = DateFormat('MMM', fmt.locale).format(day).replaceAll('.', '');
  return '${_weekday(fmt.locale, day)}, ${day.day} $month';
}

/// «Сегодня · через 2 ч»: the relative part is added within the next 24 hours.
String _relativeLabel(AppLocalizations t, Fmt fmt, TrainingSession s, DateTime now) {
  if (!s.startsAt.isAfter(now) && s.endsAt.isAfter(now)) return t.happeningNow;
  final day = _dayTitle(t, fmt, _clubDay(fmt, s.startsAt));
  final left = s.startsAt.difference(now);
  if (left.isNegative || left >= const Duration(hours: 24)) return day;
  final rel = left.inMinutes < 60 ? t.inMinutes(math.max(1, left.inMinutes)) : t.inHours(left.inHours);
  return '$day · $rel';
}

String _initials(String first, String last) =>
    [first, last].where((s) => s.isNotEmpty).map((s) => s.characters.first.toUpperCase()).join();

/// The client's own trainer when [person] is them (photo, specialization and contacts come with the profile).
Trainer? _ownTrainer(PersonRef person, Trainer? trainer) => person.id == trainer?.id ? trainer : null;

class _WorkoutsContent extends StatefulWidget {
  const _WorkoutsContent({required this.data, required this.onNavigate, required this.reload});
  final _WorkoutsData data;
  final void Function(int tab)? onNavigate;
  final Future<void> Function() reload;

  @override
  State<_WorkoutsContent> createState() => _WorkoutsContentState();
}

class _WorkoutsContentState extends State<_WorkoutsContent> {
  /// Selected club day; null shows all upcoming sessions.
  DateTime? _selected;
  int _week = 0;

  Future<void> _openTrainer(Trainer trainer) async {
    final changed = await showTrainerSheet(context, trainer: trainer, isMine: true);
    if (changed == true) await widget.reload();
  }

  /// What the main button does; null when all it could do is explain that the trainer schedules sessions.
  VoidCallback? _bookAction() {
    final go = widget.onNavigate;
    final d = widget.data;
    if (!d.hasUsableMembership && go != null) return () => go(WorkoutsScreen.membershipTab);
    if (d.solo) return () => showQrPass(context, membership: d.usableMembership);
    if (d.trainer == null && go != null) return () => go(WorkoutsScreen.trainersTab);
    return Upcoming.enabled ? () => Upcoming.booking(context) : null;
  }

  /// Chat with the trainer of [s]: their Telegram when the API gives it (only for the client's own trainer),
  /// otherwise the «скоро» note in debug builds; null hides the button.
  VoidCallback? _chatAction(TrainingSession s) {
    final telegram = _ownTrainer(s.trainer, widget.data.trainer)?.contacts.telegramUri;
    if (telegram != null) return () => openExternalLink(context, telegram);
    return Upcoming.enabled ? () => Upcoming.chat(context) : null;
  }

  void _changeWeek(int delta, int maxWeek) {
    final next = (_week + delta).clamp(0, maxWeek);
    if (next == _week) return;
    HapticFeedback.selectionClick();
    setState(() {
      _week = next;
      _selected = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final d = widget.data;
    final go = widget.onNavigate;
    final upcoming = [...d.upcoming]..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    final busyDays = {
      for (final s in upcoming)
        if (s.status == TrainingSessionStatus.scheduled) _clubDay(fmt, s.startsAt),
    };
    final today = fmt.clubToday();
    final weekStart = DateTime(today.year, today.month, today.day + 7 * _week);
    final lastWeek = upcoming.isEmpty ? 0 : _clubDay(fmt, upcoming.last.startsAt).difference(today).inDays ~/ 7;
    final maxWeek = math.min(52, math.max(3, lastWeek));
    final shown = _selected == null ? upcoming : upcoming.where((s) => _clubDay(fmt, s.startsAt) == _selected).toList();
    final book = _bookAction();

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(bottom: _listBottom(context)),
      children: [
        LargeTitleHeader(
          overline: DateFormat('LLLL y', fmt.locale).format(weekStart),
          title: t.workoutsTitle,
          trailing: Upcoming.enabled
              ? AfCircleButton(
                  icon: Icons.calendar_month_outlined,
                  tooltip: t.openCalendar,
                  onTap: () => Upcoming.calendar(context),
                )
              : null,
        ),
        const SizedBox(height: 4),
        _side(
          _WeekStrip(
            start: weekStart,
            today: today,
            selected: _selected,
            busyDays: busyDays,
            onSelect: (day) => setState(() => _selected = day == _selected ? null : day),
            onWeek: (delta) => _changeWeek(delta, maxWeek),
          ),
        ),
        const SizedBox(height: AF.gap),
        if (!d.hasUsableMembership) ...[
          _side(
            _MembershipWarning(
              key: const Key('membership-warning'),
              onGet: go == null ? null : () => go(WorkoutsScreen.membershipTab),
            ),
          ),
          const SizedBox(height: AF.gap),
        ],
        _side(
          _UpcomingHeader(
            title: _selected == null ? t.upcoming : _dayTitle(t, fmt, _selected!),
            count: shown.length,
            onShowAll: _selected == null ? null : () => setState(() => _selected = null),
          ),
        ),
        if (shown.isEmpty)
          _side(
            _EmptyCard(
              title: _selected == null ? t.noUpcomingWorkouts : t.noWorkoutsOnDay,
              hint: d.solo
                  ? t.soloWorkoutsHint
                  : (d.trainer == null ? t.workoutsNoTrainerHint : t.noUpcomingWorkoutsHint),
            ),
          )
        else ...[
          _side(
            _NextSessionCard(
              session: shown.first,
              trainer: _ownTrainer(shown.first.trainer, d.trainer),
              fmt: fmt,
              onOpen: () => _showDetails(context, shown.first, fmt),
              onChat: _chatAction(shown.first),
            ),
          ),
          if (shown.length > 1) ...[
            const SizedBox(height: 12),
            _side(
              InsetList(
                dividerIndent: WorkoutRow.textInset,
                children: [
                  for (final s in shown.skip(1))
                    WorkoutRow(session: s, fmt: fmt, onTap: () => _showDetails(context, s, fmt)),
                ],
              ),
            ),
          ],
        ],
        const SizedBox(height: AF.gap + 4),
        _side(SectionHeader(t.yourTrainer)),
        _side(
          _TrainerCard(
            trainer: d.trainer,
            solo: d.solo,
            onOpen: d.trainer == null
                ? (go == null ? null : () => go(WorkoutsScreen.trainersTab))
                : () => _openTrainer(d.trainer!),
          ),
        ),
        if (book != null) ...[
          const SizedBox(height: AF.gap),
          _side(
            PrimaryButton(
              key: const Key('book-workout'),
              label: d.solo ? t.startWorkout : t.bookWorkout,
              icon: d.solo ? Icons.qr_code_2_rounded : Icons.add_rounded,
              iconLeading: true,
              height: 54,
              onPressed: book,
            ),
          ),
        ],
        if (d.history.items.isNotEmpty) ...[
          const SizedBox(height: AF.gap + 4),
          _side(SectionHeader(t.history)),
          _side(
            _HistoryList(
              key: ObjectKey(d.history),
              first: d.history,
              fmt: fmt,
              onOpen: (s) => _showDetails(context, s, fmt),
            ),
          ),
        ],
      ],
    );
  }
}

/// Seven days from [start] without a background: each a 46×71 cell (radius 16) with the weekday, the date and a dot
/// for days with a session. The selected day — or today while nothing is selected — is filled with Exercise. A tap
/// filters the list, a horizontal swipe changes the week.
class _WeekStrip extends StatelessWidget {
  const _WeekStrip({
    required this.start,
    required this.today,
    required this.selected,
    required this.busyDays,
    required this.onSelect,
    required this.onWeek,
  });
  final DateTime start, today;
  final DateTime? selected;
  final Set<DateTime> busyDays;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<int> onWeek;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final days = [for (var i = 0; i < 7; i++) DateTime(start.year, start.month, start.day + i)];
    final highlighted = selected ?? today;
    return GestureDetector(
      key: const Key('week-strip'),
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: (e) {
        final v = e.primaryVelocity ?? 0;
        if (v.abs() > 150) onWeek(v < 0 ? 1 : -1);
      },
      child: LayoutBuilder(
        builder: (context, c) {
          // 46 wide cells spread over the row; narrow screens shrink them to keep at least 4 between.
          final cell = math.min(46.0, (c.maxWidth - 6 * 4) / 7);
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: Row(
              key: ValueKey(start),
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final day in days)
                  SizedBox(
                    width: cell,
                    child: _DayCell(
                      day: day,
                      weekday: _weekday(locale, day),
                      isToday: day == today,
                      filled: day == highlighted,
                      selected: day == selected,
                      busy: busyDays.contains(day),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onSelect(day);
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.weekday,
    required this.isToday,
    required this.filled,
    required this.selected,
    required this.busy,
    required this.onTap,
  });
  final DateTime day;
  final String weekday;
  final bool isToday, filled, selected, busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = filled ? AF.onAccent : AF.text;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        key: Key('day-${day.year}-${day.month}-${day.day}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: PressScale(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            height: 71,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: filled ? AF.exercise : AF.exercise.withValues(alpha: 0),
            ),
            child: Column(
              children: [
                const SizedBox(height: 9),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    weekday,
                    maxLines: 1,
                    style: TextStyle(
                      color: filled ? AF.onAccent : AF.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '${day.day}',
                  maxLines: 1,
                  style: TextStyle(
                    // Today keeps the accent when another day is selected.
                    color: !filled && isToday ? AF.exercise : fg,
                    fontSize: 20,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: busy ? (filled ? AF.onAccent : AF.exercise) : Colors.transparent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Orange note shown only without a usable membership: triangle, title (up to two lines) and hint, and the orange
/// «Оформить» capsule leading to the Membership tab. The title wraps instead of running under the button.
class _MembershipWarning extends StatelessWidget {
  const _MembershipWarning({super.key, required this.onGet});
  final VoidCallback? onGet;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: BoxDecoration(color: AF.tint(AF.warning, 0.1), borderRadius: BorderRadius.circular(AF.radiusList)),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, color: AF.warning, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.noActiveMembership,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AF.text, fontSize: 15, fontWeight: FontWeight.w600, height: 1.2),
                ),
                const SizedBox(height: 2),
                Text(t.workoutsRenewHint, style: const TextStyle(color: AF.textSecondary, fontSize: 13, height: 1.25)),
              ],
            ),
          ),
          if (onGet != null) ...[const SizedBox(width: 12), _WarningButton(label: t.getMembership, onTap: onGet!)],
        ],
      ),
    );
  }
}

/// Orange capsule 33 high (black 15 semibold text) inside a 44 high touch target; a long label shrinks to fit.
class _WarningButton extends StatelessWidget {
  const _WarningButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: SizedBox(
        height: 44,
        child: Center(
          child: PressScale(
            child: Container(
              height: 33,
              constraints: const BoxConstraints(maxWidth: 150),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: AF.warning, borderRadius: BorderRadius.circular(99)),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: const TextStyle(color: AF.onAccent, fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// «Предстоящие» (or the selected day) with the number of sessions in a capsule; «Все» resets the day filter.
class _UpcomingHeader extends StatelessWidget {
  const _UpcomingHeader({required this.title, required this.count, this.onShowAll});
  final String title;
  final int count;
  final VoidCallback? onShowAll;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Flexible(
          child: Semantics(
            header: true,
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AF.sectionTitle),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          key: const Key('upcoming-count'),
          constraints: const BoxConstraints(minWidth: 24),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: AF.card2, borderRadius: BorderRadius.circular(99)),
          child: Text(
            '$count',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AF.textSecondary, fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        const Spacer(),
        if (onShowAll != null)
          TextButton(
            key: const Key('upcoming-show-all'),
            onPressed: onShowAll,
            style: TextButton.styleFrom(
              minimumSize: const Size(44, 36),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(AppLocalizations.of(context).workoutsShowAll, style: AF.link),
          ),
      ],
    ),
  );
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.title, required this.hint});
  final String title, hint;

  @override
  Widget build(BuildContext context) => AfCard(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
    child: Column(
      children: [
        const IconBadge(icon: CupertinoIcons.calendar_badge_plus, circle: true, size: 52),
        const SizedBox(height: 14),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AF.text, fontSize: 17, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          hint,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AF.textSecondary, fontSize: 14, height: 1.35),
        ),
      ],
    ),
  );
}

/// The nearest session: a card with the 200° #0B3447 → graphite gradient and a thin Exercise outline. Relative day
/// chip and the note, the start time in large type with the duration, the trainer with the chat button and the
/// client's reschedule / cancel (not available yet: shown with «скоро» in debug builds only).
class _NextSessionCard extends StatelessWidget {
  const _NextSessionCard({
    required this.session,
    required this.trainer,
    required this.fmt,
    required this.onOpen,
    this.onChat,
  });
  final TrainingSession session;

  /// The client's own trainer when they lead this session (photo and specialization), otherwise null.
  final Trainer? trainer;
  final Fmt fmt;
  final VoidCallback onOpen;

  /// Null hides the chat button.
  final VoidCallback? onChat;

  static const _gradient = LinearGradient(
    // 200°: from the top (slightly right) to the bottom (slightly left), graphite from 75%.
    begin: Alignment(0.36, -1),
    end: Alignment(-0.36, 1),
    colors: [Color(0xFF0B3447), AF.card],
    stops: [0, 0.75],
  );

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final s = session;
    final subtitle = [s.trainer.fullName, ?trainer?.specialization].join(' · ');
    final actions = Upcoming.sessionActionsEnabled || Upcoming.enabled;
    return AfCard(
      key: const Key('next-session'),
      radius: AF.radiusCard,
      padding: const EdgeInsets.all(18),
      gradient: _gradient,
      borderColor: AF.exercise.withValues(alpha: 0.22),
      onTap: () {
        HapticFeedback.selectionClick();
        onOpen();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                flex: 3,
                child: StatusChip(label: _relativeLabel(t, fmt, s, DateTime.now()), color: AF.exercise),
              ),
              if (s.notes != null) ...[
                const SizedBox(width: 12),
                Flexible(
                  flex: 2,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(CupertinoIcons.square_pencil, size: 17, color: AF.textSecondary),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          s.notes!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AF.textSecondary, fontSize: 15),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                fmt.time(s.startsAt),
                style: const TextStyle(
                  color: AF.text,
                  fontSize: 44,
                  height: 1.05,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -1.2,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  t.minutes(s.durationMinutes),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AF.exercise, fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              AfAvatar(
                size: 40,
                accent: true,
                photoUrl: trainer?.photoUrl,
                initials: _initials(s.trainer.firstName, s.trainer.lastName),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.personalWorkout,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AF.text,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AF.textSecondary, fontSize: 14),
                    ),
                  ],
                ),
              ),
              if (onChat != null) ...[
                const SizedBox(width: 6),
                AfCircleButton(
                  key: const Key('trainer-chat'),
                  icon: CupertinoIcons.chat_bubble,
                  iconSize: 18,
                  color: Colors.white.withValues(alpha: 0.08),
                  tooltip: t.chatWithTrainer,
                  onTap: onChat,
                ),
              ],
            ],
          ),
          if (actions) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: SecondaryButton(
                    key: const Key('next-session-reschedule'),
                    label: t.reschedule,
                    icon: Icons.edit_calendar_outlined,
                    height: 44,
                    fontSize: 16,
                    color: Colors.white.withValues(alpha: 0.08),
                    badge: Upcoming.sessionActionsEnabled ? null : t.soon,
                    // The client cannot reschedule through the API yet; the trainer manages sessions.
                    onPressed: null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SecondaryButton(
                    key: const Key('next-session-cancel'),
                    label: t.cancelShort,
                    icon: Icons.close_rounded,
                    height: 44,
                    fontSize: 16,
                    color: Colors.white.withValues(alpha: 0.08),
                    foreground: AF.danger,
                    badge: Upcoming.sessionActionsEnabled ? null : t.soon,
                    onPressed: null,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Row of an [InsetList] of sessions: a 46 date block (weekday in the color of the state, date 19 bold), the title,
/// «18:30 · 60 мин · Тренер» and a chevron; history rows lead the second line with the status.
class WorkoutRow extends StatelessWidget {
  const WorkoutRow({super.key, required this.session, required this.fmt, this.onTap, this.showStatus = false});
  final TrainingSession session;
  final Fmt fmt;
  final VoidCallback? onTap;
  final bool showStatus;

  /// Left inset of the row text (and of the separators between rows).
  static const textInset = 16.0 + 46 + 14;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final s = session;
    final club = fmt.toClub(s.startsAt);
    final status = showStatus ? _statusStyle(t, s) : null;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 48,
                decoration: BoxDecoration(color: AF.card2, borderRadius: BorderRadius.circular(12)),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      DateFormat('EEE', fmt.locale).format(club).replaceAll('.', '').toUpperCase(),
                      maxLines: 1,
                      style: TextStyle(color: _weekdayColor(s), fontSize: 11, height: 1.1, fontWeight: FontWeight.w600),
                    ),
                    Text(
                      '${club.day}',
                      style: const TextStyle(color: AF.text, fontSize: 19, height: 1.15, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.personalWorkout,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AF.text, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    // History rows lead with the status so the title is not squeezed by a trailing label.
                    Text.rich(
                      TextSpan(
                        children: [
                          if (status != null)
                            TextSpan(
                              text: '${status.$1} · ',
                              style: TextStyle(color: status.$2, fontWeight: FontWeight.w600),
                            ),
                          TextSpan(
                            text: '${fmt.time(s.startsAt)} · ${t.minutes(s.durationMinutes)} · ${s.trainer.fullName}',
                          ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AF.textSecondary, fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right_rounded, color: AF.textTertiary, size: 22),
            ],
          ),
        ),
      ),
    );
  }

  /// Metric colors for planned and held sessions; grey for one that ended unmarked, red for a cancelled one.
  static Color _weekdayColor(TrainingSession s) => switch (s.status) {
    TrainingSessionStatus.scheduled when s.hasEndedUnmarked(DateTime.now()) => AF.textSecondary,
    TrainingSessionStatus.scheduled => AF.stand,
    TrainingSessionStatus.completed => AF.exercise,
    TrainingSessionStatus.cancelled => AF.danger,
  };
}

(String, Color)? _statusStyle(AppLocalizations t, TrainingSession s) => switch (s.status) {
  TrainingSessionStatus.scheduled when s.hasEndedUnmarked(DateTime.now()) => (t.sessionEnded, AF.textSecondary),
  TrainingSessionStatus.scheduled => null,
  TrainingSessionStatus.completed => (t.sessionCompleted, AF.green),
  TrainingSessionStatus.cancelled => (t.sessionCancelled, AF.danger),
};

/// Past sessions in one inset list card, paged on demand («Показать ещё» at the bottom of the card).
class _HistoryList extends StatelessWidget {
  const _HistoryList({super.key, required this.first, required this.fmt, required this.onOpen});
  final Paged<TrainingSession> first;
  final Fmt fmt;
  final ValueChanged<TrainingSession> onOpen;

  @override
  Widget build(BuildContext context) {
    final firstId = first.items.first.id;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AF.radiusList),
      child: ColoredBox(
        color: AF.card,
        child: LoadMoreList<TrainingSession>(
          first: first,
          loadPage: (page) => context.read<ClientRepository>().sessionHistory(page: page),
          idOf: (s) => s.id,
          itemBuilder: (context, s) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (s.id != firstId) const Divider(height: 1, thickness: 1, indent: WorkoutRow.textInset, color: AF.sep),
              WorkoutRow(session: s, fmt: fmt, showStatus: true, onTap: () => onOpen(s)),
            ],
          ),
        ),
      ),
    );
  }
}

/// «Ваш тренер»: avatar 48 (photo, or initials on Exercise), name and specialization, chevron to the trainer's
/// profile; without a trainer it leads to the Trainers tab.
class _TrainerCard extends StatelessWidget {
  const _TrainerCard({required this.trainer, required this.onOpen, this.solo = false});
  final Trainer? trainer;
  final bool solo;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final tr = trainer;
    return AfCard(
      radius: AF.radiusList,
      onTap: onOpen == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onOpen!();
            },
      child: Row(
        children: [
          if (tr != null)
            AfAvatar(size: 48, accent: true, photoUrl: tr.photoUrl, initials: _initials(tr.firstName, tr.lastName))
          else
            IconBadge(
              icon: solo ? Icons.directions_run_rounded : Icons.person_search_rounded,
              color: AF.stand,
              circle: true,
              size: 48,
            ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr?.fullName ?? (solo ? t.withoutTrainerTitle : t.noTrainer),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AF.text, fontSize: 16, fontWeight: FontWeight.w600),
                ),
                if (tr == null) ...[
                  const SizedBox(height: 2),
                  Text(
                    t.chooseTrainer,
                    style: const TextStyle(color: AF.exercise, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ] else if (tr.specialization != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    tr.specialization!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AF.textSecondary, fontSize: 14),
                  ),
                ],
              ],
            ),
          ),
          if (onOpen != null) ...[
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right_rounded, color: AF.textTertiary, size: 22),
          ],
        ],
      ),
    );
  }
}

/// Read-only session details: title and status, the time in large type, then date, trainer and note rows.
void _showDetails(BuildContext context, TrainingSession s, Fmt fmt) {
  final t = AppLocalizations.of(context);
  final status = _statusStyle(t, s);
  Widget row(IconData icon, Color color, String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListIcon(icon, color: color, iconColor: AF.onAccent, size: 28),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(text, style: const TextStyle(color: AF.text, fontSize: 16, height: 1.3)),
          ),
        ),
      ],
    ),
  );
  final rows = [
    row(CupertinoIcons.calendar, AF.exercise, _capitalize(fmt.weekdayDate(s.startsAt))),
    row(CupertinoIcons.person_fill, AF.stand, s.trainer.fullName),
    if (s.notes != null) row(CupertinoIcons.square_pencil, AF.move, s.notes!),
  ];
  showAfSheet<void>(
    context,
    builder: (_) => SingleChildScrollView(
      child: Column(
        key: const Key('session-details'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  t.personalWorkout,
                  style: const TextStyle(
                    color: AF.text,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              if (status != null) StatusChip(label: status.$1, color: status.$2),
            ],
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${fmt.time(s.startsAt)} – ${fmt.time(s.endsAt)}',
                    style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.8),
                  ),
                  TextSpan(
                    text: '  ${t.minutes(s.durationMinutes)}',
                    style: const TextStyle(color: AF.exercise, fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              maxLines: 1,
              style: const TextStyle(color: AF.text),
            ),
          ),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(AF.radiusList),
            child: ColoredBox(
              color: AF.card2,
              child: Column(
                children: [
                  for (var i = 0; i < rows.length; i++) ...[
                    if (i > 0) const Divider(height: 1, thickness: 1, indent: 54, color: AF.sep),
                    rows[i],
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

/// Placeholders in the shape of the screen while it loads.
class _LoadingSkeleton extends StatelessWidget {
  const _LoadingSkeleton();

  @override
  Widget build(BuildContext context) => ListView(
    physics: const NeverScrollableScrollPhysics(),
    padding: EdgeInsets.fromLTRB(AF.side, 8, AF.side, _listBottom(context)),
    children: [
      const Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AfSkeleton(height: 14, width: 120, radius: 7),
                SizedBox(height: 10),
                AfSkeleton(height: 34, width: 200, radius: 10),
              ],
            ),
          ),
          AfSkeleton(height: 38, width: 38, radius: 19),
        ],
      ),
      const SizedBox(height: 20),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [for (var i = 0; i < 7; i++) const AfSkeleton(height: 71, width: 40, radius: 16)],
      ),
      const SizedBox(height: AF.gap),
      const AfSkeleton(height: 26, width: 170, radius: 8),
      const SizedBox(height: 12),
      const AfSkeleton(height: 236),
      const SizedBox(height: 12),
      const AfSkeleton(height: 148, radius: AF.radiusList),
      const SizedBox(height: AF.gap),
      const AfSkeleton(height: 54, radius: 27),
    ],
  );
}

/// Session row of the trainer schedule (inside an inset list): start time and duration, the client, the note, a
/// hint to mark a session that ended unmarked, and the status or a chevron when the session can be acted on.
class SessionTile extends StatelessWidget {
  const SessionTile({super.key, required this.session, required this.fmt, this.onTap, this.now});
  final TrainingSession session;
  final Fmt fmt;
  final VoidCallback? onTap;

  /// Injected in tests; defaults to the current time.
  final DateTime? now;

  /// Left inset of the row text (and of the separators between rows).
  static const textInset = 16.0 + 56 + 14;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final s = session;
    final ended = s.hasEndedUnmarked(now ?? DateTime.now());
    final (String? label, Color color) = switch (s.status) {
      TrainingSessionStatus.scheduled when ended => (t.sessionEnded, AF.textSecondary),
      TrainingSessionStatus.scheduled => (null, AF.exercise),
      TrainingSessionStatus.completed => (t.sessionCompleted, AF.stand),
      TrainingSessionStatus.cancelled => (t.sessionCancelled, AF.danger),
    };
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 56,
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(vertical: 5),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: AF.card2, borderRadius: BorderRadius.circular(12)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      fmt.time(s.startsAt),
                      style: TextStyle(
                        color: s.status == TrainingSessionStatus.cancelled ? AF.textSecondary : AF.text,
                        fontSize: 16,
                        height: 1.15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        t.minutes(s.durationMinutes),
                        maxLines: 1,
                        style: const TextStyle(color: AF.textSecondary, fontSize: 11, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.client.fullName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AF.text, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    if (s.notes != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        s.notes!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AF.textSecondary, fontSize: 13),
                      ),
                    ],
                    if (ended && onTap != null) ...[
                      const SizedBox(height: 3),
                      Text(t.markResultHint, style: const TextStyle(color: AF.warning, fontSize: 13)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (label != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 130),
                  child: StatusChip(label: label, color: color, dot: false),
                )
              else if (onTap != null)
                const Icon(Icons.chevron_right_rounded, color: AF.textTertiary, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}
