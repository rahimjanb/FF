using System.Security.Cryptography;
using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features.Sms;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;

namespace FitnessFormulasi.Api.Auth;

public sealed class AuthService(
    AppDbContext db, TokenService tokens, IPasswordHasher<User> hasher, OtpService otp, SmsService sms, SmsConnectionProvider smsConnections,
    PhoneConfirmationGate phoneGate, TimeProvider time, ILogger<AuthService> logger, DevLogins? devLogins = null)
{
    public const int MaxFailedAttempts = 5;
    public static readonly TimeSpan LockoutDuration = TimeSpan.FromMinutes(15);

    /// <summary>
    /// Registers a client. When the club requires it (SMS on, "registration by code" in the admin panel) the request
    /// must carry the code sent to the number; a code sent without the requirement is checked too and confirms the number.
    /// </summary>
    public async Task<AuthResponse> RegisterClientAsync(RegisterRequest req, CancellationToken ct)
    {
        var phone = PhoneNumber.Normalize(req.Phone)!;
        if (await db.Users.AnyAsync(u => u.Phone == phone, ct))
            throw ApiException.Conflict("phone_taken", "A user with this phone number already exists.");

        var options = await GetOptionsAsync(ct);
        var code = string.IsNullOrWhiteSpace(req.Code) ? null : req.Code.Trim();
        if (options.RegistrationRequiresCode && code is null)
            throw ApiException.BadRequest("code_required", "Confirm the phone number with the SMS code.");
        if (code is not null)
        {
            if (!options.Sms) throw SmsService.SmsUnavailable();
            await otp.VerifyAsync(phone, VerificationPurpose.Registration, code, ct);
        }

        var user = await CreateUserAsync(phone, req.Password, req.FirstName, req.LastName, RoleNames.Client, ct);
        user.PhoneConfirmed = code is not null;
        db.ClientProfiles.Add(new ClientProfile { UserId = user.Id });
        if (req.Language is not null)
            db.SmsConsents.Add(new SmsConsent { UserId = user.Id, Language = SmsText.NormalizeLanguage(req.Language), UpdatedAt = time.GetUtcNow() });
        await db.SaveChangesAsync(ct);
        logger.LogInformation("Client {UserId} registered", user.Id);
        return await IssueAsync(user, ct);
    }

    /// <summary>
    /// Creates a user with a hashed password. Caller adds the role-specific profile and saves.
    /// <paramref name="assignedByStaff"/> marks a temporary password the user must change at first sign-in.
    /// </summary>
    public async Task<User> CreateUserAsync(string phone, string password, string firstName, string lastName, string role,
        CancellationToken ct, bool assignedByStaff = false)
    {
        var roleEntity = await db.Roles.SingleAsync(r => r.Name == role, ct);
        var user = new User
        {
            Phone = phone,
            FirstName = firstName.Trim(),
            LastName = lastName.Trim(),
            PasswordHash = "",
            RoleId = roleEntity.Id,
            Role = roleEntity,
            MustChangePassword = assignedByStaff,
        };
        user.PasswordHash = hasher.HashPassword(user, password);
        db.Users.Add(user);
        return user;
    }

    public async Task<AuthResponse> LoginAsync(LoginRequest req, CancellationToken ct)
    {
        var phone = devLogins?.Resolve(req.Phone) ?? PhoneNumber.Normalize(req.Phone)!;
        var now = time.GetUtcNow();
        var user = await db.Users.Include(u => u.Role).SingleOrDefaultAsync(u => u.Phone == phone, ct);

        // Same error for unknown phone and wrong password to avoid account enumeration.
        var invalid = ApiException.Unauthorized("invalid_credentials", "Invalid phone number or password.");
        if (user is null)
        {
            hasher.HashPassword(new User { Phone = "", PasswordHash = "", FirstName = "", LastName = "" }, req.Password); // equalize timing
            throw invalid;
        }
        if (user.LockoutEnd > now)
            throw new ApiException(StatusCodes.Status423Locked, "account_locked", "Too many failed attempts. Try again later.");

        var result = hasher.VerifyHashedPassword(user, user.PasswordHash, req.Password);
        if (result == PasswordVerificationResult.Failed)
        {
            user.AccessFailedCount++;
            if (user.AccessFailedCount >= MaxFailedAttempts)
            {
                user.LockoutEnd = now.Add(LockoutDuration);
                user.AccessFailedCount = 0;
                logger.LogWarning("User {UserId} locked out after failed logins", user.Id);
            }
            await db.SaveChangesAsync(ct);
            throw invalid;
        }
        if (user.Status != UserStatus.Active)
            throw new ApiException(StatusCodes.Status403Forbidden, "account_blocked", "The account is blocked. Contact the club.");

        if (result == PasswordVerificationResult.SuccessRehashNeeded)
            user.PasswordHash = hasher.HashPassword(user, req.Password);
        user.AccessFailedCount = 0;
        user.LockoutEnd = null;
        user.LastLoginAt = now;
        await db.SaveChangesAsync(ct);
        return await IssueAsync(user, ct);
    }

    public async Task<AuthResponse> RefreshAsync(string refreshToken, CancellationToken ct)
    {
        var (user, pair) = await tokens.RotateAsync(refreshToken, ct)
            ?? throw ApiException.Unauthorized("invalid_refresh_token", "The session has expired. Sign in again.");
        return await ToResponseAsync(pair, user, ct);
    }

    /// <summary>
    /// Changes the password, clears the "must change" flag, ends all other sessions and returns a fresh token pair
    /// so the current device stays signed in.
    /// </summary>
    public async Task<AuthResponse> ChangePasswordAsync(Guid userId, ChangePasswordRequest req, CancellationToken ct)
    {
        var user = await db.Users.Include(u => u.Role).SingleAsync(u => u.Id == userId, ct);
        if (hasher.VerifyHashedPassword(user, user.PasswordHash, req.CurrentPassword) == PasswordVerificationResult.Failed)
            throw ApiException.BadRequest("invalid_password", "Current password is incorrect.");
        if (req.NewPassword == req.CurrentPassword)
            throw ApiException.BadRequest("password_unchanged", "The new password must differ from the current one.");

        user.PasswordHash = hasher.HashPassword(user, req.NewPassword);
        user.MustChangePassword = false;
        await db.SaveChangesAsync(ct);
        await tokens.RevokeAllAsync(userId, ct);
        logger.LogInformation("User {UserId} changed password", userId);
        return await IssueAsync(user, ct);
    }

    /// <summary>
    /// Sets a password chosen by staff. The user must replace it at next sign-in; all sessions end. The owner of the
    /// number is told by SMS, so a reset they did not ask for does not go unnoticed.
    /// </summary>
    public async Task ResetByStaffAsync(User user, string newPassword, CancellationToken ct)
    {
        user.PasswordHash = hasher.HashPassword(user, newPassword);
        user.MustChangePassword = true;
        user.AccessFailedCount = 0;
        user.LockoutEnd = null;
        await NotifyAccountChangeAsync(user.Id, "password_reset_by_staff", null, ct);
        await db.SaveChangesAsync(ct);
        await tokens.RevokeAllAsync(user.Id, ct);
    }

    public async Task<AuthUserDto> GetUserAsync(Guid userId, CancellationToken ct)
    {
        var user = await db.Users.Include(u => u.Role).SingleOrDefaultAsync(u => u.Id == userId, ct)
            ?? throw ApiException.NotFound("User");
        return await ToDtoAsync(user, ct);
    }

    // ---- SMS codes ----

    /// <summary>What the sign-in screens may offer: everything is off while SMS is off.</summary>
    public async Task<AuthOptionsDto> GetOptionsAsync(CancellationToken ct)
    {
        var c = await smsConnections.GetAsync(ct);
        var on = c.CodesAvailable;
        return new AuthOptionsDto(on, on && c.Rules.RegistrationRequiresCode, on && c.Rules.LoginByCode, on && c.Rules.PasswordReset,
            OtpService.CodeLength, on && c.Rules.LoginRequiresConfirmedPhone, c.CodeChannels,
            c.Telegram.IsActive && c.Telegram.SmsFallback && c.IsActive);
    }

    /// <summary>
    /// Sends a code before sign-in: registration (the number must be free), sign-in by code and password reset (only
    /// when switched on). For a number without an active account the answer is the same but no SMS goes out.
    /// </summary>
    public async Task<OtpRequestResult> RequestCodeAsync(OtpCodeRequest req, string? ip, CancellationToken ct)
    {
        var phone = PhoneNumber.Normalize(req.Phone)!;
        var options = await GetOptionsAsync(ct);
        if (!options.Sms) throw SmsService.SmsUnavailable();
        switch (req.Purpose)
        {
            case VerificationPurpose.Registration:
                if (await db.Users.AnyAsync(u => u.Phone == phone, ct))
                    throw ApiException.Conflict("phone_taken", "A user with this phone number already exists.");
                return await otp.RequestAsync(phone, req.Purpose, req.Language, ip, null, ct, channel: req.Channel);
            case VerificationPurpose.Login when options.LoginByCode:
            case VerificationPurpose.PasswordReset when options.PasswordReset:
                var user = await db.Users.Where(u => u.Phone == phone).Select(u => new { u.Id, u.Status }).SingleOrDefaultAsync(ct);
                var language = req.Language ?? (user is null ? null
                    : await db.SmsConsents.Where(c => c.UserId == user.Id).Select(c => c.Language).SingleOrDefaultAsync(ct));
                return await otp.RequestAsync(phone, req.Purpose, language, ip, user?.Id, ct, deliver: user?.Status == UserStatus.Active,
                    channel: req.Channel);
            case VerificationPurpose.Login:
            case VerificationPurpose.PasswordReset:
                throw ApiException.Forbidden("This way of signing in is switched off.");
            default:
                throw ApiException.BadRequest("invalid_purpose", "Use the phone confirmation endpoints for this code.");
        }
    }

    /// <summary>Signs in with a code instead of the password (when switched on). The same lockout rules apply.</summary>
    public async Task<AuthResponse> LoginWithCodeAsync(LoginCodeRequest req, CancellationToken ct)
    {
        var options = await GetOptionsAsync(ct);
        if (!options.LoginByCode) throw ApiException.Forbidden("This way of signing in is switched off.");
        var phone = PhoneNumber.Normalize(req.Phone)!;
        var user = await db.Users.Include(u => u.Role).SingleOrDefaultAsync(u => u.Phone == phone, ct);
        var now = time.GetUtcNow();
        if (user?.LockoutEnd > now)
            throw new ApiException(StatusCodes.Status423Locked, "account_locked", "Too many failed attempts. Try again later.");
        await otp.VerifyAsync(phone, VerificationPurpose.Login, req.Code, ct);
        if (user is null) throw ApiException.BadRequest("invalid_code", "The code is invalid or expired.");
        if (user.Status != UserStatus.Active)
            throw new ApiException(StatusCodes.Status403Forbidden, "account_blocked", "The account is blocked. Contact the club.");
        user.PhoneConfirmed = true;
        user.AccessFailedCount = 0;
        user.LockoutEnd = null;
        user.LastLoginAt = now;
        await db.SaveChangesAsync(ct);
        return await IssueAsync(user, ct);
    }

    /// <summary>Sets a new password after the code (when switched on); other sessions end and this device is signed in.</summary>
    public async Task<AuthResponse> ResetPasswordAsync(PasswordResetRequest req, CancellationToken ct)
    {
        var options = await GetOptionsAsync(ct);
        if (!options.PasswordReset) throw ApiException.Forbidden("Password reset by SMS is switched off.");
        var phone = PhoneNumber.Normalize(req.Phone)!;
        await otp.VerifyAsync(phone, VerificationPurpose.PasswordReset, req.Code, ct);
        var user = await db.Users.Include(u => u.Role).SingleOrDefaultAsync(u => u.Phone == phone, ct);
        if (user is null) throw ApiException.BadRequest("invalid_code", "The code is invalid or expired.");
        if (user.Status != UserStatus.Active)
            throw new ApiException(StatusCodes.Status403Forbidden, "account_blocked", "The account is blocked. Contact the club.");
        user.PasswordHash = hasher.HashPassword(user, req.NewPassword);
        user.MustChangePassword = false;
        user.PhoneConfirmed = true;
        user.AccessFailedCount = 0;
        user.LockoutEnd = null;
        user.LastLoginAt = time.GetUtcNow();
        await db.SaveChangesAsync(ct);
        await tokens.RevokeAllAsync(user.Id, ct);
        logger.LogInformation("User {UserId} reset the password by SMS code", user.Id);
        return await IssueAsync(user, ct);
    }

    /// <summary>Sends a code to the signed-in user's own number.</summary>
    public async Task<OtpRequestResult> RequestPhoneVerificationAsync(Guid userId, string? ip, CancellationToken ct, MessageChannel? channel = null)
    {
        var user = await db.Users.SingleAsync(u => u.Id == userId, ct);
        if (user.PhoneConfirmed) throw ApiException.Conflict("already_confirmed", "Phone number is already confirmed.");
        return await otp.RequestAsync(user.Phone, VerificationPurpose.PhoneConfirmation, await LanguageOfAsync(userId, ct), ip, userId, ct,
            channel: channel);
    }

    public async Task ConfirmPhoneAsync(Guid userId, string code, CancellationToken ct)
    {
        if (!(await smsConnections.GetAsync(ct)).CodesAvailable) throw SmsService.SmsUnavailable();
        var user = await db.Users.SingleAsync(u => u.Id == userId, ct);
        await otp.VerifyAsync(user.Phone, VerificationPurpose.PhoneConfirmation, code, ct, userId);
        user.PhoneConfirmed = true;
        await db.SaveChangesAsync(ct);
    }

    /// <summary>Sends a code to the new number; the number must not belong to anyone.</summary>
    public async Task<OtpRequestResult> RequestPhoneChangeAsync(Guid userId, PhoneChangeRequest req, string? ip, CancellationToken ct)
    {
        var phone = PhoneNumber.Normalize(req.Phone)!;
        var user = await db.Users.SingleAsync(u => u.Id == userId, ct);
        if (user.Phone == phone) throw ApiException.BadRequest("phone_unchanged", "This is already your number.");
        if (await db.Users.AnyAsync(u => u.Phone == phone, ct))
            throw ApiException.Conflict("phone_taken", "A user with this phone number already exists.");
        return await otp.RequestAsync(phone, VerificationPurpose.PhoneChange, req.Language ?? await LanguageOfAsync(userId, ct), ip, userId, ct,
            channel: req.Channel);
    }

    /// <summary>
    /// Moves the account to the new number after its code. All sessions end (the sign-in name changed) and this device
    /// gets new tokens; the old number is told about the change.
    /// </summary>
    public async Task<AuthResponse> ConfirmPhoneChangeAsync(Guid userId, PhoneChangeConfirmRequest req, CancellationToken ct)
    {
        var phone = PhoneNumber.Normalize(req.Phone)!;
        await otp.VerifyAsync(phone, VerificationPurpose.PhoneChange, req.Code, ct, userId);
        var user = await db.Users.Include(u => u.Role).SingleAsync(u => u.Id == userId, ct);
        if (await db.Users.AnyAsync(u => u.Phone == phone && u.Id != userId, ct))
            throw ApiException.Conflict("phone_taken", "A user with this phone number already exists.");
        var oldPhone = user.Phone;
        user.Phone = phone;
        user.PhoneConfirmed = true;
        if (PhoneNumber.Normalize(oldPhone) is not null)
        {
            var language = await LanguageOfAsync(userId, ct);
            await sms.SendTemplateToPhoneAsync(SmsEvent.ImportantAccountNotification, oldPhone, language,
                new Dictionary<string, string?> { ["Change"] = SmsText.AccountChange("phone_changed", language, SmsText.MaskPhone(phone)) },
                userId, null, ct);
        }
        await db.SaveChangesAsync(ct);
        await tokens.RevokeAllAsync(userId, ct);
        logger.LogInformation("User {UserId} changed the phone number to {Phone}", userId, SmsText.MaskPhone(phone));
        return await IssueAsync(user, ct);
    }

    /// <summary>Queues an account notice to the user's number; the caller saves.</summary>
    private async Task NotifyAccountChangeAsync(Guid userId, string kind, string? detail, CancellationToken ct)
    {
        var language = await LanguageOfAsync(userId, ct);
        await sms.SendTemplateAsync(SmsEvent.ImportantAccountNotification, userId,
            new Dictionary<string, string?> { ["Change"] = SmsText.AccountChange(kind, language, detail) }, null, ct);
    }

    private async Task<string> LanguageOfAsync(Guid userId, CancellationToken ct) =>
        await db.SmsConsents.Where(c => c.UserId == userId).Select(c => c.Language).SingleOrDefaultAsync(ct) ?? SmsText.Ru;

    private async Task<AuthResponse> IssueAsync(User user, CancellationToken ct)
    {
        var pair = await tokens.IssueAsync(user, ct);
        return await ToResponseAsync(pair, user, ct);
    }

    private async Task<AuthResponse> ToResponseAsync(TokenPair pair, User user, CancellationToken ct) =>
        new(pair.AccessToken, pair.AccessTokenExpiresAt, pair.RefreshToken, pair.RefreshTokenExpiresAt, await ToDtoAsync(user, ct));

    private async Task<AuthUserDto> ToDtoAsync(User u, CancellationToken ct) => new(
        u.Id, u.Phone, u.PhoneConfirmed, u.FirstName, u.LastName, u.Role.Name, u.MustChangePassword,
        u.Role.Name == RoleNames.Admin && u.CanManageIntegrations,
        PhoneConfirmationGate.Applies(u.Role.Name, u.PhoneConfirmed) && await phoneGate.RequiredAsync(ct));
}
