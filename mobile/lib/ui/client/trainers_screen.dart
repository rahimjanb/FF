import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/config.dart';
import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../l10n/gen/app_localizations.dart';
import '../formatters.dart';
import '../theme.dart';
import '../upcoming.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';

class _TrainersData {
  _TrainersData(this.trainers, this.requests, this.profile);
  final List<Trainer> trainers;
  final List<TrainerRequest> requests;
  final ClientProfile profile;

  String? get myTrainerId => profile.assignedTrainer?.id;

  /// The directory has no contacts; the client's own trainer comes with them in the profile.
  TrainerContacts get myContacts => profile.assignedTrainer?.contacts ?? TrainerContacts.none;

  /// Training on their own: only while no trainer is assigned.
  bool get withoutTrainer => profile.withoutTrainer && myTrainerId == null;

  /// The assigned trainer, also when they are no longer in the directory (deactivated by the club): the client
  /// still has them, so the screen must not offer «Без тренера» or say that no trainer is chosen.
  Trainer? get mine => trainers.where((tr) => tr.id == myTrainerId).firstOrNull ?? profile.assignedTrainer;

  TrainerRequest? pendingFor(String trainerId) =>
      requests.where((r) => r.trainer.id == trainerId && r.status == TrainerRequestStatus.pending).firstOrNull;

  TrainerRequest? get anyPending => requests.where((r) => r.status == TrainerRequestStatus.pending).firstOrNull;
}

/// Club trainers in the «Apple Fitness» style: large title with the number of trainers, search with a filters
/// button, direction chips, the client's own trainer as a photo card, then the list of all trainers in an inset
/// list. Tap opens the profile, where the client sends a request to choose the trainer.
///
/// Only real data is shown: the directions are the trainers' own specializations, the metrics and the meta line
/// come from the experience and the intake status. The API has no rating, clients count or «free today», so those
/// elements of the design are left out rather than mocked.
class TrainersScreen extends StatelessWidget {
  const TrainersScreen({super.key, this.onNavigate});
  final void Function(int tab)? onNavigate;

  static const workoutsTab = 3;

  @override
  Widget build(BuildContext context) {
    final repo = context.read<ClientRepository>();
    Future<_TrainersData> load() async {
      final results = await Future.wait([repo.trainers(), repo.trainerRequests(), repo.profile()]);
      return _TrainersData(
        results[0] as List<Trainer>,
        results[1] as List<TrainerRequest>,
        results[2] as ClientProfile,
      );
    }

    return AfBackground(
      child: SafeArea(
        bottom: false,
        child: AsyncView<_TrainersData>(
          load: load,
          loading: (_) => const _LoadingSkeleton(),
          builder: (context, data, reload) => RefreshIndicator(
            color: AF.exercise,
            backgroundColor: AF.card,
            onRefresh: reload,
            child: _TrainersContent(data: data, reload: reload, onNavigate: onNavigate),
          ),
        ),
      ),
    );
  }
}

double _listBottom(BuildContext context) => MediaQuery.paddingOf(context).bottom + AF.tabBarReserve + 8;

void _snack(BuildContext context, String text) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)));
}

String _initials(Trainer tr) =>
    [tr.firstName, tr.lastName].where((s) => s.isNotEmpty).map((s) => s.characters.first.toUpperCase()).join();

/// «Написать»: the trainer's Telegram when the client may see it; otherwise the chat that is not built yet (debug
/// builds only). Null hides the button.
VoidCallback? _writeAction(BuildContext context, TrainerContacts contacts) {
  final telegram = contacts.telegramUri;
  if (telegram != null) return () => openContact(context, telegram);
  return Upcoming.enabled ? () => Upcoming.chat(context) : null;
}

/// Trainer profile as a bottom sheet. Resolves to `true` when a request was sent or cancelled, also when the
/// sheet is swiped away from the «request sent» screen. [contacts]: Telegram / Instagram the client may see
/// (own trainer or a pending request); by default those of [trainer].
Future<bool> showTrainerSheet(
  BuildContext context, {
  required Trainer trainer,
  required bool isMine,
  TrainerRequest? pending,
  TrainerContacts? contacts,
}) async {
  var changed = false;
  final popped = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: AF.card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AF.radiusHero))),
    builder: (_) => TrainerSheet(
      trainer: trainer,
      isMine: isMine,
      pending: pending,
      contacts: contacts,
      repo: context.read<ClientRepository>(),
      onChanged: () => changed = true,
    ),
  );
  return changed || popped == true;
}

/// Opens a trainer's Telegram or Instagram in the app or the browser.
Future<void> openContact(BuildContext context, Uri uri) => openExternalLink(context, uri);

/// Orders of the list; only those the data can tell apart are offered (see [_sortsFor]).
enum _Sort { name, experience }

