using System.Security.Cryptography;
using System.Text;
using FitnessFormulasi.Api.Auth;
using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>Channel: where the code went (the one asked for, or the other when it is not available).</summary>
public record OtpRequestResult(int ExpiresInSeconds, int ResendInSeconds, MessageChannel Channel = MessageChannel.Sms);

/// <summary>
/// One-time codes by SMS or in Telegram: six random digits, valid five minutes, a new one after a minute at the earliest, a few
/// attempts each, used once. Only an HMAC of the code (keyed by a server secret, bound to the number and purpose) is
/// stored, so a database copy does not reveal codes. Limits per number, per IP address and for the whole club stop
/// brute force and SMS bombing.
/// </summary>
public sealed class OtpService(
    AppDbContext db, SmsService sms, SmsConnectionProvider connections, IClubClock clock, IOptions<SmsOptions> options,
    IOptions<JwtOptions> jwt, SmsSignal signal, IHostEnvironment env, ILogger<OtpService> logger)
{
    public const int CodeLength = 6;

    /// <summary>
    /// The universal test code in force, or null: set (six digits) and the environment is Development or Testing.
    /// Never in Production or any other environment, whatever the configuration says.
    /// </summary>
    public static string? TestCodeFor(SmsOptions o, IHostEnvironment env)
    {
        var code = o.Otp.TestCode?.Trim();
        if (string.IsNullOrEmpty(code) || code.Length != CodeLength || !code.All(char.IsAsciiDigit)) return null;
        return env.IsDevelopment() || env.IsEnvironment("Testing") ? code : null;
    }

    public static SmsEvent EventOf(VerificationPurpose purpose) => purpose switch
    {
        VerificationPurpose.Registration => SmsEvent.RegistrationOtp,
        VerificationPurpose.Login => SmsEvent.LoginOtp,
        VerificationPurpose.PasswordReset => SmsEvent.PasswordResetOtp,
        VerificationPurpose.PhoneChange => SmsEvent.PhoneChangeOtp,
        _ => SmsEvent.PhoneConfirmationOtp,
    };

    /// <summary>
    /// Issues a code for <paramref name="phone"/> and queues it by SMS or to Telegram (<paramref name="channel"/>: the
    /// client's choice; see <see cref="SmsConnection.ChannelFor"/>). Switching the channel is a new code under the same
    /// limits and the same pause between codes. <paramref name="deliver"/> false: the code is recorded and counted
    /// (same answers, same limits) but not sent — used when the number has no account, so the answer does not reveal
    /// which numbers are registered.
    /// </summary>
    public async Task<OtpRequestResult> RequestAsync(
        string phone, VerificationPurpose purpose, string? language, string? ip, Guid? userId, CancellationToken ct, bool deliver = true,
        MessageChannel? channel = null)
    {
        var connection = await connections.GetAsync(ct);
        if (connection.ChannelFor(channel) is not { } used) throw SmsService.SmsUnavailable();
        var o = options.Value.Otp;
        var now = clock.UtcNow;
        var ipHash = ip is null ? null : Hash("ip:" + ip);

        await using var tx = await db.Database.BeginTransactionAsync(ct);
        // One request per number at a time, so two quick taps cannot both pass the resend check.
        await db.Database.ExecuteSqlAsync($"SELECT pg_advisory_xact_lock(hashtext({"otp:" + phone}))", ct);

        var last = await db.PhoneVerificationCodes.Where(c => c.Phone == phone && c.Purpose == purpose)
            .OrderByDescending(c => c.CreatedAt).Select(c => (DateTimeOffset?)c.CreatedAt).FirstOrDefaultAsync(ct);
        if (last is { } at && now - at < TimeSpan.FromSeconds(o.ResendSeconds))
        {
            var wait = (int)Math.Ceiling(o.ResendSeconds - (now - at).TotalSeconds);
            throw TooMany("otp_resend_too_soon", "Wait before requesting a new code.", wait);
        }

        var hourAgo = now.AddHours(-1);
        var dayAgo = now.AddDays(-1);
        var byPhone = db.PhoneVerificationCodes.Where(c => c.Phone == phone);
        if (await byPhone.CountAsync(c => c.CreatedAt > hourAgo, ct) >= o.PerPhonePerHour
            || await byPhone.CountAsync(c => c.CreatedAt > dayAgo, ct) >= o.PerPhonePerDay)
        {
            logger.LogWarning("Code limit reached for {Phone}", SmsText.MaskPhone(phone));
            throw TooMany("otp_limit_phone", "Too many codes for this number. Try again later.", 3600);
        }
        if (ipHash is not null)
        {
            var byIp = db.PhoneVerificationCodes.Where(c => c.RequestIpHash == ipHash);
            if (await byIp.CountAsync(c => c.CreatedAt > hourAgo, ct) >= o.PerIpPerHour
                || await byIp.CountAsync(c => c.CreatedAt > dayAgo, ct) >= o.PerIpPerDay)
            {
                logger.LogWarning("Code limit reached for an IP address (last number {Phone})", SmsText.MaskPhone(phone));
                throw TooMany("otp_limit_ip", "Too many codes from this device. Try again later.", 3600);
            }
        }
        if (await db.PhoneVerificationCodes.CountAsync(c => c.CreatedAt > hourAgo, ct) >= o.GlobalPerHour)
        {
            logger.LogError("Club-wide code limit of {Limit} per hour reached: possible SMS bombing", o.GlobalPerHour);
            throw TooMany("otp_limit_global", "Codes are temporarily unavailable. Try again later.", 600);
        }

        // Earlier codes of the same purpose stop working: only the newest one counts.
        await db.PhoneVerificationCodes.Where(c => c.Phone == phone && c.Purpose == purpose && c.ConsumedAt == null)
            .ExecuteUpdateAsync(s => s.SetProperty(c => c.ConsumedAt, now), ct);

        var code = RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6");
        var entry = new PhoneVerificationCode
        {
            Phone = phone, Purpose = purpose, CodeHash = CodeHash(purpose, phone, code), ExpiresAt = now.AddSeconds(o.LifetimeSeconds),
            UserId = userId, RequestIpHash = ipHash,
        };
        db.PhoneVerificationCodes.Add(entry);
        if (deliver)
        {
            var message = used == MessageChannel.Telegram
                ? await sms.SendTelegramOtpAsync(EventOf(purpose), phone, code, language ?? SmsText.Ru, userId, entry.ExpiresAt, ct)
                : await sms.SendOtpAsync(EventOf(purpose), phone, code, language ?? SmsText.Ru, userId, entry.ExpiresAt, ct);
            entry.SmsMessageId = message.Id;
        }
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        signal.Request();
        logger.LogInformation("Code ({Purpose}) issued for {Phone} via {Channel}{Delivery}", purpose, SmsText.MaskPhone(phone), used,
            deliver ? "" : " (not sent: no account)");
        return new OtpRequestResult(o.LifetimeSeconds, o.ResendSeconds, used);
    }

    /// <summary>
    /// Checks and uses up the newest code. A wrong code costs an attempt; after <see cref="OtpOptions.MaxAttempts"/> the code
    /// stops working, and after <see cref="OtpOptions.MaxFailedPerHour"/> wrong codes the number is not checked for an hour.
    /// <paramref name="userId"/>: the code must have been requested by this user (phone change).
    /// </summary>
    public async Task VerifyAsync(string phone, VerificationPurpose purpose, string code, CancellationToken ct, Guid? userId = null)
    {
        var o = options.Value.Otp;
        var now = clock.UtcNow;
        var hourAgo = now.AddHours(-1);
        var failed = await db.PhoneVerificationCodes.Where(c => c.Phone == phone && c.CreatedAt > hourAgo).SumAsync(c => c.Attempts, ct);
        if (failed >= o.MaxFailedPerHour)
            throw TooMany("otp_locked", "Too many wrong codes. Try again later.", 3600);

        var entry = await db.PhoneVerificationCodes
            .Where(c => c.Phone == phone && c.Purpose == purpose && c.ConsumedAt == null && (userId == null || c.UserId == userId))
            .OrderByDescending(c => c.CreatedAt).FirstOrDefaultAsync(ct);
        if (entry is null) throw ApiException.BadRequest("invalid_code", "The code is invalid or expired.");
        if (entry.ExpiresAt <= now) throw ApiException.BadRequest("code_expired", "The code has expired. Request a new one.");

        var expected = Encoding.ASCII.GetBytes(entry.CodeHash);
        var actual = Encoding.ASCII.GetBytes(CodeHash(purpose, phone, code.Trim()));
        var testCode = TestCodeFor(options.Value, env) is { } t && code.Trim() == t;
        if (testCode)
            logger.LogWarning("Universal test code accepted for {Phone} ({Purpose}); Development only", SmsText.MaskPhone(phone), purpose);
        if (!testCode && !CryptographicOperations.FixedTimeEquals(expected, actual))
        {
            entry.Attempts++;
            if (entry.Attempts >= o.MaxAttempts) entry.ConsumedAt = now;
            await db.SaveChangesAsync(ct);
            throw entry.Attempts >= o.MaxAttempts
                ? ApiException.BadRequest("code_attempts_exceeded", "Too many wrong attempts. Request a new code.")
                : ApiException.BadRequest("invalid_code", "The code is invalid or expired.");
        }

        // Used at most once, even by two simultaneous requests.
        var used = await db.PhoneVerificationCodes.Where(c => c.Id == entry.Id && c.ConsumedAt == null)
            .ExecuteUpdateAsync(s => s.SetProperty(c => c.ConsumedAt, now), ct);
        if (used == 0) throw ApiException.BadRequest("invalid_code", "The code is invalid or expired.");
        db.Entry(entry).State = EntityState.Detached;
    }

    private string CodeHash(VerificationPurpose purpose, string phone, string code) => Hash($"code:{purpose}:{phone}:{code}");

    /// <summary>HMAC-SHA256 with a key derived from the server signing key (never stored).</summary>
    private string Hash(string value)
    {
        var key = SHA256.HashData(Encoding.UTF8.GetBytes("ff-otp-v1:" + jwt.Value.SigningKey));
        return Convert.ToHexStringLower(HMACSHA256.HashData(key, Encoding.UTF8.GetBytes(value)));
    }

    private static ApiException TooMany(string code, string message, int retryAfter) =>
        new(StatusCodes.Status429TooManyRequests, code, message) { RetryAfterSeconds = retryAfter };
}
