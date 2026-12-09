import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/validators.dart';
import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../state/locale_controller.dart';
import '../../state/session.dart';
import '../auth/change_password_screen.dart';
import '../auth/sms_code_screens.dart';
import '../formatters.dart';
import '../theme.dart';
import '../upcoming.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';
import '../widgets/language_switch.dart';
import 'notifications_screen.dart';

class _ProfileData {
  _ProfileData(this.profile, this.dashboard, [this.options = AuthOptions.none, this.smsPreferences]);
  final ClientProfile profile;
  final ClientDashboard dashboard;

  /// SMS features of the club: number confirmation and change, SMS choices. Off for an older server.
  final AuthOptions options;
  final SmsPreferences? smsPreferences;
}

/// Client profile in the «Apple Fitness» style: the avatar with name and phone, real stats, personal data as an iOS
/// Settings list (edited in [_EditProfileSheet]), settings, sign-out and account deletion.
/// Controls without a backend yet (photo, Face ID sign-in, support, club rules) go through [Upcoming] and exist only
/// in debug builds.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = context.read<ClientRepository>();
    final session = context.read<SessionController?>();
    Future<_ProfileData> load() async {
      final r = await Future.wait<Object>([
        repo.profile(),
        repo.dashboard(),
        session?.authOptions() ?? Future.value(AuthOptions.none),
      ]);
      final options = r[2] as AuthOptions;
      SmsPreferences? prefs;
      if (options.sms && session != null) {
        try {
          prefs = await session.smsPreferences();
        } catch (_) {
          // The SMS choices are an extra: the profile opens without them.
        }
      }
      return _ProfileData(r[0] as ClientProfile, r[1] as ClientDashboard, options, prefs);
    }

    return AfBackground(
      child: SafeArea(
        bottom: false,
        child: AsyncView<_ProfileData>(
          load: load,
          loading: (_) => const _LoadingSkeleton(),
          builder: (context, d, reload) => RefreshIndicator(
            color: AF.exercise,
            backgroundColor: AF.card,
            onRefresh: reload,
            child: _ProfileContent(data: d, reload: reload),
          ),
        ),
      ),
    );
  }
}

enum _Field { firstName, lastName, email, birthDate, gender }

/// Values of the gender field as the API stores them; null is «not specified».
const _genders = [null, 'Male', 'Female'];

double _listBottom(BuildContext context) => MediaQuery.paddingOf(context).bottom + AF.tabBarReserve + 8;

String _genderText(AppLocalizations t, String? g) => switch (g) {
  'Male' => t.genderMale,
  'Female' => t.genderFemale,
  _ => t.notSpecified,
};

/// How many of the five personal data fields are filled («N из 5 заполнено»).
int _filledFields(ClientProfile p) => [
  p.firstName.trim().isNotEmpty,
  p.lastName.trim().isNotEmpty,
  p.email?.trim().isNotEmpty == true,
  p.birthDate != null,
  p.gender != null,
].where((x) => x).length;

String _initials(ClientProfile p) => [
  p.firstName,
  p.lastName,
].where((s) => s.trim().isNotEmpty).map((s) => s.trim().characters.first).join().toUpperCase();

/// «Профиль» large title with the settings button; the same in the loading placeholder.
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return LargeTitleHeader(
      title: t.profileTitle,
      trailing: AfCircleButton(
        key: const Key('profile-settings'),
        icon: Icons.settings_outlined,
        tooltip: t.settings,
        onTap: () => showAfSheet<void>(context, builder: (_) => const _SettingsSheet()),
      ),
    );
  }
}

class _ProfileContent extends StatelessWidget {
  const _ProfileContent({required this.data, required this.reload});
  final _ProfileData data;
  final Future<void> Function() reload;

