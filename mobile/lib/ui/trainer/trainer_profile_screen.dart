import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../l10n/gen/app_localizations.dart';
import '../auth/change_password_screen.dart';
import '../client/profile_screen.dart' show confirmLogout;
import '../formatters.dart';
import '../theme.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';
import '../widgets/language_switch.dart';

/// Trainer's own profile in the «Apple Fitness» style: centered avatar, name, phone and the number of clients;
/// the public card (specialization, bio, accepting new clients) with «Сохранить»; settings as an inset list; sign out.
class TrainerProfileScreen extends StatelessWidget {
  const TrainerProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = context.read<TrainerRepository>();
    return Scaffold(
      backgroundColor: AF.bg,
      body: SafeArea(
        bottom: false,
        child: AsyncView<TrainerSelfProfile>(
          load: repo.profile,
          builder: (context, p, reload) => _TrainerProfileForm(profile: p, repo: repo),
        ),
      ),
    );
  }
}

class _TrainerProfileForm extends StatefulWidget {
  const _TrainerProfileForm({required this.profile, required this.repo});
  final TrainerSelfProfile profile;
  final TrainerRepository repo;
  @override
  State<_TrainerProfileForm> createState() => _TrainerProfileFormState();
}

class _TrainerProfileFormState extends State<_TrainerProfileForm> {
  late final _spec = TextEditingController(text: widget.profile.specialization ?? '');
  late final _bio = TextEditingController(text: widget.profile.bio ?? '');
  late bool _accepting = widget.profile.isAcceptingClients;
  bool _busy = false;

  @override
  void dispose() {
    _spec.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final t = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await widget.repo.updateProfile(
        specialization: _spec.text.trim().isEmpty ? null : _spec.text.trim(),
        bio: _bio.text.trim().isEmpty ? null : _bio.text.trim(),
        isAcceptingClients: _accepting,
      );
      if (mounted) showSnack(context, t.saved);
    } catch (e) {
      if (mounted) showSnack(context, errorText(t, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final p = widget.profile;
    final initials = [p.firstName, p.lastName].where((s) => s.isNotEmpty).map((s) => s.characters.first).join();
    return ListView(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        LargeTitleHeader(
          title: t.trainerCabinet,
          trailing: AfCircleButton(
            key: const Key('appbar-logout'),
            icon: Icons.logout_rounded,
            iconSize: 18,
            tooltip: t.logout,
            onTap: () => confirmLogout(context),
          ),
        ),
        Center(
          child: AfAvatar(size: 104, photoUrl: p.photoUrl, initials: initials.toUpperCase()),
        ),
        const SizedBox(height: 14),
        _side(
          Text(
            p.fullName,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AF.text, fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.3),
          ),
        ),
        const SizedBox(height: 4),
        Text(Fmt.phone(p.phone), textAlign: TextAlign.center, style: AF.rowValue),
        const SizedBox(height: 12),
        Center(
          child: StatusChip(label: t.clientsCount(p.clientsCount), color: AF.stand, dot: false),
        ),
        const SizedBox(height: AF.gap + 4),
        _side(SectionHeader(t.trainerCabinetPublicProfile)),
        _side(
          TextField(
            controller: _spec,
            maxLength: 128,
            decoration: InputDecoration(labelText: t.specialization),
          ),
        ),
        const SizedBox(height: 4),
        _side(
          TextField(
            controller: _bio,
            maxLength: 2000,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(labelText: t.bio),
          ),
        ),
        const SizedBox(height: 4),
        _side(
          InsetList(
            children: [
              ListRow(
                leading: const ListIcon(CupertinoIcons.person_add_solid, color: AF.green),
                title: t.acceptNewClients,
                trailing: AfToggle(value: _accepting, onChanged: (v) => setState(() => _accepting = v)),
                onTap: () => setState(() => _accepting = !_accepting),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(AF.side + 4, 8, AF.side + 4, 0),
          child: Text(t.trainerCabinetPublicProfileHint, style: AF.caption),
        ),
        const SizedBox(height: 16),
        _side(PrimaryButton(label: t.save, loading: _busy, onPressed: _save)),
        const SizedBox(height: AF.gap + 4),
        _side(SectionHeader(t.settings)),
        _side(
          InsetList(
            children: [
              ListRow(
                leading: const ListIcon(CupertinoIcons.lock_fill, color: AF.gray),
                title: t.changePassword,
                onTap: () =>
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChangePasswordScreen())),
              ),
              ListRow(
                leading: const ListIcon(CupertinoIcons.globe, color: AF.blue),
                title: t.language,
                padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
                trailing: const LanguageSwitch(),
              ),
              ListRow(
                key: const Key('open-privacy-policy'),
                leading: const ListIcon(CupertinoIcons.doc_text_fill, color: AF.gray),
                title: t.privacyPolicy,
                trailing: const Icon(CupertinoIcons.arrow_up_right, size: 17, color: AF.textTertiary),
                onTap: () => openPrivacyPolicy(context),
              ),
            ],
          ),
        ),
        const SizedBox(height: AF.gap),
        _side(
          AfCard(
            key: const Key('profile-logout'),
            radius: AF.radiusList,
            padding: const EdgeInsets.symmetric(vertical: 15),
            onTap: () => confirmLogout(context),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.logout_rounded, color: AF.danger, size: 20),
                const SizedBox(width: 8),
                Text(
                  t.logout,
                  style: const TextStyle(color: AF.danger, fontSize: 16, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Widget _side(Widget child) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: AF.side),
  child: child,
);
