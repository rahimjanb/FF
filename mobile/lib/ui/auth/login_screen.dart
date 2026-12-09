import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/validators.dart';
import '../../data/models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../state/login_history.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../upcoming.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';
import '../widgets/language_switch.dart';
import 'register_screen.dart';
import 'sms_code_screens.dart';

/// Sign-in in the «Apple Fitness» style: RU / UZ switch on top, the logo, «С возвращением» and the subtitle aligned
/// left, the phone and password in one inset group, «Забыли пароль?», the sign-in capsule, Face ID (returning users
/// with biometrics, upcoming) and the link to registration. While the keyboard is open only the title, the fields
/// and the button stay, so the keyboard never covers them.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> with SingleTickerProviderStateMixin {
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _phoneFocus = FocusNode();
  final _passwordFocus = FocusNode();
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  bool _busy = false;
  bool _obscure = true;
  bool _faceId = false;
  String? _phoneError;
  String? _error;

  /// SMS features the club has switched on; nothing until the server answers.
  AuthOptions _options = AuthOptions.none;

  @override
  void initState() {
    super.initState();
    _restore();
    _loadOptions();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !context.read<SessionController>().takeSessionEndedNotice()) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            key: const Key('session-ended'),
            behavior: SnackBarBehavior.floating,
            content: Text(AppLocalizations.of(context).authSessionExpired),
          ),
        );
    });
  }

  @override
  void dispose() {
    _phone.dispose();
    _password.dispose();
    _phoneFocus.dispose();
    _passwordFocus.dispose();
    _shake.dispose();
    super.dispose();
  }

  /// Prefills the last login on this device; Face ID is offered only to returning users with biometrics set up.
  Future<void> _restore() async {
    final last = await LoginHistory.lastLogin();
    final biometrics = last != null && await LoginHistory.biometricsAvailable();
    if (!mounted) return;
    setState(() {
      _faceId = biometrics;
      if (last != null && _phone.text.isEmpty) _phone.text = UzPhoneFormatter.format(last);
    });
  }

  Future<void> _loadOptions() async {
    final options = await context.read<SessionController>().authOptions();
    if (mounted) setState(() => _options = options);
  }

  /// The number typed so far, if it is a whole one: the code screens start with it.
  String? get _typedPhone => Validators.normalizePhone(_phone.text);

  bool get _filled => _phone.text.trim().isNotEmpty && _password.text.isNotEmpty;

  void _changed() => setState(() => _phoneError = _error = null);

  void _fail() {
    HapticFeedback.heavyImpact();
    _shake.forward(from: 0);
  }

  Future<void> _submit() async {
    if (_busy || !_filled) return;
    final t = AppLocalizations.of(context);
    final login = Validators.loginId(_phone.text);
    setState(() {
      _phoneError = login == null ? t.validationPhone : null;
      _error = null;
    });
    if (login == null) return _fail();
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      await context.read<SessionController>().login(login, _password.text);
      await LoginHistory.remember(login);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = errorText(AppLocalizations.of(context), e));
      _fail();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _forgotPassword() {
    if (_options.passwordReset) {
      openPasswordReset(context, phone: _typedPhone, options: _options);
    } else {
      _receptionSheet();
    }
  }

  /// Without SMS the password is reset at the club's reception desk.
  void _receptionSheet() => showAfSheet<void>(
    context,
    builder: (context) {
      final t = AppLocalizations.of(context);
      return Column(
        key: const Key('forgot-password-sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconBadge(icon: Icons.lock_reset_rounded, color: AF.exercise, circle: true),
              const SizedBox(width: 14),
              Expanded(child: Text(t.forgotPasswordTitle, style: AF.sectionTitle)),
            ],
          ),
          const SizedBox(height: 14),
          Text(t.forgotPasswordText, style: const TextStyle(color: AF.textSecondary, fontSize: 15, height: 1.4)),
          const SizedBox(height: 22),
          PrimaryButton(label: t.close, onPressed: () => Navigator.of(context).pop()),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return AfBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => FocusScope.of(context).unfocus(),
          child: SafeArea(
            child: Column(
              children: [
                // While typing the language switch gives way to the form.
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: keyboard
                      ? const SizedBox(width: double.infinity)
                      : const Padding(
                          padding: EdgeInsets.fromLTRB(AF.side, 4, AF.side - 2, 0),
                          child: Align(alignment: Alignment.centerRight, child: LanguageSwitch()),
                        ),
                ),
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(AF.side, keyboard ? 16 : 0, AF.side, 12),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 480),
                              child: _form(t, keyboard),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _form(AppLocalizations t, bool keyboard) {
    final error = _phoneError ?? _error;
    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        // The fields keep their identity through a key: when the keyboard opens the logo and the spacers go away,
        // the fields move up in this column, and without the key Flutter rebuilt them from scratch — they lost focus
        // and Android closed the keyboard right away.
        children: [
          if (!keyboard) ...[
            const Spacer(flex: 3),
            Align(
              alignment: Alignment.centerLeft,
              child: Image.asset(
                'assets/images/ff-logo-white.png',
                width: 180,
                height: 44,
                fit: BoxFit.contain,
                alignment: Alignment.centerLeft,
                semanticLabel: 'Fitness Formula',
              ),
            ),
            const SizedBox(height: 28),
          ],
          Text(t.loginTitle, style: AF.largeTitle),
          const SizedBox(height: 6),
          Text(t.loginSubtitle, style: const TextStyle(color: AF.textSecondary, fontSize: 16)),
          SizedBox(height: keyboard ? 24 : 36),
          if (!keyboard) const Spacer(flex: 2),
          AnimatedBuilder(
            key: const ValueKey('login-fields-shake'),
            animation: _shake,
            builder: (context, child) => Transform.translate(
              offset: Offset(math.sin(_shake.value * math.pi * 6) * 10 * (1 - _shake.value), 0),
              child: child,
            ),
            child: AuthFieldGroup(
              key: const Key('login-fields'),
              invalid: error != null,
              error: error,
              children: [
                AuthFieldRow(
                  icon: Icons.smartphone_rounded,
                  prefix: '+998',
                  child: TextField(
                    key: const Key('login-phone'),
                    controller: _phone,
                    focusNode: _phoneFocus,
                    style: authFieldText,
                    cursorColor: AF.exercise,
                    keyboardType: TextInputType.phone,
                    inputFormatters: [UzPhoneFormatter()],
                    autofillHints: const [AutofillHints.telephoneNumber],
                    textInputAction: TextInputAction.next,
                    decoration: authFieldDecoration(t.phoneNumberHint),
                    onChanged: (v) {
                      _changed();
                      // The iOS phone pad has no «Next» key: a complete number moves on to the password.
                      if (v.replaceAll(' ', '').length == 9 && _password.text.isEmpty) {
                        _passwordFocus.requestFocus();
                      }
                    },
                    onSubmitted: (_) => _passwordFocus.requestFocus(),
                  ),
                ),
                AuthFieldRow(
                  icon: Icons.lock_outline_rounded,
                  trailing: IconButton(
                    key: const Key('toggle-password'),
                    tooltip: _obscure ? t.showPassword : t.hidePassword,
                    icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 22),
                    color: AF.textSecondary,
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                  child: TextField(
                    key: const Key('login-password'),
                    controller: _password,
                    focusNode: _passwordFocus,
                    style: authFieldText,
                    cursorColor: AF.exercise,
                    obscureText: _obscure,
                    autocorrect: false,
                    enableSuggestions: false,
                    autofillHints: const [AutofillHints.password],
                    textInputAction: TextInputAction.done,
                    decoration: authFieldDecoration(t.password),
                    onChanged: (_) => _changed(),
                    onSubmitted: (_) => _submit(),
                  ),
                ),
              ],
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (_options.loginByCode)
                Flexible(
                  child: AuthLink(
                    key: const Key('login-by-code'),
                    label: !_options.telegram
                        ? t.smsLoginByCode
                        : _options.codeChannels.length > 1
                        ? t.codeLoginByCode
                        : t.codeLoginByTelegram,
                    onPressed: () => openCodeLogin(context, phone: _typedPhone, options: _options),
                  ),
                )
              else
                const SizedBox.shrink(),
              Flexible(
                child: AuthLink(key: const Key('forgot-password'), label: t.forgotPassword, onPressed: _forgotPassword),
              ),
            ],
          ),
          const SizedBox(height: 4),
          PrimaryButton(
            key: const Key('login-submit'),
            label: t.signIn,
            icon: Icons.arrow_forward_rounded,
            height: 54,
            loading: _busy,
            onPressed: _filled ? _submit : null,
          ),
          // While typing only the fields and the button stay, so the keyboard never covers them.
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: keyboard
                ? const SizedBox(width: double.infinity)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_faceId && Upcoming.enabled) ...[
                        const SizedBox(height: 18),
                        _OrDivider(t.orDivider),
                        const SizedBox(height: 18),
                        SecondaryButton(
                          key: const Key('face-id'),
                          label: t.signInWithFaceId,
                          icon: Icons.face_unlock_outlined,
                          height: 54,
                          color: AF.card,
                          onPressed: () => Upcoming.faceId(context),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(t.noAccountQuestion, style: const TextStyle(color: AF.textSecondary, fontSize: 15)),
                          AuthLink(
                            key: const Key('open-register'),
                            label: t.registerLink,
                            bold: true,
                            onPressed: () =>
                                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RegisterScreen())),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
          if (!keyboard) const Spacer(flex: 3),
        ],
      ),
    );
  }
}