  Future<void> _edit(BuildContext context, [_Field? focus]) async {
    final t = AppLocalizations.of(context);
    final repo = context.read<ClientRepository>();
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AF.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AF.radiusHero))),
      builder: (_) => _EditProfileSheet(profile: data.profile, focus: focus, onSave: repo.updateProfile),
    );
    if (saved == true && context.mounted) {
      showSnack(context, t.saved);
      await reload();
    }
  }

  Future<void> _confirmPhone(BuildContext context) async {
    final t = AppLocalizations.of(context);
    try {
      if (await confirmOwnPhone(context, data.profile.phone) && context.mounted) {
        showSnack(context, t.smsPhoneConfirmed);
        await reload();
      }
    } catch (e) {
      if (context.mounted) showSnack(context, smsErrorText(t, e));
    }
  }

  Future<void> _changePhone(BuildContext context) async {
    final t = AppLocalizations.of(context);
    if (await changeOwnPhone(context) && context.mounted) {
      showSnack(context, t.smsPhoneChanged);
      await reload();
    }
  }

  Future<void> _openNotifications(BuildContext context) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const NotificationsScreen()));
    await reload(); // the unread count changes once they are read
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final p = data.profile;
    final unread = data.dashboard.unreadNotifications;

    ListRow dataRow(
      IconData icon,
      Color color,
      String title,
      String? value,
      _Field field, {
      Key? key,
      String? empty,
      bool emptyIsAction = false,
    }) {
      final missing = value == null || value.trim().isEmpty;
      return ListRow(
        key: key,
        leading: ListIcon(icon, color: color),
        title: title,
        value: missing ? (empty ?? t.notSpecified) : value,
        valueColor: missing && emptyIsAction ? AF.exercise : AF.textSecondary,
        onTap: () {
          HapticFeedback.selectionClick();
          _edit(context, field);
        },
      );
    }

    // Each block is its own list child, so the list builds them lazily as they scroll in.
    final blocks = <Widget>[
      _Identity(
        profile: p,
        onEdit: () => _edit(context),
        onConfirmPhone: data.options.sms && !p.phoneConfirmed ? () => _confirmPhone(context) : null,
      ),
      const SizedBox(height: 22),
      _StatsCard(data: data, fmt: fmt),
      const SizedBox(height: 16),
      if (data.options.sms)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('change-phone'),
            onPressed: () => _changePhone(context),
            style: TextButton.styleFrom(foregroundColor: AF.exercise, minimumSize: const Size(44, 44)),
            icon: const Icon(Icons.swap_horiz_rounded, size: 18),
            label: Text(t.smsChangePhone, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          ),
        )
      else
        _Note(icon: Icons.info_outline_rounded, text: t.phoneChangeHintShort),
      const SizedBox(height: AF.gap),
      SectionHeader(t.personalData, action: t.filledOf(_filledFields(p), 5)),
      InsetList(
        children: [
          dataRow(Icons.person_outline_rounded, AF.indigo, t.firstName, p.firstName, _Field.firstName),
          dataRow(Icons.person_outline_rounded, AF.indigo, t.lastName, p.lastName, _Field.lastName),
          dataRow(
            Icons.mail_outline_rounded,
            AF.blue,
            t.email,
            p.email,
            _Field.email,
            key: const Key('profile-email'),
            empty: t.profileAdd,
            emptyIsAction: true,
          ),
          dataRow(
            Icons.cake_outlined,
            AF.pink,
            t.birthDate,
            p.birthDate == null ? null : fmt.numericDate(p.birthDate!),
            _Field.birthDate,
          ),
          dataRow(
            Icons.wc_rounded,
            AF.purple,
            t.gender,
            p.gender == null ? null : _genderText(t, p.gender),
            _Field.gender,
          ),
        ],
      ),
      if (data.smsPreferences != null) ...[
        const SizedBox(height: AF.gap),
        SectionHeader(t.smsSection),
        _SmsPreferencesList(initial: data.smsPreferences!),
      ],
      const SizedBox(height: AF.gap),
      SectionHeader(t.settings),
      InsetList(
        children: [
          // The notifications the club sends to the client (there is no push setting to switch yet).
          ListRow(
            key: const Key('open-notifications'),
            leading: const ListIcon(Icons.notifications_none_rounded, color: AF.danger),
            title: t.notifications,
            trailing: unread > 0 ? _CountBadge(unread) : null,
            chevron: true,
            onTap: () => _openNotifications(context),
          ),
          if (Upcoming.enabled)
            ListRow(
              leading: const ListIcon(Icons.face_outlined, color: AF.green),
              title: t.faceIdLogin,
              trailing: AfToggle(value: false, onChanged: (_) => Upcoming.faceId(context)),
              onTap: () => Upcoming.faceId(context),
            ),
          ListRow(
            leading: const ListIcon(Icons.language_rounded, color: AF.blue),
            title: t.language,
            value: t.languageName,
            onTap: () => showAfSheet<void>(context, builder: (_) => const _LanguageSheet()),
          ),
          ListRow(
            key: const Key('open-change-password'),
            leading: const ListIcon(Icons.lock_outline_rounded, color: AF.warning),
            title: t.changePassword,
            onTap: () =>
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ChangePasswordScreen())),
          ),
          if (Upcoming.enabled) ...[
            ListRow(
              leading: const ListIcon(Icons.chat_bubble_outline_rounded, color: AF.green),
              title: t.menuSupport,
              onTap: () => Upcoming.support(context),
            ),
            ListRow(
              leading: const ListIcon(Icons.description_outlined, color: AF.gray),
              title: t.menuRules,
              onTap: () => Upcoming.clubRules(context),
            ),
          ],
          ListRow(
            key: const Key('open-privacy-policy'),
            leading: const ListIcon(Icons.privacy_tip_outlined, color: AF.indigo),
            title: t.privacyPolicy,
            trailing: const Icon(Icons.open_in_new_rounded, color: AF.textTertiary, size: 19),
            onTap: () => openPrivacyPolicy(context),
          ),
        ],
      ),
      const SizedBox(height: AF.gap),
      _LogoutCard(onTap: () => confirmLogout(context)),
      const SizedBox(height: 6),
      _DeleteAccountButton(onPressed: () => _deleteAccount(context)),
      const SizedBox(height: 4),
      const _VersionLabel(),
    ];
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(bottom: _listBottom(context)),
      children: [
        const _Header(),
        for (final b in blocks)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AF.side),
            child: b,
          ),
      ],
    );
  }
}

