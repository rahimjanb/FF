import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/validators.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';

/// Password change. With [forced] it is the only screen available after signing in with a temporary
/// password issued by the club; the backend blocks every other endpoint until it is done.
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key, this.forced = false});
  final bool forced;

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final t = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<SessionController>().changePassword(_current.text, _next.text);
      if (!mounted) return;
      showSnack(context, t.passwordChanged);
      if (!widget.forced) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = errorText(t, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AF.bg,
      appBar: AppBar(
        toolbarHeight: 44,
        automaticallyImplyLeading: !widget.forced,
        actions: [
          if (widget.forced)
            TextButton(
              onPressed: () => context.read<SessionController>().logout(),
              child: Text(t.logout, style: AF.link.copyWith(fontSize: 17)),
            ),
        ],
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => FocusScope.of(context).unfocus(),
        child: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Form(
                key: _form,
                child: AutofillGroup(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(AF.side, 4, AF.side, 24),
                    children: [
                      if (widget.forced) ...[
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: IconBadge(icon: Icons.lock_reset_rounded, color: AF.exercise, size: 56, circle: true),
                        ),
                        const SizedBox(height: 16),
                      ],
                      Semantics(
                        header: true,
                        child: Text(
                          widget.forced ? t.changePasswordForcedTitle : t.changePassword,
                          style: AF.largeTitle,
                        ),
                      ),
                      if (widget.forced) ...[
                        const SizedBox(height: 8),
                        Text(
                          t.changePasswordForcedText,
                          style: const TextStyle(color: AF.textSecondary, fontSize: 15, height: 1.35),
                        ),
                      ],
                      const SizedBox(height: 22),
                      InsetList(
                        dividerIndent: 48,
                        children: [
                          _PasswordField(
                            controller: _current,
                            icon: Icons.lock_outline_rounded,
                            hint: t.currentPassword,
                            autofill: AutofillHints.password,
                            validator: (v) => (v == null || v.isEmpty) ? t.validationRequired : null,
                          ),
                          _PasswordField(
                            controller: _next,
                            icon: Icons.key_outlined,
                            hint: t.newPassword,
                            autofill: AutofillHints.newPassword,
                            validator: (v) {
                              if (!Validators.isStrongPassword(v ?? '')) return t.validationPassword;
                              if (v == _current.text) return t.errorPasswordUnchanged;
                              return null;
                            },
                          ),
                          _PasswordField(
                            controller: _confirm,
                            icon: Icons.verified_user_outlined,
                            hint: t.confirmPassword,
                            autofill: AutofillHints.newPassword,
                            last: true,
                            onSubmitted: _submit,
                            validator: (v) => v != _next.text ? t.validationPasswordMatch : null,
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Text(t.validationPassword, style: AF.caption),
                      ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                          child: Text(_error!, style: const TextStyle(color: AF.danger, fontSize: 14)),
                        ),
                      const SizedBox(height: 24),
                      PrimaryButton(
                        key: const Key('change-password-submit'),
                        label: widget.forced ? t.save : t.changePassword,
                        loading: _busy,
                        onPressed: _submit,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A password row of the grouped form: icon, placeholder, its validation message under the text.
class _PasswordField extends StatelessWidget {
  const _PasswordField({
    required this.controller,
    required this.icon,
    required this.hint,
    required this.autofill,
    required this.validator,
    this.last = false,
    this.onSubmitted,
  });
  final TextEditingController controller;
  final IconData icon;
  final String hint, autofill;
  final FormFieldValidator<String> validator;
  final bool last;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 15),
          child: Icon(icon, size: 20, color: AF.textSecondary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: TextFormField(
            controller: controller,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: [autofill],
            cursorColor: AF.exercise,
            style: const TextStyle(color: AF.text, fontSize: 16),
            textInputAction: last ? TextInputAction.done : TextInputAction.next,
            onFieldSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
            validator: validator,
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: const TextStyle(color: AF.textTertiary, fontSize: 16),
              errorStyle: const TextStyle(color: AF.danger, fontSize: 12),
              errorMaxLines: 2,
              filled: false,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 15),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              errorBorder: InputBorder.none,
              focusedErrorBorder: InputBorder.none,
            ),
          ),
        ),
      ],
    ),
  );
}