/// Name always; experience only when at least one trainer has it filled in.
List<_Sort> _sortsFor(Iterable<Trainer> trainers) => [
  _Sort.name,
  if (trainers.any((tr) => tr.experienceYears != null)) _Sort.experience,
];

/// The direction a trainer is filtered by: their specialization as the club entered it, case-insensitive.
String? _directionKey(Trainer tr) {
  final s = tr.specialization?.trim();
  return s == null || s.isEmpty ? null : s.toLowerCase();
}

/// Directions for the filter chips: the trainers' own specializations, the most common first, then by name.
List<String> _directions(Iterable<Trainer> trainers) {
  final counts = <String, int>{};
  final labels = <String, String>{};
  for (final tr in trainers) {
    final key = _directionKey(tr);
    if (key == null) continue;
    labels.putIfAbsent(key, () => tr.specialization!.trim());
    counts[key] = (counts[key] ?? 0) + 1;
  }
  final keys = counts.keys.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0 ? byCount : a.compareTo(b);
    });
  return [for (final k in keys) labels[k]!];
}

/// Chips stay one line: a long specialization is shortened with an ellipsis.
String _chipLabel(String direction) {
  const max = 24;
  final chars = direction.characters;
  return chars.length <= max ? direction : '${chars.take(max - 1).toString().trimRight()}…';
}

class _TrainersContent extends StatefulWidget {
  const _TrainersContent({required this.data, required this.reload, required this.onNavigate});
  final _TrainersData data;
  final Future<void> Function() reload;
  final void Function(int tab)? onNavigate;

  @override
  State<_TrainersContent> createState() => _TrainersContentState();
}

