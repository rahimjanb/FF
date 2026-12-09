using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Features.Sms;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;

namespace FitnessFormulasi.Api.Auth;

[ApiController]
[Route("api/auth")]
[Produces("application/json")]
public class AuthController(AuthService auth, TokenService tokens, ICurrentUser currentUser) : ControllerBase
{
    /// <summary>Registers a new club client by phone number and password.</summary>
    [HttpPost("register")]
    [AllowAnonymous, EnableRateLimiting(RateLimits.Auth)]
    public Task<AuthResponse> Register(RegisterRequest req, CancellationToken ct) => auth.RegisterClientAsync(req, ct);

    /// <summary>Signs in any role (client, trainer, admin) by phone number and password.</summary>
    [HttpPost("login")]
    [AllowAnonymous, EnableRateLimiting(RateLimits.Auth)]
    public Task<AuthResponse> Login(LoginRequest req, CancellationToken ct) => auth.LoginAsync(req, ct);

    /// <summary>Exchanges a refresh token for a new token pair (rotation).</summary>
    [HttpPost("refresh")]
    [AllowAnonymous, EnableRateLimiting(RateLimits.Auth)]
    public Task<AuthResponse> Refresh(RefreshRequest req, CancellationToken ct) => auth.RefreshAsync(req.RefreshToken, ct);

    /// <summary>
    /// Ends the session of the given refresh token. Anonymous like <c>refresh</c>: the refresh token itself proves the
    /// session, so signing out works after the 15-minute access token has expired (an idle panel or app). Without
    /// that the call answered 401 and the session stayed valid on the server for the rest of its 30 days.
    /// </summary>
    [HttpPost("logout")]
    [AllowAnonymous, AllowWithPendingPasswordChange, AllowWithPendingPhoneConfirmation]
    public async Task<IActionResult> Logout(RefreshRequest req, CancellationToken ct)
    {
        await tokens.RevokeAsync(req.RefreshToken, ct);
        return NoContent();
    }

    [HttpGet("me")]
    [Authorize, AllowWithPendingPasswordChange, AllowWithPendingPhoneConfirmation]
    public Task<AuthUserDto> Me(CancellationToken ct) => auth.GetUserAsync(currentUser.Id, ct);

    /// <summary>Changes the password and returns a new token pair; other sessions are signed out.</summary>
    [HttpPost("change-password")]
    [Authorize, EnableRateLimiting(RateLimits.Auth), AllowWithPendingPasswordChange, AllowWithPendingPhoneConfirmation]
    public Task<AuthResponse> ChangePassword(ChangePasswordRequest req, CancellationToken ct) =>
        auth.ChangePasswordAsync(currentUser.Id, req, ct);

    /// <summary>What the sign-in screens may offer (SMS codes, sign-in by code, password reset by code).</summary>
    [HttpGet("options")]
    [AllowAnonymous]
    public Task<AuthOptionsDto> Options(CancellationToken ct) => auth.GetOptionsAsync(ct);

    /// <summary>
    /// Sends a one-time code before sign-in: Registration, Login (sign-in by code) or PasswordReset, by SMS or in
    /// Telegram (channel; the answer says where it went). A new code for the same number — also to switch the channel —
    /// after 60 seconds at the earliest (429 with retryAfter); 503 while codes are off.
    /// </summary>
    [HttpPost("otp")]
    [AllowAnonymous, EnableRateLimiting(RateLimits.Otp)]
    public async Task<ActionResult<OtpRequestResult>> RequestCode(OtpCodeRequest req, CancellationToken ct) =>
        Accepted(await auth.RequestCodeAsync(req, ClientIp(), ct));

    /// <summary>Signs in with the SMS code instead of the password (when the club switched it on).</summary>
    [HttpPost("login-code")]
    [AllowAnonymous, EnableRateLimiting(RateLimits.Auth)]
    public Task<AuthResponse> LoginWithCode(LoginCodeRequest req, CancellationToken ct) => auth.LoginWithCodeAsync(req, ct);

    /// <summary>Sets a new password with the SMS code (when the club switched it on); signs this device in.</summary>
    [HttpPost("password-reset")]
    [AllowAnonymous, EnableRateLimiting(RateLimits.Auth)]
    public Task<AuthResponse> ResetPassword(PasswordResetRequest req, CancellationToken ct) => auth.ResetPasswordAsync(req, ct);

    /// <summary>Sends a confirmation code to the user's own number, by SMS or in Telegram (optional body). 503 while codes are off.</summary>
    [HttpPost("phone-verification/request")]
    [Authorize, AllowWithPendingPhoneConfirmation, EnableRateLimiting(RateLimits.Otp)]
    public async Task<ActionResult<OtpRequestResult>> RequestPhoneVerification(
        [FromBody(EmptyBodyBehavior = Microsoft.AspNetCore.Mvc.ModelBinding.EmptyBodyBehavior.Allow)] PhoneVerificationRequest? req,
        CancellationToken ct) =>
        Accepted(await auth.RequestPhoneVerificationAsync(currentUser.Id, ClientIp(), ct, req?.Channel));

    [HttpPost("phone-verification/confirm")]
    [Authorize, AllowWithPendingPhoneConfirmation, EnableRateLimiting(RateLimits.Auth)]
    public async Task<IActionResult> ConfirmPhone(PhoneVerificationConfirmRequest req, CancellationToken ct)
    {
        await auth.ConfirmPhoneAsync(currentUser.Id, req.Code, ct);
        return NoContent();
    }

    /// <summary>Sends a code to a new number for the signed-in user.</summary>
    [HttpPost("phone-change/request")]
    [Authorize, AllowWithPendingPhoneConfirmation, EnableRateLimiting(RateLimits.Otp)]
    public async Task<ActionResult<OtpRequestResult>> RequestPhoneChange(PhoneChangeRequest req, CancellationToken ct) =>
        Accepted(await auth.RequestPhoneChangeAsync(currentUser.Id, req, ClientIp(), ct));

    /// <summary>Moves the account to the new number; returns new tokens (other sessions end).</summary>
    [HttpPost("phone-change/confirm")]
    [Authorize, AllowWithPendingPhoneConfirmation, EnableRateLimiting(RateLimits.Auth)]
    public Task<AuthResponse> ConfirmPhoneChange(PhoneChangeConfirmRequest req, CancellationToken ct) =>
        auth.ConfirmPhoneChangeAsync(currentUser.Id, req, ct);

    private string? ClientIp() => HttpContext.Connection.RemoteIpAddress?.ToString();
}

public static class RateLimits
{
    public const string Auth = "auth";
    /// <summary>Requests that send an SMS code, per IP address (per-number limits are in OtpService).</summary>
    public const string Otp = "otp";
    /// <summary>Requests to the AI service (food photos, labels, consultant, reports), per user.</summary>
    public const string Ai = "ai";
    /// <summary>Barcode lookups and food search (external databases behind them), per user.</summary>
    public const string Lookup = "lookup";
}
