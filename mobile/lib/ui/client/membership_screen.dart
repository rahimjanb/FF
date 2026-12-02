import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../l10n/gen/app_localizations.dart';
import '../formatters.dart';
import '../theme.dart';
import '../upcoming.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';
import '../widgets/membership_view.dart';
import 'face_access_screen.dart';
import 'qr_pass_sheet.dart';

class _MembershipData {
  _MembershipData(this.memberships, this.plans, this.requests, this.face);
  final List<Membership> memberships;
  final List<MembershipPlan> plans;
  final List<MembershipRequest> requests;

  /// Entry by face; null when it could not be loaded (the rest of the screen still works).
  final FaceAccess? face;

  MembershipRequest? get pending => requests.where((r) => r.status == MembershipRequestStatus.pending).firstOrNull;

  /// The client's latest request when the club turned it down in the last [rejectionShownFor]: the app says so and
  /// why, until the client sends a new one. The notification alone carries no reason.
  MembershipRequest? get recentlyRejected {
    final latest = requests.fold<MembershipRequest?>(
      null,
      (a, r) => a == null || r.createdAt.isAfter(a.createdAt) ? r : a,
    );
    if (latest == null || latest.status != MembershipRequestStatus.rejected) return null;
    final at = latest.respondedAt;
    return at == null || DateTime.now().difference(at) <= rejectionShownFor ? latest : null;
  }

  static const rejectionShownFor = Duration(days: 7);
}

/// Membership tab in the «Apple Fitness» style. Without a membership in effect or upcoming it offers the plans on
/// sale; otherwise it shows the pass, its terms and the membership history.
/// Buying, renewing and changing the plan send a request that the club completes after payment at the desk; the
/// client freezes the membership here (plans of six months or longer). Online payment, auto-renewal and guest
/// visits have no API yet: they appear only as [Upcoming] controls in debug builds.
class MembershipScreen extends StatelessWidget {
  const MembershipScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = context.read<ClientRepository>();
    Future<_MembershipData> load() async {
      final face = repo.faceAccess().then<FaceAccess?>((f) => f, onError: (Object _) => null);
      final r = await Future.wait<Object?>([repo.memberships(), repo.plans(), repo.membershipRequests(), face]);
      return _MembershipData(
        r[0] as List<Membership>,
        r[1] as List<MembershipPlan>,
        r[2] as List<MembershipRequest>,
        r[3] as FaceAccess?,
      );
    }

    return AfBackground(
      child: SafeArea(
        bottom: false,
        child: AsyncView<_MembershipData>(
          load: load,
          loading: (_) => const _LoadingSkeleton(),
          builder: (context, d, reload) {
            const inEffect = [
              MembershipEffectiveStatus.active,
              MembershipEffectiveStatus.frozen,
              MembershipEffectiveStatus.exhausted,
            ];
            final upcoming =
                d.memberships.where((m) => m.effectiveStatus == MembershipEffectiveStatus.upcoming).toList()
                  ..sort((a, b) => a.startDate.compareTo(b.startDate));
            final shown =
                d.memberships.where((m) => inEffect.contains(m.effectiveStatus)).firstOrNull ?? upcoming.firstOrNull;
            return RefreshIndicator(
              color: AF.exercise,
              backgroundColor: AF.card,
              onRefresh: reload,
              child: shown == null
                  ? _PlansView(plans: d.plans, pending: d.pending, rejected: d.recentlyRejected, reload: reload)
                  : _ManageView(
                      membership: shown,
                      history: d.memberships.where((m) => m != shown).toList(),
                      plans: d.plans,
                      pending: d.pending,
                      rejected: d.recentlyRejected,
                      face: d.face,
                      reload: reload,
                    ),
            );
          },
        ),
      ),
    );
  }
}

/// Bottom padding that keeps the last block above the floating tab bar.
double _listBottom(BuildContext context) => MediaQuery.paddingOf(context).bottom + AF.tabBarReserve + 8;

/// The scrolling page of a state: the large title header across the full width, the blocks inset from the sides.
Widget _page(BuildContext context, {required Widget header, required List<Widget> children, bool scroll = true}) =>
    ListView(
      physics: scroll ? const AlwaysScrollableScrollPhysics() : const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(bottom: _listBottom(context)),
      children: [
        header,
        for (final child in children) Padding(padding: const EdgeInsets.symmetric(horizontal: AF.side), child: child),
      ],
    );

void _snack(BuildContext context, String text) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)));
}

/// Sends a membership request; payment is taken at the club desk, where staff complete it.
Future<bool> _sendRequest(BuildContext context, MembershipPlan plan, MembershipRequestKind kind) async {
  final t = AppLocalizations.of(context);
  try {
    await context.read<ClientRepository>().requestMembership(plan.id, kind);
    if (context.mounted) _snack(context, t.requestSentPay);
    return true;
  } catch (e) {
    if (context.mounted) _snack(context, errorText(t, e));
    return false;
  }
}

String _requestKindText(AppLocalizations t, MembershipRequestKind k) => switch (k) {
  MembershipRequestKind.first => t.requestKindNew,
  MembershipRequestKind.renew => t.requestKindRenew,
  MembershipRequestKind.change => t.requestKindChange,
};

// ---------------------------------------------------------------------------------------------------------------
// Small building blocks of this screen

