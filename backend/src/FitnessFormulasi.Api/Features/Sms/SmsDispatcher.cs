using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>
/// Sends the queue. One pass:
/// <list type="number">
/// <item>Messages left "Sending" by a crashed pass become "Unknown"; queued ones past their deadline expire.</item>
/// <item>Unknown outcomes are looked up at the provider: found means sent (no repeat); not found means it is safe to
/// send again; when the provider cannot be asked the message waits, and after five tries it fails without a repeat.</item>
/// <item>Due messages are claimed (FOR UPDATE SKIP LOCKED, codes first) and sent. Temporary errors are repeated up to
/// <see cref="SmsOptions.MaxRetries"/> times with growing pauses; a refusal fails the message.</item>
/// <item>Accepted messages without a delivery report are asked about; the balance is refreshed now and then.</item>
/// </list>
/// Codes for Telegram go through the same queue to Telegram Gateway. When Telegram cannot take one (the number is not on
/// Telegram, an error) and the club allows it, the same code is queued by SMS at once; otherwise temporary errors are
/// repeated like SMS. A repeat of a Telegram code is harmless (same code), so an unknown outcome is simply repeated.
/// "Sent" means the provider accepted the message; only "Delivered" means the phone received it.
/// </summary>
public sealed class SmsDispatcher(
    AppDbContext db, SmsConnectionProvider connections, SmsService sms, SmsPayloadProtector payloads, IClubClock clock,
    IOptions<SmsOptions> options, ILogger<SmsDispatcher> logger)
{
    private const int MaxReconciliations = 5;

    public async Task<int> RunOnceAsync(CancellationToken ct)
    {
        var now = clock.UtcNow;
        await db.SmsMessages.Where(m => m.Status == SmsStatus.Sending && m.LockedUntil < now && m.Channel == MessageChannel.Sms)
            .ExecuteUpdateAsync(s => s
            .SetProperty(m => m.Status, SmsStatus.Unknown).SetProperty(m => m.LockedUntil, (DateTimeOffset?)null)
            .SetProperty(m => m.NextAttemptAt, now).SetProperty(m => m.UpdatedAt, now), ct);
        // A Telegram code left "Sending" is sent again: the same code twice does no harm.
        await db.SmsMessages.Where(m => m.Status == SmsStatus.Sending && m.LockedUntil < now && m.Channel == MessageChannel.Telegram)
            .ExecuteUpdateAsync(s => s
            .SetProperty(m => m.Status, SmsStatus.Queued).SetProperty(m => m.LockedUntil, (DateTimeOffset?)null)
            .SetProperty(m => m.NextAttemptAt, now).SetProperty(m => m.UpdatedAt, now), ct);
        await db.SmsMessages.Where(m => m.Status == SmsStatus.Queued && m.ExpiresAt < now).ExecuteUpdateAsync(s => s
            .SetProperty(m => m.Status, SmsStatus.Expired).SetProperty(m => m.PayloadCiphertext, (string?)null)
            .SetProperty(m => m.ErrorCode, "expired").SetProperty(m => m.Error, "Not sent in time.")
            .SetProperty(m => m.UpdatedAt, now), ct);

        var connection = await connections.GetAsync(ct);
        var provider = connection.IsActive ? connection.Provider : null;
        var telegram = connection.Telegram.IsActive ? connection.Telegram.Sender : null;
        if (provider is null && telegram is null) return 0;
        var done = 0;
        if (provider is not null) done += await ReconcileAsync(provider, now, ct);
        done += await SendDueAsync(provider, telegram, connection, now, ct);
        if (provider is not null) done += await PollStatusesAsync(provider, now, ct);
        if (telegram is not null) done += await PollTelegramAsync(telegram, now, ct);
        if (provider is not null) await RefreshBalanceAsync(provider, now, ct);
        return done;
    }

    private async Task<int> SendDueAsync(
        ISmsProvider? provider, ITelegramCodeSender? telegram, SmsConnection connection, DateTimeOffset now, CancellationToken ct)
    {
        var o = options.Value;
        var rules = connection.Rules;
        var dayStart = clock.StartOfDayUtc(clock.Today);
        var quota = rules.DailyLimit <= 0 ? int.MaxValue
            : rules.DailyLimit - await db.SmsMessages.CountAsync(m => m.LastAttemptAt >= dayStart && m.Attempts > 0
                                                                      && m.Category != SmsCategory.Otp && m.Event != SmsEvent.ImportantAccountNotification
                                                                      && m.Event != SmsEvent.Test, ct);

        List<SmsMessage> claimed;
        await using (var tx = await db.Database.BeginTransactionAsync(ct))
        {
            // Only messages whose channel is on: SMS wait while SMS is off, Telegram codes while Telegram is off.
            var smsOn = provider is not null;
            var telegramOn = telegram is not null;
            var batch = await db.SmsMessages.FromSql($"""
                SELECT * FROM "SmsMessages" WHERE "Status" = 'Queued' AND "NextAttemptAt" <= {now}
                AND (("Channel" = 'Sms' AND {smsOn}) OR ("Channel" = 'Telegram' AND {telegramOn}))
                ORDER BY CASE WHEN "Category" = 'Otp' THEN 0 ELSE 1 END, "NextAttemptAt" LIMIT {o.BatchSize} FOR UPDATE SKIP LOCKED
                """).ToListAsync(ct);
            claimed = [];
            foreach (var m in batch)
            {
                var limited = m.Category != SmsCategory.Otp && m.Event is not (SmsEvent.ImportantAccountNotification or SmsEvent.Test);
                if (limited && quota <= 0)
                {
                    // Over the daily limit: tomorrow, after the quiet hours.
                    m.NextAttemptAt = sms.NextAllowed(clock.StartOfDayUtc(clock.Today.AddDays(1)), rules);
                    continue;
                }
                if (limited) quota--;
                m.Status = SmsStatus.Sending;
                m.LockedUntil = now.AddSeconds(o.SendingTimeoutSeconds);
                m.LastAttemptAt = now;
                m.Attempts++;
                claimed.Add(m);
            }
            await db.SaveChangesAsync(ct);
            await tx.CommitAsync(ct);
        }

        foreach (var m in claimed)
        {
            var text = m.PayloadCiphertext is null ? m.Text : payloads.Unprotect(m.PayloadCiphertext, m.Id);
            if (text is null)
            {
                m.Status = SmsStatus.Failed;
                m.ErrorCode = "payload_lost";
                m.Error = "The code text could not be read after a restart; the client must ask for a new code.";
                m.LockedUntil = null;
                await db.SaveChangesAsync(ct);
                continue;
            }
            if (m.Channel == MessageChannel.Telegram)
            {
                await SendTelegramAsync(telegram!, m, text, connection, ct);
                continue;
            }
            SmsSendResult result;
            try { result = await provider!.SendAsync(new SmsSendRequest(m.Phone, text, connection.CallbackUrl), ct); }
            catch (Exception e) when (e is not OperationCanceledException)
            {
                logger.LogError(e, "SMS provider call failed");
                result = SmsSendResult.Fail(SmsSendOutcome.Unknown, "provider_exception", "Unexpected error while sending.");
            }
            await ApplySendAsync(m, result, clock.UtcNow, ct);
        }
        return claimed.Count;
    }

    /// <summary>
    /// One code to Telegram. Accepted: done (delivery is asked about later). Otherwise, when the club allows it and SMS
    /// is on, the same code goes by SMS right away; without that, temporary errors are repeated like SMS.
    /// </summary>
    private async Task SendTelegramAsync(ITelegramCodeSender telegram, SmsMessage m, string code, SmsConnection connection, CancellationToken ct)
    {
        var o = options.Value;
        var start = clock.UtcNow;
        var ttl = m.ExpiresAt is { } expires ? (int)Math.Ceiling((expires - start).TotalSeconds) : 300;
        SmsSendResult r;
        try { r = await telegram.SendCodeAsync(new TelegramCodeRequest(m.Phone, code, ttl, m.Id.ToString("N")), ct); }
        catch (Exception e) when (e is not OperationCanceledException)
        {
            logger.LogError(e, "Telegram Gateway call failed");
            r = SmsSendResult.Fail(SmsSendOutcome.Transient, "provider_exception", "Unexpected error while sending.");
        }
        var now = clock.UtcNow;
        m.LockedUntil = null;
        if (r.Outcome == SmsSendOutcome.Accepted)
        {
            m.Status = SmsStatus.Sent;
            m.SentAt = now;
            m.ProviderRequestId = r.RequestId;
            m.ProviderStatus = r.ProviderStatus;
            m.ErrorCode = null;
            m.Error = null;
            m.PayloadCiphertext = null;
            logger.LogInformation("Code {Id} ({Event}) to {Phone} accepted by Telegram", m.Id, m.Event, SmsText.MaskPhone(m.Phone));
            if (r.Balance is { } balance)
                await db.SmsSettings.ExecuteUpdateAsync(s => s
                    .SetProperty(x => x.TelegramBalance, balance).SetProperty(x => x.TelegramBalanceAt, now), ct);
            await db.SaveChangesAsync(ct);
            return;
        }

        m.ErrorCode = r.ErrorCode;
        m.Error = Trim(r.Error);
        await RecordTelegramErrorAsync(r.ErrorCode, r.Error, now, ct);
        var alive = m.ExpiresAt is null || m.ExpiresAt > now;
        if (alive && connection.Telegram.SmsFallback && connection.IsActive)
        {
            m.Status = SmsStatus.Failed;
            m.PayloadCiphertext = null;
            m.Error = Trim($"{r.Error} The code was sent by SMS instead.");
            var fallback = await sms.SendTemplateToPhoneAsync(m.Event, m.Phone, m.Language, new Dictionary<string, string?> { ["Code"] = code },
                m.UserId, $"telegram-fallback:{m.Id}", ct, secret: code, expiresAt: m.ExpiresAt);
            logger.LogWarning("Code {Id} to {Phone}: Telegram refused ({Code}); {Fallback}", m.Id, SmsText.MaskPhone(m.Phone), r.ErrorCode,
                fallback is { Status: SmsStatus.Queued } ? "sent by SMS instead" : "the SMS could not be queued");
            await db.SaveChangesAsync(ct);
            return;
        }

        var next = now.AddSeconds(o.RetryBaseSeconds * Math.Pow(4, Math.Max(0, m.Attempts - 1)));
        if (r.Outcome != SmsSendOutcome.Rejected && m.Attempts <= o.MaxRetries && (m.ExpiresAt is null || next < m.ExpiresAt))
        {
            m.Status = SmsStatus.Queued;
            m.NextAttemptAt = next;
        }
        else
        {
            m.Status = SmsStatus.Failed;
            m.PayloadCiphertext = null;
        }
        logger.LogWarning("Code {Id} to {Phone}: Telegram error {Code}, attempt {Attempt}", m.Id, SmsText.MaskPhone(m.Phone), r.ErrorCode, m.Attempts);
        await db.SaveChangesAsync(ct);
    }

    /// <summary>Telegram codes accepted a minute ago or more: asked about every few minutes during a day.</summary>
    private async Task<int> PollTelegramAsync(ITelegramCodeSender telegram, DateTimeOffset now, CancellationToken ct)
    {
        var sentBefore = now.AddMinutes(-1);
        var oldest = now.AddHours(-24);
        var checkedBefore = now.AddMinutes(-5);
        var pending = await db.SmsMessages
            .Where(m => m.Channel == MessageChannel.Telegram && m.Status == SmsStatus.Sent && m.ProviderRequestId != null
                        && m.SentAt <= sentBefore && m.SentAt >= oldest && (m.StatusCheckedAt == null || m.StatusCheckedAt <= checkedBefore))
            .OrderBy(m => m.SentAt).Take(options.Value.BatchSize).ToListAsync(ct);
        foreach (var m in pending)
        {
            try
            {
                SmsService.Apply(m, await telegram.GetStatusAsync(m.ProviderRequestId!, ct), now);
            }
            catch (SmsProviderException e)
            {
                m.StatusCheckedAt = now;
                await RecordTelegramErrorAsync(e.Code, e.Message, now, ct);
            }
            await db.SaveChangesAsync(ct);
        }
        return pending.Count;
    }

    private async Task RecordTelegramErrorAsync(string? code, string? message, DateTimeOffset now, CancellationToken ct)
    {
        var text = Trim($"{code}: {message}");
        await db.SmsSettings.ExecuteUpdateAsync(s => s.SetProperty(x => x.TelegramError, text).SetProperty(x => x.TelegramErrorAt, now), ct);
    }

    private async Task ApplySendAsync(SmsMessage m, SmsSendResult r, DateTimeOffset now, CancellationToken ct)
    {
        var o = options.Value;
        m.LockedUntil = null;
        switch (r.Outcome)
        {
            case SmsSendOutcome.Accepted:
                m.Status = SmsStatus.Sent;
                m.SentAt = now;
                m.ProviderRequestId = r.RequestId;
                m.ProviderStatus = r.ProviderStatus;
                m.ErrorCode = null;
                m.Error = null;
                m.PayloadCiphertext = null;
                logger.LogInformation("SMS {Id} ({Event}) to {Phone} accepted by the provider", m.Id, m.Event, SmsText.MaskPhone(m.Phone));
                break;
            case SmsSendOutcome.Rejected:
                m.Status = SmsStatus.Failed;
                m.ErrorCode = r.ErrorCode;
                m.Error = Trim(r.Error);
                m.PayloadCiphertext = null;
                logger.LogWarning("SMS {Id} ({Event}) to {Phone} rejected: {Code}", m.Id, m.Event, SmsText.MaskPhone(m.Phone), r.ErrorCode);
                await RecordErrorAsync(r.ErrorCode, r.Error, now, ct);
                break;
            case SmsSendOutcome.Transient:
                m.ErrorCode = r.ErrorCode;
                m.Error = Trim(r.Error);
                var next = now.AddSeconds(o.RetryBaseSeconds * Math.Pow(4, Math.Max(0, m.Attempts - 1)));
                if (m.Attempts <= o.MaxRetries && (m.ExpiresAt is null || next < m.ExpiresAt))
                {
                    m.Status = SmsStatus.Queued;
                    m.NextAttemptAt = next;
                }
                else
                {
                    m.Status = SmsStatus.Failed;
                    m.PayloadCiphertext = null;
                }
                logger.LogWarning("SMS {Id} ({Event}) to {Phone}: temporary error {Code}, attempt {Attempt}", m.Id, m.Event,
                    SmsText.MaskPhone(m.Phone), r.ErrorCode, m.Attempts);
                await RecordErrorAsync(r.ErrorCode, r.Error, now, ct);
                break;
            case SmsSendOutcome.Unknown:
                // Never repeated blindly: the provider is asked first (ReconcileAsync).
                m.Status = SmsStatus.Unknown;
                m.ErrorCode = r.ErrorCode;
                m.Error = Trim(r.Error);
                m.NextAttemptAt = now.AddMinutes(1);
                logger.LogWarning("SMS {Id} ({Event}) to {Phone}: outcome unknown ({Code})", m.Id, m.Event, SmsText.MaskPhone(m.Phone), r.ErrorCode);
                await RecordErrorAsync(r.ErrorCode, r.Error, now, ct);
                break;
        }
        await db.SaveChangesAsync(ct);
    }

    private async Task<int> ReconcileAsync(ISmsProvider provider, DateTimeOffset now, CancellationToken ct)
    {
        var o = options.Value;
        var unknown = await db.SmsMessages.Where(m => m.Status == SmsStatus.Unknown && m.NextAttemptAt <= now && m.Channel == MessageChannel.Sms)
            .OrderBy(m => m.NextAttemptAt).Take(o.BatchSize).ToListAsync(ct);
        foreach (var m in unknown)
        {
            var text = m.PayloadCiphertext is null ? m.Text : payloads.Unprotect(m.PayloadCiphertext, m.Id);
            if (text is null)
            {
                Fail(m, "unknown_outcome", "The outcome could not be checked; not repeated.");
                await db.SaveChangesAsync(ct);
                continue;
            }
            try
            {
                var found = await provider.FindAsync(m.Phone, text, (m.LastAttemptAt ?? m.CreatedAt).AddMinutes(-1), now, ct);
                if (found.Found)
                {
                    m.Status = SmsStatus.Sent;
                    m.SentAt = m.LastAttemptAt ?? now;
                    m.ProviderRequestId = found.RequestId ?? m.ProviderRequestId;
                    m.ProviderMessageId = found.MessageId ?? m.ProviderMessageId;
                    m.ProviderStatus = found.ProviderStatus;
                    m.ErrorCode = null;
                    m.Error = null;
                    m.PayloadCiphertext = null;
                    logger.LogInformation("SMS {Id}: the provider had accepted it; not repeated", m.Id);
                }
                else if (m.ExpiresAt is { } expires && expires <= now)
                {
                    m.Status = SmsStatus.Expired;
                    m.PayloadCiphertext = null;
                }
                else if (m.Attempts <= o.MaxRetries)
                {
                    m.Status = SmsStatus.Queued; // not at the provider: safe to send again
                    m.NextAttemptAt = now;
                }
                else
                {
                    Fail(m, m.ErrorCode ?? "unknown_outcome", m.Error);
                }
            }
            catch (SmsProviderException e)
            {
                m.Reconciliations++;
                if (m.Reconciliations >= MaxReconciliations) Fail(m, "unknown_outcome", "The provider could not be asked whether it was sent; not repeated.");
                else m.NextAttemptAt = now.AddMinutes(Math.Pow(2, m.Reconciliations));
                await RecordErrorAsync(e.Code, e.Message, now, ct);
            }
            await db.SaveChangesAsync(ct);
        }
        return unknown.Count;
    }

    private async Task<int> PollStatusesAsync(ISmsProvider provider, DateTimeOffset now, CancellationToken ct)
    {
        var o = options.Value;
        var sentBefore = now.AddMinutes(-o.StatusPollMinutes);
        var oldest = now.AddHours(-48);
        var checkedBefore = now.AddMinutes(-30);
        var pending = await db.SmsMessages
            .Where(m => m.Channel == MessageChannel.Sms && m.Status == SmsStatus.Sent && m.ProviderRequestId != null && m.SentAt <= sentBefore
                        && m.SentAt >= oldest
                        && (m.StatusCheckedAt == null || m.StatusCheckedAt <= checkedBefore))
            .OrderBy(m => m.SentAt).Take(o.BatchSize).ToListAsync(ct);
        foreach (var m in pending)
        {
            try
            {
                SmsService.Apply(m, await provider.GetStatusAsync(m.ProviderRequestId!, ct), now);
            }
            catch (SmsProviderException e)
            {
                m.StatusCheckedAt = now;
                await RecordErrorAsync(e.Code, e.Message, now, ct);
            }
            await db.SaveChangesAsync(ct);
        }
        return pending.Count;
    }

    private async Task RefreshBalanceAsync(ISmsProvider provider, DateTimeOffset now, CancellationToken ct)
    {
        var due = now.AddMinutes(-options.Value.BalanceRefreshMinutes);
        if (await db.SmsSettings.AnyAsync(s => s.BalanceCheckedAt != null && s.BalanceCheckedAt > due, ct)) return;
        try
        {
            var balance = await provider.GetBalanceAsync(ct);
            await db.SmsSettings.ExecuteUpdateAsync(s => s
                .SetProperty(x => x.Balance, balance).SetProperty(x => x.BalanceCheckedAt, now), ct);
        }
        catch (SmsProviderException e)
        {
            await db.SmsSettings.ExecuteUpdateAsync(s => s.SetProperty(x => x.BalanceCheckedAt, now), ct);
            await RecordErrorAsync(e.Code, e.Message, now, ct);
        }
    }

    private async Task RecordErrorAsync(string? code, string? message, DateTimeOffset now, CancellationToken ct)
    {
        var text = Trim($"{code}: {message}");
        await db.SmsSettings.ExecuteUpdateAsync(s => s.SetProperty(x => x.LastError, text).SetProperty(x => x.LastErrorAt, now), ct);
    }

    private static void Fail(SmsMessage m, string code, string? error)
    {
        m.Status = SmsStatus.Failed;
        m.ErrorCode = code;
        m.Error = Trim(error);
        m.PayloadCiphertext = null;
    }

    private static string? Trim(string? s) => s is { Length: > 480 } ? s[..480] : s;
}

