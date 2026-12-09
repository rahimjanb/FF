using System.ComponentModel.DataAnnotations;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features.Integrations;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>
/// Wired: the application sends this event today. Payment events wait for online payments (Click, Payme), which are
/// not accepted yet: their texts can be prepared, but nothing triggers them.
/// </summary>
public record SmsEventSettingDto(SmsEvent Event, SmsCategory Category, bool Enabled, bool CanDisable, bool Wired, IReadOnlyList<string> Variables);

public record SmsCheckDto(DateTimeOffset At, bool Ok, string Message);

public record SmsCountDto(int Total, int Accepted, int Delivered, int Failed);

public record SmsEventStatDto(SmsEvent Event, int Total, int Delivered, int Failed);

/// <summary>Accepted: taken by the provider (delivered or not yet known). Costs: estimate by the price per part, and what the provider reported.</summary>
public record SmsStatsDto(
    SmsCountDto Today, SmsCountDto Month, int MonthParts, decimal? MonthEstimatedCost, decimal MonthReportedCost, int Queued, int Unknown,
    IReadOnlyList<SmsEventStatDto> ByEvent);

/// <summary>
/// Codes in Telegram (Telegram Gateway). The token is write-only like the Eskiz key. Balance: gateway credits (USD)
/// after the last paid code. Month: codes sent to Telegram this month.
/// </summary>
public record TelegramSettingsDto(
    bool Enabled, bool IsActive, string? InactiveReason, SmsSource Source, string? Sender, bool TokenSet, bool TokenReadable, string? TokenMask,
    DateTimeOffset? TokenSetAt, bool ConfigToken, bool SmsFallback, decimal? Balance, DateTimeOffset? BalanceAt, SmsCheckDto? LastCheck,
    string? LastError, DateTimeOffset? LastErrorAt, SmsCountDto Month);

public class UpdateTelegramSettingsRequest
{
    public bool Enabled { get; set; }
    /// <summary>A code Telegram cannot take (no Telegram on the number, an error) goes by SMS when SMS is on.</summary>
    public bool SmsFallback { get; set; } = true;
    public int Version { get; set; }
}

public class TelegramTestRequest
{
    [Required, PhoneE164] public string Phone { get; set; } = "";
}

public record SmsSettingsDto(
    bool IsEnabled, bool IsActive, string? InactiveReason, SmsSource Source, string? Provider,
    string? Email, string? ConfigEmail, bool SecretSet, bool SecretReadable, string? SecretMask, DateTimeOffset? SecretSetAt, bool ConfigSecret,
    string? SenderId, string? ConfigSenderId, string EffectiveSenderId, bool CallbackConfigured, string? CallbackHost,
    bool RegistrationRequiresCode, bool LoginByCodeEnabled, bool PasswordResetEnabled, bool LoginRequiresConfirmedPhone,
    IReadOnlyList<SmsEventSettingDto> Events,
    int ExpiringSoonDays, int ReminderHour, int QuietHoursStart, int QuietHoursEnd, int DailyLimit, int PerPhoneDailyLimit,
    decimal? PricePerPart, decimal? LowBalanceThreshold, SmsCheckDto? LastCheck, decimal? Balance, DateTimeOffset? BalanceCheckedAt,
    bool LowBalance, string? LastError, DateTimeOffset? LastErrorAt, bool EncryptionConfigured, SmsStatsDto Stats,
    DateTimeOffset? UpdatedAt, string? UpdatedBy, int Version, TelegramSettingsDto? Telegram = null, bool TestCodeEnabled = false);

public class UpdateSmsSettingsRequest
{
    public bool IsEnabled { get; set; }
    /// <summary>Empty: from the server configuration (ESKIZ_EMAIL).</summary>
    [StringLength(256)] public string? Email { get; set; }
    /// <summary>Empty: from the configuration (ESKIZ_SENDER_ID), else 4546.</summary>
    [StringLength(11)] public string? SenderId { get; set; }
    public bool RegistrationRequiresCode { get; set; }
    public bool LoginByCodeEnabled { get; set; }
    public bool PasswordResetEnabled { get; set; }
    public bool LoginRequiresConfirmedPhone { get; set; }
    public List<SmsEvent> DisabledEvents { get; set; } = [];
    [Range(2, 14)] public int ExpiringSoonDays { get; set; } = 3;
    [Range(0, 23)] public int ReminderHour { get; set; } = 10;
    [Range(0, 23)] public int QuietHoursStart { get; set; } = 22;
    [Range(0, 23)] public int QuietHoursEnd { get; set; } = 9;
    [Range(0, 100000)] public int DailyLimit { get; set; } = 1000;
    [Range(1, 50)] public int PerPhoneDailyLimit { get; set; } = 5;
    [Range(typeof(decimal), "0", "100000")] public decimal? PricePerPart { get; set; }
    [Range(typeof(decimal), "0", "100000000")] public decimal? LowBalanceThreshold { get; set; }
    public int Version { get; set; }
}

public class SetSmsSecretRequest
{
    [Required, StringLength(512, MinimumLength = 1)] public string Value { get; set; } = "";
}

public class SmsTestRequest
{
    [Required, PhoneE164] public string Phone { get; set; } = "";
    /// <summary>Empty: the "Test" template. With ProviderTestText: Eskiz's fixed test text (the only one allowed in test mode).</summary>
    [StringLength(500)] public string? Text { get; set; }
    public bool ProviderTestText { get; set; }
    [RegularExpression("^(ru|uz)$")] public string? Language { get; set; }
}