class _TrainersContentState extends State<_TrainersContent> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  _Sort _sort = _Sort.name;
  bool _onlyAccepting = false;

  /// Selected direction chip ([_directionKey]); null — «Все».
  String? _direction;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String text) {
    setState(() {}); // clear button visibility
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _query = text.trim().toLowerCase());
    });
  }

  void _reset() {
    _debounce?.cancel();
    _search.clear();
    setState(() {
      _query = '';
      _onlyAccepting = false;
      _direction = null;
    });
  }

  Future<void> _open(Trainer tr) async {
    HapticFeedback.selectionClick();
    final mine = tr.id == widget.data.myTrainerId;
    final pending = widget.data.pendingFor(tr.id);
    final changed = await showTrainerSheet(
      context,
      trainer: tr,
      isMine: mine,
      pending: pending,
      contacts: mine ? widget.data.myContacts : pending?.trainerContacts,
    );
    if (changed) await widget.reload();
  }

  /// «Без тренера»: confirm, withdraw a pending request, remember the choice.
  Future<void> _chooseWithoutTrainer() async {
    final t = AppLocalizations.of(context);
    final repo = context.read<ClientRepository>();
    final pending = widget.data.anyPending;
    HapticFeedback.selectionClick();
    final confirmed = await showAfSheet<bool>(
      context,
      builder: (sheetContext) => Column(
        key: const Key('without-trainer-sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconBadge(icon: Icons.directions_run_rounded, color: AF.stand, circle: true),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  t.withoutTrainerOption,
                  style: const TextStyle(color: AF.text, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(t.withoutTrainerOptionHint, style: const TextStyle(color: AF.textSecondary, fontSize: 15, height: 1.4)),
          if (pending != null) ...[
            const SizedBox(height: 10),
            Text(
              t.withoutTrainerCancelsRequest(pending.trainer.fullName),
              style: const TextStyle(color: AF.warning, fontSize: 15, height: 1.35),
            ),
          ],
          const SizedBox(height: 22),
          PrimaryButton(
            key: const Key('without-trainer-confirm'),
            label: t.withoutTrainerConfirm,
            icon: Icons.check_rounded,
            iconLeading: true,
            onPressed: () => Navigator.of(sheetContext).pop(true),
          ),
          const SizedBox(height: 10),
          SecondaryButton(label: t.cancel, onPressed: () => Navigator.of(sheetContext).pop(false)),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await repo.trainWithoutTrainer();
      if (!mounted) return;
      _snack(context, t.withoutTrainerDone);
      await widget.reload();
    } catch (e) {
      if (mounted) _snack(context, errorText(t, e));
    }
  }

  String _sortLabel(AppLocalizations t, _Sort s) => switch (s) {
    _Sort.name => t.sortByName,
    _Sort.experience => t.sortByExperience,
  };

  void _openFilters(List<_Sort> sorts) {
    final t = AppLocalizations.of(context);
    showAfSheet<void>(
      context,
      builder: (_) => StatefulBuilder(
        builder: (sheetContext, setSheet) {
          void update(VoidCallback change) {
            setState(change);
            setSheet(() {});
          }

          final sort = sorts.contains(_sort) ? _sort : _Sort.name;
          return Column(
            key: const Key('trainer-filters'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(t.filters, style: AF.sectionTitle),
              if (sorts.length > 1) ...[
                const SizedBox(height: 18),
                Text(t.sortTitle.toUpperCase(), style: AF.overline),
                const SizedBox(height: 8),
                Segmented(
                  segments: [for (final s in sorts) _sortLabel(t, s)],
                  index: sorts.indexOf(sort),
                  onChanged: (i) => update(() => _sort = sorts[i]),
                ),
              ],
              const SizedBox(height: 18),
              _SheetGroup(
                children: [
                  ListRow(
                    leading: const ListIcon(Icons.how_to_reg_rounded, color: AF.green),
                    title: t.onlyAccepting,
                    trailing: AfToggle(
                      key: const Key('only-accepting'),
                      value: _onlyAccepting,
                      onChanged: (v) => update(() => _onlyAccepting = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final d = widget.data;
    final mine = d.mine;
    final others = d.trainers.where((tr) => tr.id != d.myTrainerId).toList();

    // Direction chips only when choosing one can change the list.
    final directions = _directions(others);
    final showDirections =
        directions.length > 1 || (directions.length == 1 && others.any((tr) => _directionKey(tr) == null));
    final direction = showDirections && directions.any((x) => x.toLowerCase() == _direction) ? _direction : null;

    final sorts = _sortsFor(others);
    final sort = sorts.contains(_sort) ? _sort : _Sort.name;
    final filtersActive = _query.isNotEmpty || _onlyAccepting || direction != null;
    final shown =
        others
            .where((tr) => !_onlyAccepting || tr.isAcceptingClients)
            .where((tr) => direction == null || _directionKey(tr) == direction)
            .where(
              (tr) =>
                  _query.isEmpty ||
                  tr.fullName.toLowerCase().contains(_query) ||
                  (tr.specialization?.toLowerCase().contains(_query) ?? false),
            )
            .toList()
          ..sort(
            (a, b) => switch (sort) {
              _Sort.name => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()),
              _Sort.experience => (b.experienceYears ?? -1).compareTo(a.experienceYears ?? -1),
            },
          );
    // Trainers with a pending request first: in a long list they would otherwise be far below the fold.
    final ordered = [
      ...shown.where((tr) => d.pendingFor(tr.id) != null),
      ...shown.where((tr) => d.pendingFor(tr.id) == null),
    ];
    final pending = d.anyPending;

    Widget side(Widget child) =>
        Padding(padding: const EdgeInsets.symmetric(horizontal: AF.side), child: child);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: 8, bottom: _listBottom(context)),
      children: [
        LargeTitleHeader(overline: t.trainersOverline(d.trainers.length), title: t.tabTrainers),
        side(
          _SearchBar(
            controller: _search,
            onChanged: _onSearch,
            onClear: () {
              _debounce?.cancel();
              _search.clear();
              setState(() => _query = '');
            },
            onFilters: () => _openFilters(sorts),
            filtersActive: _onlyAccepting || sort != _Sort.name,
          ),
        ),
        if (showDirections) ...[
          const SizedBox(height: 12),
          SingleChildScrollView(
            key: const Key('trainer-directions'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AF.side),
            child: Row(
              spacing: 8,
              children: [
                AfChip(
                  key: const Key('direction-all'),
                  label: t.trainersFilterAll,
                  selected: direction == null,
                  onTap: () => setState(() => _direction = null),
                ),
                for (final label in directions)
                  AfChip(
                    key: Key('direction-${label.toLowerCase()}'),
                    label: _chipLabel(label),
                    selected: direction == label.toLowerCase(),
                    onTap: () => setState(
                      () => _direction = direction == label.toLowerCase() ? null : label.toLowerCase(),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ] else
          const SizedBox(height: 20),
        if (mine != null)
          side(
            _MyTrainerCard(
              trainer: mine,
              onOpen: () => _open(mine),
              onChat: _writeAction(context, d.myContacts),
              onBook: widget.onNavigate == null ? null : () => widget.onNavigate!(TrainersScreen.workoutsTab),
            ),
          )
        else if (d.withoutTrainer && pending == null)
          side(const _WithoutTrainerSelected())
        else
          side(
            InsetList(
              dividerIndent: 70,
              children: [
                ListRow(
                  key: const Key('choose-trainer-hint'),
                  leading: pending == null
                      ? const IconBadge(icon: Icons.person_search_rounded, color: AF.stand, size: 40, circle: true)
                      : const IconBadge(icon: Icons.hourglass_top_rounded, color: AF.warning, size: 40, circle: true),
                  title: pending == null ? t.noTrainer : t.pendingRequestTo(pending.trainer.fullName),
                  subtitle: pending == null ? t.chooseYourTrainerHint : t.trainersPendingHint,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                ),
                ListRow(
                  key: const Key('without-trainer-option'),
                  leading: const IconBadge(
                    icon: Icons.directions_run_rounded,
                    color: AF.exercise,
                    size: 40,
                    circle: true,
                  ),
                  title: t.withoutTrainerOption,
                  subtitle: t.withoutTrainerOptionHint,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  onTap: _chooseWithoutTrainer,
                ),
              ],
            ),
          ),
        const SizedBox(height: AF.gap + 4),
        if (d.trainers.isEmpty)
          side(_MessageCard(icon: Icons.groups_outlined, title: t.noTrainers))
        else if (others.isNotEmpty) ...[
          side(
            SectionHeader(
              t.allTrainers,
              trailing: sorts.length > 1
                  ? _SortMenu(
                      sorts: sorts,
                      selected: sort,
                      label: (s) => _sortLabel(t, s),
                      onSelected: (s) {
                        HapticFeedback.selectionClick();
                        setState(() => _sort = s);
                      },
                    )
                  : null,
            ),
          ),
          if (ordered.isEmpty)
            side(
              _MessageCard(
                key: const Key('nothing-found'),
                icon: Icons.search_rounded,
                title: t.nothingFound,
                action: filtersActive
                    ? SecondaryButton(
                        label: t.resetFilters,
                        icon: Icons.refresh_rounded,
                        height: 44,
                        fontSize: 15,
                        expand: false,
                        onPressed: _reset,
                      )
                    : null,
              ),
            )
          else
            side(
              InsetList(
                dividerIndent: 78,
                children: [
                  for (final tr in ordered)
                    _TrainerRow(trainer: tr, pending: d.pendingFor(tr.id) != null, onTap: () => _open(tr)),
                ],
              ),
            ),
        ],
        if (d.requests.isNotEmpty) ...[
          const SizedBox(height: AF.gap + 4),
          side(SectionHeader(t.myRequests)),
          side(InsetList(dividerIndent: 16, children: [for (final r in d.requests) _RequestRow(request: r)])),
        ],
      ],
    );
  }
}

/// Search field ([AF.card], radius 12, 40 high) and the round filters button next to it.
class _SearchBar extends StatelessWidget {
  const _SearchBar({
    required this.controller,
    required this.onChanged,
    required this.onClear,
    required this.onFilters,
    required this.filtersActive,
  });
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear, onFilters;
  final bool filtersActive;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    const text = TextStyle(color: AF.text, fontSize: 16, letterSpacing: 0);
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  height: 40,
                  decoration: BoxDecoration(color: AF.card, borderRadius: BorderRadius.circular(12)),
                ),
                Row(
                  children: [
                    const SizedBox(width: 12),
                    const Icon(Icons.search_rounded, color: AF.textSecondary, size: 21),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        key: const Key('trainer-search'),
                        controller: controller,
                        onChanged: onChanged,
                        cursorColor: AF.exercise,
                        textInputAction: TextInputAction.search,
                        style: text,
                        decoration: InputDecoration(
                          isCollapsed: true,
                          contentPadding: EdgeInsets.zero,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          hintText: t.trainersSearchHint,
                          hintMaxLines: 1,
                          hintStyle: text.copyWith(color: AF.textSecondary),
                        ),
                      ),
                    ),
                    if (controller.text.isNotEmpty)
                      Semantics(
                        button: true,
                        label: t.clearSearch,
                        child: GestureDetector(
                          key: const Key('trainer-search-clear'),
                          behavior: HitTestBehavior.opaque,
                          onTap: onClear,
                          child: const SizedBox(
                            width: 40,
                            height: 44,
                            child: Icon(Icons.cancel_rounded, color: AF.textTertiary, size: 19),
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 12),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          AfCircleButton(
            key: const Key('trainer-filters-button'),
            icon: Icons.tune_rounded,
            size: 40,
            iconSize: 20,
            tooltip: t.filters,
            dot: filtersActive,
            iconColor: filtersActive ? AF.exercise : AF.text,
            onTap: () {
              HapticFeedback.selectionClick();
              onFilters();
            },
          ),
        ],
      ),
    );
  }
}

/// «По имени ⌄»: accent label of the section header that opens the list of orders.
class _SortMenu extends StatelessWidget {
  const _SortMenu({required this.sorts, required this.selected, required this.label, required this.onSelected});
  final List<_Sort> sorts;
  final _Sort selected;
  final String Function(_Sort) label;
  final ValueChanged<_Sort> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<_Sort>(
    key: const Key('trainer-sort'),
    initialValue: selected,
    tooltip: AppLocalizations.of(context).sortTitle,
    color: AF.card2,
    position: PopupMenuPosition.under,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    onSelected: onSelected,
    itemBuilder: (_) => [
      for (final s in sorts)
        PopupMenuItem(
          value: s,
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: Text(label(s), style: const TextStyle(color: AF.text, fontSize: 16)),
              ),
              if (s == selected) const Icon(Icons.check_rounded, color: AF.exercise, size: 20),
            ],
          ),
        ),
    ],
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label(selected), style: AF.link),
          const SizedBox(width: 2),
          const Icon(Icons.keyboard_arrow_down_rounded, color: AF.exercise, size: 20),
        ],
      ),
    ),
  );
}

/// The client's own trainer: photo across the top (initials without one) with the «Ваш тренер» badge, name,
/// direction, the experience metric and «Написать» / «Записаться».
class _MyTrainerCard extends StatelessWidget {
  const _MyTrainerCard({required this.trainer, required this.onOpen, required this.onChat, required this.onBook});
  final Trainer trainer;
  final VoidCallback onOpen;

  /// Null hides the button; with neither button the card has no button row.
  final VoidCallback? onChat, onBook;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final tr = trainer;
    return AfCard(
      key: const Key('my-trainer'),
      radius: AF.radiusHero,
      padding: EdgeInsets.zero,
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(AF.radiusHero)),
            child: Stack(
              children: [
                _TrainerCover(trainer: tr),
                Positioned(left: 14, top: 14, child: _YourTrainerBadge(label: t.currentTrainerBadge)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr.fullName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AF.text, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3),
                ),
                if (tr.specialization != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    tr.specialization!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AF.textSecondary, fontSize: 14, height: 1.3),
                  ),
                ],
                // Only the experience is in the API; rating and clients count are not shown.
                if (tr.experienceYears != null) ...[
                  const SizedBox(height: 14),
                  _Metric(value: t.yearsShort(tr.experienceYears!), label: t.experienceLabel, color: AF.exercise),
                ],
                if (onChat != null || onBook != null) ...[
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (context, c) {
                      final book = onBook == null
                          ? null
                          : PrimaryButton(
                              key: const Key('my-trainer-book'),
                              label: t.bookWithTrainer,
                              icon: CupertinoIcons.calendar_badge_plus,
                              iconLeading: true,
                              height: 46,
                              fontSize: 16,
                              onPressed: onBook,
                            );
                      final chat = onChat == null
                          ? null
                          : SecondaryButton(
                              key: const Key('my-trainer-chat'),
                              label: t.writeToTrainer,
                              icon: CupertinoIcons.chat_bubble,
                              height: 46,
                              fontSize: 16,
                              onPressed: onChat,
                            );
                      if (chat == null) return book!;
                      if (book == null) return chat;
                      // Two equal capsules; one under the other on very narrow screens.
                      if (c.maxWidth < 280) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [chat, const SizedBox(height: 10), book],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: chat),
                          const SizedBox(width: 10),
                          Expanded(child: book),
                        ],
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 210 high photo (cover), or the initials on [AF.card2] while there is no photo or it fails to load.
class _TrainerCover extends StatelessWidget {
  const _TrainerCover({required this.trainer});
  final Trainer trainer;

  static const _photoHeight = 210.0;
  static const _initialsHeight = 150.0;

  @override
  Widget build(BuildContext context) {
    final initials = SizedBox(
      height: trainer.photoUrl == null ? _initialsHeight : _photoHeight,
      child: ColoredBox(
        color: AF.card2,
        child: Center(child: AfAvatar(size: 84, initials: _initials(trainer))),
      ),
    );
    if (trainer.photoUrl == null) return initials;
    return SizedBox(
      height: _photoHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: AF.card2),
          Image.network(
            AppConfig.resolve(trainer.photoUrl!),
            fit: BoxFit.cover,
            alignment: const Alignment(0, -0.35),
            gaplessPlayback: true,
            frameBuilder: (context, child, frame, sync) => sync
                ? child
                : AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: const Duration(milliseconds: 250),
                    child: child,
                  ),
            errorBuilder: (_, _, _) => initials,
          ),
        ],
      ),
    );
  }
}