/// <summary>
/// Runs the SMS queue in the background (woken at once by a new message, otherwise every few seconds) and the
/// membership reminders every ten minutes.
/// </summary>
public sealed class SmsWorker(IServiceScopeFactory scopes, SmsSignal signal, IOptions<SmsOptions> options, ILogger<SmsWorker> logger)
    : BackgroundService
{
    private static readonly TimeSpan ReminderInterval = TimeSpan.FromMinutes(10);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!options.Value.BackgroundDispatch) return;
        var poll = TimeSpan.FromSeconds(Math.Max(1, options.Value.PollSeconds));
        var nextReminders = DateTimeOffset.MinValue;
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await using var scope = scopes.CreateAsyncScope();
                await scope.ServiceProvider.GetRequiredService<SmsDispatcher>().RunOnceAsync(stoppingToken);
                if (DateTimeOffset.UtcNow >= nextReminders)
                {
                    nextReminders = DateTimeOffset.UtcNow + ReminderInterval;
                    await scope.ServiceProvider.GetRequiredService<SmsReminderService>().RunAsync(stoppingToken);
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { return; }
            catch (Exception e)
            {
                logger.LogError(e, "SMS queue pass failed");
            }

            try
            {
                // A message queued inside a transaction becomes visible when it commits: a short pause after the signal.
                if (await signal.WaitAsync(poll, stoppingToken)) await Task.Delay(300, stoppingToken);
            }
            catch (OperationCanceledException) { return; }
        }
    }
}
