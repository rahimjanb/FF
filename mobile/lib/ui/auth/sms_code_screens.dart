import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/validators.dart';
import '../../data/models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../state/session.dart';
import '../formatters.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import 'login_screen.dart' show UzPhoneFormatter;

/// Errors of a code check: the screen that asked for the code shows them, not the next one.
const codeErrors = {'invalid_code', 'code_expired', 'code_attempts_exceeded', 'otp_locked'};

/// [errorText] plus a switched-off SMS feature (403 from the code endpoints).
String smsErrorText(AppLocalizations t, Object e) =>
    e is ApiException && e.status == 403 && e.code == 'forbidden' ? t.errSmsFeatureOff : errorText(t, e);

String _language(BuildContext context) => Localizations.localeOf(context).languageCode;

final _spots = [
  GlassSpot(right: -70, top: 40, size: const Size(300, 280), color: Brand.accent.withValues(alpha: 0.42)),
  GlassSpot(left: -150, top: 260, size: const Size(320, 320), color: Brand.glowBlue.withValues(alpha: 0.55)),
];

/// Glass page with a back button, a title, a subtitle and [children] below them.
class _SmsPage extends StatelessWidget {
  const _SmsPage({required this.title, required this.subtitle, required this.children});
  final String title, subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => GlassBackground(
    spots: _spots,
    child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(backgroundColor: Colors.transparent),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => FocusScope.of(context).unfocus(),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Brand.sidePadding, 8, Brand.sidePadding, 24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Brand.textPrimary,
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(subtitle, style: TextStyle(color: Brand.textSecondary, fontSize: 15, height: 1.35)),
                    const SizedBox(height: 22),
                    ...children,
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

/// 56 high input row like the sign-in fields: white 6% fill, accent outline when focused, red with an error below.
class _Field extends StatelessWidget {
  const _Field({required this.focused, required this.error, required this.child});
  final bool focused;
  final String? error;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final invalid = error != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: invalid
                  ? Brand.red
                  : focused
                  ? Brand.accent.withValues(alpha: 0.6)
                  : Colors.white.withValues(alpha: 0.12),
            ),
          ),
          child: child,
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.topLeft,
          child: error == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                  child: Text(
                    error!,
                    key: const Key('sms-error'),
                    style: const TextStyle(color: Brand.redText, fontSize: 13),
                  ),
                ),
        ),
      ],
    );
  }
}

InputDecoration _bare(String hint) => InputDecoration(
  hintText: hint,
  hintStyle: TextStyle(color: Brand.textTertiary, fontSize: 16, letterSpacing: 0),
  isCollapsed: true,
  filled: false,
  counterText: '',
  contentPadding: EdgeInsets.zero,
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  errorBorder: InputBorder.none,
  focusedErrorBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
);

/// Enter the code sent by SMS or to Telegram. Six digits submit by themselves; when the countdown ends a new code can
/// be asked for — to the same place, or to the other one of [channels] (Telegram ⇄ SMS).
/// [onCode] does the action (sign in, confirm, ...) and throws on a wrong code: the error is shown here.
class OtpCodeScreen extends StatefulWidget {
  const OtpCodeScreen({
    super.key,
    this.title,
    required this.phone,
    required this.sent,
    required this.resend,
    required this.onCode,
    this.codeLength = 6,
    this.channels = const [CodeChannel.sms],
    this.smsFallback = false,
  });

  /// Null: «code from SMS» or «code from Telegram», after where the code went.
  final String? title;

  /// E.164 number the code went to.
  final String phone;
  final OtpSent sent;

  /// Asks for a new code to [channel]: the same one, or the other when the user switches.
  final Future<OtpSent> Function(CodeChannel channel) resend;
  final Future<void> Function(String code) onCode;
  final int codeLength;

  /// Where the club can send codes; with two of them the screen offers to switch.
  final List<CodeChannel> channels;

