import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../l10n/gen/app_localizations.dart';
import '../client/trainers_screen.dart' show requestStatusStyle;
import '../formatters.dart';
import '../theme.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';

/// Incoming requests in the «Apple Fitness» style: large title with the number of new requests, a card per pending
/// request (client, date, message, «Отклонить» / «Принять»), then the processed ones in an inset list, paged.
class TrainerRequestsScreen extends StatelessWidget {
  const TrainerRequestsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final repo = context.read<TrainerRepository>();
    return Scaffold(
      backgroundColor: AF.bg,
      body: SafeArea(
        bottom: false,
        child: AsyncView<(List<TrainerRequest>, Paged<TrainerRequest>)>(
          load: () async {
            final r = await Future.wait([repo.allPendingRequests(), repo.requests()]);
            return (r[0] as List<TrainerRequest>, r[1] as Paged<TrainerRequest>);
          },
          loading: (_) => const _RequestsSkeleton(),
          builder: (context, data, reload) {
            final (pending, history) = data;
            bool processed(TrainerRequest r) => r.status != TrainerRequestStatus.pending;
            final firstProcessed = history.items.where(processed).firstOrNull?.id;
            return RefreshIndicator(
              color: AF.exercise,
              onRefresh: reload,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 24),
                children: [
                  LargeTitleHeader(
                    overline: pending.isEmpty ? null : t.trainerCabinetPendingOverline(pending.length),
                    title: t.incomingRequests,
                  ),
                  if (pending.isEmpty)
                    _side(
                      AfCard(
                        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                        child: Column(
                          children: [
                            const IconBadge(icon: CupertinoIcons.tray, circle: true, size: 52),
                            const SizedBox(height: 14),
                            Text(
                              t.noRequests,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: AF.text, fontSize: 17, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  for (final r in pending) ...[
                    _side(_PendingCard(request: r, onRespond: (accept) => _respond(context, repo, r, accept, reload))),
                    const SizedBox(height: 12),
                  ],
                  // History pages mix in pending requests (already shown above); they are skipped here.
                  if (history.items.any(processed) || history.totalPages > 1) ...[
                    const SizedBox(height: AF.gap - 12),
                    _side(SectionHeader(t.history)),
                    _side(
                      ClipRRect(
                        borderRadius: BorderRadius.circular(AF.radiusList),
                        child: ColoredBox(
                          color: AF.card,
                          child: LoadMoreList<TrainerRequest>(
                            key: ObjectKey(history),
                            first: history,
                            loadPage: (p) => repo.requests(page: p),
                            idOf: (r) => r.id,
                            itemBuilder: (context, r) => processed(r)
                                ? Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      if (r.id != firstProcessed)
                                        const Divider(
                                          height: 1,
                                          thickness: 1,
                                          indent: _HistoryRow.textInset,
                                          color: AF.sep,
                                        ),
                                      _HistoryRow(request: r),
                                    ],
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _respond(
    BuildContext context,
    TrainerRepository repo,
    TrainerRequest r,
    bool accept,
    Future<void> Function() reload,
  ) async {
    final t = AppLocalizations.of(context);
    // Null when cancelled, otherwise the (possibly empty) comment.
    final comment = await showDialog<String>(
      context: context,
      builder: (_) => _RespondDialog(accept: accept),
    );
    if (comment == null || !context.mounted) return;
    try {
      await repo.respond(r.id, accept: accept, comment: comment.isEmpty ? null : comment);
      if (context.mounted) showSnack(context, accept ? t.requestAccepted : t.requestRejected);
    } catch (e) {
      if (context.mounted) showSnack(context, errorText(t, e));
    }
    await reload();
  }
}

Widget _side(Widget child) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: AF.side),
  child: child,
);

String _initials(PersonRef p) =>
    [p.firstName, p.lastName].where((s) => s.isNotEmpty).map((s) => s.characters.first.toUpperCase()).join();

/// Owns its text controller, so it is disposed only after the dialog's closing animation has finished.
class _RespondDialog extends StatefulWidget {
  const _RespondDialog({required this.accept});
  final bool accept;

  @override
  State<_RespondDialog> createState() => _RespondDialogState();
}

class _RespondDialogState extends State<_RespondDialog> {
  final _comment = TextEditingController();

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.accept ? t.accept : t.reject),
      content: Theme(
        // The field sits on the graphite dialog: one step lighter than it.
        data: theme.copyWith(inputDecorationTheme: theme.inputDecorationTheme.copyWith(fillColor: AF.card2)),
        child: TextField(
          controller: _comment,
          maxLength: 500,
          decoration: InputDecoration(hintText: t.commentOptional),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t.cancel)),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(100, 44),
            backgroundColor: widget.accept ? AF.exercise : AF.danger,
            foregroundColor: widget.accept ? AF.onAccent : AF.text,
          ),
          onPressed: () => Navigator.pop(context, _comment.text.trim()),
          child: Text(t.confirm),
        ),
      ],
    );
  }
}

/// A pending request: client, when it came, the status, the client's message and the two answers.
class _PendingCard extends StatelessWidget {
  const _PendingCard({required this.request, required this.onRespond});
  final TrainerRequest request;
  final void Function(bool accept) onRespond;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final (label, color) = requestStatusStyle(t, request.status);
    return AfCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AfAvatar(size: 44, soft: true, initials: _initials(request.client)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      request.client.fullName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AF.text, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(fmt.dateTime(request.createdAt), style: AF.caption),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: StatusChip(label: label, color: color),
              ),
            ],
          ),
          if (request.message != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(color: AF.card2, borderRadius: BorderRadius.circular(14)),
              child: Text(request.message!, style: const TextStyle(color: AF.text, fontSize: 15, height: 1.35)),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SecondaryButton(
                  label: t.reject,
                  height: 44,
                  fontSize: 16,
                  foreground: AF.danger,
                  onPressed: () => onRespond(false),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PrimaryButton(label: t.accept, height: 44, fontSize: 16, onPressed: () => onRespond(true)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A processed request in the history list: client, date and message, the status on the right.
class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.request});
  final TrainerRequest request;

  static const textInset = 16.0 + 40 + 12;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final (label, color) = requestStatusStyle(t, request.status);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          AfAvatar(size: 40, soft: true, initials: _initials(request.client)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  request.client.fullName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AF.text, fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  [fmt.dateTime(request.createdAt), ?request.message].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AF.caption,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 130),
            child: StatusChip(label: label, color: color, dot: false),
          ),
        ],
      ),
    );
  }
}

class _RequestsSkeleton extends StatelessWidget {
  const _RequestsSkeleton();

  @override
  Widget build(BuildContext context) => ListView(
    physics: const NeverScrollableScrollPhysics(),
    padding: const EdgeInsets.fromLTRB(AF.side, 8, AF.side, 0),
    children: const [
      AfSkeleton(height: 14, width: 120, radius: 7),
      SizedBox(height: 10),
      AfSkeleton(height: 34, width: 240, radius: 10),
      SizedBox(height: 18),
      AfSkeleton(height: 170),
      SizedBox(height: 12),
      AfSkeleton(height: 170),
    ],
  );
}