/// Avatar, name, phone and the chips under them: phone status and «Редактировать».
class _Identity extends StatelessWidget {
  const _Identity({required this.profile, required this.onEdit, this.onConfirmPhone});
  final ClientProfile profile;
  final VoidCallback onEdit;

  /// Null: the number is confirmed, or SMS is off.
  final VoidCallback? onConfirmPhone;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final p = profile;
    final confirmed = p.phoneConfirmed;
    return Column(
      children: [
        _Avatar(initials: _initials(p), onCamera: Upcoming.enabled ? () => Upcoming.photo(context) : null),
        const SizedBox(height: 7),
        Text(
          '${p.firstName} ${p.lastName}'.trim(),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AF.text, fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.4),
        ),
        const SizedBox(height: 4),
        Text(Fmt.phone(p.phone), style: const TextStyle(color: AF.textSecondary, fontSize: 15)),
        const SizedBox(height: 7),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          children: [
            _Chip(
              icon: confirmed ? Icons.check_circle_outline_rounded : Icons.warning_amber_rounded,
              label: confirmed ? t.phoneStatusConfirmed : t.phoneStatusNotConfirmed,
              color: AF.tint(confirmed ? AF.green : AF.warning, 0.12),
              foreground: confirmed ? AF.green : AF.warning,
            ),
            if (onConfirmPhone != null)
              _Chip(
                key: const Key('confirm-phone'),
                icon: Icons.sms_outlined,
                label: t.smsConfirmPhone,
                color: AF.tint(AF.exercise, 0.14),
                foreground: AF.exercise,
                onTap: onConfirmPhone,
              ),
            _Chip(
              key: const Key('profile-edit'),
              icon: Icons.edit_outlined,
              label: t.profileEdit,
              color: AF.card,
              foreground: AF.text,
              onTap: onEdit,
            ),
          ],
        ),
      ],
    );
  }
}

/// The avatar 104 with initials on the brand gradient and, when [onCamera] is set, the camera badge that changes the
/// photo. The box is wider than the avatar so the badge keeps a 44×44 touch target.
class _Avatar extends StatelessWidget {
  const _Avatar({required this.initials, this.onCamera});
  final String initials;
  final VoidCallback? onCamera;

  static const _size = 104.0;
  static const _inset = 7.0;

