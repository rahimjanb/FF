using System.Collections.Concurrent;
using System.Text.Json;
using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features.Integrations;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>
/// DEVELOPMENT ONLY. Writes the message (codes included) to the application log instead of sending it. Used when
/// ASPNETCORE_ENVIRONMENT=Development and no Eskiz credentials are set; never registered in other environments.
/// </summary>
public sealed class LogSmsProvider(ILogger logger) : ISmsProvider
{
    public string Name => "Log";
    public bool RequiresApprovedTemplates => false;

    public Task<SmsSendResult> SendAsync(SmsSendRequest request, CancellationToken ct)
    {
        logger.LogWarning("[DEV SMS — not sent] To {Phone}: {Message}", request.Phone, request.Text);
        return Task.FromResult(SmsSendResult.Accepted("log-" + Guid.NewGuid().ToString("N")[..12], "waiting"));
    }

    public Task<SmsDeliveryInfo> GetStatusAsync(string requestId, CancellationToken ct) =>
        Task.FromResult(new SmsDeliveryInfo(SmsStatus.Delivered, "DELIVRD", null, null, null));

    public Task<SmsLookupResult> FindAsync(string phone, string text, DateTimeOffset from, DateTimeOffset to, CancellationToken ct) =>
        Task.FromResult(new SmsLookupResult(false, null, null, null));

    public Task<decimal?> GetBalanceAsync(CancellationToken ct) => Task.FromResult<decimal?>(null);
    public Task<SmsAccountInfo> CheckAsync(CancellationToken ct) => Task.FromResult(new SmsAccountInfo("Development log", "log", null, []));
    public Task<IReadOnlyList<SmsProviderTemplate>> GetTemplatesAsync(CancellationToken ct) => Task.FromResult<IReadOnlyList<SmsProviderTemplate>>([]);
}

/// <summary>Where the credentials in use come from.</summary>
public enum SmsSource { None, Config, Admin, Log }

/// <summary>The admin panel's SMS rules, as of the last read.</summary>
public sealed record SmsRules(
    bool RegistrationRequiresCode, bool LoginByCode, bool PasswordReset, IReadOnlySet<SmsEvent> DisabledEvents,
    int ExpiringSoonDays, int ReminderHour, int QuietHoursStart, int QuietHoursEnd, int DailyLimit, int PerPhoneDailyLimit,
    decimal? PricePerPart, bool LoginRequiresConfirmedPhone = false)
{
    public bool IsEventEnabled(SmsEvent ev) => !SmsText.Events[ev].CanDisable || !DisabledEvents.Contains(ev);

    public bool IsQuiet(int localHour) => QuietHoursStart == QuietHoursEnd ? false
        : QuietHoursStart < QuietHoursEnd ? localHour >= QuietHoursStart && localHour < QuietHoursEnd
        : localHour >= QuietHoursStart || localHour < QuietHoursEnd;

    public static IReadOnlySet<SmsEvent> ParseDisabled(string json)
    {
        try
        {
            return (JsonSerializer.Deserialize<string[]>(json) ?? [])
                .Select(s => Enum.TryParse<SmsEvent>(s, out var e) ? e : (SmsEvent?)null).OfType<SmsEvent>().ToHashSet();
        }
        catch (JsonException) { return new HashSet<SmsEvent>(); }
    }
}

/// <summary>
/// Codes through Telegram Gateway right now. <see cref="InactiveReason"/>: disabled, token_missing, token_unreadable,
/// or null when active. <see cref="SmsFallback"/>: a code Telegram cannot take goes by SMS (when SMS is on).
/// </summary>
public sealed record TelegramConnection(bool IsActive, ITelegramCodeSender? Sender, SmsSource Source, string? InactiveReason, bool SmsFallback)
{
    public static readonly TelegramConnection Off = new(false, null, SmsSource.None, "disabled", false);
}