public record SmsTemplateDto(
    SmsEvent Event, SmsCategory Category, string Language, string Text, string DefaultText, bool IsApproved, DateTimeOffset? ApprovedAt,
    IReadOnlyList<string> Variables, string Sample, int Length, int Parts, bool Unicode, uint Version, DateTimeOffset UpdatedAt);

public class UpdateSmsTemplateRequest
{
    [Required, StringLength(1000, MinimumLength = 1)] public string Text { get; set; } = "";
    public bool IsApproved { get; set; }
    public uint Version { get; set; }
}

public class SmsMessageQuery : PageQuery
{
    public MessageChannel? Channel { get; set; }
    public SmsStatus? Status { get; set; }
    public SmsEvent? Event { get; set; }
    public SmsCategory? Category { get; set; }
    /// <summary>Digits of the number (any part).</summary>
    [StringLength(16)] public string? Phone { get; set; }
    public Guid? UserId { get; set; }
    /// <summary>Club-local days, inclusive.</summary>
    public DateOnly? From { get; set; }
    public DateOnly? To { get; set; }
}

public class ClientSmsRequest
{
    [Required, StringLength(300, MinimumLength = 1)] public string Text { get; set; } = "";
}

public class SmsBroadcastRequest
{
    [Required, StringLength(300, MinimumLength = 1)] public string Text { get; set; } = "";
    /// <summary>Only count the recipients.</summary>
    public bool DryRun { get; set; }
}

public record SmsBroadcastDto(int Recipients, int Queued, int MaxRecipients);