  @override
  Widget build(BuildContext context) {
    // The badge sits on the avatar's edge at 45°, bottom right.
    const badgeCenter = _inset + _size / 2 + _size / 2 * 0.7071;
    return SizedBox.square(
      dimension: _size + 2 * _inset,
      child: Stack(
        children: [
          Positioned(
            left: _inset,
            top: _inset,
            child: AfAvatar(size: _size, initials: initials.isEmpty ? '?' : initials),
          ),
          if (onCamera != null)
            Positioned(
              left: badgeCenter - 22,
              top: badgeCenter - 22,
              width: 44,
              height: 44,
              child: Tooltip(
                message: AppLocalizations.of(context).changePhoto,
                child: Semantics(
                  button: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onCamera!();
                    },
                    child: PressScale(
                      child: Center(
                        child: Container(
                          width: 38,
                          height: 38,
                          padding: const EdgeInsets.all(3),
                          decoration: const BoxDecoration(color: AF.bg, shape: BoxShape.circle),
                          child: const DecoratedBox(
                            decoration: BoxDecoration(color: AF.card2, shape: BoxShape.circle),
                            child: Icon(Icons.photo_camera_outlined, size: 16, color: AF.text),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Capsule 30 high with an icon and a 14 semibold label; with [onTap] it keeps a 44 high touch target and shrinks
/// while pressed.
class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.foreground,
    this.onTap,
  });
  final IconData icon;
  final String label;
  final Color color, foreground;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final chip = Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 13),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(15)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: foreground),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: foreground, fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return chip;
    return Semantics(
      button: true,
      child: PressScale(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.lightImpact();
            onTap!();
          },
          child: SizedBox(height: 44, child: Center(widthFactor: 1, child: chip)),
        ),
      ),
    );
  }
}

/// Plan, visits and the month the client joined, in three columns split by thin lines.
class _StatsCard extends StatelessWidget {
  const _StatsCard({required this.data, required this.fmt});
  final _ProfileData data;
  final Fmt fmt;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final d = data.dashboard;
    final membership = d.currentMembership ?? d.nextMembership;
    final joined = data.profile.memberSince;
    final since = joined == null ? '—' : DateFormat('LLL y', locale).format(fmt.toClub(joined));
    Widget stat(String value, String label, Color color) => Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Column(
          children: [
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.2),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AF.textSecondary, fontSize: 12),
            ),
          ],
        ),
      ),
    );
    const divider = SizedBox(height: 34, child: VerticalDivider(width: 1, thickness: 1, color: AF.sep));
    return AfCard(
      radius: 20,
      padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 4),
      child: Row(
        children: [
          stat(membership?.planName ?? '—', t.membership, AF.exercise),
          divider,
          stat('${d.visits.total}', t.statVisits, AF.text),
          divider,
          stat(since, t.memberSince, AF.stand),
        ],
      ),
    );
  }
}

/// Secondary hint line with an icon («Номер меняется через администратора клуба»).
class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 16, color: AF.textSecondary),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: const TextStyle(color: AF.textSecondary, fontSize: 14)),
        ),
      ],
    ),
  );
}

/// SMS choices: reminders, and promotions only after an explicit yes. Each switch saves at once; on an error it
/// goes back and says why.
class _SmsPreferencesList extends StatefulWidget {
  const _SmsPreferencesList({required this.initial});
  final SmsPreferences initial;

  @override
  State<_SmsPreferencesList> createState() => _SmsPreferencesListState();
}

class _SmsPreferencesListState extends State<_SmsPreferencesList> {
  late SmsPreferences _prefs = widget.initial;
  bool _saving = false;

  Future<void> _save(SmsPreferences next) async {
    if (_saving) return;
    final t = AppLocalizations.of(context);
    final session = context.read<SessionController>();
    final before = _prefs;
    setState(() {
      _prefs = next;
      _saving = true;
    });
    try {
      final saved = await session.updateSmsPreferences(next);
      if (mounted) setState(() => _prefs = saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _prefs = before);
      showSnack(context, errorText(t, e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    // The same switch as [AfToggle]; the key sits on the CupertinoSwitch itself.
    Widget toggle(Key key, bool value, ValueChanged<bool> onChanged) => CupertinoSwitch(
      key: key,
      value: value,
      onChanged: _saving ? null : onChanged,
      activeTrackColor: AF.exercise,
      inactiveTrackColor: AF.card2,
      thumbColor: Colors.white,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InsetList(
          children: [
            ListRow(
              leading: const ListIcon(Icons.event_available_rounded, color: AF.blue),
              title: t.smsReminders,
              subtitle: t.smsRemindersHint,
              trailing: toggle(
                const Key('sms-reminders'),
                _prefs.remindersAllowed,
                (v) => _save(_prefs.copyWith(remindersAllowed: v)),
              ),
            ),
            ListRow(
              leading: const ListIcon(Icons.local_offer_outlined, color: AF.pink),
              title: t.smsMarketing,
              subtitle: t.smsMarketingHint,
              trailing: toggle(
                const Key('sms-marketing'),
                _prefs.marketingAllowed,
                (v) => _save(_prefs.copyWith(marketingAllowed: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _Note(icon: Icons.info_outline_rounded, text: t.smsAlwaysSent),
      ],
    );
  }
}

/// Unread counter on the notifications row: an Exercise capsule with black digits.
class _CountBadge extends StatelessWidget {
  const _CountBadge(this.count);
  final int count;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 22),
    height: 22,
    padding: const EdgeInsets.symmetric(horizontal: 7),
    alignment: Alignment.center,
    decoration: BoxDecoration(color: AF.exercise, borderRadius: BorderRadius.circular(11)),
    child: Text(
      count > 99 ? '99+' : '$count',
      style: const TextStyle(color: AF.onAccent, fontSize: 13, fontWeight: FontWeight.w700),
    ),
  );
}

class _LogoutCard extends StatelessWidget {
  const _LogoutCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => AfCard(
    key: const Key('profile-logout'),
    radius: AF.radiusList,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
    onTap: () {
      HapticFeedback.lightImpact();
      onTap();
    },
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.logout_rounded, color: AF.danger, size: 20),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            AppLocalizations.of(context).logoutAccount,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AF.danger, fontSize: 16, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    ),
  );
}

/// Quiet destructive link under «Выйти из аккаунта»: account deletion is required to be reachable in the app.
class _DeleteAccountButton extends StatelessWidget {
  const _DeleteAccountButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      key: const Key('profile-delete-account'),
      onPressed: () {
        HapticFeedback.lightImpact();
        onPressed();
      },
      style: TextButton.styleFrom(foregroundColor: AF.danger, minimumSize: const Size(44, 44)),
      child: Text(
        AppLocalizations.of(context).deleteAccount,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
    ),
  );
}

/// Opens the deletion sheet. Once the account is deleted the app is back on the login screen with a confirmation.
Future<void> _deleteAccount(BuildContext context) async {
  final t = AppLocalizations.of(context);
  // The app-wide messenger outlives the client screens, so the message appears on the login screen.
  final messenger = ScaffoldMessenger.of(context);
  final deleted = await showAfSheet<bool>(context, builder: (_) => const _DeleteAccountSheet());
  if (deleted != true) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(t.accountDeleted)));
}

/// What deletion means, a password to confirm it, and a red «Удалить навсегда» that stays off until it is typed.
class _DeleteAccountSheet extends StatefulWidget {
  const _DeleteAccountSheet();