/// «✓ Ваш тренер» over the photo: black 65% capsule, accent badge icon, 12 semibold.
class _YourTrainerBadge extends StatelessWidget {
  const _YourTrainerBadge({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(8, 6, 11, 6),
    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(99)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.verified_outlined, size: 15, color: AF.exercise),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(color: AF.text, fontSize: 12, fontWeight: FontWeight.w600)),
      ],
    ),
  );
}

/// Metric of the own-trainer card: value 22 bold in [color], caption 13 under it.
class _Metric extends StatelessWidget {
  const _Metric({required this.value, required this.label, required this.color});
  final String value, label;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        value,
        style: TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3),
      ),
      const SizedBox(height: 1),
      Text(label, style: AF.caption),
    ],
  );
}

/// «Вы занимаетесь без тренера» once chosen.
class _WithoutTrainerSelected extends StatelessWidget {
  const _WithoutTrainerSelected();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return InsetList(
      children: [
        ListRow(
          key: const Key('without-trainer-selected'),
          leading: const IconBadge(icon: Icons.directions_run_rounded, color: AF.exercise, size: 40, circle: true),
          title: t.withoutTrainerSelected,
          subtitle: t.withoutTrainerSelectedHint,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          trailing: const Icon(Icons.check_circle_rounded, color: AF.exercise, size: 24),
        ),
      ],
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({super.key, required this.icon, required this.title, this.action});
  final IconData icon;
  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => AfCard(
    radius: AF.radiusList,
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
    child: Column(
      children: [
        IconBadge(icon: icon, color: AF.textSecondary, iconColor: AF.text, size: 48, circle: true),
        const SizedBox(height: 12),
        Text(title, textAlign: TextAlign.center, style: AF.cardTitle),
        if (action != null) ...[const SizedBox(height: 16), action!],
      ],
    ),
  );
}

/// Row of the trainer list: avatar 48 (photo or accent initials), name 16 semibold, direction 13 and a meta line
/// 12 from real data (experience, request pending or intake closed); chevron.
class _TrainerRow extends StatelessWidget {
  const _TrainerRow({required this.trainer, required this.pending, required this.onTap});
  final Trainer trainer;
  final bool pending;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final tr = trainer;
    final meta = <Widget>[
      if (tr.experienceYears != null)
        Text(t.yearsShort(tr.experienceYears!), style: const TextStyle(color: AF.textSecondary, fontSize: 12)),
      if (pending)
        _Dot(label: t.requestPending, color: AF.warning)
      else if (!tr.isAcceptingClients)
        Text(t.notAcceptingClients, style: const TextStyle(color: AF.textTertiary, fontSize: 12)),
    ];
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            children: [
              AfAvatar(size: 48, soft: true, photoUrl: tr.photoUrl, initials: _initials(tr)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr.fullName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AF.text, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    if (tr.specialization != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        tr.specialization!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AF.caption,
                      ),
                    ],
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Wrap(spacing: 10, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: meta),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right_rounded, color: AF.textTertiary, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}

/// Colored dot and a 12 label («● На рассмотрении»).
class _Dot extends StatelessWidget {
  const _Dot({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 5),
      Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
    ],
  );
}

(String, Color) _clientRequestStyle(AppLocalizations t, TrainerRequestStatus s) => switch (s) {
  TrainerRequestStatus.pending => (t.requestPending, AF.warning),
  TrainerRequestStatus.accepted => (t.requestAccepted, AF.green),
  TrainerRequestStatus.rejected => (t.requestRejected, AF.danger),
  TrainerRequestStatus.cancelled => (t.requestCancelled, AF.textSecondary),
};

class _RequestRow extends StatelessWidget {
  const _RequestRow({required this.request});
  final TrainerRequest request;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final (label, color) = _clientRequestStyle(t, request.status);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  request.trainer.fullName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AF.rowTitle,
                ),
                const SizedBox(height: 2),
                Text(fmt.dateTime(request.createdAt), style: AF.caption),
                // Only the trainer's own answer: cancelled requests have no comment from the trainer (older ones may
                // carry a technical note from the server).
                if (request.responseComment != null &&
                    (request.status == TrainerRequestStatus.accepted ||
                        request.status == TrainerRequestStatus.rejected)) ...[
                  const SizedBox(height: 4),
                  Text(
                    t.trainerComment(request.responseComment!),
                    style: const TextStyle(color: AF.textMuted, fontSize: 13),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          StatusChip(label: label, color: color),
        ],
      ),
    );
  }
}

