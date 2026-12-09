using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features.Integrations;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>Wakes the SMS dispatcher at once after a message was queued.</summary>
public sealed class SmsSignal
{
    private readonly SemaphoreSlim _signal = new(0, 1);

    public void Request()
    {
        try
        {
            if (_signal.CurrentCount == 0) _signal.Release();
        }
        catch (SemaphoreFullException) { }
    }

    public Task<bool> WaitAsync(TimeSpan timeout, CancellationToken ct) => _signal.WaitAsync(timeout, ct);
}

/// <summary>
/// Encrypts the text of a code message while it waits in the queue. Uses the server encryption key when it is set;
/// otherwise a key that lives only in this process (a code queued before a restart is then dropped, and the client
/// asks for a new one).
/// </summary>
public sealed class SmsPayloadProtector(SecretProtector protector)
{
    private readonly byte[] _ephemeral = RandomNumberGenerator.GetBytes(32);

    public string Protect(string text, Guid messageId)
    {
        if (protector.IsConfigured) return protector.Protect(text, Context(messageId));
        var nonce = RandomNumberGenerator.GetBytes(12);
        var data = Encoding.UTF8.GetBytes(text);
        var cipher = new byte[data.Length];
        var tag = new byte[16];
        using (var aes = new AesGcm(_ephemeral, 16)) aes.Encrypt(nonce, data, cipher, tag, Encoding.UTF8.GetBytes(Context(messageId)));
        return "e1:" + Convert.ToBase64String([.. nonce, .. cipher, .. tag]);
    }

    public string? Unprotect(string ciphertext, Guid messageId)
    {
        if (!ciphertext.StartsWith("e1:")) return protector.Unprotect(ciphertext, Context(messageId));
        try
        {
            var raw = Convert.FromBase64String(ciphertext[3..]);
            var data = new byte[raw.Length - 28];
            using var aes = new AesGcm(_ephemeral, 16);
            aes.Decrypt(raw[..12], raw[12..^16], raw[^16..], data, Encoding.UTF8.GetBytes(Context(messageId)));
            return Encoding.UTF8.GetString(data);
        }
        catch (Exception e) when (e is CryptographicException or FormatException or ArgumentException)
        {
            return null;
        }
    }

    private static string Context(Guid messageId) => $"sms/payload/{messageId}";
}

/// <summary>Channel: SMS, or a code sent to Telegram. Cost: UZS, SMS only.</summary>
public record SmsMessageDto(
    Guid Id, SmsEvent Event, SmsCategory Category, string Phone, Guid? UserId, string? UserName, string Language, string Text, int Parts,
    SmsStatus Status, int Attempts, string? ProviderStatus, decimal? Cost, string? ErrorCode, string? Error, DateTimeOffset CreatedAt,
    DateTimeOffset NextAttemptAt, DateTimeOffset? SentAt, DateTimeOffset? DeliveredAt, MessageChannel Channel = MessageChannel.Sms);

/// <summary>A delivery report from Eskiz (JSON or form fields of the same names).</summary>
public sealed class EskizCallback
{
    public string? request_id { get; set; }
    public string? message_id { get; set; }
    public string? user_sms_id { get; set; }
    public string? country { get; set; }
    public string? phone_number { get; set; }
    public string? sms_count { get; set; }
    public string? status { get; set; }
    public string? status_date { get; set; }
}

