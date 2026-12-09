import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../l10n/gen/app_localizations.dart';
import '../formatters.dart';
import '../theme.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';
import '../widgets/membership_view.dart';

/// The trainer's clients in the «Apple Fitness» style: large title with the number of clients and one inset list
/// (avatar, name, phone, membership and last visit, membership status), paged on demand.
class TrainerClientsScreen extends StatelessWidget {
  const TrainerClientsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final repo = context.read<TrainerRepository>();
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    return Scaffold(
      backgroundColor: AF.bg,
      body: SafeArea(
        bottom: false,
        child: AsyncView<Paged<TrainerClient>>(
          load: repo.clients,
          loading: (_) => const _ClientsSkeleton(),
          builder: (context, page, reload) => RefreshIndicator(
            color: AF.exercise,
            onRefresh: reload,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 24),
              children: [
                LargeTitleHeader(
                  overline: page.totalCount == 0 ? null : t.trainerCabinetClientsOverline(page.totalCount),
                  title: t.myClients,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AF.side),
                  child: page.items.isEmpty
                      ? AfCard(
                          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                          child: Column(
                            children: [
                              const IconBadge(icon: CupertinoIcons.person_2, circle: true, size: 52),
                              const SizedBox(height: 14),
                              Text(
                                t.noClients,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: AF.text, fontSize: 17, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        )
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(AF.radiusList),
                          child: ColoredBox(
                            color: AF.card,
                            child: LoadMoreList<TrainerClient>(
                              key: ObjectKey(page),
                              first: page,
                              loadPage: (p) => repo.clients(page: p),
                              idOf: (c) => c.id,
                              itemBuilder: (context, c) => Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (c.id != page.items.first.id)
                                    const Divider(height: 1, thickness: 1, indent: _ClientRow.textInset, color: AF.sep),
                                  _ClientRow(client: c, fmt: fmt),
                                ],
                              ),
                            ),
                          ),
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

class _ClientRow extends StatelessWidget {
  const _ClientRow({required this.client, required this.fmt});
  final TrainerClient client;
  final Fmt fmt;

  static const textInset = 16.0 + 44 + 14;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final c = client;
    final m = c.currentMembership;
    final initials = [c.firstName, c.lastName].where((s) => s.isNotEmpty).map((s) => s.characters.first).join();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AfAvatar(size: 44, soft: true, initials: initials.toUpperCase()),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        c.fullName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AF.text, fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Long labels (e.g. in Uzbek) shrink with an ellipsis instead of overflowing.
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 150),
                      child: m != null
                          ? StatusChip(
                              label: membershipStatusText(t, m.effectiveStatus),
                              color: membershipColor(m.effectiveStatus),
                              dot: false,
                            )
                          : StatusChip(label: t.noMembership, color: AF.textSecondary, dot: false),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(Fmt.phone(c.phone), style: AF.caption),
                const SizedBox(height: 6),
                if (m != null)
                  Text(
                    '${m.planName} · ${t.validUntil(fmt.date(m.endDate))}',
                    style: const TextStyle(color: AF.textMuted, fontSize: 13, height: 1.3),
                  ),
                Text(
                  c.lastVisitAt == null ? t.noVisitsYet : t.lastVisitOn(fmt.dateTime(c.lastVisitAt!)),
                  style: const TextStyle(color: AF.textMuted, fontSize: 13, height: 1.3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ClientsSkeleton extends StatelessWidget {
  const _ClientsSkeleton();

  @override
  Widget build(BuildContext context) => ListView(
    physics: const NeverScrollableScrollPhysics(),
    padding: const EdgeInsets.fromLTRB(AF.side, 8, AF.side, 0),
    children: const [
      AfSkeleton(height: 14, width: 110, radius: 7),
      SizedBox(height: 10),
      AfSkeleton(height: 34, width: 220, radius: 10),
      SizedBox(height: 18),
      AfSkeleton(height: 300, radius: AF.radiusList),
    ],
  );
}