/// Placeholder in the shape of the screen: header, search, chips, the trainer card and the list.
class _LoadingSkeleton extends StatelessWidget {
  const _LoadingSkeleton();

  @override
  Widget build(BuildContext context) => ListView(
    physics: const NeverScrollableScrollPhysics(),
    padding: EdgeInsets.fromLTRB(AF.side, 16, AF.side, _listBottom(context)),
    children: [
      const AfSkeleton(height: 14, width: 110, radius: 6),
      const SizedBox(height: 8),
      const AfSkeleton(height: 34, width: 170, radius: 10),
      const SizedBox(height: 18),
      const Row(
        children: [
          Expanded(child: AfSkeleton(height: 40, radius: 12)),
          SizedBox(width: 10),
          AfSkeleton(height: 40, width: 40, radius: 20),
        ],
      ),
      const SizedBox(height: 18),
      Row(
        children: [
          for (final w in const [56.0, 90.0, 70.0, 64.0]) ...[
            AfSkeleton(height: 33, width: w, radius: 17),
            const SizedBox(width: 8),
          ],
        ],
      ),
      const SizedBox(height: 20),
      const AfSkeleton(height: 380, radius: AF.radiusHero),
      const SizedBox(height: AF.gap + 4),
      const AfSkeleton(height: 24, width: 150, radius: 8),
      const SizedBox(height: 14),
      const AfSkeleton(height: 76 * 3, radius: AF.radiusList),
    ],
  );
}

