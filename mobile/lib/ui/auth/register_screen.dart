import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/validators.dart';
import '../../data/models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/af.dart';
import '../widgets/common.dart';
import 'login_screen.dart';
import 'sms_code_screens.dart';

/// Registration in the style of the sign-in screen: large title on black, the fields in inset groups (name, phone
/// with the +998 mask, password), the sign-up capsule, the privacy consent and the way back to sign-in.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});
  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _form = GlobalKey<FormState>();
  final _phone = TextEditingController();
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;
  Map<String, List<String>> _fieldErrors = {};

  /// SMS features the club has switched on; nothing until the server answers.
  AuthOptions _options = AuthOptions.none;

  @override
  void initState() {
    super.initState();
    context.read<SessionController>().authOptions().then((o) {
      if (mounted) setState(() => _options = o);
    });
  }

  @override
  void dispose() {
    for (final c in [_phone, _first, _last, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _fieldErrors = {});
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final session = context.read<SessionController>();
    final navigator = Navigator.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final phone = Validators.normalizePhone(_phone.text)!;
    Future<void> register([String? code]) async {
      await session.register(
        phone: phone,
        password: _password.text,
        firstName: _first.text.trim(),
        lastName: _last.text.trim(),
        code: code,
        language: language,
      );
      navigator.popUntil((r) => r.isFirst);
    }

    try {
      if (_options.registrationRequiresCode) {
        // The number is confirmed first; the account is created with the code.
        // To Telegram first when the club offers it; the code screen offers SMS too.
        Future<OtpSent> send(CodeChannel c) =>
            session.requestCode(phone, OtpPurpose.registration, language, channel: c);
        final sent = await send(_options.preferredChannel);
        if (!mounted) return;
        await navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => OtpCodeScreen(
              phone: phone,
              sent: sent,
              resend: send,
              onCode: register,
              channels: _options.codeChannels,
              smsFallback: _options.telegramSmsFallback,
            ),
          ),
        );
      } else {
        await register();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = errorText(AppLocalizations.of(context), e);
        if (e is ApiException) _fieldErrors = e.fields;
      });
      _form.currentState!.validate();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _server(String field) => _fieldErrors[field]?.first;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return AfBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => FocusScope.of(context).unfocus(),
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(AF.side - 3, 4, AF.side, 0),
                  child: AfCircleButton(
                    key: const Key('register-back'),
                    icon: Icons.arrow_back_ios_new_rounded,
                    iconSize: 17,
                    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(AF.side, 8, AF.side, 20),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: Form(
                          key: _form,
                          child: AutofillGroup(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(t.registerTitle, style: AF.largeTitle),
                                const SizedBox(height: 6),
                                Text(t.registerSubtitle, style: const TextStyle(color: AF.textSecondary, fontSize: 16)),
                                const SizedBox(height: 28),
                                AuthFieldGroup(
                                  children: [
                                    AuthFieldRow(
                                      icon: Icons.person_outline_rounded,
                                      child: TextFormField(
                                        controller: _first,
                                        style: authFieldText,
                                        cursorColor: AF.exercise,
                                        textCapitalization: TextCapitalization.words,
                                        autofillHints: const [AutofillHints.givenName],
                                        textInputAction: TextInputAction.next,
                                        decoration: authFieldDecoration(t.firstName),
                                        validator: (v) => (v == null || v.trim().isEmpty)
                                            ? t.validationRequired
                                            : _server('FirstName'),
                                      ),
                                    ),
                                    AuthFieldRow(
                                      icon: Icons.badge_outlined,
                                      child: TextFormField(
                                        controller: _last,
                                        style: authFieldText,
                                        cursorColor: AF.exercise,
                                        textCapitalization: TextCapitalization.words,
                                        autofillHints: const [AutofillHints.familyName],
                                        textInputAction: TextInputAction.next,
                                        decoration: authFieldDecoration(t.lastName),
                                        validator: (v) => (v == null || v.trim().isEmpty)
                                            ? t.validationRequired
                                            : _server('LastName'),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                AuthFieldGroup(
                                  children: [
                                    AuthFieldRow(
                                      icon: Icons.smartphone_rounded,
                                      prefix: '+998',
                                      child: TextFormField(
                                        key: const Key('register-phone'),
                                        controller: _phone,
                                        style: authFieldText,
                                        cursorColor: AF.exercise,
                                        keyboardType: TextInputType.phone,
                                        inputFormatters: [UzPhoneFormatter()],
                                        autofillHints: const [AutofillHints.telephoneNumber],
                                        textInputAction: TextInputAction.next,
                                        decoration: authFieldDecoration(t.phoneNumberHint),
                                        validator: (v) {
                                          if (v == null || v.trim().isEmpty) return t.validationRequired;
                                          return Validators.normalizePhone(v) == null
                                              ? t.validationPhone
                                              : _server('Phone');
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                AuthFieldGroup(
                                  children: [
                                    AuthFieldRow(
                                      icon: Icons.lock_outline_rounded,
                                      trailing: IconButton(
                                        tooltip: _obscure ? t.showPassword : t.hidePassword,
                                        icon: Icon(
                                          _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                          size: 22,
                                        ),
                                        color: AF.textSecondary,
                                        onPressed: () => setState(() => _obscure = !_obscure),
                                      ),
                                      child: TextFormField(
                                        controller: _password,
                                        style: authFieldText,
                                        cursorColor: AF.exercise,
                                        obscureText: _obscure,
                                        autocorrect: false,
                                        enableSuggestions: false,
                                        autofillHints: const [AutofillHints.newPassword],
                                        textInputAction: TextInputAction.next,
                                        decoration: authFieldDecoration(t.password),
                                        validator: (v) => !Validators.isStrongPassword(v ?? '')
                                            ? t.validationPassword
                                            : _server('Password'),
                                      ),
                                    ),
                                    AuthFieldRow(
                                      icon: Icons.lock_outline_rounded,
                                      child: TextFormField(
                                        controller: _confirm,
                                        style: authFieldText,
                                        cursorColor: AF.exercise,
                                        obscureText: _obscure,
                                        autocorrect: false,
                                        enableSuggestions: false,
                                        textInputAction: TextInputAction.done,
                                        onFieldSubmitted: (_) => _submit(),
                                        decoration: authFieldDecoration(t.confirmPassword),
                                        validator: (v) => v != _password.text ? t.validationPasswordMatch : null,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 4),
                                  child: Text(t.validationPassword, style: AF.caption),
                                ),
                                const SizedBox(height: 4),
                                if (_options.registrationRequiresCode)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 4),
                                    child: Text(
                                      !_options.telegram
                                          ? t.smsRegisterCodeNotice
                                          : _options.codeChannels.contains(CodeChannel.sms)
                                          ? t.codeNoticeTelegramOrSms
                                          : t.codeNoticeTelegram,
                                      key: const Key('register-code-notice'),
                                      style: AF.caption,
                                    ),
                                  )
                                else if (!_options.sms)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 4),
                                    child: Text(t.smsNotice, style: AF.caption),
                                  ),
                                if (_error != null)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                                    child: Text(_error!, style: const TextStyle(color: AF.danger, fontSize: 14)),
                                  ),
                                const SizedBox(height: 24),
                                PrimaryButton(
                                  key: const Key('register-submit'),
                                  label: t.signUp,
                                  height: 54,
                                  loading: _busy,
                                  onPressed: _submit,
                                ),
                                const SizedBox(height: 14),
                                const _PolicyConsent(),
                                const SizedBox(height: 6),
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      t.loginHaveAccount,
                                      style: const TextStyle(color: AF.textSecondary, fontSize: 15),
                                    ),
                                    AuthLink(
                                      key: const Key('register-sign-in'),
                                      label: t.signIn,
                                      bold: true,
                                      onPressed: () => Navigator.of(context).pop(),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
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

/// «Регистрируясь, вы соглашаетесь с Политикой конфиденциальности»; the policy opens in the browser.
class _PolicyConsent extends StatefulWidget {
  const _PolicyConsent();

  @override
  State<_PolicyConsent> createState() => _PolicyConsentState();
}

class _PolicyConsentState extends State<_PolicyConsent> {
  late final _open = TapGestureRecognizer()..onTap = () => openPrivacyPolicy(context);

  @override
  void dispose() {
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Text.rich(
      key: const Key('register-privacy-consent'),
      TextSpan(
        style: const TextStyle(color: AF.textSecondary, fontSize: 13, height: 1.4),
        children: [
          TextSpan(text: t.registerConsentPrefix),
          TextSpan(
            text: t.registerConsentLink,
            style: const TextStyle(color: AF.exercise, fontWeight: FontWeight.w600),
            recognizer: _open,
          ),
          TextSpan(text: t.registerConsentSuffix),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}