  @override
  State<_DeleteAccountSheet> createState() => _DeleteAccountSheetState();
}

class _DeleteAccountSheetState extends State<_DeleteAccountSheet> {
  final _password = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  bool get _canSubmit => !_busy && _password.text.isNotEmpty;

  Future<void> _submit() async {
    final t = AppLocalizations.of(context);
    final session = context.read<SessionController>();
    final navigator = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await session.deleteAccount(_password.text);
      // The session is already signed out; close the sheet before the app switches to the login screen.
      navigator.pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is ApiException && e.code == 'invalid_password' ? t.deleteAccountWrongPassword : errorText(t, e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    Widget point(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AF.textSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: const TextStyle(color: AF.textSecondary, fontSize: 14, height: 1.35)),
          ),
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const IconBadge(icon: Icons.person_remove_outlined, color: AF.danger, size: 44, circle: true),
                const SizedBox(width: 14),
                Expanded(child: Text(t.deleteAccountTitle, style: AF.sectionTitle)),
              ],
            ),
            const SizedBox(height: 18),
            point(Icons.person_off_outlined, t.deleteAccountPointData),
            point(Icons.event_busy_outlined, t.deleteAccountPointMembership),
            point(Icons.receipt_long_outlined, t.deleteAccountPointRecords),
            point(Icons.warning_amber_rounded, t.deleteAccountPointFinal),
            const SizedBox(height: 8),
            _SheetGroup(
              children: [
                _FieldRow(
                  icon: Icons.lock_outline_rounded,
                  trailing: IconButton(
                    tooltip: _obscure ? t.showPassword : t.hidePassword,
                    icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
                    color: AF.textSecondary,
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                  child: TextField(
                    key: const Key('delete-account-password'),
                    controller: _password,
                    enabled: !_busy,
                    obscureText: _obscure,
                    autocorrect: false,
                    enableSuggestions: false,
                    autofillHints: const [AutofillHints.password],
                    cursorColor: AF.exercise,
                    style: _fieldText,
                    decoration: _plainField(t.deleteAccountPasswordLabel),
                    onChanged: (_) => setState(() => _error = null),
                    onSubmitted: (_) {
                      if (_canSubmit) _submit();
                    },
                  ),
                ),
              ],
            ),
            if (_error != null) _FieldError(_error!),
            const SizedBox(height: 20),
            PressScale(
              enabled: _canSubmit,
              child: SizedBox(
                height: 52,
                child: FilledButton(
                  key: const Key('delete-account-confirm'),
                  onPressed: _canSubmit
                      ? () {
                          HapticFeedback.mediumImpact();
                          _submit();
                        }
                      : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: AF.danger,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: AF.tint(AF.danger, 0.22),
                    disabledForegroundColor: Colors.white.withValues(alpha: 0.5),
                    shape: const StadiumBorder(),
                  ),
                  child: _busy
                      ? const SizedBox.square(
                          dimension: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                        )
                      : Text(t.deleteAccountConfirm, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                ),
              ),
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(false),
              style: TextButton.styleFrom(foregroundColor: AF.textSecondary, minimumSize: const Size(44, 48)),
              child: Text(t.cancel, style: const TextStyle(fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }
}

class _VersionLabel extends StatelessWidget {
  const _VersionLabel();

  @override
  Widget build(BuildContext context) => FutureBuilder<PackageInfo>(
    future: PackageInfo.fromPlatform(),
    builder: (context, snap) => Text(
      snap.hasData ? AppLocalizations.of(context).appVersion(snap.data!.version) : '',
      textAlign: TextAlign.center,
      style: const TextStyle(color: AF.textTertiary, fontSize: 12),
    ),
  );
}

/// Title of a bottom sheet (20 bold).
class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 14),
    child: Text(
      text,
      style: const TextStyle(color: AF.text, fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3),
    ),
  );
}