/// Circle avatar with the first letter (trainer screens) and an optional photo.
class TrainerAvatar extends StatelessWidget {
  const TrainerAvatar({super.key, required this.name, this.radius = 26, this.photoUrl});
  final String name;
  final double radius;

  /// Photo path from the API; the initial stays visible while it loads or if it fails.
  final String? photoUrl;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    backgroundColor: AF.exercise.withValues(alpha: 0.15),
    foregroundImage: photoUrl == null ? null : NetworkImage(AppConfig.resolve(photoUrl!)),
    onForegroundImageError: photoUrl == null ? null : (_, _) {},
    child: Text(
      name.isEmpty ? '?' : name.characters.first.toUpperCase(),
      style: TextStyle(color: AF.exercise, fontWeight: FontWeight.w700, fontSize: radius * 0.75),
    ),
  );
}

/// Group of rows on [AF.card2] inside a sheet (the sheet itself is [AF.card], where an [InsetList] would not stand
/// out).
class _SheetGroup extends StatelessWidget {
  const _SheetGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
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

/// Trainer profile with the request action. Pops `true` when something changed. Open it with [showTrainerSheet].
class TrainerSheet extends StatefulWidget {
  const TrainerSheet({
    super.key,
    required this.trainer,
    required this.isMine,
    required this.pending,
    required this.repo,
    this.contacts,
    this.onChanged,
  });
  final Trainer trainer;
  final bool isMine;
  final TrainerRequest? pending;
  final ClientRepository repo;

