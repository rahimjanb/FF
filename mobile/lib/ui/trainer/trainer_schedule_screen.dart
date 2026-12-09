import 'package:flutter/cupertino.dart' show CupertinoDialogAction, CupertinoIcons, CupertinoTheme, CupertinoThemeData;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/config.dart';
import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../l10n/gen/app_localizations.dart';
import '../client/workouts_screen.dart' show SessionTile;
import '../formatters.dart';
import '../theme.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';

/// Trainer's schedule in the «Apple Fitness» style: large title with today's date, «Новая тренировка», then the
/// upcoming sessions and the last 7 days grouped by day in inset lists. Tapping a session that is still scheduled
/// offers to mark it held (once it has started) or to cancel it (with a confirmation).
class TrainerScheduleScreen extends StatefulWidget {
  const TrainerScheduleScreen({super.key});
  @override
  State<TrainerScheduleScreen> createState() => _TrainerScheduleScreenState();
}

/// Space under the list: the floating tab bar (part of the bottom padding in the cabinet) plus a gap.
double _listBottom(BuildContext context) => MediaQuery.paddingOf(context).bottom + 24;

Widget _side(Widget child) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: AF.side),
  child: child,
);

String _capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

String _initials(PersonRef p) =>
    [p.firstName, p.lastName].where((s) => s.isNotEmpty).map((s) => s.characters.first.toUpperCase()).join();

/// Club calendar day of an instant.
DateTime _clubDay(Fmt fmt, DateTime instant) {
  final c = fmt.toClub(instant);
  return DateTime(c.year, c.month, c.day);
}

/// «Сегодня», «Завтра» or «Четверг, 3 декабря».
String _dayTitle(AppLocalizations t, Fmt fmt, DateTime instant) {
  final day = _clubDay(fmt, instant);
  final today = fmt.clubToday();
  if (day == today) return t.todayLabel;
  if (day == DateTime(today.year, today.month, today.day + 1)) return t.tomorrowLabel;
  return _capitalize(fmt.weekdayDate(instant));
}

class _TrainerScheduleScreenState extends State<TrainerScheduleScreen> {
  int _version = 0;