/// Inset group inside a sheet: like [InsetList], but on [AF.card2] so it stands out from the [AF.card] sheet.
class _SheetGroup extends StatelessWidget {
  const _SheetGroup({required this.children, this.dividerIndent = 16});
  final List<Widget> children;
  final double dividerIndent;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: ColoredBox(
      color: AF.card2,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, indent: dividerIndent, color: _sheetSep),
            children[i],
          ],
        ],
      ),
    ),
  );
}

/// Separator on [AF.card2]: [AF.sep] is too close to it there.
const _sheetSep = Color(0xFF48484A);

const _fieldText = TextStyle(color: AF.text, fontSize: 16);

/// Borderless text field inside a group row: the row is the field, the hint is the placeholder.
InputDecoration _plainField(String hint) => InputDecoration(
  hintText: hint,
  hintStyle: const TextStyle(color: AF.textTertiary, fontSize: 16),
  filled: false,
  isDense: true,
  contentPadding: const EdgeInsets.symmetric(vertical: 14),
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
  errorBorder: InputBorder.none,
  focusedErrorBorder: InputBorder.none,
);

/// Row of a group in a sheet holding a text field: an optional icon or label on the left, the field, an optional
/// trailing button.
class _FieldRow extends StatelessWidget {
  const _FieldRow({this.icon, this.label, required this.child, this.trailing});
  final IconData? icon;
  final String? label;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 50),
    child: Padding(
      padding: EdgeInsets.only(left: 16, right: trailing == null ? 16 : 4),
      child: Row(
        children: [
          if (icon != null) ...[Icon(icon, size: 20, color: AF.textSecondary), const SizedBox(width: 12)],
          if (label != null)
            SizedBox(
              width: 112,
              child: Text(label!, maxLines: 1, overflow: TextOverflow.ellipsis, style: _fieldText),
            ),
          Expanded(child: child),
          ?trailing,
        ],
      ),
    ),
  );
}

/// Error line under a group of fields.
class _FieldError extends StatelessWidget {
  const _FieldError(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Text(text, style: const TextStyle(color: AF.danger, fontSize: 13)),
  );
}

/// Caption above a group in a sheet.
class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: Text(text.toUpperCase(), style: AF.overline),
  );
}

/// The gear in the header: language and password in one place.
class _SettingsSheet extends StatelessWidget {
  const _SettingsSheet();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SheetTitle(t.settings),
        _SheetGroup(
          dividerIndent: 60,
          children: [
            ListRow(
              leading: const ListIcon(Icons.language_rounded, color: AF.blue),
              title: t.language,
              trailing: const LanguageSwitch(),
              padding: const EdgeInsets.fromLTRB(16, 4, 10, 4),
            ),
            ListRow(
              key: const Key('settings-change-password'),
              leading: const ListIcon(Icons.lock_outline_rounded, color: AF.warning),
              title: t.changePassword,
              onTap: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ChangePasswordScreen()));
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _LanguageSheet extends StatelessWidget {
  const _LanguageSheet();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final controller = context.watch<LocaleController>();
    const names = {'ru': 'Русский', 'uz': 'O‘zbekcha'};
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SheetTitle(t.language),
        _SheetGroup(
          children: [
            for (final l in LocaleController.supported)
              ListRow(
                title: names[l.languageCode] ?? l.languageCode,
                trailing: l.languageCode == controller.locale.languageCode
                    ? const Icon(Icons.check_rounded, color: AF.exercise, size: 22)
                    : null,
                chevron: false,
                onTap: () {
                  HapticFeedback.selectionClick();
                  controller.set(l);
                  Navigator.of(context).pop();
                },
              ),
          ],
        ),
      ],
    );
  }
}

