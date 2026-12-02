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