  /// A code Telegram cannot deliver comes by SMS: said under a Telegram code.
  final bool smsFallback;

  @override
  State<OtpCodeScreen> createState() => _OtpCodeScreenState();
}

class _OtpCodeScreenState extends State<OtpCodeScreen> {
  late OtpSent _sent = widget.sent;
  final _code = TextEditingController();
  final _focus = FocusNode();
  Timer? _timer;
  int _remaining = 0;
  bool _busy = false;
  bool _resending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
    _countdown(widget.sent.resendInSeconds);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _countdown(int seconds) {
    _timer?.cancel();
    setState(() => _remaining = math.max(0, seconds));
    if (_remaining == 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return timer.cancel();
      setState(() => _remaining--);
      if (_remaining <= 0) timer.cancel();
    });
  }

  bool get _complete => _code.text.length == widget.codeLength;

  Future<void> _submit() async {
    if (_busy || !_complete) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onCode(_code.text);
    } catch (e) {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() => _error = smsErrorText(AppLocalizations.of(context), e));
      _code.selection = TextSelection(baseOffset: 0, extentOffset: _code.text.length);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A new code to [to] (another channel), or to the same place.
  Future<void> _resend([CodeChannel? to]) async {
    if (_resending || _remaining > 0) return;
    final t = AppLocalizations.of(context);
    setState(() {
      _resending = true;
      _error = null;
    });
    try {
      final sent = await widget.resend(to ?? _sent.channel);
      if (!mounted) return;
      setState(() => _sent = sent);
      _code.clear();
      _countdown(sent.resendInSeconds);
      showSnack(context, t.smsCodeResent);
    } on ApiException catch (e) {
      if (!mounted) return;
      // The server knows better how long to wait: the countdown follows it instead of an error.
      if (e.code == 'otp_resend_too_soon' && e.retryAfter != null) {
        _countdown(e.retryAfter!);
      } else {
        setState(() => _error = smsErrorText(t, e));
      }
    } catch (e) {
      if (mounted) setState(() => _error = smsErrorText(t, e));
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  static String _clock(int seconds) => '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final telegram = _sent.channel == CodeChannel.telegram;
    final other = _sent.channel.other(widget.channels);
    final linkStyle = TextButton.styleFrom(foregroundColor: Brand.accent, minimumSize: const Size(44, 44));
    return _SmsPage(
      title: widget.title ?? (telegram ? t.codeTitleTelegram : t.smsCodeTitle),
      subtitle: telegram ? t.codeSentToTelegram(Fmt.phone(widget.phone)) : t.smsCodeSentTo(Fmt.phone(widget.phone)),
      children: [
        _Field(
          focused: _focus.hasFocus,
          error: _error,
          child: Center(
            child: TextField(
              key: const Key('otp-code'),
              controller: _code,
              focusNode: _focus,
              autofocus: true,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(widget.codeLength),
              ],
              cursorColor: Brand.accent,
              style: const TextStyle(
                color: Brand.textPrimary,
                fontSize: 24,
                fontWeight: FontWeight.w600,
                letterSpacing: 10,
              ),
              decoration: _bare(t.smsCodeHint),
              onChanged: (_) {
                setState(() => _error = null);
                if (_complete) _submit();
              },
              onSubmitted: (_) => _submit(),
            ),
          ),
        ),
        const SizedBox(height: 18),
        GradientPillButton(
          key: const Key('otp-submit'),
          label: t.smsCodeConfirm,
          height: 56,
          fontSize: 17,
          loading: _busy,
          onPressed: _complete ? _submit : null,
        ),
        const SizedBox(height: 14),
        Center(
          child: _remaining > 0
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    t.smsCodeResendIn(_clock(_remaining)),
                    key: const Key('otp-resend-timer'),
                    style: TextStyle(color: Brand.textTertiary, fontSize: 14),
                  ),
                )
              : Column(
                  children: [
                    TextButton(
                      key: const Key('otp-resend'),
                      onPressed: _resending ? null : _resend,
                      style: linkStyle,
                      child: Text(
                        t.smsCodeResend,
                        style: const TextStyle(color: Brand.accent, fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (other != null)
                      TextButton.icon(
                        key: const Key('otp-switch-channel'),
                        onPressed: _resending ? null : () => _resend(other),
                        style: linkStyle,
                        icon: Icon(other == CodeChannel.telegram ? Icons.send_rounded : Icons.sms_outlined, size: 18),
                        label: Text(
                          other == CodeChannel.telegram ? t.codeGetInTelegram : t.codeGetBySms,
                          style: const TextStyle(color: Brand.accent, fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                      ),
                  ],
                ),
        ),
        if (telegram && widget.smsFallback)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              t.codeTelegramFallbackHint,
              key: const Key('otp-telegram-fallback'),
              textAlign: TextAlign.center,
              style: TextStyle(color: Brand.textTertiary, fontSize: 13, height: 1.35),
            ),
          ),
      ],
    );
  }
}