/// <summary>
/// The gateway that sends SMS right now (<see cref="IsActive"/>: SMS is on), and Telegram for codes.
/// <see cref="InactiveReason"/>: disabled, credentials_missing, secret_unreadable (the server encryption key changed),
/// or null when active.
/// </summary>
public sealed record SmsConnection(
    bool IsActive, ISmsProvider? Provider, SmsSource Source, string? Email, string? SenderId, string? InactiveReason, string? CallbackUrl,
    SmsRules Rules, TelegramConnection? TelegramGateway = null)
{
    public bool RequiresApprovedTemplates => Provider?.RequiresApprovedTemplates ?? true;

    public TelegramConnection Telegram => TelegramGateway ?? TelegramConnection.Off;

    /// <summary>One-time codes can be sent at all: by SMS, in Telegram, or both.</summary>
    public bool CodesAvailable => IsActive || Telegram.IsActive;

    /// <summary>Ways a code can go out now, the club's preferred first (Telegram: cheaper, and the client can switch to SMS).</summary>
    public IReadOnlyList<MessageChannel> CodeChannels
    {
        get
        {
            var channels = new List<MessageChannel>(2);
            if (Telegram.IsActive) channels.Add(MessageChannel.Telegram);
            if (IsActive) channels.Add(MessageChannel.Sms);
            return channels;
        }
    }

    /// <summary>
    /// The channel for a code: the one the client asked for when it is available, else the other one. Without a wish
    /// (older apps): SMS when it is on, so nothing changes for them.
    /// </summary>
    public MessageChannel? ChannelFor(MessageChannel? wish) => wish switch
    {
        MessageChannel.Telegram when Telegram.IsActive => MessageChannel.Telegram,
        MessageChannel.Sms when IsActive => MessageChannel.Sms,
        _ when IsActive => MessageChannel.Sms,
        _ when Telegram.IsActive => MessageChannel.Telegram,
        _ => null,
    };
}