/// Notice card: a round tinted icon, a 15 semibold title and a 13 line in [color] or the secondary color.
class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    this.subtitleColor,
    this.trailing,
  });
  final IconData icon;
  final Color color;
  final String title, subtitle;
  final Color? subtitleColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => AfCard(
    radius: AF.radiusList,
    padding: EdgeInsets.fromLTRB(16, 14, trailing == null ? 16 : 6, 14),
    child: Row(
      children: [
        IconBadge(icon: icon, color: color, size: 40, circle: true),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AF.text, fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(subtitle, style: AF.caption.copyWith(color: subtitleColor, height: 1.3)),
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// The request waiting for payment at the desk, with a way to withdraw it.
class _PendingRequestCard extends StatefulWidget {
  const _PendingRequestCard({required this.request, required this.reload});
  final MembershipRequest request;
  final Future<void> Function() reload;

  @override
  State<_PendingRequestCard> createState() => _PendingRequestCardState();
}

class _PendingRequestCardState extends State<_PendingRequestCard> {
  bool _busy = false;

  Future<void> _cancel() async {
    final t = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await context.read<ClientRepository>().cancelMembershipRequest(widget.request.id);
      await widget.reload();
    } catch (e) {
      if (mounted) _snack(context, errorText(t, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final r = widget.request;
    return _NoticeCard(
      key: const Key('pending-membership-request'),
      icon: Icons.hourglass_top_rounded,
      color: AF.warning,
      title: '${_requestKindText(t, r.kind)} «${r.plan.name}»',
      subtitle: t.pendingPayAtDesk,
      subtitleColor: AF.warning,
      trailing: TextButton(
        key: const Key('cancel-membership-request'),
        onPressed: _busy ? null : _cancel,
        style: TextButton.styleFrom(
          foregroundColor: AF.danger,
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        child: Text(t.cancel),
      ),
    );
  }
}

/// The latest request the club turned down, with the reason staff gave.
class _RejectedRequestCard extends StatelessWidget {
  const _RejectedRequestCard({required this.request});
  final MembershipRequest request;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final comment = request.responseComment?.trim();
    return _NoticeCard(
      key: const Key('rejected-membership-request'),
      icon: Icons.block_rounded,
      color: AF.danger,
      title: t.membershipRequestRejectedTitle(request.plan.name),
      subtitle: comment == null || comment.isEmpty
          ? t.membershipRequestRejectedHint
          : t.membershipRequestRejectedReason(comment),
    );
  }
}

/// Radio mark 24: an empty AF.sep ring, or filled with Exercise and a black check when [selected].
class _Radio extends StatelessWidget {
  const _Radio({required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 200),
    width: 24,
    height: 24,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: selected ? AF.exercise : Colors.transparent,
      border: selected ? null : Border.all(color: AF.sep, width: 2),
    ),
    child: selected ? const Icon(Icons.check_rounded, size: 16, color: AF.onAccent) : null,
  );
}

/// Small rounded tag next to a plan name («−14%», «Текущий»): Exercise 15% with accent text.
class _Tag extends StatelessWidget {
  const _Tag(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(color: AF.tint(AF.exercise, 0.15), borderRadius: BorderRadius.circular(7)),
    child: Text(
      label,
      style: const TextStyle(color: AF.exercise, fontSize: 12, fontWeight: FontWeight.w600, height: 1.1),
    ),
  );
}

// ---------------------------------------------------------------------------------------------------------------
// Plans (no membership)

/// Months in a plan duration when it is a whole number of months (30, 90, 365 days...), otherwise null.
int? _months(int days) {
  final m = (days / 30).round();
  return m > 0 && (days - m * 30).abs() <= m * 1.5 ? m : null;
}

String _periodShort(AppLocalizations t, int days) {
  final m = _months(days);
  return m == null ? t.daysShortCount(days) : t.monthsShort(m);
}

String _periodLong(AppLocalizations t, int days) {
  final m = _months(days);
  return m == null ? t.daysCount(days) : t.monthsCount(m);
}

/// Months a price is spread over: the whole months of the duration, or days / 30 when it is not whole months.
double _monthUnits(int days) => _months(days)?.toDouble() ?? days / 30;

/// Freezes a membership of a plan this long allows, by the club rules the API enforces
/// (MembershipService.FreezesAllowed): none below six months, three per started year of the term.
int _planFreezes(int days) => days < 180 ? 0 : 3 * ((days + 364) ~/ 365);

/// Price of [plan]'s whole term at the monthly rate of the shortest comparable plan on sale — the same type and,
/// for visit packs, the same visits per month — when [plan] is cheaper than that. Null when there is no such plan,
/// when several plans of that shortest term could be meant, or when [plan] gives no saving: a discount is shown only
/// when it follows from the club's own prices.
double? planListPrice(MembershipPlan plan, List<MembershipPlan> all) {
  double perMonth(MembershipPlan p) => p.visitLimit! / _monthUnits(p.durationDays);
  bool comparable(MembershipPlan p) =>
      p.id != plan.id &&
      p.type == plan.type &&
      p.durationDays < plan.durationDays &&
      (plan.isUnlimited ||
          (p.visitLimit != null && plan.visitLimit != null && (perMonth(p) - perMonth(plan)).abs() < 0.01));
  final candidates = all.where(comparable).toList();
  if (candidates.isEmpty) return null;
  final shortest = candidates.map((p) => p.durationDays).reduce(math.min);
  final base = candidates.where((p) => p.durationDays == shortest).toList();
  if (base.length != 1) return null;
  final list = base.single.price / _monthUnits(shortest) * _monthUnits(plan.durationDays);
  return list - plan.price >= 1 ? list : null;
}

/// Whole-percent discount of [plan] against [planListPrice], or null.
int? planDiscountPercent(MembershipPlan plan, List<MembershipPlan> all) {
  final list = planListPrice(plan, all);
  if (list == null) return null;
  final percent = ((1 - plan.price / list) * 100).round();
  return percent >= 1 ? percent : null;
}

class _PlansView extends StatefulWidget {
  const _PlansView({required this.plans, required this.pending, required this.reload, this.rejected});
  final List<MembershipPlan> plans;
  final MembershipRequest? pending;
  final MembershipRequest? rejected;
  final Future<void> Function() reload;

  @override
  State<_PlansView> createState() => _PlansViewState();
}

class _PlansViewState extends State<_PlansView> {
  // Derived from the current plans on every build: pull-to-refresh brings new plans into the same state.
  List<int> get _durations => widget.plans.map((p) => p.durationDays).toSet().toList()..sort();

  /// The chosen duration; the first one when nothing is chosen or the chosen one is no longer on sale.
  int? _durationDays;
  int get _durationIndex {
    final i = _durationDays == null ? -1 : _durations.indexOf(_durationDays!);
    return i < 0 ? 0 : i;
  }

  String? _selectedId;

  List<MembershipPlan> get _visible =>
      _durations.isEmpty ? const [] : widget.plans.where((p) => p.durationDays == _durations[_durationIndex]).toList();

  MembershipPlan? get _selected {
    final visible = _visible;
    return visible.where((p) => p.id == _selectedId).firstOrNull ?? visible.firstOrNull;
  }

  /// Discount badge of the longest term: the best saving among its plans, when the prices give one.
  Map<int, String> get _segmentBadges {
    final durations = _durations;
    if (durations.length < 2) return const {};
    final longest = durations.last;
    final best = widget.plans
        .where((p) => p.durationDays == longest)
        .map((p) => planDiscountPercent(p, widget.plans))
        .whereType<int>()
        .fold<int>(0, math.max);
    return best > 0 ? {durations.length - 1: '−$best%'} : const {};
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final selected = _selected;
    return _page(
      context,
      header: LargeTitleHeader(
        overline: t.membershipPlansOverline,
        title: t.membership,
        trailing: AfCircleButton(
          icon: Icons.info_outline_rounded,
          tooltip: t.plansInfo,
          onTap: () => showAfSheet<void>(context, builder: (_) => _InfoSheet(text: t.plansInfoText)),
        ),
      ),
      children: [
        if (widget.pending != null) ...[
          _PendingRequestCard(request: widget.pending!, reload: widget.reload),
          const SizedBox(height: 16),
        ] else if (widget.rejected != null) ...[
          _RejectedRequestCard(request: widget.rejected!),
          const SizedBox(height: 16),
        ],
        if (widget.plans.isEmpty)
          AfCard(
            radius: AF.radiusCard,
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
            child: Column(
              children: [
                const IconBadge(icon: Icons.price_change_outlined, color: AF.warning, size: 52, circle: true),
                const SizedBox(height: 14),
                Text(
                  t.noPlansTitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AF.text, fontSize: 17, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(t.noPlansHint, textAlign: TextAlign.center, style: AF.caption),
              ],
            ),
          )
        else ...[
          if (_durations.length > 1) ...[
            Segmented(
              index: _durationIndex,
              onChanged: (i) => setState(() => _durationDays = _durations[i]),
              segments: [for (final days in _durations) _periodShort(t, days)],
              badges: _segmentBadges,
            ),
            const SizedBox(height: 22),
          ] else
            const SizedBox(height: 4),
          for (final p in _visible) ...[
            _PlanCard(
              plan: p,
              all: widget.plans,
              selected: p.id == selected?.id,
              fmt: fmt,
              onTap: () => setState(() => _selectedId = p.id),
            ),
            const SizedBox(height: 12),
          ],
          if (selected != null && widget.pending == null) ...[
            const SizedBox(height: 10),
            _Checkout(plan: selected, all: widget.plans, fmt: fmt, reload: widget.reload),
          ],
        ],
      ],
    );
  }
}

class _InfoSheet extends StatelessWidget {
  const _InfoSheet({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const IconBadge(icon: Icons.info_outline_rounded, color: AF.exercise, size: 44, circle: true),
            const SizedBox(width: 14),
            Expanded(child: Text(t.plansInfo, style: AF.sectionTitle)),
          ],
        ),
        const SizedBox(height: 14),
        Text(text, style: AF.rowValue.copyWith(height: 1.4)),
        const SizedBox(height: 22),
        PrimaryButton(label: t.close, onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

/// A plan on sale: icon by type, name, description, price per month (with the price at the shortest plan's rate
/// struck through when it is cheaper) and what the plan includes. The selected one has an Exercise outline.
class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.all,
    required this.selected,
    required this.fmt,
    required this.onTap,
  });
  final MembershipPlan plan;
  final List<MembershipPlan> all;
  final bool selected;
  final Fmt fmt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final (icon, color) = plan.isUnlimited
        ? (Icons.all_inclusive_rounded, AF.exercise)
        : (Icons.confirmation_number_outlined, AF.warning);
    final freezes = _planFreezes(plan.durationDays);
    final features = [
      plan.isUnlimited ? t.unlimitedVisits : t.visitsCount(plan.visitLimit ?? 0),
      t.validForPeriod(_periodLong(t, plan.durationDays)),
      if (freezes > 0) t.membershipFeatureFreeze(freezes, t.freezeDays(Membership.maxFreezeDays)),
    ];
    // Whole months: the price per month; otherwise the price of the whole term.
    final months = _months(plan.durationDays);
    final per = months == null ? t.perPeriod(_periodShort(t, plan.durationDays)) : t.perMonth;
    final price = months == null ? plan.price : plan.price / months;
    final list = planListPrice(plan, all);
    final listShown = list == null ? null : (months == null ? list : list / months);
    final discount = planDiscountPercent(plan, all);
    final description = plan.description?.trim();
    return Semantics(
      selected: selected,
      button: true,
      child: AfCard(
        radius: AF.radiusCard,
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
        borderColor: selected ? AF.exercise : null,
        borderWidth: 1.5,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconBadge(icon: icon, color: color, size: 40, radius: 12),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            plan.name,
                            style: const TextStyle(
                              color: AF.text,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          ),
                          if (discount != null) _Tag('−$discount%'),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        description != null && description.isNotEmpty
                            ? description
                            : (plan.isUnlimited ? t.unlimited : t.limitedVisits),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AF.caption,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Padding(padding: const EdgeInsets.only(top: 8), child: _Radio(selected: selected)),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 8,
              runSpacing: 2,
              children: [
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 200),
                  style: TextStyle(
                    color: selected ? AF.exercise : AF.text,
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.6,
                    height: 1.1,
                  ),
                  child: Text(fmt.money(price, t.currencySum)),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(per, style: AF.rowValue),
                      if (listShown != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          fmt.money(listShown, t.currencySum),
                          style: const TextStyle(
                            color: AF.textSecondary,
                            fontSize: 14,
                            decoration: TextDecoration.lineThrough,
                            decorationColor: AF.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Divider(height: 1, thickness: 1, color: AF.sep),
            const SizedBox(height: 8),
            for (final f in features)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.check_rounded, size: 18, color: color),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: TextStyle(color: selected ? AF.text : AF.textMuted, fontSize: 15, height: 1.25),
                        child: Text(f),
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

/// Payment method, the total with the saving, the request button and where to pay.
class _Checkout extends StatefulWidget {
  const _Checkout({required this.plan, required this.all, required this.fmt, required this.reload});
  final MembershipPlan plan;
  final List<MembershipPlan> all;
  final Fmt fmt;
  final Future<void> Function() reload;

  @override
  State<_Checkout> createState() => _CheckoutState();
}

class _CheckoutState extends State<_Checkout> {
  bool _busy = false;

  Future<void> _request() async {
    setState(() => _busy = true);
    final sent = await _sendRequest(context, widget.plan, MembershipRequestKind.first);
    if (mounted) setState(() => _busy = false);
    // Bought in the app: the turnstile can let the client in by face once the membership starts.
    if (sent && mounted) await offerFaceAfterRequest(context);
    if (sent) await widget.reload();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final plan = widget.plan;
    final fmt = widget.fmt;
    final list = planListPrice(plan, widget.all);
    // Online payment has no API yet: the request is paid at the desk, which the row states. Debug builds also
    // show that online payment is coming.
    final onlinePayment = Upcoming.enabled ? () => Upcoming.onlinePayment(context) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AfCard(
          radius: AF.radiusList,
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          onTap: onlinePayment,
          child: Row(
            children: [
              const IconBadge(icon: Icons.account_balance_wallet_outlined, color: AF.stand, size: 40, radius: 12),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t.paymentMethod, style: AF.cardTitle),
                    const SizedBox(height: 2),
                    Text(t.paymentAtDesk, style: AF.caption),
                  ],
                ),
              ),
              if (onlinePayment != null) const Icon(Icons.chevron_right_rounded, color: AF.textTertiary, size: 24),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.totalFor(_periodLong(t, plan.durationDays)), style: AF.caption),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      fmt.money(plan.price, t.currencySum),
                      style: const TextStyle(
                        color: AF.text,
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (list != null) ...[
              const SizedBox(width: 10),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: _SavingChip(text: t.membershipSavings(fmt.money(list - plan.price, t.currencySum))),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 18),
        PrimaryButton(
          key: const Key('checkout-plan'),
          label: t.checkoutPlan(plan.name),
          icon: Icons.arrow_forward_rounded,
          height: 54,
          loading: _busy,
          onPressed: _request,
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(Icons.place_outlined, size: 16, color: AF.textSecondary),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(t.requestPayAtDeskHint, textAlign: TextAlign.center, style: AF.caption),
            ),
          ],
        ),
      ],
    );
  }
}

/// «✦ Экономия …»: an Exercise 12% capsule with accent text.
class _SavingChip extends StatelessWidget {
  const _SavingChip({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(color: AF.tint(AF.exercise, 0.12), borderRadius: BorderRadius.circular(99)),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.auto_awesome_outlined, size: 15, color: AF.exercise),
          const SizedBox(width: 6),
          Text(text, style: const TextStyle(color: AF.exercise, fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------------------------------------------
// Manage (membership in effect or upcoming)

class _ManageView extends StatelessWidget {
  const _ManageView({
    required this.membership,
    required this.history,
    required this.plans,
    required this.pending,
    required this.reload,
    this.rejected,
    this.face,
  });
  final Membership membership;
  final List<Membership> history;
  final List<MembershipPlan> plans;
  final MembershipRequest? pending;
  final MembershipRequest? rejected;
  final FaceAccess? face;
  final Future<void> Function() reload;

  /// Renewal (the same or another plan after the current one) or a plan change; both are paid at the desk.
  Future<void> _requestPlan(BuildContext context, MembershipRequestKind kind) async {
    if (pending != null) {
      _snack(context, AppLocalizations.of(context).requestAlreadyPending);
      return;
    }
    final sent = await showAfSheet<bool>(
      context,
      builder: (_) => _PlanRequestSheet(current: membership, plans: plans, kind: kind, reload: reload),
    );
    if (sent == true && context.mounted) await offerFaceAfterRequest(context, onReturn: reload);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final m = membership;
    final actions = <Widget>[
      QuickAction(
        key: const Key('action-freeze'),
        icon: Icons.ac_unit_rounded,
        color: AF.stand,
        label: t.actionFreeze,
        onTap: () => showAfSheet<void>(context, builder: (_) => _FreezeSheet(membership: m, fmt: fmt, reload: reload)),
        // Freezes left, for plans that can be frozen at all.
        badge: m.freezesAllowed > 0 && !m.hasFreeze ? '${m.freezesLeft}/${m.freezesAllowed}' : null,
      ),
      QuickAction(
        key: const Key('action-renew'),
        icon: Icons.autorenew_rounded,
        color: AF.exercise,
        label: t.actionRenew,
        onTap: () => _requestPlan(context, MembershipRequestKind.renew),
      ),
      // Guest visits have no API yet.
      if (Upcoming.enabled)
        QuickAction(
          key: const Key('action-guest'),
          icon: Icons.person_add_alt_1_rounded,
          color: AF.warning,
          label: t.actionGuest,
          badge: t.soon,
          onTap: () => Upcoming.guestVisits(context),
        ),
      QuickAction(
        key: const Key('action-change'),
        icon: Icons.swap_horiz_rounded,
        color: AF.text,
        label: t.actionChangePlan,
        onTap: () => _requestPlan(context, MembershipRequestKind.change),
      ),
    ];
    return _page(
      context,
      header: LargeTitleHeader(
        overline: t.membershipManageSubtitle,
        title: t.membership,
        // The menu lists documents and support, which are not published in the app yet.
        trailing: Upcoming.enabled
            ? AfCircleButton(
                icon: Icons.more_horiz_rounded,
                tooltip: t.more,
                onTap: () => showAfSheet<void>(context, builder: (_) => const _MenuSheet()),
              )
            : null,
      ),
      children: [
        _PassCard(membership: m, fmt: fmt),
        if (m.hasFreeze) ...[const SizedBox(height: 12), _FreezeInfo(membership: m, fmt: fmt)],
        if (pending != null) ...[
          const SizedBox(height: 12),
          _PendingRequestCard(request: pending!, reload: reload),
        ] else if (rejected != null) ...[
          const SizedBox(height: 12),
          _RejectedRequestCard(request: rejected!),
        ],
        const SizedBox(height: 24),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final a in actions) Expanded(child: a)],
        ),
        const SizedBox(height: 24),
        FaceAccessTile(
          access: face,
          onTap: () async {
            await openFaceAccess(context);
            await reload();
          },
        ),
        const SizedBox(height: 28),
        SectionHeader(t.membershipIncluded),
        _IncludedList(membership: m, fmt: fmt),
        const SizedBox(height: 28),
        SectionHeader(t.membershipHistory),
        if (history.isEmpty)
          AfCard(
            radius: AF.radiusList,
            child: Row(
              children: [
                const ListIcon(Icons.history_rounded, color: AF.card2, size: 32),
                const SizedBox(width: 14),
                Expanded(child: Text(t.historyEmpty, style: AF.rowValue)),
              ],
            ),
          )
        else
          InsetList(
            dividerIndent: 62,
            children: [for (final h in history) _HistoryRow(membership: h, fmt: fmt)],
          ),
      ],
    );
  }
}

/// The pass: status, plan and its term on the left, the ring of days left on the right; the end date, the owner
/// and the visits made; the button that opens the QR pass.
class _PassCard extends StatelessWidget {
  const _PassCard({required this.membership, required this.fmt});
  final Membership membership;
  final Fmt fmt;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final m = membership;
    final color = membershipPassColor(m);
    final share = m.totalDays == 0 ? 0.0 : m.daysLeft / m.totalDays;
    Widget fact(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AF.caption.copyWith(fontSize: 12)),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AF.text, fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ],
    );
    return AfCard(
      key: const Key('membership-pass'),
      radius: AF.radiusHero,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MembershipStatusLabel(membership: m),
                    const SizedBox(height: 6),
                    Text(
                      m.planName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AF.text,
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${_periodLong(t, m.termDays)} · '
                      '${m.visitLimit == null ? t.unlimited : t.visitsCount(m.visitLimit!)}',
                      style: AF.caption,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Semantics(
                container: true,
                label: m.effectiveStatus == MembershipEffectiveStatus.upcoming
                    ? t.startsOn(fmt.numericDate(m.startDate))
                    : t.daysLeft(m.daysLeft),
                excludeSemantics: true,
                child: ActivityRing(
                  progress: share,
                  color: color,
                  size: 104,
                  thickness: 12,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${m.daysLeft}',
                        style: const TextStyle(
                          color: AF.text,
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                          height: 1.1,
                        ),
                      ),
                      Text(
                        t.membershipRingOfDays(m.totalDays),
                        style: const TextStyle(color: AF.textSecondary, fontSize: 11, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          const Divider(height: 1, thickness: 1, color: AF.sep),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: fact(t.validTillLabel, fmt.numericDate(m.endDate))),
              const SizedBox(width: 8),
              Expanded(flex: 5, child: fact(t.ownerLabel, m.clientName.split(' ').first)),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: fact(
                  t.visits,
                  m.visitLimit == null ? '${m.visitsUsed}' : t.usedOfLimit(m.visitsUsed, m.visitLimit!),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          PrimaryButton(
            key: const Key('show-qr-pass'),
            label: t.showQrPass,
            icon: Icons.qr_code_2_rounded,
            iconLeading: true,
            height: 50,
            onPressed: () => showQrPass(context, membership: m),
          ),
        ],
      ),
    );
  }
}

/// Current or planned freeze and the end date it moved to.
class _FreezeInfo extends StatelessWidget {
  const _FreezeInfo({required this.membership, required this.fmt, this.color = AF.card});
  final Membership membership;
  final Fmt fmt;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final m = membership;
    final from = fmt.numericDate(m.freezeStart!), to = fmt.numericDate(m.freezeEnd!);
    return AfCard(
      key: const Key('freeze-info'),
      radius: AF.radiusList,
      color: color,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          const IconBadge(icon: Icons.ac_unit_rounded, color: AF.stand, size: 40, circle: true),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  m.effectiveStatus == MembershipEffectiveStatus.frozen
                      ? t.frozenPeriod(from, to)
                      : t.freezePlanned(from, to),
                  style: const TextStyle(color: AF.text, fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(t.extendedUntil(fmt.numericDate(m.endDate)), style: AF.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// «Включено»: what the membership gives, from its own data — visits, term, start, freezes; auto-renewal only as an
/// upcoming control in debug builds.
class _IncludedList extends StatelessWidget {
  const _IncludedList({required this.membership, required this.fmt});
  final Membership membership;
  final Fmt fmt;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final m = membership;
    Widget icon(IconData i, Color c) => ListIcon(i, color: c, iconColor: AF.onAccent, size: 32);
    final freeze = m.hasFreeze
        ? t.membershipFrozenUntilValue(fmt.numericDate(m.freezeEnd!))
        : m.freezesAllowed > 0
        ? t.membershipFreezesLeftValue(m.freezesLeft, m.freezesAllowed)
        : t.membershipFreezeUnavailableValue;
    return InsetList(
      dividerIndent: 62,
      children: [
        ListRow(
          leading: icon(Icons.fitness_center_rounded, AF.exercise),
          title: t.membershipIncludedVisits,
          value: m.visitLimit == null ? t.unlimited : t.usedOfLimit(m.visitsUsed, m.visitLimit!),
        ),
        ListRow(
          leading: icon(Icons.date_range_rounded, AF.stand),
          title: t.period,
          value: _periodLong(t, m.termDays),
        ),
        ListRow(
          leading: icon(Icons.event_available_rounded, AF.warning),
          title: t.startLabel,
          value: fmt.numericDate(m.startDate),
        ),
        ListRow(leading: icon(Icons.ac_unit_rounded, AF.stand), title: t.membershipIncludedFreeze, value: freeze),
        if (Upcoming.enabled)
          ListRow(
            leading: icon(Icons.autorenew_rounded, AF.text),
            title: t.membershipAutoRenew,
            subtitle: t.membershipAutoRenewHint,
            trailing: AfToggle(value: false, onChanged: (_) => Upcoming.autoRenewal(context)),
          ),
      ],
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.membership, required this.fmt});
  final Membership membership;
  final Fmt fmt;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final m = membership;
    return ListRow(
      leading: const ListIcon(Icons.card_membership_rounded, color: AF.card2, size: 32),
      title: m.planName,
      subtitle: '${fmt.numericDate(m.startDate)} — ${fmt.numericDate(m.endDate)}',
      trailing: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            m.visitLimit == null ? t.visitsCount(m.visitsUsed) : t.usedOfLimit(m.visitsUsed, m.visitLimit!),
            style: const TextStyle(color: AF.text, fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            membershipStatusText(t, m.effectiveStatus),
            style: TextStyle(color: membershipColor(m.effectiveStatus), fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}

/// Freeze by the client: pick the first day and the length (up to [Membership.maxFreezeDays]); the end date moves
/// by the frozen days. With a current or planned freeze it offers to end or cancel it. Plans shorter than six
/// months cannot be frozen, and each membership has a limited number of freezes.
class _FreezeSheet extends StatefulWidget {
  const _FreezeSheet({required this.membership, required this.fmt, required this.reload});
  final Membership membership;
  final Fmt fmt;
  final Future<void> Function() reload;

  @override
  State<_FreezeSheet> createState() => _FreezeSheetState();
}

class _FreezeSheetState extends State<_FreezeSheet> {
  late final DateTime _today = widget.fmt.clubToday();
  late DateTime _start = _firstDay;
  int _days = 14;
  bool _busy = false;
  String? _error;

  Membership get _m => widget.membership;
  DateTime get _firstDay => _m.startDate.isAfter(_today) ? _m.startDate : _today;
  DateTime _plus(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

  Future<void> _pickStart() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: _firstDay,
      lastDate: _m.endDate,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(
            context,
          ).colorScheme.copyWith(primary: AF.exercise, onPrimary: AF.onAccent, surface: AF.card),
        ),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _start = picked);
  }

  Future<void> _run(Future<void> Function(ClientRepository repo) action, String done) async {
    if (_busy) return;
    final repo = context.read<ClientRepository>();
    final t = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(repo);
      if (!mounted) return;
      final navigator = Navigator.of(context);
      _snack(context, done);
      navigator.pop();
      await widget.reload();
    } catch (e) {
      if (mounted) setState(() => _error = errorText(t, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = widget.fmt;
    final m = _m;
    final header = Row(
      children: [
        const IconBadge(icon: Icons.ac_unit_rounded, color: AF.stand, size: 44, circle: true),
        const SizedBox(width: 14),
        Expanded(child: Text(t.freezeTitle, style: AF.sectionTitle)),
      ],
    );
    final hint = AF.rowValue.copyWith(height: 1.4);
    final label = AF.caption;
    final error = _error == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_error!, style: const TextStyle(color: AF.danger, fontSize: 14)),
          );

    final List<Widget> body;
    if (m.hasFreeze) {
      // A current freeze ends today; a planned one is cancelled.
      final started = !m.freezeStart!.isAfter(_today);
      body = [
        _FreezeInfo(membership: m, fmt: fmt, color: AF.card2),
        const SizedBox(height: 14),
        Text(t.unfreezeHint, style: hint),
        const SizedBox(height: 22),
        PrimaryButton(
          key: const Key('unfreeze'),
          label: started ? t.unfreezeAction : t.cancelFreezeAction,
          icon: Icons.wb_sunny_outlined,
          iconLeading: true,
          loading: _busy,
          onPressed: () =>
              _run((repo) => repo.unfreezeMembership(m.id), started ? t.unfreezeDone : t.freezeCancelledDone),
        ),
      ];
    } else if (m.freezesAllowed == 0 || m.freezesLeft == 0) {
      final unavailable = m.freezesAllowed == 0;
      body = [
        _NoticeCardOn(
          key: const Key('freeze-unavailable'),
          icon: Icons.lock_outline_rounded,
          title: unavailable ? t.freezeNotAvailable : t.freezeLimitReached,
        ),
        const SizedBox(height: 14),
        Text(unavailable ? t.freezeNotAvailableHint : t.freezeLeft(0, m.freezesAllowed), style: hint),
        const SizedBox(height: 22),
        SecondaryButton(label: t.close, onPressed: () => Navigator.of(context).pop()),
      ];
    } else {
      final end = _plus(_start, _days - 1);
      body = [
        Align(
          alignment: Alignment.centerLeft,
          child: StatusChip(label: t.freezeLeft(m.freezesLeft, m.freezesAllowed), color: AF.stand),
        ),
        const SizedBox(height: 12),
        Text(t.freezeRules(Membership.maxFreezeDays), style: hint),
        const SizedBox(height: 18),
        Text(t.freezeFrom, style: label),
        const SizedBox(height: 8),
        AfCard(
          key: const Key('freeze-start'),
          radius: AF.radiusList,
          color: AF.card2,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          onTap: _busy ? null : _pickStart,
          child: Row(
            children: [
              const ListIcon(Icons.event_rounded, color: AF.stand, iconColor: AF.onAccent, size: 32),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  fmt.date(_start),
                  style: const TextStyle(color: AF.text, fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AF.textTertiary, size: 24),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(child: Text(t.freezeDuration, style: label)),
            Text(
              t.freezeDays(_days),
              style: const TextStyle(color: AF.text, fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: AF.exercise,
            inactiveTrackColor: AF.sep,
            thumbColor: Colors.white,
            overlayColor: AF.tint(AF.exercise, 0.15),
            valueIndicatorColor: AF.card2,
            valueIndicatorTextStyle: const TextStyle(color: AF.text, fontWeight: FontWeight.w600),
            tickMarkShape: SliderTickMarkShape.noTickMark,
            trackHeight: 4,
          ),
          child: Slider(
            key: const Key('freeze-days'),
            value: _days.toDouble(),
            min: 1,
            max: Membership.maxFreezeDays.toDouble(),
            divisions: Membership.maxFreezeDays - 1,
            label: t.freezeDays(_days),
            onChanged: _busy ? null : (v) => setState(() => _days = v.round()),
          ),
        ),
        AfCard(
          radius: AF.radiusList,
          color: AF.card2,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${fmt.numericDate(_start)} — ${fmt.numericDate(end)}',
                style: const TextStyle(color: AF.text, fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                t.freezeResult(fmt.date(_plus(m.endDate, _days))),
                key: const Key('freeze-result'),
                style: AF.caption,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        PrimaryButton(
          key: const Key('freeze-submit'),
          label: '${t.freezeAction} · ${t.freezeDays(_days)}',
          icon: Icons.ac_unit_rounded,
          iconLeading: true,
          loading: _busy,
          onPressed: () => _run(
            (repo) => repo.freezeMembership(m.id, _start, end),
            _start == _today ? t.freezeDone : t.freezePlannedDone,
          ),
        ),
      ];
    }

    return SingleChildScrollView(
      child: Column(
        key: const Key('freeze-sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [header, const SizedBox(height: 18), ...body, ?error],
      ),
    );
  }
}

/// A notice inside a sheet (on [AF.card]): a gray lock-style icon and a 15 semibold line on [AF.card2].
class _NoticeCardOn extends StatelessWidget {
  const _NoticeCardOn({super.key, required this.icon, required this.title});
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) => AfCard(
    radius: AF.radiusList,
    color: AF.card2,
    padding: const EdgeInsets.all(14),
    child: Row(
      children: [
        IconBadge(icon: icon, color: AF.gray, size: 40, circle: true),
        const SizedBox(width: 12),
        Expanded(
          child: Text(title, style: const TextStyle(color: AF.text, fontSize: 15, fontWeight: FontWeight.w600)),
        ),
      ],
    ),
  );
}

/// Renewal (the current plan preselected, the new membership starts after the current one) or a plan change (the
/// other plans; staff start it today or after the current one). Sends a request paid at the desk.
class _PlanRequestSheet extends StatefulWidget {
  const _PlanRequestSheet({required this.current, required this.plans, required this.kind, required this.reload});
  final Membership current;
  final List<MembershipPlan> plans;
  final MembershipRequestKind kind;
  final Future<void> Function() reload;

  @override
  State<_PlanRequestSheet> createState() => _PlanRequestSheetState();
}

class _PlanRequestSheetState extends State<_PlanRequestSheet> {
  bool get _change => widget.kind == MembershipRequestKind.change;
  late final List<MembershipPlan> _plans = _change
      ? widget.plans.where((p) => p.id != widget.current.planId).toList()
      : widget.plans;
  late String? _selected = (_plans.where((p) => p.id == widget.current.planId).firstOrNull ?? _plans.firstOrNull)?.id;
  bool _busy = false;

  Future<void> _send() async {
    final plan = _plans.firstWhere((p) => p.id == _selected);
    setState(() => _busy = true);
    final sent = await _sendRequest(context, plan, widget.kind);
    if (!mounted) return;
    setState(() => _busy = false);
    if (sent) {
      Navigator.of(context).pop(true);
      await widget.reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
      child: Column(
        key: const Key('plan-request-sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconBadge(
                icon: _change ? Icons.swap_horiz_rounded : Icons.autorenew_rounded,
                color: AF.exercise,
                size: 44,
                circle: true,
              ),
              const SizedBox(width: 14),
              Expanded(child: Text(_change ? t.membershipChangeTitle : t.renewTitle, style: AF.sectionTitle)),
            ],
          ),
          const SizedBox(height: 12),
          Text(_change ? t.membershipChangeHint : t.renewHint, style: AF.rowValue.copyWith(height: 1.4)),
          const SizedBox(height: 16),
          if (_plans.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(t.noOtherPlans, textAlign: TextAlign.center, style: AF.rowValue),
            )
          else
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final p in _plans)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: AfCard(
                          key: Key('request-plan-${p.id}'),
                          radius: AF.radiusList,
                          color: AF.card2,
                          borderColor: p.id == _selected ? AF.exercise : null,
                          borderWidth: 1.5,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          onTap: () => setState(() => _selected = p.id),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          p.name,
                                          style: const TextStyle(
                                            color: AF.text,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (p.id == widget.current.planId) _Tag(t.currentPlanBadge),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${_periodLong(t, p.durationDays)} · '
                                      '${p.isUnlimited ? t.unlimited : t.visitsCount(p.visitLimit ?? 0)}',
                                      style: AF.caption,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                fmt.money(p.price, t.currencySum),
                                style: const TextStyle(color: AF.text, fontSize: 15, fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(width: 12),
                              _Radio(selected: p.id == _selected),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 14),
          PrimaryButton(
            key: const Key('send-membership-request'),
            label: t.sendRequest,
            loading: _busy,
            onPressed: _selected == null ? null : _send,
          ),
        ],
      ),
    );
  }
}

/// Documents and support of the membership; not published in the app yet, so the menu exists in debug builds only.
class _MenuSheet extends StatelessWidget {
  const _MenuSheet();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    Widget row(IconData icon, String label) => ListRow(
      leading: ListIcon(icon, color: AF.gray, size: 32),
      title: label,
      titleColor: AF.textSecondary,
      trailing: SoonBadge(t.soon),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(AF.radiusList),
      child: ColoredBox(
        color: AF.card2,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            row(Icons.description_outlined, t.menuContract),
            const Divider(height: 1, thickness: 1, indent: 62, color: AF.sep),
            row(Icons.rule_rounded, t.menuRules),
            const Divider(height: 1, thickness: 1, indent: 62, color: AF.sep),
            row(Icons.support_agent_rounded, t.menuSupport),
          ],
        ),
      ),
    );
  }
}

class _LoadingSkeleton extends StatelessWidget {
  const _LoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return _page(
      context,
      scroll: false,
      header: LargeTitleHeader(title: t.membership),
      children: [
        const AfSkeleton(height: 286, radius: AF.radiusHero),
        const SizedBox(height: 24),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            AfSkeleton(height: 56, width: 56, radius: 28),
            AfSkeleton(height: 56, width: 56, radius: 28),
            AfSkeleton(height: 56, width: 56, radius: 28),
          ],
        ),
        const SizedBox(height: 28),
        const Align(alignment: Alignment.centerLeft, child: AfSkeleton(height: 24, width: 140, radius: 8)),
        const SizedBox(height: 12),
        const AfSkeleton(height: 228, radius: AF.radiusList),
      ],
    );
  }
}