/// Keeps up to 9 local digits as «XX XXX XX XX» (the +998 prefix is shown next to the field). An autofilled or
/// pasted +998 number loses its country code; backspace over a space removes the digit before it.
class UzPhoneFormatter extends TextInputFormatter {
  static String _digits(String s) => s.replaceAll(RegExp(r'\D'), '');

  static String _group(String digits) {
    final b = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i == 2 || i == 5 || i == 7) b.write(' ');
      b.write(digits[i]);
    }
    return b.toString();
  }

  static String format(String input) {
    var digits = _digits(input);
    if (digits.length > 9 && digits.startsWith('998')) digits = digits.substring(3);
    return _group(digits.length > 9 ? digits.substring(0, 9) : digits);
  }

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final end = newValue.selection.end;
    var digits = _digits(newValue.text);
    var cursor = _digits(newValue.text.substring(0, end < 0 ? newValue.text.length : end)).length;
    if (newValue.text.length < oldValue.text.length && digits == _digits(oldValue.text) && cursor > 0) {
      digits = digits.substring(0, cursor - 1) + digits.substring(cursor);
      cursor--;
    }
    if (digits.length > 9 && digits.startsWith('998')) {
      digits = digits.substring(3);
      cursor = math.max(0, cursor - 3);
    }
    if (digits.length > 9) digits = digits.substring(0, 9);
    cursor = math.min(cursor, digits.length);
    final text = _group(digits);
    var offset = 0;
    for (var seen = 0; offset < text.length && seen < cursor; offset++) {
      if (text[offset] != ' ') seen++;
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}