/// Phone number for a code: «+998» and the local digits, like the sign-in field. One button per channel the club
/// offers (Telegram first when it is on, then SMS). [onPhone] gets the E.164 number and the chosen channel, asks for
/// the code and opens the next screen; its errors are shown under the field.
class SmsPhoneScreen extends StatefulWidget {
  const SmsPhoneScreen({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onPhone,
    this.initialPhone,
    this.channels = const [CodeChannel.sms],
  });
  final String title, subtitle;
  final Future<void> Function(String phone, CodeChannel channel) onPhone;
  final String? initialPhone;
  final List<CodeChannel> channels;

  @override
  State<SmsPhoneScreen> createState() => _SmsPhoneScreenState();
}

class _SmsPhoneScreenState extends State<SmsPhoneScreen> {
  late final _phone = TextEditingController(
    text: widget.initialPhone == null ? '' : UzPhoneFormatter.format(widget.initialPhone!),
  );
  final _focus = FocusNode();

  /// The channel whose code is being requested.
  CodeChannel? _busy;
  String? _error;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _phone.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _filled => _phone.text.replaceAll(' ', '').length == 9;

  List<CodeChannel> get _channels => widget.channels.isEmpty ? const [CodeChannel.sms] : widget.channels;

  Future<void> _submit([CodeChannel? channel]) async {
    if (_busy != null || !_filled) return;
    final t = AppLocalizations.of(context);
    final phone = Validators.normalizePhone(_phone.text);
    if (phone == null) return setState(() => _error = t.validationPhone);
    final to = channel ?? _channels.first;
    setState(() {
      _busy = to;
      _error = null;
    });
    try {
      await widget.onPhone(phone, to);
    } catch (e) {
      if (mounted) setState(() => _error = smsErrorText(t, e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return _SmsPage(
      title: widget.title,
      subtitle: widget.subtitle,
      children: [
        _Field(
          focused: _focus.hasFocus,
          error: _error,
          child: Row(
            children: [
              Icon(Icons.phone_iphone_outlined, color: Brand.textSecondary, size: 22),
              const SizedBox(width: 12),
              const Text(
                '+998',
                style: TextStyle(color: Brand.textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 12),
              Container(width: 1, height: 22, color: Colors.white.withValues(alpha: 0.16)),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const Key('sms-phone'),
                  controller: _phone,
                  focusNode: _focus,
                  autofocus: true,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [UzPhoneFormatter()],
                  autofillHints: const [AutofillHints.telephoneNumber],
                  cursorColor: Brand.accent,
                  style: const TextStyle(color: Brand.textPrimary, fontSize: 16),
                  decoration: _bare(t.phoneNumberHint),
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: (_) => _submit(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        GradientPillButton(
          key: const Key('sms-get-code'),
          // One way to get the code: the plain «Get code» for SMS, as before.
          label: switch ((_channels.first, _channels.length)) {
            (CodeChannel.telegram, _) => t.codeGetInTelegram,
            (CodeChannel.sms, 1) => t.smsGetCode,
            _ => t.codeGetBySms,
          },
          icon: _channels.first == CodeChannel.telegram ? Icons.send_rounded : Icons.sms_outlined,
          height: 56,
          fontSize: 17,
          loading: _busy == _channels.first,
          onPressed: _filled && _busy == null ? () => _submit(_channels.first) : null,
        ),
        for (final channel in _channels.skip(1)) ...[
          const SizedBox(height: 12),
          GlassPillButton(
            key: Key('sms-get-code-${channel.api.toLowerCase()}'),
            label: channel == CodeChannel.telegram ? t.codeGetInTelegram : t.codeGetBySms,
            icon: channel == CodeChannel.telegram ? Icons.send_rounded : Icons.sms_outlined,
            height: 52,
            onPressed: _filled && _busy == null ? () => _submit(channel) : null,
          ),
        ],
      ],
    );
  }
}

/// New password after a code (password reset). A code error closes the screen with that error, so the code screen
/// shows it; other errors stay here.
class NewPasswordScreen extends StatefulWidget {
  const NewPasswordScreen({super.key, required this.onPassword});
  final Future<void> Function(String password) onPassword;

  @override
  State<NewPasswordScreen> createState() => _NewPasswordScreenState();
}

class _NewPasswordScreenState extends State<NewPasswordScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _focus = FocusNode();
  final _confirmFocus = FocusNode();
  bool _busy = false;
  bool _obscure = true;
  String? _passwordError, _confirmError, _error;

  @override
  void initState() {
    super.initState();
    for (final f in [_focus, _confirmFocus]) {
      f.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    _focus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final t = AppLocalizations.of(context);
    setState(() {
      _passwordError = Validators.isStrongPassword(_password.text) ? null : t.validationPassword;
      _confirmError = _confirm.text == _password.text ? null : t.validationPasswordMatch;
      _error = null;
    });
    if (_passwordError != null || _confirmError != null) return;
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    try {
      await widget.onPassword(_password.text);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (codeErrors.contains(e.code)) return navigator.pop(e);
      setState(() => _error = smsErrorText(t, e));
    } catch (e) {
      if (mounted) setState(() => _error = smsErrorText(t, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    Widget field(Key key, TextEditingController c, FocusNode f, String hint, String? error, VoidCallback onDone) =>
        _Field(
          focused: f.hasFocus,
          error: error,
          child: Row(
            children: [
              Icon(Icons.lock_outline_rounded, color: Brand.textSecondary, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: key,
                  controller: c,
                  focusNode: f,
                  obscureText: _obscure,
                  autocorrect: false,
                  enableSuggestions: false,
                  autofillHints: const [AutofillHints.newPassword],
                  cursorColor: Brand.accent,
                  style: const TextStyle(color: Brand.textPrimary, fontSize: 16),
                  decoration: _bare(hint),
                  onChanged: (_) => setState(() => _passwordError = _confirmError = _error = null),
                  onSubmitted: (_) => onDone(),
                ),
              ),
            ],
          ),
        );
    return _SmsPage(
      title: t.smsNewPasswordTitle,
      subtitle: t.smsNewPasswordSubtitle,
      children: [
        field(const Key('new-password'), _password, _focus, t.newPassword, _passwordError, _confirmFocus.requestFocus),
        const SizedBox(height: 14),
        field(
          const Key('new-password-confirm'),
          _confirm,
          _confirmFocus,
          t.confirmPassword,
          _confirmError ?? _error,
          _submit,
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () => setState(() => _obscure = !_obscure),
            style: TextButton.styleFrom(foregroundColor: Brand.accent, minimumSize: const Size(44, 44)),
            child: Text(_obscure ? t.showPassword : t.hidePassword, style: const TextStyle(color: Brand.accent)),
          ),
        ),
        GradientPillButton(
          key: const Key('new-password-submit'),
          label: t.save,
          height: 56,
          fontSize: 17,
          loading: _busy,
          onPressed: _submit,
        ),
      ],
    );
  }
}

// ---- Flows ----

/// Sign-in by code: number, code (Telegram or SMS, as chosen), signed in (the app switches to the client or trainer
/// screens).
Future<void> openCodeLogin(BuildContext context, {String? phone, AuthOptions options = AuthOptions.none}) {
  final t = AppLocalizations.of(context);
  final session = context.read<SessionController>();
  final navigator = Navigator.of(context);
  final language = _language(context);
  return navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => SmsPhoneScreen(
        title: t.smsLoginTitle,
        subtitle: t.smsLoginSubtitle,
        initialPhone: phone,
        channels: options.codeChannels,
        onPhone: (phone, channel) async {
          Future<OtpSent> send(CodeChannel c) => session.requestCode(phone, OtpPurpose.login, language, channel: c);
          final sent = await send(channel);
          unawaited(
            navigator.push(
              MaterialPageRoute<void>(
                builder: (_) => OtpCodeScreen(
                  phone: phone,
                  sent: sent,
                  resend: send,
                  channels: options.codeChannels,
                  smsFallback: options.telegramSmsFallback,
                  onCode: (code) async {
                    await session.loginWithCode(phone, code);
                    navigator.popUntil((r) => r.isFirst);
                  },
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// Forgotten password: number, code (Telegram or SMS), new password, signed in.
Future<void> openPasswordReset(BuildContext context, {String? phone, AuthOptions options = AuthOptions.none}) {
  final t = AppLocalizations.of(context);
  final session = context.read<SessionController>();
  final navigator = Navigator.of(context);
  final language = _language(context);
  return navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => SmsPhoneScreen(
        title: t.smsResetTitle,
        subtitle: t.smsResetSubtitle,
        initialPhone: phone,
        channels: options.codeChannels,
        onPhone: (phone, channel) async {
          Future<OtpSent> send(CodeChannel c) =>
              session.requestCode(phone, OtpPurpose.passwordReset, language, channel: c);
          final sent = await send(channel);
          unawaited(
            navigator.push(
              MaterialPageRoute<void>(
                builder: (_) => OtpCodeScreen(
                  phone: phone,
                  sent: sent,
                  resend: send,
                  channels: options.codeChannels,
                  smsFallback: options.telegramSmsFallback,
                  // The code is checked together with the new password; a code error comes back here.
                  onCode: (code) async {
                    final failed = await navigator.push<ApiException>(
                      MaterialPageRoute(
                        builder: (_) => NewPasswordScreen(
                          // Signed in: the app switches to the club screens, which is the confirmation.
                          onPassword: (password) async {
                            await session.resetPassword(phone, code, password);
                            navigator.popUntil((r) => r.isFirst);
                          },
                        ),
                      ),
                    );
                    if (failed != null) throw failed;
                  },
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// Confirms the signed-in user's number: the code goes where the club prefers (Telegram first when it is on), and
/// the code screen offers the other channel. True when it was confirmed.
Future<bool> confirmOwnPhone(BuildContext context, String phone, {AuthOptions? options}) async {
  final t = AppLocalizations.of(context);
  final session = context.read<SessionController>();
  final navigator = Navigator.of(context);
  final o = options ?? await session.authOptions();
  Future<OtpSent> send(CodeChannel c) => session.requestPhoneVerification(channel: c);
  final sent = await send(o.preferredChannel);
  final ok = await navigator.push<bool>(
    MaterialPageRoute(
      builder: (_) => OtpCodeScreen(
        title: t.smsConfirmPhoneTitle,
        phone: phone,
        sent: sent,
        resend: send,
        channels: o.codeChannels,
        smsFallback: o.telegramSmsFallback,
        onCode: (code) async {
          await session.confirmPhone(code);
          navigator.pop(true);
        },
      ),
    ),
  );
  return ok == true;
}

/// Moves the signed-in account to a new number: number, code sent to it (Telegram or SMS), done. True when the
/// number changed.
Future<bool> changeOwnPhone(BuildContext context, {AuthOptions? options}) async {
  final t = AppLocalizations.of(context);
  final session = context.read<SessionController>();
  final navigator = Navigator.of(context);
  final here = ModalRoute.of(context);
  final language = _language(context);
  final o = options ?? await session.authOptions();
  var changed = false;
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => SmsPhoneScreen(
        title: t.smsChangePhoneTitle,
        subtitle: t.smsChangePhoneSubtitle,
        channels: o.codeChannels,
        onPhone: (phone, channel) async {
          Future<OtpSent> send(CodeChannel c) => session.requestPhoneChange(phone, language, channel: c);
          final sent = await send(channel);
          unawaited(
            navigator.push(
              MaterialPageRoute<void>(
                builder: (_) => OtpCodeScreen(
                  phone: phone,
                  sent: sent,
                  resend: send,
                  channels: o.codeChannels,
                  smsFallback: o.telegramSmsFallback,
                  onCode: (code) async {
                    await session.confirmPhoneChange(phone, code);
                    changed = true;
                    navigator.popUntil((r) => r == here || r.isFirst);
                  },
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
  return changed;
}

/// Shown after sign-in while the club requires a confirmed number and this one is not confirmed (the server answers
/// `phone_confirmation_required` to everything else). Get a code, enter it, and the app opens; a wrong number can be
/// changed, or the user can sign out.
class PhoneConfirmGateScreen extends StatefulWidget {
  const PhoneConfirmGateScreen({super.key});

  @override
  State<PhoneConfirmGateScreen> createState() => _PhoneConfirmGateScreenState();
}

class _PhoneConfirmGateScreenState extends State<PhoneConfirmGateScreen> {
  bool _busy = false;
  String? _error;

  /// Where codes can go, for the text and the code screen; until known, the SMS wording.
  AuthOptions? _options;

  @override
  void initState() {
    super.initState();
    context.read<SessionController>().authOptions().then((o) {
      if (mounted) setState(() => _options = o);
    });
  }

  Future<void> _run(Future<bool> Function() action) async {
    final t = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = smsErrorText(t, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final session = context.watch<SessionController>();
    final phone = session.user?.phone ?? '';
    final channels = _options?.codeChannels ?? const [CodeChannel.sms];
    final shown = Fmt.phone(phone);
    return _SmsPage(
      title: t.phoneGateTitle,
      subtitle: !channels.contains(CodeChannel.telegram)
          ? t.phoneGateText(shown)
          : channels.contains(CodeChannel.sms)
          ? t.phoneGateTextTelegramOrSms(shown)
          : t.phoneGateTextTelegram(shown),
      children: [
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              _error!,
              key: const Key('phone-gate-error'),
              style: const TextStyle(color: Brand.redText, fontSize: 14),
            ),
          ),
        GradientPillButton(
          key: const Key('phone-gate-send'),
          label: t.phoneGateSend,
          height: 54,
          loading: _busy,
          onPressed: _busy ? null : () => _run(() => confirmOwnPhone(context, phone, options: _options)),
        ),
        const SizedBox(height: 12),
        GlassPillButton(
          key: const Key('phone-gate-change'),
          label: t.phoneGateWrongNumber,
          icon: Icons.edit_outlined,
          height: 50,
          onPressed: _busy ? null : () => _run(() => changeOwnPhone(context, options: _options)),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const Key('phone-gate-logout'),
          onPressed: _busy ? null : session.logout,
          child: Text(t.logout, style: TextStyle(color: Brand.textSecondary)),
        ),
      ],
    );
  }
}