  Future<void> _create(TrainerRepository repo) async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: AF.card,
      builder: (_) => _NewSessionSheet(repo: repo),
    );
    if (created == true) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final repo = context.read<TrainerRepository>();
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    return Scaffold(
      backgroundColor: AF.bg,
      body: SafeArea(
        bottom: false,
        child: AsyncView<List<TrainingSession>>(
          key: ValueKey(_version),
          load: repo.sessions,
          loading: (_) => const _ScheduleSkeleton(),
          builder: (context, sessions, reload) {
            // The API returns the last 7 days through the next 30. Unmarked past sessions stay actionable.
            final now = DateTime.now();
            final upcoming = sessions.where((s) => s.endsAt.isAfter(now)).toList();
            final past = sessions.where((s) => !s.endsAt.isAfter(now)).toList().reversed.toList();
            Widget tile(TrainingSession s) => SessionTile(
              session: s,
              fmt: fmt,
              onTap: s.status == TrainingSessionStatus.scheduled ? () => _actions(context, repo, s, reload) : null,
            );
            return RefreshIndicator(
              color: AF.exercise,
              onRefresh: reload,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(bottom: _listBottom(context)),
                children: [
                  LargeTitleHeader(
                    overline: DateFormat('EEEE, d MMM', fmt.locale).format(fmt.clubToday()),
                    title: t.schedule,
                  ),
                  _side(
                    PrimaryButton(
                      label: t.newSession,
                      icon: Icons.add_rounded,
                      iconLeading: true,
                      height: 50,
                      onPressed: () => _create(repo),
                    ),
                  ),
                  const SizedBox(height: AF.gap),
                  _side(_CountHeader(title: t.upcoming, count: upcoming.length)),
                  if (upcoming.isEmpty)
                    _side(_EmptyCard(icon: CupertinoIcons.calendar, title: t.noSessions))
                  else
                    ..._byDay(t, fmt, upcoming, tile),
                  if (past.isNotEmpty) ...[
                    const SizedBox(height: AF.gap),
                    _side(SectionHeader(t.pastWeek)),
                    ..._byDay(t, fmt, past, tile),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// Consecutive sessions of the same club day under a day caption, each day in its own inset list.
  List<Widget> _byDay(
    AppLocalizations t,
    Fmt fmt,
    List<TrainingSession> sessions,
    Widget Function(TrainingSession) tile,
  ) {
    final groups = <List<TrainingSession>>[];
    for (final s in sessions) {
      if (groups.isEmpty || _clubDay(fmt, groups.last.first.startsAt) != _clubDay(fmt, s.startsAt)) groups.add([]);
      groups.last.add(s);
    }
    return [
      for (var i = 0; i < groups.length; i++) ...[
        Padding(
          padding: EdgeInsets.fromLTRB(AF.side + 4, i == 0 ? 2 : 16, AF.side, 8),
          child: Text(
            _dayTitle(t, fmt, groups[i].first.startsAt),
            style: const TextStyle(color: AF.textSecondary, fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
        _side(InsetList(dividerIndent: SessionTile.textInset, children: [for (final s in groups[i]) tile(s)])),
      ],
    ];
  }

  Future<void> _actions(
    BuildContext context,
    TrainerRepository repo,
    TrainingSession s,
    Future<void> Function() reload,
  ) async {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final completed = await showAfSheet<bool>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AfAvatar(size: 44, soft: true, initials: _initials(s.client)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.client.fullName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AF.text, fontSize: 17, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_dayTitle(t, fmt, s.startsAt)} · ${fmt.time(s.startsAt)}–${fmt.time(s.endsAt)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AF.caption,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (s.notes != null) ...[
            const SizedBox(height: 12),
            Text(s.notes!, style: const TextStyle(color: AF.textMuted, fontSize: 15, height: 1.35)),
          ],
          const SizedBox(height: 16),
          _SheetGroup(
            children: [
              if (s.startsAt.isBefore(DateTime.now()))
                ListRow(
                  key: const Key('session-complete'),
                  leading: const ListIcon(Icons.check_rounded, color: AF.exercise, iconColor: AF.onAccent),
                  title: t.markCompleted,
                  chevron: false,
                  onTap: () => Navigator.pop(ctx, true),
                ),
              ListRow(
                key: const Key('session-cancel'),
                leading: const ListIcon(Icons.close_rounded, color: AF.danger),
                title: t.cancelSession,
                titleColor: AF.danger,
                chevron: false,
                onTap: () => Navigator.pop(ctx, false),
              ),
            ],
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
    if (completed == null || !context.mounted) return;
    // Cancelling cannot be undone, so it needs an explicit confirmation.
    if (!completed && await _confirmCancel(context) != true) return;
    try {
      await repo.setSessionStatus(s.id, completed: completed);
      if (context.mounted) showSnack(context, completed ? t.sessionMarkedCompleted : t.sessionMarkedCancelled);
    } catch (e) {
      if (context.mounted) showSnack(context, errorText(t, e));
    }
    // Reload in both cases: on a conflict the list shows the status set elsewhere.
    await reload();
  }

  /// Native confirmation: a Cupertino alert with a destructive action on iOS, a Material one elsewhere.
  Future<bool?> _confirmCancel(BuildContext context) {
    final t = AppLocalizations.of(context);
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    return showAdaptiveDialog<bool>(
      context: context,
      builder: (ctx) {
        Widget action(String label, bool value, {Key? key, bool destructive = false}) => ios
            ? CupertinoDialogAction(
                key: key,
                isDestructiveAction: destructive,
                onPressed: () => Navigator.pop(ctx, value),
                child: Text(label),
              )
            : TextButton(
                key: key,
                onPressed: () => Navigator.pop(ctx, value),
                child: Text(label, style: destructive ? const TextStyle(color: AF.danger) : null),
              );
        return CupertinoTheme(
          data: const CupertinoThemeData(primaryColor: AF.exercise, brightness: Brightness.dark),
          child: AlertDialog.adaptive(
            title: Text(t.cancelSessionConfirm),
            content: Text(t.cancelSessionConfirmBody),
            actions: [
              action(t.keepSession, false),
              action(t.cancelSession, true, key: const Key('session-cancel-confirm'), destructive: true),
            ],
          ),
        );
      },
    );
  }
}

/// Section title with the number of items in a capsule.
class _CountHeader extends StatelessWidget {
  const _CountHeader({required this.title, required this.count});
  final String title;
  final int count;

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
          constraints: const BoxConstraints(minWidth: 24),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: AF.card2, borderRadius: BorderRadius.circular(99)),
          child: Text(
            '$count',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AF.textSecondary, fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.icon, required this.title});
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) => AfCard(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
    child: Column(
      children: [
        IconBadge(icon: icon, circle: true, size: 52),
        const SizedBox(height: 14),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AF.text, fontSize: 17, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}

/// Rows on [AF.card2] inside a sheet (an [InsetList] would merge with the sheet background).
class _SheetGroup extends StatelessWidget {
  const _SheetGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: ColoredBox(
      color: AF.card2,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, thickness: 1, indent: 60, color: AF.sep),
            children[i],
          ],
        ],
      ),
    ),
  );
}

class _ScheduleSkeleton extends StatelessWidget {
  const _ScheduleSkeleton();

  @override
  Widget build(BuildContext context) => ListView(
    physics: const NeverScrollableScrollPhysics(),
    padding: const EdgeInsets.fromLTRB(AF.side, 8, AF.side, 0),
    children: const [
      AfSkeleton(height: 14, width: 130, radius: 7),
      SizedBox(height: 10),
      AfSkeleton(height: 34, width: 210, radius: 10),
      SizedBox(height: 18),
      AfSkeleton(height: 50, radius: 25),
      SizedBox(height: AF.gap),
      AfSkeleton(height: 26, width: 170, radius: 8),
      SizedBox(height: 14),
      AfSkeleton(height: 146, radius: AF.radiusList),
      SizedBox(height: 16),
      AfSkeleton(height: 74, radius: AF.radiusList),
    ],
  );
}

class _NewSessionSheet extends StatefulWidget {
  const _NewSessionSheet({required this.repo});
  final TrainerRepository repo;
  @override
  State<_NewSessionSheet> createState() => _NewSessionSheetState();
}

class _NewSessionSheetState extends State<_NewSessionSheet> {
  late final Future<List<TrainerClient>> _clients = widget.repo.allClients();
  final _notes = TextEditingController();
  String? _clientId;
  late DateTime _date;
  TimeOfDay _time = const TimeOfDay(hour: 10, minute: 0);
  int _duration = 60;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _date = Fmt('ru').clubToday().add(const Duration(days: 1));
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  /// Picked date and time are club-local; convert to a UTC instant for the API.
  DateTime get _startsAtUtc =>
      DateTime.utc(_date.year, _date.month, _date.day, _time.hour, _time.minute).subtract(AppConfig.clubUtcOffset);

  Future<void> _submit() async {
    if (_clientId == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repo.createSession(
        clientId: _clientId!,
        startsAtUtc: _startsAtUtc,
        durationMinutes: _duration,
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(AppLocalizations.of(context), e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final theme = Theme.of(context);
    // Fields on the graphite sheet: one step lighter than the sheet itself.
    return Theme(
      data: theme.copyWith(inputDecorationTheme: theme.inputDecorationTheme.copyWith(fillColor: AF.card2)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(AF.side, 0, AF.side, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: FutureBuilder<List<TrainerClient>>(
          future: _clients,
          builder: (context, snap) {
            if (snap.hasError) return ErrorView(error: snap.error!, onRetry: () => Navigator.pop(context));
            if (!snap.hasData) return const SizedBox(height: 200, child: LoadingView());
            final clients = snap.data!;
            if (clients.isEmpty) return MessageView(icon: CupertinoIcons.person_2, title: t.noClients);
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(t.newSession, style: AF.sectionTitle),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: _clientId,
                    dropdownColor: AF.card2,
                    borderRadius: BorderRadius.circular(14),
                    decoration: InputDecoration(labelText: t.client),
                    items: [for (final c in clients) DropdownMenuItem(value: c.id, child: Text(c.fullName))],
                    onChanged: (v) => setState(() => _clientId = v),
                  ),
                  if (_clientId != null &&
                      !(clients.firstWhere((c) => c.id == _clientId).currentMembership?.isUsable ?? false))
                    Padding(
                      key: const Key('client-membership-warning'),
                      padding: const EdgeInsets.only(top: 8, left: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.warning_amber_rounded, color: AF.warning, size: 18),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              t.clientNoActiveMembership,
                              style: const TextStyle(color: AF.warning, fontSize: 13, height: 1.3),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _PickerField(
                          label: t.date,
                          value: fmt.date(_date),
                          onTap: () async {
                            final today = fmt.clubToday();
                            final d = await showDatePicker(
                              context: context,
                              initialDate: _date,
                              firstDate: today,
                              // Further ahead the session would not be in the schedule; the API refuses it too.
                              lastDate: today.add(const Duration(days: TrainerRepository.scheduleDaysAhead)),
                            );
                            if (d != null) setState(() => _date = d);
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _PickerField(
                          label: t.time,
                          value: _time.format(context),
                          onTap: () async {
                            final tm = await showTimePicker(context: context, initialTime: _time);
                            if (tm != null) setState(() => _time = tm);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: _duration,
                    dropdownColor: AF.card2,
                    borderRadius: BorderRadius.circular(14),
                    decoration: InputDecoration(labelText: t.duration),
                    items: [
                      for (final m in [30, 45, 60, 90, 120]) DropdownMenuItem(value: m, child: Text(t.minutes(m))),
                    ],
                    onChanged: (v) => setState(() => _duration = v ?? 60),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _notes,
                    maxLength: 1000,
                    maxLines: 2,
                    decoration: InputDecoration(labelText: t.notes),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_error!, style: const TextStyle(color: AF.danger, fontSize: 14)),
                    ),
                  const SizedBox(height: 4),
                  PrimaryButton(label: t.create, loading: _busy, onPressed: _clientId == null ? null : _submit),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PickerField extends StatelessWidget {
  const _PickerField({required this.label, required this.value, required this.onTap});
  final String label, value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(12),
    onTap: onTap,
    child: InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
  );
}
