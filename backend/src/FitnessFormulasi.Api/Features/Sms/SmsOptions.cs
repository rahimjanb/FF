namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>
/// Server configuration of the SMS gateway (section "Sms"). Credentials come from the environment
/// (<c>ESKIZ_EMAIL</c>, <c>ESKIZ_SECRET_KEY</c>, <c>ESKIZ_SENDER_ID</c>, or <c>Sms__Eskiz__Email</c> and so on) or from
/// the admin panel; they are never in the repository. Values set in the admin panel win.
/// </summary>
public sealed class SmsOptions
{
    public const string Section = "Sms";

    /// <summary>Whether SMS is switched on before anyone saved the settings in the admin panel.</summary>
    public bool Enabled { get; set; }
    public EskizOptions Eskiz { get; set; } = new();
    public TelegramGatewayOptions Telegram { get; set; } = new();
    /// <summary>
    /// Public HTTPS address of this API, e.g. https://api.example.uz. Eskiz posts delivery reports to
    /// {PublicBaseUrl}/api/sms/eskiz/callback/{secret}. Empty: delivery statuses are polled instead.
    /// </summary>
    public string? PublicBaseUrl { get; set; }

    /// <summary>Runs the queue in the background. Switched off in tests, which run it explicitly.</summary>
    public bool BackgroundDispatch { get; set; } = true;
    /// <summary>The queue is checked at least this often; a new SMS wakes it at once.</summary>
    public int PollSeconds { get; set; } = 5;
    public int BatchSize { get; set; } = 20;
    /// <summary>Repeats after a temporary error (network, provider down), with exponentially growing pauses.</summary>
    public int MaxRetries { get; set; } = 3;
    /// <summary>First pause before a repeat; each next one is four times longer (30 s, 2 min, 8 min).</summary>
    public int RetryBaseSeconds { get; set; } = 30;
    /// <summary>A message still "being sent" after this long is treated as having an unknown outcome.</summary>
    public int SendingTimeoutSeconds { get; set; } = 120;
    /// <summary>Accepted messages without a delivery report are asked about after this many minutes.</summary>
    public int StatusPollMinutes { get; set; } = 10;
    /// <summary>Non-code messages not sent within this many hours (SMS off, limits) are dropped as expired.</summary>
    public int MessageLifetimeHours { get; set; } = 36;
    /// <summary>The provider balance is refreshed this often while SMS is on.</summary>
    public int BalanceRefreshMinutes { get; set; } = 60;
    /// <summary>At most this many recipients in one promotional mailing.</summary>
    public int MaxBroadcastRecipients { get; set; } = 500;

    public OtpOptions Otp { get; set; } = new();
}

public sealed class EskizOptions
{
    public string BaseUrl { get; set; } = "https://notify.eskiz.uz/api";
    public string? Email { get; set; }
    /// <summary>The password for auth/login: the secret code from the Eskiz cabinet (API section), or the password Eskiz issued.</summary>
    public string? SecretKey { get; set; }
    /// <summary>Approved alpha name, or Eskiz's default short number 4546.</summary>
    public string? SenderId { get; set; }
    public int TimeoutSeconds { get; set; } = 15;
}

/// <summary>
/// Telegram Gateway (codes in Telegram by phone number, https://core.telegram.org/gateway). The token comes from the
/// gateway account settings: TELEGRAM_GATEWAY_TOKEN (or Sms__Telegram__Token) or the admin panel, which wins.
/// </summary>
public sealed class TelegramGatewayOptions
{
    /// <summary>Whether codes in Telegram are switched on before anyone saved the settings in the admin panel.</summary>
    public bool Enabled { get; set; }
    public string BaseUrl { get; set; } = "https://gatewayapi.telegram.org";
    public string? Token { get; set; }
    public int TimeoutSeconds { get; set; } = 10;
}

/// <summary>One-time code rules. Limits count codes requested, whatever their purpose.</summary>
public sealed class OtpOptions
{
    public int LifetimeSeconds { get; set; } = 300;
    public int ResendSeconds { get; set; } = 60;
    public int MaxAttempts { get; set; } = 5;
    public int PerPhonePerHour { get; set; } = 5;
    public int PerPhonePerDay { get; set; } = 10;
    public int PerIpPerHour { get; set; } = 10;
    public int PerIpPerDay { get; set; } = 30;
    /// <summary>All codes of the club per hour: a ceiling against SMS bombing that drains the balance.</summary>
    public int GlobalPerHour { get; set; } = 300;
    /// <summary>Wrong codes for one number per hour, across codes, before checks stop for that hour.</summary>
    public int MaxFailedPerHour { get; set; } = 10;
    /// <summary>
    /// FOR TESTERS, DEVELOPMENT ONLY: six digits accepted instead of any requested code (e.g. Sms__Otp__TestCode=000000).
    /// Ignored outside Development (and the test suite's Testing environment), so it never works on the production
    /// server. A code must still be requested first; limits and lockouts apply. Empty: off.
    /// </summary>
    public string? TestCode { get; set; }
}