  /// Telegram / Instagram the client may see; null uses those of [trainer] (own trainer from the profile).
  final TrainerContacts? contacts;

  /// Called once a request was sent or cancelled, even if the sheet is then swiped away.
  final VoidCallback? onChanged;

  @override
  State<TrainerSheet> createState() => _TrainerSheetState();
}

class _TrainerSheetState extends State<TrainerSheet> {
  final _message = TextEditingController();
  bool _busy = false;
  String? _error;

  /// Set once the request is sent: the sheet then shows the trainer's contacts.
  TrainerRequest? _sent;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      widget.onChanged?.call();
      if (!mounted) return;
      showSnack(context, success);
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(AppLocalizations.of(context), e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final text = _message.text.trim();
      final request = await widget.repo.requestTrainer(widget.trainer.id, text.isEmpty ? null : text);
      widget.onChanged?.call();
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      FocusScope.of(context).unfocus();
      setState(() => _sent = request);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(AppLocalizations.of(context), e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final tr = widget.trainer;
    final padding = EdgeInsets.fromLTRB(AF.side, 0, AF.side, 20 + MediaQuery.viewInsetsOf(context).bottom);
    if (_sent != null) {
      return Padding(
        padding: padding,
        child: SingleChildScrollView(
          child: _RequestSentView(
            trainer: tr,
            contacts: _sent!.trainerContacts,
            onDone: () => Navigator.of(context).pop(true),
          ),
        ),
      );
    }
    final canRequest = !widget.isMine && widget.pending == null && tr.isAcceptingClients;
    // Contacts appear once the client has a request to the trainer or the trainer is theirs.
    final contacts = widget.isMine || widget.pending != null ? (widget.contacts ?? tr.contacts) : TrainerContacts.none;
    return Padding(
      padding: padding,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(child: AfAvatar(size: 92, photoUrl: tr.photoUrl, initials: _initials(tr))),
            const SizedBox(height: 14),
            Text(
              tr.fullName,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AF.text, fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.4),
            ),
            if (tr.specialization != null) ...[
              const SizedBox(height: 4),
              Text(
                tr.specialization!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AF.textSecondary, fontSize: 15),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.isMine) StatusChip(label: t.currentTrainerBadge, color: AF.exercise),
                if (tr.experienceYears != null)
                  StatusChip(label: t.experienceYears(tr.experienceYears!), color: AF.stand, dot: false),
                StatusChip(
                  label: tr.isAcceptingClients ? t.acceptingClients : t.notAcceptingClients,
                  color: tr.isAcceptingClients ? AF.green : AF.textSecondary,
                ),
              ],
            ),
            if (tr.bio != null) ...[
              const SizedBox(height: 22),
              Text(t.about, style: AF.cardTitle),
              const SizedBox(height: 6),
              Text(tr.bio!, style: const TextStyle(color: AF.textMuted, fontSize: 15, height: 1.45)),
            ],
            if (!contacts.isEmpty) ...[
              const SizedBox(height: 22),
              Text(t.trainerContactsTitle, style: AF.cardTitle),
              const SizedBox(height: 10),
              TrainerContactButtons(contacts: contacts),
            ],
            const SizedBox(height: 24),
            if (widget.pending != null) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: AF.tint(AF.warning, 0.1), borderRadius: BorderRadius.circular(16)),
                child: Row(
                  children: [
                    const Icon(Icons.hourglass_top_rounded, color: AF.warning, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        t.requestPending,
                        style: const TextStyle(color: AF.warning, fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SecondaryButton(
                label: t.cancelRequest,
                icon: Icons.close_rounded,
                foreground: AF.danger,
                loading: _busy,
                onPressed: () => _run(() => widget.repo.cancelRequest(widget.pending!.id), t.requestCancelled),
              ),
            ] else if (canRequest) ...[
              TextField(
                controller: _message,
                maxLength: 500,
                minLines: 2,
                maxLines: 4,
                cursorColor: AF.exercise,
                style: const TextStyle(color: AF.text, fontSize: 16),
                decoration: InputDecoration(
                  hintText: t.requestMessageHint,
                  hintStyle: const TextStyle(color: AF.textTertiary, fontSize: 16),
                  filled: true,
                  fillColor: AF.card2,
                  counterStyle: const TextStyle(color: AF.textTertiary, fontSize: 12),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: const BorderSide(color: AF.exercise, width: 1.5),
                  ),
                ),
              ),
              Text(t.requestExplain, style: AF.caption),
              const SizedBox(height: 16),
              PrimaryButton(
                key: const Key('choose-as-trainer'),
                label: t.chooseAsTrainer,
                icon: Icons.check_rounded,
                iconLeading: true,
                loading: _busy,
                onPressed: _send,
              ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: const TextStyle(color: AF.danger, fontSize: 14)),
              ),
          ],
        ),
      ),
    );
  }
}

