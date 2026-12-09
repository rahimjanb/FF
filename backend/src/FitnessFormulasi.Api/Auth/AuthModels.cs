using System.ComponentModel.DataAnnotations;
using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Domain;

namespace FitnessFormulasi.Api.Auth;

public class RegisterRequest
{
    [Required, PhoneE164] public string Phone { get; set; } = "";
    [Required, StrongPassword] public string Password { get; set; } = "";
    [Required, StringLength(64, MinimumLength = 1)] public string FirstName { get; set; } = "";
    [Required, StringLength(64, MinimumLength = 1)] public string LastName { get; set; } = "";
    /// <summary>The SMS code for the number (POST /api/auth/otp, purpose Registration). Required when the club asks for it.</summary>
    [RegularExpression(@"^\d{6}$")] public string? Code { get; set; }
    /// <summary>"ru" or "uz": the language of SMS to this client.</summary>
    [RegularExpression("^(ru|uz)$")] public string? Language { get; set; }
}

public class LoginRequest
{
    [Required, LoginPhone] public string Phone { get; set; } = "";
    [Required, StringLength(128)] public string Password { get; set; } = "";
}

public class RefreshRequest
{
    [Required, StringLength(256)] public string RefreshToken { get; set; } = "";
}

public class ChangePasswordRequest
{
    [Required, StringLength(128)] public string CurrentPassword { get; set; } = "";
    [Required, StrongPassword] public string NewPassword { get; set; } = "";
}

public class PhoneVerificationConfirmRequest
{
    [Required, RegularExpression(@"^\d{6}$")] public string Code { get; set; } = "";
}

/// <summary>A code before sign-in. Purpose: Registration, Login or PasswordReset. Channel: Sms or Telegram (empty: SMS when it is on).</summary>
public class OtpCodeRequest
{
    [Required, PhoneE164] public string Phone { get; set; } = "";
    [Required] public VerificationPurpose Purpose { get; set; }
    [RegularExpression("^(ru|uz)$")] public string? Language { get; set; }
    public MessageChannel? Channel { get; set; }
}

/// <summary>A code to the user's own number. Channel: Sms or Telegram (empty: SMS when it is on).</summary>
public class PhoneVerificationRequest
{
    public MessageChannel? Channel { get; set; }
}

public class LoginCodeRequest
{
    [Required, LoginPhone] public string Phone { get; set; } = "";
    [Required, RegularExpression(@"^\d{6}$")] public string Code { get; set; } = "";
}

public class PasswordResetRequest
{
    [Required, PhoneE164] public string Phone { get; set; } = "";
    [Required, RegularExpression(@"^\d{6}$")] public string Code { get; set; } = "";
    [Required, StrongPassword] public string NewPassword { get; set; } = "";
}

public class PhoneChangeRequest
{
    [Required, PhoneE164] public string Phone { get; set; } = "";
    [RegularExpression("^(ru|uz)$")] public string? Language { get; set; }
    public MessageChannel? Channel { get; set; }
}

public class PhoneChangeConfirmRequest
{
    [Required, PhoneE164] public string Phone { get; set; } = "";
    [Required, RegularExpression(@"^\d{6}$")] public string Code { get; set; } = "";
}

/// <summary>
/// What the app may offer on the sign-in screens. Sms: codes can be sent at all (by SMS or in Telegram).
/// CodeChannels: where a code can go now, the club's preferred first (["Telegram", "Sms"], ["Sms"], ...); the client
/// picks one and may switch to another. TelegramSmsFallback: a code Telegram cannot deliver comes by SMS instead.
/// </summary>
public record AuthOptionsDto(
    bool Sms, bool RegistrationRequiresCode, bool LoginByCode, bool PasswordReset, int CodeLength, bool PhoneConfirmationAtLogin = false,
    IReadOnlyList<MessageChannel>? CodeChannels = null, bool TelegramSmsFallback = false);

/// <summary>
/// PhoneConfirmationRequired: the club requires a confirmed number and this one is not confirmed yet; until the user
/// confirms it by SMS code the API answers 403 <c>phone_confirmation_required</c> to everything else.
/// </summary>
public record AuthUserDto(
    Guid Id, string Phone, bool PhoneConfirmed, string FirstName, string LastName, string Role, bool MustChangePassword,
    bool CanManageIntegrations, bool PhoneConfirmationRequired = false);

public record AuthResponse(string AccessToken, DateTimeOffset AccessTokenExpiresAt, string RefreshToken, DateTimeOffset RefreshTokenExpiresAt, AuthUserDto User);
