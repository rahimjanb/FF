import 'package:flutter/material.dart';

import '../core/config.dart';
import '../l10n/gen/app_localizations.dart';

/// Every action of the client app that has no backend, plugin or screen yet, in one place.
///
/// Such controls are shown only when [enabled] (debug builds, see [AppConfig.showUpcoming]) and say «скоро» when
/// tapped; store builds hide them, so nothing that does not work reaches users. Elements whose data the API does not
/// have (ratings, payments, guest visits…) are not mocked: they are hidden, or built from the closest real data.
abstract final class Upcoming {
  /// Whether controls of upcoming features are shown at all.
  static bool get enabled => AppConfig.showUpcoming;

  /// The tap handler of an upcoming control: a «скоро» note in debug builds, null (control hidden or disabled) in
  /// store builds.
  static VoidCallback? action(BuildContext context, String Function(AppLocalizations t) message) =>
      enabled ? () => show(context, message(AppLocalizations.of(context))) : null;

  static void show(BuildContext context, String text) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)));
  }

  /// Biometric sign-in needs a credential kept behind Face ID / Touch ID, which the app does not store yet.
  static void faceId(BuildContext context) => show(context, AppLocalizations.of(context).faceIdSoon);

  /// Chat with the trainer.
  static void chat(BuildContext context) => show(context, AppLocalizations.of(context).chatSoon);

  /// Month calendar of workouts.
  static void calendar(BuildContext context) => show(context, AppLocalizations.of(context).calendarSoon);

  /// Changing the profile photo.
  static void photo(BuildContext context) => show(context, AppLocalizations.of(context).photoSoon);

  /// Paying for a membership in the app (payment is taken at the club desk for now).
  static void onlinePayment(BuildContext context) => show(context, AppLocalizations.of(context).onlinePaymentSoon);

  /// Rescheduling or cancelling a session from the client app (the trainer manages sessions).
  static const sessionActionsEnabled = false;

  /// Contacting club support from the app: the API publishes no support contact yet.
  static void support(BuildContext context) => show(context, AppLocalizations.of(context).profileSupportSoon);

  /// The club rules as a page: the API publishes only the privacy policy so far.
  static void clubRules(BuildContext context) => show(context, AppLocalizations.of(context).profileRulesSoon);

  /// Booking a session from the client app: with a membership and a trainer, sessions appear once the trainer
  /// schedules one, so the button only says so.
  static void booking(BuildContext context) => show(context, AppLocalizations.of(context).workoutsByTrainerHint);

  /// Guest visits on a membership: the API has no guests yet.
  static void guestVisits(BuildContext context) => show(context, AppLocalizations.of(context).membershipGuestSoon);

  /// Automatic renewal of a membership: needs online payment, which the API does not take yet.
  static void autoRenewal(BuildContext context) => show(context, AppLocalizations.of(context).membershipAutoRenewSoon);
}
