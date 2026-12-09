import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/validators.dart';
import '../../data/models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'login_screen.dart';
import 'sms_code_screens.dart';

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
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _form,
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(t.registerTitle, style: Theme.of(context).textTheme.displaySmall),
                      const SizedBox(height: 6),
                      Text(t.registerSubtitle, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 15)),
                      const SizedBox(height: 24),
                      TextFormField(
                        controller: _first,
                        textCapitalization: TextCapitalization.words,
                        autofillHints: const [AutofillHints.givenName],
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(labelText: t.firstName),
                        validator: (v) => (v == null || v.trim().isEmpty) ? t.validationRequired : _server('FirstName'),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _last,
                        textCapitalization: TextCapitalization.words,
                        autofillHints: const [AutofillHints.familyName],
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(labelText: t.lastName),
                        validator: (v) => (v == null || v.trim().isEmpty) ? t.validationRequired : _server('LastName'),
                      ),
                      const SizedBox(height: 12),
                      PhoneField(controller: _phone),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _password,
                        obscureText: true,
                        autofillHints: const [AutofillHints.newPassword],
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(labelText: t.password, helperText: t.validationPassword),
                        validator: (v) =>
                            !Validators.isStrongPassword(v ?? '') ? t.validationPassword : _server('Password'),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _confirm,
                        obscureText: true,
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => _submit(),
                        decoration: InputDecoration(labelText: t.confirmPassword),
                        validator: (v) => v != _password.text ? t.validationPasswordMatch : null,
                      ),
                      const SizedBox(height: 14),
                      if (_options.registrationRequiresCode)
                        Text(
                          !_options.telegram
                              ? t.smsRegisterCodeNotice
                              : _options.codeChannels.contains(CodeChannel.sms)
                              ? t.codeNoticeTelegramOrSms
                              : t.codeNoticeTelegram,
                          key: const Key('register-code-notice'),
                          style: Theme.of(context).textTheme.bodySmall,
                        )
                      else if (!_options.sms)
                        Text(t.smsNotice, style: Theme.of(context).textTheme.bodySmall),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Text(_error!, style: const TextStyle(color: AppColors.red)),
                        ),
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: _busy
                            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                            : Text(t.signUp),
                      ),
                      const SizedBox(height: 12),
                      const _PolicyConsent(),
                      const SizedBox(height: 4),
                      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.haveAccount)),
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
    final style = Theme.of(context).textTheme.bodySmall;
    return Text.rich(
      key: const Key('register-privacy-consent'),
      TextSpan(
        style: style,
        children: [
          TextSpan(text: t.registerConsentPrefix),
          TextSpan(
            text: t.registerConsentLink,
            style: const TextStyle(color: AppColors.blue, fontWeight: FontWeight.w600),
            recognizer: _open,
          ),
          TextSpan(text: t.registerConsentSuffix),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}