/// Shown in the trainer sheet right after the request is sent: what happens next and how to reach the trainer.
class _RequestSentView extends StatelessWidget {
  const _RequestSentView({required this.trainer, required this.contacts, required this.onDone});
  final Trainer trainer;
  final TrainerContacts contacts;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Column(
      key: const Key('request-sent'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 4),
        Center(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AfAvatar(size: 88, photoUrl: trainer.photoUrl, initials: _initials(trainer)),
              Positioned(
                right: -4,
                bottom: -4,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AF.exercise,
                    shape: BoxShape.circle,
                    border: Border.all(color: AF.card, width: 3),
                  ),
                  child: const Icon(Icons.check_rounded, color: AF.onAccent, size: 19),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          t.requestSentTitle,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AF.text, fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.4),
        ),
        const SizedBox(height: 8),
        Text(
          contacts.isEmpty ? t.requestSentBodyNoContacts(trainer.fullName) : t.requestSentBody(trainer.fullName),
          textAlign: TextAlign.center,
          style: const TextStyle(color: AF.textSecondary, fontSize: 15, height: 1.4),
        ),
        if (!contacts.isEmpty) ...[const SizedBox(height: 20), TrainerContactButtons(contacts: contacts)],
        const SizedBox(height: 24),
        PrimaryButton(key: const Key('request-sent-done'), label: t.done, onPressed: onDone),
      ],
    );
  }
}

/// Telegram and Instagram of a trainer as rows of one group on [AF.card2]; each opens the profile in the app or
/// the browser.
class TrainerContactButtons extends StatelessWidget {
  const TrainerContactButtons({super.key, required this.contacts});
  final TrainerContacts contacts;

  @override
  Widget build(BuildContext context) => _SheetGroup(
    children: [
      if (contacts.telegramUri != null)
        _ContactRow(
          key: const Key('contact-telegram'),
          icon: Icons.telegram,
          color: const Color(0xFF29A9EB),
          title: 'Telegram',
          handle: '@${contacts.telegram}',
          onTap: () => openContact(context, contacts.telegramUri!),
        ),
      if (contacts.instagramUri != null)
        _ContactRow(
          key: const Key('contact-instagram'),
          icon: Icons.camera_alt_outlined,
          color: const Color(0xFFE1306C),
          title: 'Instagram',
          handle: '@${contacts.instagram}',
          onTap: () => openContact(context, contacts.instagramUri!),
        ),
    ],
  );
}

class _ContactRow extends StatelessWidget {
  const _ContactRow({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.handle,
    required this.onTap,
  });
  final IconData icon;
  final Color color;
  final String title, handle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListRow(
    leading: ListIcon(icon, color: color),
    title: title,
    value: handle,
    trailing: const Icon(Icons.north_east_rounded, color: AF.textTertiary, size: 18),
    onTap: onTap,
  );
}

/// Request status label and color for the trainer's request screens.
(String, Color) requestStatusStyle(AppLocalizations t, TrainerRequestStatus s) => switch (s) {
  TrainerRequestStatus.pending => (t.requestPending, AF.warning),
  TrainerRequestStatus.accepted => (t.requestAccepted, AF.exercise),
  TrainerRequestStatus.rejected => (t.requestRejected, AF.danger),
  TrainerRequestStatus.cancelled => (t.requestCancelled, AF.textSecondary),
};