/// <summary>
/// The one entry point for SMS in the application. Messages are added to the caller's unit of work (the caller saves),
/// so an SMS is queued exactly when the business change is committed; the dispatcher sends it in the background, with
/// retries, and a provider outage never blocks registration, a purchase or a payment.
/// <list type="bullet">
/// <item>Nothing is queued while SMS is switched off or the event is switched off in the admin panel.</item>
/// <item>A message with an <c>idempotencyKey</c> already used is not queued again (one SMS per business event).</item>
/// <item>Texts not approved by the provider are recorded as cancelled, not sent.</item>
/// <item>Reminders respect the client's choice; promotions need explicit consent.</item>
/// </list>
/// </summary>
public sealed class SmsService(
    AppDbContext db, SmsConnectionProvider connections, SmsPayloadProtector payloads, IClubClock clock, IOptions<SmsOptions> options,
    IOptions<ClubOptions> club, SmsSignal signal, ILogger<SmsService> logger)
{
    /// <summary>Events delivered regardless of quiet hours and the daily limits.</summary>
    private static bool IsUrgent(SmsEvent ev) =>
        SmsText.Events[ev].Category == SmsCategory.Otp || ev is SmsEvent.ImportantAccountNotification or SmsEvent.Test;

    /// <summary>
    /// Queues a ready text. Returns the message (possibly already cancelled with a reason), or null when nothing was
    /// queued (SMS off, event off, idempotency key used). <paramref name="secret"/>: a code inside the text; the stored
    /// text shows it masked and the real one is kept encrypted until sent.
    /// </summary>
    public async Task<SmsMessage?> SendAsync(
        SmsEvent ev, string phone, string language, string text, Guid? userId, string? idempotencyKey, CancellationToken ct,
        string? secret = null, DateTimeOffset? expiresAt = null, Guid? createdByUserId = null)
    {
        var connection = await connections.GetAsync(ct);
        if (!connection.IsActive || !connection.Rules.IsEventEnabled(ev)) return null;
        if (idempotencyKey is not null && await KeyUsedAsync(idempotencyKey, ct)) return null;

        var info = SmsText.Events[ev];
        var now = clock.UtcNow;
        var message = new SmsMessage
        {
            Event = ev, Category = info.Category, UserId = userId, Phone = phone, Language = SmsText.NormalizeLanguage(language),
            Text = secret is null ? text : SmsText.MaskCode(text, secret), Parts = SmsText.Measure(text).Parts, NextAttemptAt = now,
            ExpiresAt = expiresAt ?? now.AddHours(options.Value.MessageLifetimeHours), IdempotencyKey = idempotencyKey,
            CreatedByUserId = createdByUserId,
        };
        if (secret is not null) message.PayloadCiphertext = payloads.Protect(text, message.Id);

        if (!IsUrgent(ev))
        {
            var limit = connection.Rules.PerPhoneDailyLimit;
            if (limit > 0)
            {
                var dayStart = clock.StartOfDayUtc(clock.Today);
                var today = await db.SmsMessages.CountAsync(m => m.Phone == phone && m.Category != SmsCategory.Otp && m.CreatedAt >= dayStart
                                                                 && m.Status != SmsStatus.Cancelled, ct)
                            + db.SmsMessages.Local.Count(m => m.Phone == phone && m.Category != SmsCategory.Otp
                                                              && db.Entry(m).State == EntityState.Added && m.Status != SmsStatus.Cancelled);
                if (today >= limit) Cancel(message, "phone_daily_limit", $"No more than {limit} SMS a day to one number.");
            }
            message.NextAttemptAt = NextAllowed(now, connection.Rules);
        }
        db.SmsMessages.Add(message);
        if (message.Status == SmsStatus.Queued) signal.Request();
        return message;
    }

    /// <summary>
    /// Queues the event's template for a user, in the user's SMS language, filled with <paramref name="values"/>
    /// (Name and ClubName are added). Skips blocked and deleted accounts and clients who switched the kind of SMS off.
    /// </summary>
    public async Task<SmsMessage?> SendTemplateAsync(
        SmsEvent ev, Guid userId, IReadOnlyDictionary<string, string?> values, string? idempotencyKey, CancellationToken ct,
        Guid? createdByUserId = null)
    {
        var connection = await connections.GetAsync(ct);
        if (!connection.IsActive || !connection.Rules.IsEventEnabled(ev)) return null;
        var user = await db.Users.Where(u => u.Id == userId)
            .Select(u => new { u.Phone, u.FirstName, u.Status }).SingleOrDefaultAsync(ct);
        if (user is null || user.Status != UserStatus.Active || PhoneNumber.Normalize(user.Phone) is null) return null;
        var consent = await db.SmsConsents.AsNoTracking().SingleOrDefaultAsync(c => c.UserId == userId, ct);
        var category = SmsText.Events[ev].Category;
        if (category == SmsCategory.Transactional && consent is { RemindersAllowed: false }) return null;
        if (category == SmsCategory.Marketing && consent is not { MarketingAllowed: true }) return null;

        var all = new Dictionary<string, string?>(values) { ["Name"] = user.FirstName };
        return await SendTemplateToPhoneAsync(ev, user.Phone, consent?.Language ?? SmsText.Ru, all, userId, idempotencyKey, ct,
            createdByUserId: createdByUserId);
    }

    /// <summary>Queues the event's template for a number (e.g. a code before the account exists).</summary>
    public async Task<SmsMessage?> SendTemplateToPhoneAsync(
        SmsEvent ev, string phone, string language, IReadOnlyDictionary<string, string?> values, Guid? userId, string? idempotencyKey,
        CancellationToken ct, string? secret = null, DateTimeOffset? expiresAt = null, Guid? createdByUserId = null)
    {
        var connection = await connections.GetAsync(ct);
        if (!connection.IsActive) return null;
        language = SmsText.NormalizeLanguage(language);
        var template = await db.SmsTemplates.AsNoTracking().SingleOrDefaultAsync(t => t.Event == ev && t.Language == language, ct);
        var info = SmsText.Events[ev];
        var all = new Dictionary<string, string?>(values) { ["ClubName"] = club.Value.Name };
        var text = SmsText.Render(template?.Text ?? (language == SmsText.Uz ? info.Uz : info.Ru), all).Trim();

        var message = await SendAsync(ev, phone, language, text, userId, idempotencyKey, ct, secret, expiresAt, createdByUserId);
        if (message is not null && message.Status == SmsStatus.Queued && ev != SmsEvent.Test
            && connection.RequiresApprovedTemplates && template is not { IsApproved: true })
        {
            Cancel(message, "template_not_approved", $"The {language} text of {ev} is not marked as approved by the provider.");
            logger.LogWarning("SMS {Event} ({Language}) not sent: template not approved", ev, language);
        }
        return message;
    }

    /// <summary>
    /// After a visit was added to the unit of work (not yet saved): a welcome SMS on the client's very first visit, and
    /// a notice when it used the last visit of a limited membership. Not on every visit.
    /// </summary>
    public async Task NotifyVisitAsync(Guid clientProfileId, Guid? membershipId, CancellationToken ct)
    {
        var connection = await connections.GetAsync(ct);
        if (!connection.IsActive) return;
        var userId = await db.ClientProfiles.Where(c => c.Id == clientProfileId).Select(c => c.UserId).SingleAsync(ct);
        if (!await db.Visits.AnyAsync(v => v.ClientProfileId == clientProfileId, ct))
            await SendTemplateAsync(SmsEvent.FirstVisit, userId, new Dictionary<string, string?>(), $"client:{clientProfileId}:first-visit", ct);
        if (membershipId is not { } id) return;
        var m = await db.Memberships.Where(x => x.Id == id)
            .Select(x => new { x.VisitLimit, x.EndDate, PlanName = x.Plan.Name, Used = db.Visits.Count(v => v.MembershipId == x.Id) })
            .SingleAsync(ct);
        if (m.VisitLimit is { } limit && m.Used + 1 == limit)
            await SendTemplateAsync(SmsEvent.ImportantVisitNotification, userId,
                new Dictionary<string, string?> { ["SubscriptionName"] = m.PlanName, ["EndDate"] = SmsText.Date(m.EndDate) },
                $"membership:{id}:last-visit", ct);
    }

    /// <summary>Queues a code message to be sent at once. Throws 503 when it cannot go out (SMS off, text not approved).</summary>
    public async Task<SmsMessage> SendOtpAsync(
        SmsEvent ev, string phone, string code, string language, Guid? userId, DateTimeOffset expiresAt, CancellationToken ct)
    {
        if (SmsText.Events[ev].Category != SmsCategory.Otp) throw new ArgumentException("Not a code event.", nameof(ev));
        var message = await SendTemplateToPhoneAsync(ev, phone, language, new Dictionary<string, string?> { ["Code"] = code }, userId,
            null, ct, secret: code, expiresAt: expiresAt);
        if (message is null) throw SmsUnavailable();
        if (message.Status == SmsStatus.Cancelled)
            throw new ApiException(StatusCodes.Status503ServiceUnavailable, "sms_template_not_approved",
                "Codes cannot be sent yet: the SMS text is not approved by the provider.");
        return message;
    }

    /// <summary>
    /// Queues a code to be sent at once through Telegram Gateway. Telegram writes its own text around the code, so the
    /// history shows a description with the code masked; the code itself is kept encrypted until it is sent. Throws
    /// 503 when Telegram is off.
    /// </summary>
    public async Task<SmsMessage> SendTelegramOtpAsync(
        SmsEvent ev, string phone, string code, string language, Guid? userId, DateTimeOffset expiresAt, CancellationToken ct)
    {
        if (SmsText.Events[ev].Category != SmsCategory.Otp) throw new ArgumentException("Not a code event.", nameof(ev));
        var connection = await connections.GetAsync(ct);
        if (!connection.Telegram.IsActive) throw SmsUnavailable();
        var now = clock.UtcNow;
        var message = new SmsMessage
        {
            Channel = MessageChannel.Telegram, Event = ev, Category = SmsCategory.Otp, UserId = userId, Phone = phone,
            Language = SmsText.NormalizeLanguage(language), Text = TelegramText(SmsText.NormalizeLanguage(language)), Parts = 0,
            NextAttemptAt = now, ExpiresAt = expiresAt,
        };
        message.PayloadCiphertext = payloads.Protect(code, message.Id);
        db.SmsMessages.Add(message);
        signal.Request();
        return message;
    }

    /// <summary>What the history shows for a code sent to Telegram (Telegram's own message contains the code).</summary>
    public static string TelegramText(string language) =>
        language == SmsText.Uz ? "Telegram orqali tasdiqlash kodi: ******" : "Код подтверждения в Telegram: ******";

    public static ApiException SmsUnavailable() =>
        new(StatusCodes.Status503ServiceUnavailable, "sms_not_configured", "SMS is not available.");

    /// <summary>A message with its current status; <paramref name="refresh"/> asks the provider first when it is not final.</summary>
    public async Task<SmsMessageDto> GetMessageStatusAsync(Guid id, bool refresh, CancellationToken ct)
    {
        var message = await db.SmsMessages.SingleOrDefaultAsync(m => m.Id == id, ct) ?? throw ApiException.NotFound("SMS");
        if (refresh && message.Status == SmsStatus.Sent && message.ProviderRequestId is not null)
        {
            var connection = await connections.GetAsync(ct);
            Func<string, CancellationToken, Task<SmsDeliveryInfo>>? status = message.Channel == MessageChannel.Telegram
                ? connection.Telegram.Sender is { } telegram ? telegram.GetStatusAsync : null
                : connection.Provider is { } provider ? provider.GetStatusAsync : null;
            if (status is not null)
            {
                try
                {
                    Apply(message, await status(message.ProviderRequestId, ct), clock.UtcNow);
                    await db.SaveChangesAsync(ct);
                }
                catch (SmsProviderException e)
                {
                    throw new ApiException(StatusCodes.Status502BadGateway, "sms_provider_error", e.Message);
                }
            }
        }
        return await db.SmsMessages.Where(m => m.Id == id).Select(DtoExpr(db)).SingleAsync(ct);
    }

    /// <summary>
    /// Applies a delivery report. Only a message this server sent to exactly that number is changed; anything else is
    /// ignored (returns false). A report never turns a delivered message back into an undelivered one.
    /// </summary>
    public async Task<bool> ProcessCallbackAsync(EskizCallback report, CancellationToken ct)
    {
        var requestId = report.request_id?.Trim();
        var messageId = report.message_id?.Trim();
        if (string.IsNullOrEmpty(requestId) && string.IsNullOrEmpty(messageId)) return false;
        var sms = db.SmsMessages.Where(m => m.Channel == MessageChannel.Sms);
        var message = !string.IsNullOrEmpty(requestId)
            ? await sms.FirstOrDefaultAsync(m => m.ProviderRequestId == requestId, ct)
            : await sms.FirstOrDefaultAsync(m => m.ProviderMessageId == messageId, ct);
        if (message is null) return false;
        var digits = new string((report.phone_number ?? "").Where(char.IsAsciiDigit).ToArray());
        if (digits.Length > 0 && digits != message.Phone.TrimStart('+')) return false;

        var status = EskizSmsProvider.MapDeliveryReport(report.status);
        var parts = int.TryParse(report.sms_count, NumberStyles.Integer, CultureInfo.InvariantCulture, out var n) ? n : (int?)null;
        Apply(message, new SmsDeliveryInfo(status, report.status?.Trim().ToUpperInvariant(), messageId, null, parts),
            ParseDate(report.status_date) ?? clock.UtcNow);
        await db.SaveChangesAsync(ct);
        return true;
    }

    /// <summary>Updates a message from the provider's view of it.</summary>
    public static void Apply(SmsMessage m, SmsDeliveryInfo info, DateTimeOffset at)
    {
        m.ProviderStatus = info.ProviderStatus ?? m.ProviderStatus;
        if (!string.IsNullOrEmpty(info.MessageId)) m.ProviderMessageId = info.MessageId;
        if (info.Cost is { } cost) m.Cost = cost;
        if (info.Parts is > 0) m.Parts = info.Parts.Value;
        m.StatusCheckedAt = at;
        switch (info.Status)
        {
            case SmsStatus.Delivered:
                m.Status = SmsStatus.Delivered;
                m.DeliveredAt ??= at;
                m.ErrorCode = null;
                m.Error = null;
                break;
            case SmsStatus.Failed when m.Status != SmsStatus.Delivered:
                m.Status = SmsStatus.Failed;
                m.ErrorCode = "undelivered";
                m.Error = $"The operator reported {info.ProviderStatus}.";
                break;
            case SmsStatus.Sent when m.Status is SmsStatus.Sending or SmsStatus.Unknown or SmsStatus.Queued:
                m.Status = SmsStatus.Sent;
                m.SentAt ??= at;
                break;
        }
        if (m.Status is SmsStatus.Delivered or SmsStatus.Failed) m.PayloadCiphertext = null;
    }

    public static void Cancel(SmsMessage m, string code, string reason)
    {
        m.Status = SmsStatus.Cancelled;
        m.ErrorCode = code;
        m.Error = reason;
        m.PayloadCiphertext = null;
    }

    /// <summary>The first moment outside the quiet hours (club time), or <paramref name="now"/> if it is not quiet.</summary>
    public DateTimeOffset NextAllowed(DateTimeOffset now, SmsRules rules)
    {
        var local = TimeZoneInfo.ConvertTime(now, clock.TimeZone);
        if (!rules.IsQuiet(local.Hour)) return now;
        var day = DateOnly.FromDateTime(local.DateTime);
        if (local.Hour >= rules.QuietHoursEnd) day = day.AddDays(1);
        return clock.StartOfDayUtc(day).AddHours(rules.QuietHoursEnd);
    }

    private async Task<bool> KeyUsedAsync(string key, CancellationToken ct) =>
        db.SmsMessages.Local.Any(m => m.IdempotencyKey == key) || await db.SmsMessages.AnyAsync(m => m.IdempotencyKey == key, ct);

    /// <summary>Eskiz reports times in Tashkent time (UTC+5, no daylight saving).</summary>
    private static DateTimeOffset? ParseDate(string? s) =>
        DateTime.TryParseExact(s, "yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var local)
            ? new DateTimeOffset(local, TimeSpan.FromHours(5)).ToUniversalTime()
            : null;

    public static System.Linq.Expressions.Expression<Func<SmsMessage, SmsMessageDto>> DtoExpr(AppDbContext db) => m => new SmsMessageDto(
        m.Id, m.Event, m.Category, m.Phone, m.UserId,
        db.Users.Where(u => u.Id == m.UserId).Select(u => u.FirstName + " " + u.LastName).FirstOrDefault(),
        m.Language, m.Text, m.Parts, m.Status, m.Attempts, m.ProviderStatus, m.Cost, m.ErrorCode, m.Error, m.CreatedAt, m.NextAttemptAt,
        m.SentAt, m.DeliveredAt, m.Channel);
}