/// Text of the sign-in and registration fields: 17, white.
const authFieldText = TextStyle(color: AF.text, fontSize: 17, letterSpacing: 0);

/// Borderless decoration of a field inside an [AuthFieldRow]: placeholder in [AF.textTertiary], validation errors
/// (registration) in red under the text.
InputDecoration authFieldDecoration(String hint) => InputDecoration(
  hintText: hint,
  hintStyle: authFieldText.copyWith(color: AF.textTertiary),
  hintMaxLines: 1,
  isCollapsed: true,
  filled: false,
  contentPadding: EdgeInsets.zero,
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  errorBorder: InputBorder.none,
  focusedErrorBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
  errorStyle: const TextStyle(color: AF.danger, fontSize: 12, height: 1.4),
  errorMaxLines: 2,
);

/// Fields of the sign-in and registration forms in one [AF.card] group (radius 16) with separators under the
/// text; a red outline and the [error] under the group when the input was rejected.
class AuthFieldGroup extends StatelessWidget {
  const AuthFieldGroup({super.key, required this.children, this.invalid = false, this.error});
  final List<Widget> children;
  final bool invalid;
  final String? error;

  static const radius = 16.0;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: invalid ? AF.danger.withValues(alpha: 0.8) : Colors.transparent),
        ),
        child: InsetList(radius: radius, dividerIndent: 52, children: children),
      ),
      AnimatedSize(
        duration: const Duration(milliseconds: 180),
        alignment: Alignment.topLeft,
        child: error == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                child: Text(error!, style: const TextStyle(color: AF.danger, fontSize: 13)),
              ),
      ),
    ],
  );
}

/// Row of an [AuthFieldGroup], 54 high: an icon in the secondary color, an optional bold prefix with a vertical
/// separator (+998), the field and an optional trailing button (the password eye).
class AuthFieldRow extends StatelessWidget {
  const AuthFieldRow({super.key, required this.icon, this.prefix, this.trailing, required this.child});
  final IconData icon;
  final String? prefix;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 54),
    child: Padding(
      padding: EdgeInsets.only(left: 16, right: trailing == null ? 16 : 4),
      child: Row(
        children: [
          Icon(icon, color: AF.textSecondary, size: 22),
          const SizedBox(width: 14),
          if (prefix != null) ...[
            Text(prefix!, style: authFieldText.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(width: 12),
            Container(width: 1, height: 24, color: AF.sep),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: child),
          ),
          ?trailing,
        ],
      ),
    ),
  );
}

/// Accent text action (15) with a 44 pt touch target.
class AuthLink extends StatelessWidget {
  const AuthLink({super.key, required this.label, required this.onPressed, this.bold = false});
  final String label;
  final bool bold;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: AF.exercise,
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: 6),
    ),
    child: Text(
      label,
      style: TextStyle(color: AF.exercise, fontSize: 15, fontWeight: bold ? FontWeight.w600 : FontWeight.w500),
    ),
  );
}

/// «или» between two [AF.sep] lines.
class _OrDivider extends StatelessWidget {
  const _OrDivider(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final line = Expanded(child: Container(height: 1, color: AF.sep));
    return Row(
      children: [
        line,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Text(label, style: AF.caption),
        ),
        line,
      ],
    );
  }
}