/// Edit sheet: Cancel | Редактирование | Done. Done is enabled only with valid changes; it pops `true` once saved.
class _EditProfileSheet extends StatefulWidget {
  const _EditProfileSheet({required this.profile, required this.onSave, this.focus});
  final ClientProfile profile;
  final _Field? focus;
  final Future<ClientProfile> Function(ProfileUpdate) onSave;

  @override
  State<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<_EditProfileSheet> {
  late final _first = TextEditingController(text: widget.profile.firstName);
  late final _last = TextEditingController(text: widget.profile.lastName);
  late final _email = TextEditingController(text: widget.profile.email ?? '');
  late DateTime? _birthDate = widget.profile.birthDate;
  late String? _gender = widget.profile.gender;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final c in [_first, _last, _email]) {
      c.addListener(() => setState(() {}));
    }
    if (widget.focus == _Field.birthDate) WidgetsBinding.instance.addPostFrameCallback((_) => _pickDate());
  }

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _email.dispose();
    super.dispose();
  }

  String? get _firstError => _first.text.trim().isEmpty ? AppLocalizations.of(context).validationRequired : null;
  String? get _lastError => _last.text.trim().isEmpty ? AppLocalizations.of(context).validationRequired : null;
  String? get _emailError {
    final v = _email.text.trim();
    return v.isNotEmpty && !Validators.isEmail(v) ? AppLocalizations.of(context).validationEmail : null;
  }

  bool get _changed {
    final p = widget.profile;
    return _first.text.trim() != p.firstName ||
        _last.text.trim() != p.lastName ||
        _email.text.trim() != (p.email ?? '') ||
        _birthDate != p.birthDate ||
        _gender != p.gender;
  }

  bool get _canSave => !_busy && _changed && _firstError == null && _lastError == null && _emailError == null;

  Future<void> _pickDate() async {
    final today = Fmt(Localizations.localeOf(context).languageCode).clubToday();
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthDate ?? DateTime(today.year - 25),
      firstDate: DateTime(1920),
      lastDate: today.subtract(const Duration(days: 1)),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme
              .copyWith(primary: AF.exercise, onPrimary: AF.onAccent, surface: AF.card),
        ),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _birthDate = picked);
  }

  Future<void> _save() async {
    final t = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(
        ProfileUpdate(
          firstName: _first.text.trim(),
          lastName: _last.text.trim(),
          email: _email.text.trim().isEmpty ? null : _email.text.trim(),
          birthDate: _birthDate,
          gender: _gender,
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(t, e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fmt = Fmt(Localizations.localeOf(context).languageCode);
    final dirty = _changed;
    final errors = [
      if (dirty && _firstError != null) '${t.firstName}: ${_firstError!}',
      if (dirty && _lastError != null) '${t.lastName}: ${_lastError!}',
      ?_emailError,
    ];
    Widget field(TextEditingController c, String label, _Field f, {Key? key, TextInputType? keyboard}) => _FieldRow(
      label: label,
      child: TextField(
        key: key,
        controller: c,
        enabled: !_busy,
        style: _fieldText,
        cursorColor: AF.exercise,
        autofocus: widget.focus == f,
        keyboardType: keyboard,
        autocorrect: keyboard != TextInputType.emailAddress,
        textCapitalization: keyboard == null ? TextCapitalization.words : TextCapitalization.none,
        textInputAction: TextInputAction.next,
        decoration: _plainField(f == _Field.email ? 'name@example.com' : ''),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 8, 6, 0),
            child: Row(
              children: [
                SizedBox(
                  width: 96,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _busy ? null : () => Navigator.of(context).pop(false),
                      style: TextButton.styleFrom(foregroundColor: AF.exercise, minimumSize: const Size(64, 44)),
                      child: Text(t.cancel, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w400)),
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    t.editTitle,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AF.cardTitle,
                  ),
                ),
                SizedBox(
                  width: 96,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _busy
                        ? const Padding(
                            padding: EdgeInsets.only(right: 18),
                            child: SizedBox.square(
                              dimension: 22,
                              child: CircularProgressIndicator(strokeWidth: 2.5, color: AF.exercise),
                            ),
                          )
                        : TextButton(
                            key: const Key('profile-edit-done'),
                            onPressed: _canSave ? _save : null,
                            style: TextButton.styleFrom(
                              foregroundColor: AF.exercise,
                              disabledForegroundColor: AF.textTertiary,
                              minimumSize: const Size(64, 44),
                            ),
                            child: Text(t.done, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                          ),
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.fromLTRB(AF.side, 12, AF.side, 24 + MediaQuery.paddingOf(context).bottom),
              children: [
                if (_error != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AF.tint(AF.danger, 0.12), borderRadius: BorderRadius.circular(12)),
                    child: Text(_error!, style: const TextStyle(color: AF.danger, fontSize: 14)),
                  ),
                  const SizedBox(height: 14),
                ],
                _SheetGroup(
                  children: [
                    field(_first, t.firstName, _Field.firstName),
                    field(_last, t.lastName, _Field.lastName),
                    field(
                      _email,
                      t.email,
                      _Field.email,
                      key: const Key('profile-edit-email'),
                      keyboard: TextInputType.emailAddress,
                    ),
                    ListRow(
                      title: t.birthDate,
                      value: _birthDate == null ? t.notSpecified : fmt.numericDate(_birthDate!),
                      valueColor: _birthDate == null ? AF.textTertiary : AF.text,
                      trailing: const Icon(Icons.calendar_today_outlined, size: 18, color: AF.textSecondary),
                      onTap: _busy ? null : _pickDate,
                    ),
                  ],
                ),
                for (final e in errors) _FieldError(e),
                const SizedBox(height: 22),
                _GroupLabel(t.gender),
                _SheetGroup(
                  children: [
                    for (final g in _genders)
                      ListRow(
                        title: g == null ? t.notSpecified : _genderText(t, g),
                        trailing: _gender == g
                            ? const Icon(Icons.check_rounded, color: AF.exercise, size: 22)
                            : const SizedBox(width: 22),
                        chevron: false,
                        onTap: _busy
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                setState(() => _gender = g);
                              },
                      ),
                  ],
                ),
                const SizedBox(height: 22),
                // Phone is the login and is changed only by club staff.
                _SheetGroup(
                  children: [
                    ListRow(
                      title: t.phone,
                      value: Fmt.phone(widget.profile.phone),
                      trailing: const Icon(Icons.lock_outline_rounded, size: 18, color: AF.textTertiary),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(t.phoneChangeHintShort, style: AF.caption),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Placeholder in the shape of the profile while it loads; the header is already the real one.
class _LoadingSkeleton extends StatelessWidget {
  const _LoadingSkeleton();

  @override
  Widget build(BuildContext context) => ListView(
    physics: const NeverScrollableScrollPhysics(),
    padding: EdgeInsets.only(bottom: _listBottom(context)),
    children: const [
      _Header(),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: AF.side),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: 7),
            Center(child: AfSkeleton(height: 104, width: 104, radius: 52)),
            SizedBox(height: 14),
            Center(child: AfSkeleton(height: 26, width: 180, radius: 8)),
            SizedBox(height: 8),
            Center(child: AfSkeleton(height: 16, width: 150, radius: 6)),
            SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AfSkeleton(height: 30, width: 130, radius: 15),
                SizedBox(width: 10),
                AfSkeleton(height: 30, width: 140, radius: 15),
              ],
            ),
            SizedBox(height: 29),
            AfSkeleton(height: 70, radius: 20),
            SizedBox(height: 56),
            AfSkeleton(height: 54 * 5, radius: AF.radiusList),
          ],
        ),
      ),
    ],
  );
}

/// Asks for confirmation, then signs out. Shared by client and trainer profiles.
Future<void> confirmLogout(BuildContext context) async {
  final t = AppLocalizations.of(context);
  final ios = Theme.of(context).platform == TargetPlatform.iOS;
  final ok = await showAdaptiveDialog<bool>(
    context: context,
    builder: (ctx) {
      Widget action(String label, bool value, {Key? key, bool destructive = false}) => ios
          ? CupertinoDialogAction(
              key: key,
              isDestructiveAction: destructive,
              onPressed: () => Navigator.pop(ctx, value),
              child: Text(label),
            )
          : TextButton(key: key, onPressed: () => Navigator.pop(ctx, value), child: Text(label));
      // The Cupertino dialog takes its action color from the brand accent, not the legacy Material primary.
      return CupertinoTheme(
        data: const CupertinoThemeData(primaryColor: AF.exercise, brightness: Brightness.dark),
        child: AlertDialog.adaptive(
          title: Text(t.logoutConfirm),
          actions: [
            action(t.cancel, false),
            action(t.logout, true, key: const Key('logout-confirm'), destructive: true),
          ],
        ),
      );
    },
  );
  if (ok == true && context.mounted) await context.read<SessionController>().logout();
}

class LogoutAction extends StatelessWidget {
  const LogoutAction({super.key});
  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('appbar-logout'),
    tooltip: AppLocalizations.of(context).logout,
    icon: const Icon(Icons.logout_rounded),
    onPressed: () => confirmLogout(context),
  );
}
