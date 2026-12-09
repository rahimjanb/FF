import 'package:flutter/material.dart';

import '../../data/models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../theme.dart';

Color membershipColor(MembershipEffectiveStatus s) => switch (s) {
  MembershipEffectiveStatus.active => AF.exercise,
  MembershipEffectiveStatus.upcoming || MembershipEffectiveStatus.frozen => AF.stand,
  MembershipEffectiveStatus.exhausted => AF.warning,
  MembershipEffectiveStatus.cancelled => AF.danger,
  MembershipEffectiveStatus.expired => AF.textSecondary,
};

String membershipStatusText(AppLocalizations t, MembershipEffectiveStatus s) => switch (s) {
  MembershipEffectiveStatus.active => t.statusActive,
  MembershipEffectiveStatus.upcoming => t.statusUpcoming,
  MembershipEffectiveStatus.expired => t.statusExpired,
  MembershipEffectiveStatus.exhausted => t.statusExhausted,
  MembershipEffectiveStatus.frozen => t.statusFrozen,
  MembershipEffectiveStatus.cancelled => t.statusCancelled,
};

/// A membership in effect whose last week has come.
bool membershipExpiring(Membership m) => m.effectiveStatus == MembershipEffectiveStatus.active && m.daysLeft <= 7;

/// Color of [m] on the pass: [membershipColor], orange in the last week.
Color membershipPassColor(Membership m) => membershipExpiring(m) ? AF.warning : membershipColor(m.effectiveStatus);

/// Status of [m] on the pass: [membershipStatusText], «Скоро истекает» in the last week.
String membershipPassText(AppLocalizations t, Membership m) =>
    membershipExpiring(m) ? t.statusExpiring : membershipStatusText(t, m.effectiveStatus);

/// «● АКТИВЕН»: a dot and the status of [membership] in capitals, 12 bold in its color.
class MembershipStatusLabel extends StatelessWidget {
  const MembershipStatusLabel({super.key, required this.membership});
  final Membership membership;

  @override
  Widget build(BuildContext context) {
    final color = membershipPassColor(membership);
    final label = membershipPassText(AppLocalizations.of(context), membership);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.4),
            ),
          ),
        ],
      ),
    );
  }
}