/// <summary>
/// Resolves the SMS gateway and Telegram Gateway from the admin settings (single row) and the server configuration:
/// values from the admin panel win, the rest come from ESKIZ_EMAIL / ESKIZ_SECRET_KEY / ESKIZ_SENDER_ID and
/// TELEGRAM_GATEWAY_TOKEN. In Development, without credentials, messages go to the log. The answer is kept for a short time; a save in the admin panel clears it at once.
/// </summary>
public sealed class SmsConnectionProvider(
    IServiceScopeFactory scopes, SecretProtector protector, IHttpClientFactory http, EskizTokenStore tokens, TimeProvider time,
    IOptions<SmsOptions> options, IHostEnvironment env, ILoggerFactory logs)
{
    public const string DefaultSender = "4546";
    private const long TtlMs = 30_000;
    private readonly SemaphoreSlim _lock = new(1, 1);
    private readonly ConcurrentDictionary<string, ISmsProvider> _providers = new();
    private readonly ConcurrentDictionary<string, ITelegramCodeSender> _telegram = new();
    private (SmsConnection Connection, long Generation, long At)? _cached;
    private long _generation;

    public void Invalidate() => Interlocked.Increment(ref _generation);

    public async Task<SmsConnection> GetAsync(CancellationToken ct)
    {
        var generation = Volatile.Read(ref _generation);
        if (_cached is { } hit && hit.Generation == generation && Environment.TickCount64 - hit.At < TtlMs) return hit.Connection;
        await _lock.WaitAsync(ct);
        try
        {
            generation = Volatile.Read(ref _generation);
            if (_cached is { } again && again.Generation == generation && Environment.TickCount64 - again.At < TtlMs) return again.Connection;
            await using var scope = scopes.CreateAsyncScope();
            var db = scope.ServiceProvider.GetRequiredService<AppDbContext>();
            var row = await db.SmsSettings.AsNoTracking().OrderBy(s => s.CreatedAt).FirstOrDefaultAsync(ct) ?? new SmsSettings();
            var connection = Resolve(row);
            _cached = (connection, generation, Environment.TickCount64);
            return connection;
        }
        finally
        {
            _lock.Release();
        }
    }

    /// <summary>The decrypted secret key set in the admin panel, or null (not set, or the server key changed).</summary>
    public string? AdminSecret(SmsSettings row) =>
        row.SecretKeyCiphertext is null ? null : protector.Unprotect(row.SecretKeyCiphertext, SecretContext);

    public const string SecretContext = "sms/eskiz/secretKey";
    public const string TelegramTokenContext = "sms/telegram/token";

    /// <summary>The decrypted Telegram Gateway token set in the admin panel, or null (not set, or the server key changed).</summary>
    public string? AdminTelegramToken(SmsSettings row) =>
        row.TelegramTokenCiphertext is null ? null : protector.Unprotect(row.TelegramTokenCiphertext, TelegramTokenContext);

    /// <summary>Telegram Gateway from the admin settings and TELEGRAM_GATEWAY_TOKEN; in Development without a token, the log.</summary>
    public TelegramConnection ResolveTelegram(SmsSettings row)
    {
        var o = options.Value.Telegram;
        var adminToken = AdminTelegramToken(row);
        var token = adminToken ?? (row.TelegramTokenCiphertext is null ? Blank(o.Token) : null);
        var source = row.TelegramTokenCiphertext is not null ? SmsSource.Admin : SmsSource.Config;
        if (!row.TelegramEnabled) return new TelegramConnection(false, null, SmsSource.None, "disabled", row.TelegramSmsFallback);
        if (token is null)
        {
            if (env.IsDevelopment())
                return new TelegramConnection(true, _telegram.GetOrAdd("log", _ => new LogTelegramCodeSender(logs.CreateLogger<LogTelegramCodeSender>())),
                    SmsSource.Log, null, row.TelegramSmsFallback);
            var reason = row.TelegramTokenCiphertext is not null ? "token_unreadable" : "token_missing";
            return new TelegramConnection(false, null, source, reason, row.TelegramSmsFallback);
        }
        // Keyed by a hash of the token, so a new token gets a new client and the token itself is not kept as a key.
        var key = Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(o.BaseUrl + "\n" + token)))[..24];
        var sender = _telegram.GetOrAdd(key, _ => new TelegramGatewayClient(o.BaseUrl, token, o.TimeoutSeconds, http,
            logs.CreateLogger<TelegramGatewayClient>()));
        return new TelegramConnection(true, sender, source, null, row.TelegramSmsFallback);
    }

    public SmsConnection Resolve(SmsSettings row)
    {
        var o = options.Value;
        var rules = new SmsRules(row.RegistrationRequiresCode, row.LoginByCodeEnabled, row.PasswordResetEnabled,
            SmsRules.ParseDisabled(row.DisabledEventsJson), row.ExpiringSoonDays, row.ReminderHour, row.QuietHoursStart,
            row.QuietHoursEnd, row.DailyLimit, row.PerPhoneDailyLimit, row.PricePerPart, row.LoginRequiresConfirmedPhone);

        var email = Blank(row.Email) ?? Blank(o.Eskiz.Email);
        var adminSecret = AdminSecret(row);
        var secret = adminSecret ?? (row.SecretKeyCiphertext is null ? Blank(o.Eskiz.SecretKey) : null);
        var sender = Blank(row.SenderId) ?? Blank(o.Eskiz.SenderId) ?? DefaultSender;
        var source = Blank(row.Email) is not null || row.SecretKeyCiphertext is not null ? SmsSource.Admin : SmsSource.Config;
        var callback = CallbackUrl(row.CallbackToken);
        var telegram = ResolveTelegram(row);

        if (!row.IsEnabled) return new SmsConnection(false, null, SmsSource.None, email, sender, "disabled", null, rules, telegram);
        if (email is null || secret is null)
        {
            if (env.IsDevelopment())
                return new SmsConnection(true, _providers.GetOrAdd("log", _ => new LogSmsProvider(logs.CreateLogger<LogSmsProvider>())),
                    SmsSource.Log, null, sender, null, null, rules, telegram);
            var reason = row.SecretKeyCiphertext is not null && adminSecret is null ? "secret_unreadable" : "credentials_missing";
            return new SmsConnection(false, null, source, email, sender, reason, null, rules, telegram);
        }

        var credentials = new EskizCredentials(o.Eskiz.BaseUrl, email, secret, sender, o.Eskiz.TimeoutSeconds);
        var provider = _providers.GetOrAdd($"eskiz:{credentials.Account}:{sender}:{o.Eskiz.BaseUrl}",
            _ => new EskizSmsProvider(credentials, http, tokens, time, logs.CreateLogger<EskizSmsProvider>()));
        return new SmsConnection(true, provider, source, email, sender, null, callback, rules, telegram);
    }

    /// <summary>Delivery reports need a public HTTPS address (plain HTTP is accepted only in Development).</summary>
    public string? CallbackUrl(string? token)
    {
        var baseUrl = Blank(options.Value.PublicBaseUrl)?.TrimEnd('/');
        if (baseUrl is null || token is null || !Uri.TryCreate(baseUrl, UriKind.Absolute, out var uri)) return null;
        if (uri.Scheme != Uri.UriSchemeHttps && !(env.IsDevelopment() && uri.Scheme == Uri.UriSchemeHttp)) return null;
        return $"{baseUrl}/api/sms/eskiz/callback/{token}";
    }

    private static string? Blank(string? s) => string.IsNullOrWhiteSpace(s) ? null : s.Trim();
}