/// <summary>
/// Settings → SMS Gateway in the admin panel: switch, Eskiz account (the secret key is write-only, encrypted, never
/// returned or logged), sender, connection check, test message, statistics, history, templates, notice rules, limits
/// and the mailing to clients who agreed to promotions. Every change is in the audit log and takes effect at once.
/// </summary>
public sealed partial class SmsAdminService(
    AppDbContext db, SmsConnectionProvider connections, SmsService sms, SecretProtector protector, ICurrentUser currentUser,
    IClubClock clock, IOptions<SmsOptions> options, IOptions<ClubOptions> club, SmsSignal signal, IHostEnvironment env,
    ILogger<SmsAdminService> logger)
{
    private const string Target = "integration:SMS";

    /// <summary>Events the application triggers today.</summary>
    private static readonly HashSet<SmsEvent> NotWired =
    [
        SmsEvent.PaymentSucceeded, SmsEvent.PaymentFailed, SmsEvent.PaymentRefunded, SmsEvent.RecurringPaymentSucceeded,
        SmsEvent.RecurringPaymentFailed,
    ];

    public async Task<SmsSettingsDto> GetAsync(CancellationToken ct)
    {
        var s = await RowAsync(ct);
        var c = connections.Resolve(s);
        var o = options.Value;
        var secret = connections.AdminSecret(s);
        var disabled = SmsRules.ParseDisabled(s.DisabledEventsJson);
        var callback = connections.CallbackUrl(s.CallbackToken ?? "x");
        var updatedBy = s.UpdatedByUserId is null ? null
            : await db.Users.Where(u => u.Id == s.UpdatedByUserId).Select(u => u.FirstName + " " + u.LastName).SingleOrDefaultAsync(ct);
        return new SmsSettingsDto(
            s.IsEnabled, c.IsActive, c.InactiveReason, c.Source, c.Provider?.Name,
            s.Email, Blank(o.Eskiz.Email), s.SecretKeyCiphertext is not null, secret is not null,
            secret is null ? null : "••••" + secret[^Math.Min(4, secret.Length)..], s.SecretKeySetAt, Blank(o.Eskiz.SecretKey) is not null,
            s.SenderId, Blank(o.Eskiz.SenderId), c.SenderId ?? SmsConnectionProvider.DefaultSender,
            callback is not null, callback is null ? null : new Uri(callback).Host,
            s.RegistrationRequiresCode, s.LoginByCodeEnabled, s.PasswordResetEnabled, s.LoginRequiresConfirmedPhone,
            SmsText.Events.Values.Select(e => new SmsEventSettingDto(e.Event, e.Category, !e.CanDisable || !disabled.Contains(e.Event),
                e.CanDisable, !NotWired.Contains(e.Event), e.Variables)).ToList(),
            s.ExpiringSoonDays, s.ReminderHour, s.QuietHoursStart, s.QuietHoursEnd, s.DailyLimit, s.PerPhoneDailyLimit,
            s.PricePerPart, s.LowBalanceThreshold,
            s.LastCheckAt is { } at ? new SmsCheckDto(at, s.LastCheckOk == true, s.LastCheckMessage ?? "") : null,
            s.Balance, s.BalanceCheckedAt, s.Balance is { } b && s.LowBalanceThreshold is { } low && b < low,
            s.LastError, s.LastErrorAt, protector.IsConfigured, await StatsAsync(s.PricePerPart, ct), s.ConfigChangedAt, updatedBy, s.Version,
            await TelegramAsync(s, ct), OtpService.TestCodeFor(o, env) is not null);
    }

    private async Task<TelegramSettingsDto> TelegramAsync(SmsSettings s, CancellationToken ct)
    {
        var t = connections.ResolveTelegram(s);
        var token = connections.AdminTelegramToken(s);
        var month = clock.StartOfDayUtc(new DateOnly(clock.Today.Year, clock.Today.Month, 1));
        return new TelegramSettingsDto(
            s.TelegramEnabled, t.IsActive, t.InactiveReason, t.Source, t.Sender?.Name, s.TelegramTokenCiphertext is not null, token is not null,
            token is null ? null : "••••" + token[^Math.Min(4, token.Length)..], s.TelegramTokenSetAt,
            Blank(options.Value.Telegram.Token) is not null, s.TelegramSmsFallback, s.TelegramBalance, s.TelegramBalanceAt,
            s.TelegramCheckAt is { } at ? new SmsCheckDto(at, s.TelegramCheckOk == true, s.TelegramCheckMessage ?? "") : null,
            s.TelegramError, s.TelegramErrorAt,
            await CountAsync(db.SmsMessages.Where(m => m.Channel == MessageChannel.Telegram && m.CreatedAt >= month), ct));
    }

    private static async Task<SmsCountDto> CountAsync(IQueryable<SmsMessage> q, CancellationToken ct)
    {
        var rows = await q.GroupBy(m => m.Status).Select(g => new { g.Key, Count = g.Count() }).ToListAsync(ct);
        int N(params SmsStatus[] s) => rows.Where(r => s.Contains(r.Key)).Sum(r => r.Count);
        return new SmsCountDto(rows.Sum(r => r.Count), N(SmsStatus.Sent, SmsStatus.Delivered), N(SmsStatus.Delivered), N(SmsStatus.Failed));
    }

    // ---- Telegram Gateway ----

    public async Task<SmsSettingsDto> UpdateTelegramAsync(UpdateTelegramSettingsRequest req, CancellationToken ct)
    {
        var s = await RowAsync(ct, tracked: true);
        if (s.Version != req.Version)
            throw ApiException.Conflict("concurrency_conflict", "Settings were changed by someone else. Reload and try again.");
        var changes = new List<string>();
        if (s.TelegramEnabled != req.Enabled) changes.Add($"telegram {(req.Enabled ? "on" : "off")}");
        if (s.TelegramSmsFallback != req.SmsFallback) changes.Add($"telegram sms fallback {(req.SmsFallback ? "on" : "off")}");
        if (changes.Count == 0) return await GetAsync(ct);
        s.TelegramEnabled = req.Enabled;
        s.TelegramSmsFallback = req.SmsFallback;
        if (s.TelegramEnabled && connections.ResolveTelegram(s) is { IsActive: false } t)
            throw ApiException.Conflict(t.InactiveReason == "token_unreadable" ? "telegram_token_unreadable" : "telegram_token_missing",
                "Set the Telegram Gateway token before switching codes in Telegram on.");
        Touch(s);
        Audit("telegram_settings_updated", string.Join("; ", changes));
        await db.SaveChangesAsync(ct);
        connections.Invalidate();
        return await GetAsync(ct);
    }

    public async Task<SmsSettingsDto> SetTelegramTokenAsync(string value, CancellationToken ct)
    {
        if (!protector.IsConfigured)
            throw new ApiException(StatusCodes.Status409Conflict, "encryption_not_configured",
                "Secrets cannot be saved: the server encryption key is not configured.");
        value = value.Trim();
        if (!TelegramTokenFormat().IsMatch(value)) throw ApiException.BadRequest("invalid_token", "The token has an invalid format.");
        var s = await RowAsync(ct, tracked: true);
        var replaced = s.TelegramTokenCiphertext is not null;
        s.TelegramTokenCiphertext = protector.Protect(value, SmsConnectionProvider.TelegramTokenContext);
        s.TelegramTokenSetAt = clock.UtcNow;
        s.TelegramCheckAt = null;
        s.TelegramCheckOk = null;
        s.TelegramCheckMessage = null;
        Touch(s);
        Audit(replaced ? "telegram_token_replaced" : "telegram_token_set", "Telegram Gateway token");
        await db.SaveChangesAsync(ct);
        connections.Invalidate();
        return await GetAsync(ct);
    }

    public async Task<SmsSettingsDto> DeleteTelegramTokenAsync(CancellationToken ct)
    {
        var s = await RowAsync(ct, tracked: true);
        if (s.TelegramTokenCiphertext is null) throw ApiException.NotFound("Token");
        s.TelegramTokenCiphertext = null;
        s.TelegramTokenSetAt = null;
        if (s.TelegramEnabled && connections.ResolveTelegram(s) is { IsActive: false })
            throw ApiException.Conflict("telegram_token_in_use", "Switch codes in Telegram off before removing the token in use.");
        Touch(s);
        Audit("telegram_token_removed", "Telegram Gateway token");
        await db.SaveChangesAsync(ct);
        connections.Invalidate();
        return await GetAsync(ct);
    }

    /// <summary>Asks Telegram Gateway whether it accepts the token (switched on or not). Sends nothing, costs nothing.</summary>
    public async Task<SmsSettingsDto> CheckTelegramAsync(CancellationToken ct)
    {
        var s = await RowAsync(ct, tracked: true);
        var sender = TelegramIgnoringSwitch(s);
        var now = clock.UtcNow;
        try
        {
            s.TelegramCheckMessage = Cut(await sender.CheckAsync(ct));
            s.TelegramCheckOk = true;
        }
        catch (SmsProviderException e)
        {
            s.TelegramCheckOk = false;
            s.TelegramCheckMessage = Cut($"{e.Code}: {e.Message}");
            s.TelegramError = s.TelegramCheckMessage;
            s.TelegramErrorAt = now;
        }
        s.TelegramCheckAt = now;
        Audit("telegram_checked", s.TelegramCheckOk == true ? "ok" : "failed");
        await db.SaveChangesAsync(ct);
        return await GetAsync(ct);
    }

    /// <summary>
    /// Sends a test code to Telegram right away and records it in the history. Free to the gateway account's own number,
    /// otherwise charged like a code. Shares the limit of 10 test messages an hour.
    /// </summary>
    public async Task<SmsMessageDto> SendTelegramTestAsync(TelegramTestRequest req, CancellationToken ct)
    {
        var s = await RowAsync(ct);
        var sender = TelegramIgnoringSwitch(s);
        var hourAgo = clock.UtcNow.AddHours(-1);
        if (await db.SmsMessages.CountAsync(m => m.Event == SmsEvent.Test && m.CreatedAt > hourAgo, ct) >= 10)
            throw new ApiException(StatusCodes.Status429TooManyRequests, "sms_test_limit", "At most 10 test messages an hour.") { RetryAfterSeconds = 600 };
        var phone = PhoneNumber.Normalize(req.Phone)!;
        var now = clock.UtcNow;
        var message = new SmsMessage
        {
            Channel = MessageChannel.Telegram, Event = SmsEvent.Test, Category = SmsCategory.Service, Phone = phone, Language = SmsText.Ru,
            Text = "Тестовый код в Telegram: ******", Parts = 0, Status = SmsStatus.Sending, Attempts = 1, NextAttemptAt = now,
            LastAttemptAt = now, CreatedByUserId = currentUser.Id,
        };
        db.SmsMessages.Add(message);
        var code = RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6");
        var result = await sender.SendCodeAsync(new TelegramCodeRequest(phone, code, 300, message.Id.ToString("N")), ct);
        if (result.Outcome == SmsSendOutcome.Accepted)
        {
            message.Status = SmsStatus.Sent;
            message.SentAt = now;
            message.ProviderRequestId = result.RequestId;
            message.ProviderStatus = result.ProviderStatus;
            if (result.Balance is { } balance)
            {
                await db.SmsSettings.ExecuteUpdateAsync(x => x
                    .SetProperty(r => r.TelegramBalance, balance).SetProperty(r => r.TelegramBalanceAt, now), ct);
            }
        }
        else
        {
            // A test is not repeated by the queue.
            message.Status = SmsStatus.Failed;
            message.ErrorCode = result.ErrorCode;
            message.Error = Cut(result.Error);
        }
        Audit("telegram_test_sent", $"{SmsText.MaskPhone(phone)}: {message.Status}");
        await db.SaveChangesAsync(ct);
        return await db.SmsMessages.Where(m => m.Id == message.Id).Select(SmsService.DtoExpr(db)).SingleAsync(ct);
    }

    private ITelegramCodeSender TelegramIgnoringSwitch(SmsSettings s) =>
        connections.ResolveTelegram(new SmsSettings
        {
            TelegramEnabled = true, TelegramTokenCiphertext = s.TelegramTokenCiphertext, TelegramSmsFallback = s.TelegramSmsFallback,
        }) is { IsActive: true, Sender: { } sender } ? sender
            : throw ApiException.Conflict("telegram_token_missing", "Set the Telegram Gateway token first.");

    public async Task<SmsSettingsDto> UpdateAsync(UpdateSmsSettingsRequest req, CancellationToken ct)
    {
        var s = await RowAsync(ct, tracked: true);
        if (s.Version != req.Version)
            throw ApiException.Conflict("concurrency_conflict", "Settings were changed by someone else. Reload and try again.");
        var email = Blank(req.Email);
        if (email is not null && !EmailFormat().IsMatch(email)) throw ApiException.BadRequest("invalid_email", "The e-mail has an invalid format.");
        var sender = Blank(req.SenderId);
        if (sender is not null && !SenderFormat().IsMatch(sender))
            throw ApiException.BadRequest("invalid_sender", "Sender: up to 11 Latin letters, digits, spaces, dots, dashes.");
        if (req.QuietHoursStart == req.QuietHoursEnd && req.QuietHoursStart != 0)
            throw ApiException.BadRequest("invalid_quiet_hours", "Quiet hours must start and end at different hours (0–0 switches them off).");
        var disabled = req.DisabledEvents.Where(e => SmsText.Events[e].CanDisable).Distinct().Order().Select(e => e.ToString()).ToArray();

        var changes = new List<string>();
        void Track<T>(string name, T old, T next)
        {
            if (!EqualityComparer<T>.Default.Equals(old, next)) changes.Add($"{name} {old?.ToString() ?? "—"} -> {next?.ToString() ?? "—"}");
        }
        Track("enabled", s.IsEnabled, req.IsEnabled);
        Track("email", s.Email, email);
        Track("sender", s.SenderId, sender);
        Track("registration code", s.RegistrationRequiresCode, req.RegistrationRequiresCode);
        Track("login by code", s.LoginByCodeEnabled, req.LoginByCodeEnabled);
        Track("password reset", s.PasswordResetEnabled, req.PasswordResetEnabled);
        Track("confirm phone at sign-in", s.LoginRequiresConfirmedPhone, req.LoginRequiresConfirmedPhone);
        Track("disabled events", s.DisabledEventsJson, JsonSerializer.Serialize(disabled));
        Track("expiring days", s.ExpiringSoonDays, req.ExpiringSoonDays);
        Track("reminder hour", s.ReminderHour, req.ReminderHour);
        Track("quiet start", s.QuietHoursStart, req.QuietHoursStart);
        Track("quiet end", s.QuietHoursEnd, req.QuietHoursEnd);
        Track("daily limit", s.DailyLimit, req.DailyLimit);
        Track("per phone limit", s.PerPhoneDailyLimit, req.PerPhoneDailyLimit);
        Track("price per part", s.PricePerPart, req.PricePerPart);
        Track("low balance", s.LowBalanceThreshold, req.LowBalanceThreshold);
        if (changes.Count == 0) return await GetAsync(ct);

        if (s.Email != email) ForgetToken(s);
        s.IsEnabled = req.IsEnabled;
        s.Email = email;
        s.SenderId = sender;
        s.RegistrationRequiresCode = req.RegistrationRequiresCode;
        s.LoginByCodeEnabled = req.LoginByCodeEnabled;
        s.PasswordResetEnabled = req.PasswordResetEnabled;
        s.LoginRequiresConfirmedPhone = req.LoginRequiresConfirmedPhone;
        s.DisabledEventsJson = JsonSerializer.Serialize(disabled);
        s.ExpiringSoonDays = req.ExpiringSoonDays;
        s.ReminderHour = req.ReminderHour;
        s.QuietHoursStart = req.QuietHoursStart;
        s.QuietHoursEnd = req.QuietHoursEnd;
        s.DailyLimit = req.DailyLimit;
        s.PerPhoneDailyLimit = req.PerPhoneDailyLimit;
        s.PricePerPart = req.PricePerPart;
        s.LowBalanceThreshold = req.LowBalanceThreshold;
        if (s.IsEnabled && connections.Resolve(s) is { IsActive: false } c)
            throw ApiException.Conflict(c.InactiveReason == "secret_unreadable" ? "sms_secret_unreadable" : "sms_credentials_missing",
                "Set the Eskiz e-mail and secret key before switching SMS on.");

        Touch(s);
        Audit("sms_settings_updated", string.Join("; ", changes));
        await db.SaveChangesAsync(ct);
        connections.Invalidate();
        return await GetAsync(ct);
    }

    public async Task<SmsSettingsDto> SetSecretAsync(string value, CancellationToken ct)
    {
        if (!protector.IsConfigured)
            throw new ApiException(StatusCodes.Status409Conflict, "encryption_not_configured",
                "Secrets cannot be saved: the server encryption key is not configured.");
        value = value.Trim();
        if (!SecretFormat().IsMatch(value)) throw ApiException.BadRequest("invalid_secret", "The secret key has an invalid format.");
        var s = await RowAsync(ct, tracked: true);
        var replaced = s.SecretKeyCiphertext is not null;
        s.SecretKeyCiphertext = protector.Protect(value, SmsConnectionProvider.SecretContext);
        s.SecretKeySetAt = clock.UtcNow;
        ForgetToken(s);
        Touch(s);
        Audit(replaced ? "sms_secret_replaced" : "sms_secret_set", "Eskiz secret key");
        await db.SaveChangesAsync(ct);
        connections.Invalidate();
        return await GetAsync(ct);
    }

    public async Task<SmsSettingsDto> DeleteSecretAsync(CancellationToken ct)
    {
        var s = await RowAsync(ct, tracked: true);
        if (s.SecretKeyCiphertext is null) throw ApiException.NotFound("Secret key");
        s.SecretKeyCiphertext = null;
        s.SecretKeySetAt = null;
        ForgetToken(s);
        if (s.IsEnabled && connections.Resolve(s) is { IsActive: false })
            throw ApiException.Conflict("sms_key_in_use", "Switch SMS off before removing the key in use.");
        Touch(s);
        Audit("sms_secret_removed", "Eskiz secret key");
        await db.SaveChangesAsync(ct);
        connections.Invalidate();
        return await GetAsync(ct);
    }

    /// <summary>Signs in to Eskiz with the current credentials (switched on or not), reads the account, balance and senders.</summary>
    public async Task<SmsSettingsDto> CheckAsync(CancellationToken ct)
    {
        var s = await RowAsync(ct, tracked: true);
        var provider = ProviderIgnoringSwitch(s);
        var now = clock.UtcNow;
        try
        {
            var info = await provider.CheckAsync(ct);
            var sender = connections.Resolve(Enabled(s)).SenderId ?? SmsConnectionProvider.DefaultSender;
            var senderOk = info.Senders.Count == 0 || sender == SmsConnectionProvider.DefaultSender
                           || info.Senders.Contains(sender, StringComparer.OrdinalIgnoreCase);
            var parts = new List<string> { $"Аккаунт: {info.Name ?? "—"}" };
            if (info.AccountStatus is not null) parts.Add($"статус: {info.AccountStatus}");
            if (info.Balance is { } balance) parts.Add($"баланс: {SmsText.Money(balance)}");
            if (info.Senders.Count > 0) parts.Add($"отправители: {string.Join(", ", info.Senders)}");
            if (!senderOk) parts.Add($"отправитель «{sender}» не найден в аккаунте");
            s.LastCheckAt = now;
            s.LastCheckOk = senderOk;
            s.LastCheckMessage = Cut(string.Join("; ", parts));
            if (info.Balance is not null)
            {
                s.Balance = info.Balance;
                s.BalanceCheckedAt = now;
            }
        }
        catch (SmsProviderException e)
        {
            s.LastCheckAt = now;
            s.LastCheckOk = false;
            s.LastCheckMessage = Cut($"{e.Code}: {e.Message}");
            s.LastError = s.LastCheckMessage;
            s.LastErrorAt = now;
        }
        Audit("sms_checked", s.LastCheckOk == true ? "ok" : "failed");
        await db.SaveChangesAsync(ct);
        return await GetAsync(ct);
    }

    /// <summary>Sends one SMS right away (not through the queue) and records it in the history. Costs one SMS.</summary>
    public async Task<SmsMessageDto> SendTestAsync(SmsTestRequest req, CancellationToken ct)
    {
        var s = await RowAsync(ct);
        var provider = ProviderIgnoringSwitch(s);
        var hourAgo = clock.UtcNow.AddHours(-1);
        if (await db.SmsMessages.CountAsync(m => m.Event == SmsEvent.Test && m.CreatedAt > hourAgo, ct) >= 10)
            throw new ApiException(StatusCodes.Status429TooManyRequests, "sms_test_limit", "At most 10 test messages an hour.") { RetryAfterSeconds = 600 };
        var phone = PhoneNumber.Normalize(req.Phone)!;
        var language = SmsText.NormalizeLanguage(req.Language);
        string text;
        if (req.ProviderTestText) text = language == SmsText.Uz ? SmsText.ProviderTestTexts[1] : SmsText.ProviderTestTexts[2];
        else if (!string.IsNullOrWhiteSpace(req.Text)) text = req.Text.Trim();
        else
        {
            var template = await db.SmsTemplates.AsNoTracking().SingleOrDefaultAsync(t => t.Event == SmsEvent.Test && t.Language == language, ct);
            text = SmsText.Render(template?.Text ?? SmsText.Events[SmsEvent.Test].Ru, new Dictionary<string, string?> { ["ClubName"] = club.Value.Name });
        }

        var now = clock.UtcNow;
        var message = new SmsMessage
        {
            Event = SmsEvent.Test, Category = SmsCategory.Service, Phone = phone, Language = language, Text = text,
            Parts = SmsText.Measure(text).Parts, Status = SmsStatus.Sending, Attempts = 1, NextAttemptAt = now, LastAttemptAt = now,
            CreatedByUserId = currentUser.Id,
        };
        db.SmsMessages.Add(message);
        var callback = connections.CallbackUrl(s.CallbackToken);
        var result = await provider.SendAsync(new SmsSendRequest(phone, text, callback), ct);
        switch (result.Outcome)
        {
            case SmsSendOutcome.Accepted:
                message.Status = SmsStatus.Sent;
                message.SentAt = now;
                message.ProviderRequestId = result.RequestId;
                message.ProviderStatus = result.ProviderStatus;
                break;
            case SmsSendOutcome.Unknown:
                message.Status = SmsStatus.Unknown;
                message.NextAttemptAt = now.AddMinutes(1);
                message.ErrorCode = result.ErrorCode;
                message.Error = Cut(result.Error);
                break;
            default:
                // A test is not repeated by the queue.
                message.Status = SmsStatus.Failed;
                message.ErrorCode = result.ErrorCode;
                message.Error = Cut(result.Error);
                break;
        }
        Audit("sms_test_sent", $"{SmsText.MaskPhone(phone)}: {message.Status}");
        await db.SaveChangesAsync(ct);
        return await db.SmsMessages.Where(m => m.Id == message.Id).Select(SmsService.DtoExpr(db)).SingleAsync(ct);
    }

    public async Task<PagedResult<SmsMessageDto>> MessagesAsync(SmsMessageQuery q, CancellationToken ct)
    {
        var query = db.SmsMessages.AsQueryable();
        if (q.Channel is { } channel) query = query.Where(m => m.Channel == channel);
        if (q.Status is { } status) query = query.Where(m => m.Status == status);
        if (q.Event is { } ev) query = query.Where(m => m.Event == ev);
        if (q.Category is { } category) query = query.Where(m => m.Category == category);
        if (q.UserId is { } userId) query = query.Where(m => m.UserId == userId);
        var digits = new string((q.Phone ?? "").Where(char.IsAsciiDigit).ToArray());
        if (digits.Length > 0) query = query.Where(m => m.Phone.Contains(digits));
        if (q.From is { } from)
        {
            var start = clock.StartOfDayUtc(from);
            query = query.Where(m => m.CreatedAt >= start);
        }
        if (q.To is { } to)
        {
            var end = clock.StartOfDayUtc(to.AddDays(1));
            query = query.Where(m => m.CreatedAt < end);
        }
        return await query.OrderByDescending(m => m.CreatedAt).ThenBy(m => m.Id).Select(SmsService.DtoExpr(db)).ToPagedAsync(q, ct);
    }

    public async Task<List<SmsTemplateDto>> TemplatesAsync(CancellationToken ct)
    {
        var rows = await db.SmsTemplates.AsNoTracking().ToListAsync(ct);
        return SmsText.Events.Values.SelectMany(e => SmsText.Languages.Select(lang =>
        {
            var row = rows.SingleOrDefault(r => r.Event == e.Event && r.Language == lang);
            return ToDto(e, lang, row);
        })).ToList();
    }

    public async Task<SmsTemplateDto> UpdateTemplateAsync(SmsEvent ev, string language, UpdateSmsTemplateRequest req, CancellationToken ct)
    {
        if (!SmsText.Languages.Contains(language)) throw ApiException.NotFound("Language");
        var info = SmsText.Events[ev];
        var text = req.Text.Trim();
        var unknown = SmsText.UnknownVariables(ev, text);
        if (unknown.Count > 0)
            throw ApiException.BadRequest("template_unknown_variables", $"Unknown variables: {string.Join(", ", unknown.Select(v => "{" + v + "}"))}.");
        if (info.Category == SmsCategory.Otp && !text.Contains("{Code}"))
            throw ApiException.BadRequest("template_code_missing", "A code message must contain {Code}.");

        var row = await db.SmsTemplates.SingleOrDefaultAsync(t => t.Event == ev && t.Language == language, ct);
        if (row is null) db.SmsTemplates.Add(row = new SmsTemplate { Event = ev, Language = language, Text = text });
        else if (row.Version != req.Version)
            throw ApiException.Conflict("concurrency_conflict", "The template was changed by someone else. Reload and try again.");
        var changes = new List<string>();
        if (row.Text != text) changes.Add("text");
        if (row.IsApproved != req.IsApproved) changes.Add(req.IsApproved ? "approved" : "not approved");
        row.Text = text;
        if (req.IsApproved && !row.IsApproved) row.ApprovedAt = clock.UtcNow;
        row.IsApproved = req.IsApproved;
        if (!row.IsApproved) row.ApprovedAt = null;
        row.UpdatedByUserId = currentUser.Id;
        if (changes.Count > 0 || db.Entry(row).State == EntityState.Added)
        {
            Audit("sms_template_updated", $"{ev}/{language}: {string.Join(", ", changes)}");
            await db.SaveChangesAsync(ct);
        }
        return ToDto(info, language, await db.SmsTemplates.AsNoTracking().SingleAsync(t => t.Id == row.Id, ct));
    }

    public async Task<IReadOnlyList<SmsProviderTemplate>> ProviderTemplatesAsync(CancellationToken ct)
    {
        var provider = ProviderIgnoringSwitch(await RowAsync(ct));
        try { return await provider.GetTemplatesAsync(ct); }
        catch (SmsProviderException e) { throw new ApiException(StatusCodes.Status502BadGateway, "sms_provider_error", e.Message); }
    }

    /// <summary>A message from the club to one client (AdminNotification), queued at once.</summary>
    public async Task<SmsMessageDto> SendToClientAsync(Guid clientId, string text, CancellationToken ct)
    {
        var userId = await db.ClientProfiles.Where(c => c.Id == clientId).Select(c => (Guid?)c.UserId).SingleOrDefaultAsync(ct)
                     ?? throw ApiException.NotFound("Client");
        if (!(await connections.GetAsync(ct)).IsActive) throw SmsService.SmsUnavailable();
        var message = await sms.SendTemplateAsync(SmsEvent.AdminNotification, userId,
            new Dictionary<string, string?> { ["Text"] = text.Trim() }, null, ct, currentUser.Id)
            ?? throw ApiException.Conflict("sms_not_sent", "The message was not queued: the client's account is not active or club messages are switched off.");
        Audit("sms_client_message", $"client:{clientId}");
        await db.SaveChangesAsync(ct);
        signal.Request();
        return await db.SmsMessages.Where(m => m.Id == message.Id).Select(SmsService.DtoExpr(db)).SingleAsync(ct);
    }

    /// <summary>
    /// Promotion to every active client who agreed to promotional SMS. At most <see cref="SmsOptions.MaxBroadcastRecipients"/>
    /// recipients and one mailing a day; the daily SMS limit and quiet hours apply.
    /// </summary>
    public async Task<SmsBroadcastDto> BroadcastAsync(SmsBroadcastRequest req, CancellationToken ct)
    {
        var max = options.Value.MaxBroadcastRecipients;
        var recipients = await db.SmsConsents.Where(c => c.MarketingAllowed && c.User.Status == UserStatus.Active
                                                         && c.User.Role.Name == RoleNames.Client)
            .Select(c => c.UserId).ToListAsync(ct);
        if (req.DryRun) return new SmsBroadcastDto(recipients.Count, 0, max);
        if (!(await connections.GetAsync(ct)).IsActive) throw SmsService.SmsUnavailable();
        if (recipients.Count == 0) throw ApiException.Conflict("sms_no_recipients", "No client has agreed to promotional SMS.");
        if (recipients.Count > max)
            throw ApiException.Conflict("sms_too_many_recipients", $"At most {max} recipients in one mailing.");
        var dayAgo = clock.UtcNow.AddDays(-1);
        if (await db.SmsMessages.AnyAsync(m => m.Event == SmsEvent.Marketing && m.CreatedAt > dayAgo, ct))
            throw ApiException.Conflict("sms_broadcast_too_soon", "One promotional mailing a day.");

        var id = Guid.CreateVersion7();
        var queued = 0;
        foreach (var userId in recipients)
        {
            var message = await sms.SendTemplateAsync(SmsEvent.Marketing, userId, new Dictionary<string, string?> { ["Text"] = req.Text.Trim() },
                $"broadcast:{id}:{userId}", ct, currentUser.Id);
            if (message is { Status: SmsStatus.Queued }) queued++;
        }
        Audit("sms_broadcast", $"{queued} of {recipients.Count} queued");
        await db.SaveChangesAsync(ct);
        signal.Request();
        return new SmsBroadcastDto(recipients.Count, queued, max);
    }

    public async Task<List<Integrations.AuditEntryDto>> AuditAsync(CancellationToken ct) =>
        await db.AuditLog.Where(a => a.Target == Target).OrderByDescending(a => a.CreatedAt).ThenBy(a => a.Id).Take(50)
            .Select(a => new Integrations.AuditEntryDto(a.CreatedAt, a.Action, a.Target, a.Details,
                db.Users.Where(u => u.Id == a.UserId).Select(u => u.FirstName + " " + u.LastName).FirstOrDefault()))
            .ToListAsync(ct);

    private async Task<SmsStatsDto> StatsAsync(decimal? pricePerPart, CancellationToken ct)
    {
        var today = clock.StartOfDayUtc(clock.Today);
        var month = clock.StartOfDayUtc(new DateOnly(clock.Today.Year, clock.Today.Month, 1));
        var since30 = clock.UtcNow.AddDays(-30);
        static IQueryable<SmsMessage> Charged(IQueryable<SmsMessage> q) =>
            q.Where(m => m.Status == SmsStatus.Sent || m.Status == SmsStatus.Delivered
                         || (m.Status == SmsStatus.Failed && m.ProviderRequestId != null));

        // SMS only: Telegram codes have their own counts and are not paid per SMS part.
        var sms = db.SmsMessages.Where(m => m.Channel == MessageChannel.Sms);
        var monthParts = await Charged(sms.Where(m => m.CreatedAt >= month)).SumAsync(m => (int?)m.Parts, ct) ?? 0;
        var reported = await sms.Where(m => m.CreatedAt >= month).SumAsync(m => m.Cost, ct) ?? 0;
        var byEvent = await sms.Where(m => m.CreatedAt >= since30).GroupBy(m => m.Event)
            .Select(g => new SmsEventStatDto(g.Key, g.Count(), g.Count(m => m.Status == SmsStatus.Delivered), g.Count(m => m.Status == SmsStatus.Failed)))
            .ToListAsync(ct);
        return new SmsStatsDto(await CountAsync(sms.Where(m => m.CreatedAt >= today), ct), await CountAsync(sms.Where(m => m.CreatedAt >= month), ct),
            monthParts, pricePerPart is { } price ? monthParts * price : null, reported,
            await sms.CountAsync(m => m.Status == SmsStatus.Queued, ct),
            await sms.CountAsync(m => m.Status == SmsStatus.Unknown, ct),
            byEvent.OrderByDescending(e => e.Total).ToList());
    }

    private SmsTemplateDto ToDto(SmsEventInfo e, string language, SmsTemplate? row)
    {
        var defaultText = language == SmsText.Uz ? e.Uz : e.Ru;
        var text = row?.Text ?? defaultText;
        var sample = SmsText.Render(text, Samples(language));
        var (unicode, length, parts) = SmsText.Measure(sample);
        return new SmsTemplateDto(e.Event, e.Category, language, text, defaultText, row?.IsApproved == true, row?.ApprovedAt, e.Variables,
            sample, length, parts, unicode, row?.Version ?? 0, row?.UpdatedAt ?? default);
    }

    private Dictionary<string, string?> Samples(string language) => new()
    {
        ["Name"] = language == SmsText.Uz ? "Aziza" : "Азиза", ["Code"] = "482915", ["ClubName"] = club.Value.Name,
        ["SubscriptionName"] = language == SmsText.Uz ? "Cheksiz 30 kun" : "Безлимит 30 дней", ["EndDate"] = "31.12.2026",
        ["Amount"] = "300 000", ["PaymentDate"] = "01.12.2026",
        ["Text"] = language == SmsText.Uz ? "Ertaga klub 10:00 da ochiladi." : "Завтра клуб открывается в 10:00.",
        ["Change"] = SmsText.AccountChange("password_reset_by_staff", language),
    };

    private ISmsProvider ProviderIgnoringSwitch(SmsSettings s) =>
        connections.Resolve(Enabled(s)) is { IsActive: true, Provider: { } p } ? p
            : throw ApiException.Conflict("sms_credentials_missing", "Set the Eskiz e-mail and secret key first.");

    /// <summary>A copy of the settings switched on: the check and the test work before SMS is switched on.</summary>
    private static SmsSettings Enabled(SmsSettings s) => new()
    {
        IsEnabled = true, Email = s.Email, SecretKeyCiphertext = s.SecretKeyCiphertext, SenderId = s.SenderId, CallbackToken = s.CallbackToken,
        DisabledEventsJson = s.DisabledEventsJson,
    };

    /// <summary>The settings row (created with a callback secret on first use).</summary>
    private async Task<SmsSettings> RowAsync(CancellationToken ct, bool tracked = false)
    {
        var q = tracked ? db.SmsSettings : db.SmsSettings.AsNoTracking();
        var s = await q.OrderBy(x => x.CreatedAt).FirstOrDefaultAsync(ct);
        if (s is not null) return s;
        s = NewSettings(options.Value);
        db.SmsSettings.Add(s);
        await db.SaveChangesAsync(ct);
        if (!tracked) db.Entry(s).State = EntityState.Detached;
        return s;
    }

    public static SmsSettings NewSettings(SmsOptions o) => new()
    {
        IsEnabled = o.Enabled, TelegramEnabled = o.Telegram.Enabled,
        CallbackToken = Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(24)),
    };

    /// <summary>The stored token belongs to the old credentials (the in-memory one is keyed by them and simply stops matching).</summary>
    private static void ForgetToken(SmsSettings s)
    {
        s.TokenCiphertext = null;
        s.TokenObtainedAt = null;
    }

    private void Touch(SmsSettings s)
    {
        s.ConfigChangedAt = clock.UtcNow;
        s.UpdatedByUserId = currentUser.Id;
        s.Version++;
    }

    private void Audit(string action, string details)
    {
        db.AuditLog.Add(new AuditLogEntry { UserId = currentUser.Id, Action = action, Target = Target, Details = Cut(details) });
        logger.LogInformation("SMS settings: {Action} by {UserId}", action, currentUser.Id);
    }

    private static string? Blank(string? s) => string.IsNullOrWhiteSpace(s) ? null : s.Trim();
    private static string? Cut(string? s) => s is { Length: > 480 } ? s[..480] : s;

    [GeneratedRegex(@"^[^@\s]+@[^@\s]+\.[^@\s]+$")]
    private static partial Regex EmailFormat();

    [GeneratedRegex(@"^[A-Za-z0-9][A-Za-z0-9 ._-]{0,10}$")]
    private static partial Regex SenderFormat();

    [GeneratedRegex(@"^\S{8,512}$")]
    private static partial Regex SecretFormat();

    [GeneratedRegex(@"^\S{16,512}$")]
    private static partial Regex TelegramTokenFormat();
}
