namespace FitnessFormulasi.Api.Domain;

/// <summary>
/// What an SMS is about. Every SMS the club sends has one; the template, the switch in the admin panel and the
/// statistics are kept per event.
/// </summary>
public enum SmsEvent
{
    // One-time codes.
    RegistrationOtp, LoginOtp, PasswordResetOtp, PhoneChangeOtp, PhoneConfirmationOtp,
    // Memberships.
    SubscriptionPurchased, SubscriptionExpiringSoon, SubscriptionExpiresTomorrow, SubscriptionExpired, SubscriptionRenewed,
    SubscriptionFrozen, SubscriptionUnfrozen,
    // Online payments (Click, Payme). Sent only after the payment is confirmed on the server.
    PaymentSucceeded, PaymentFailed, PaymentRefunded, RecurringPaymentSucceeded, RecurringPaymentFailed,
    // Visits.
    FirstVisit, ImportantVisitNotification,
    // Messages from the club and about the account.
    AdminNotification, ImportantAccountNotification,
    /// <summary>Promotional message; only to clients who agreed to receive them.</summary>
    Marketing,
    /// <summary>Test message from the admin panel.</summary>
    Test,
}

/// <summary>
/// Otp: codes (never delayed, never stored in plain text). Transactional: memberships, payments, visits.
/// Service: messages from staff and about the account. Marketing: promotions, only with consent.
/// </summary>
public enum SmsCategory { Otp, Transactional, Service, Marketing }

/// <summary>
/// Queued: waits in the queue. Sending: handed to the provider right now. Unknown: the request may or may not have
/// reached the provider (timeout); it is checked with the provider before any new attempt. Sent: the provider accepted
/// it (not yet delivered). Delivered: the operator confirmed delivery. Failed: rejected or undelivered. Cancelled: not
/// sent on purpose (limits, consent, unapproved template). Expired: too late to send (e.g. a code that has expired).
/// </summary>
public enum SmsStatus { Queued, Sending, Unknown, Sent, Delivered, Failed, Cancelled, Expired }

/// <summary>
/// How a message reaches the phone. Sms: through the SMS gateway (Eskiz). Telegram: a one-time code through Telegram
/// Gateway (only codes; Telegram writes its own text around the code).
/// </summary>
public enum MessageChannel { Sms, Telegram }

/// <summary>
/// One SMS: the queue entry (outbox) and its history. It is written in the same transaction as the business change
/// that caused it, and the background dispatcher sends it.
/// </summary>
public class SmsMessage : Entity
{
    /// <summary>SMS, or a code sent through Telegram Gateway (its encrypted payload is then the code alone).</summary>
    public MessageChannel Channel { get; set; } = MessageChannel.Sms;
    public SmsEvent Event { get; set; }
    public SmsCategory Category { get; set; }
    public Guid? UserId { get; set; }
    /// <summary>E.164, e.g. +998901234567.</summary>
    public required string Phone { get; set; }
    /// <summary>"ru" or "uz".</summary>
    public required string Language { get; set; }
    /// <summary>Text as shown in the admin panel. For codes the digits are masked; the real text is in <see cref="PayloadCiphertext"/>.</summary>
    public required string Text { get; set; }
    /// <summary>Encrypted text of a code message until it is final; then cleared.</summary>
    public string? PayloadCiphertext { get; set; }
    /// <summary>SMS parts the text takes (70/67 characters for Cyrillic, 160/153 for Latin).</summary>
    public int Parts { get; set; } = 1;
    public SmsStatus Status { get; set; } = SmsStatus.Queued;
    /// <summary>Send attempts made so far (including one whose outcome is unknown).</summary>
    public int Attempts { get; set; }
    public DateTimeOffset NextAttemptAt { get; set; }
    /// <summary>A dispatcher holds the message until this time; after it a message still "Sending" is treated as unknown.</summary>
    public DateTimeOffset? LockedUntil { get; set; }
    /// <summary>After this the message is not sent any more (codes: when the code expires).</summary>
    public DateTimeOffset? ExpiresAt { get; set; }
    /// <summary>Unique key of the business event (e.g. "membership:{id}:expiring:2026-12-10"): the same event never sends twice.</summary>
    public string? IdempotencyKey { get; set; }
    /// <summary>Provider's id of the accepted request (Eskiz: the UUID returned by send).</summary>
    public string? ProviderRequestId { get; set; }
    /// <summary>Provider's numeric SMS id, when known (Eskiz callbacks: message_id).</summary>
    public string? ProviderMessageId { get; set; }
    /// <summary>Last raw status from the provider (e.g. DELIVRD, UNDELIV, REJECTD).</summary>
    public string? ProviderStatus { get; set; }
    /// <summary>Price charged by the provider (UZS), when reported.</summary>
    public decimal? Cost { get; set; }
    public string? ErrorCode { get; set; }
    public string? Error { get; set; }
    /// <summary>When the last send attempt started (the window to look for the message at the provider).</summary>
    public DateTimeOffset? LastAttemptAt { get; set; }
    public DateTimeOffset? SentAt { get; set; }
    public DateTimeOffset? DeliveredAt { get; set; }
    public DateTimeOffset? StatusCheckedAt { get; set; }
    /// <summary>Times the dispatcher asked the provider about an unknown outcome.</summary>
    public int Reconciliations { get; set; }
    public Guid? CreatedByUserId { get; set; }
}

/// <summary>Editable SMS text for an event and a language. Sent only when marked as approved by the provider (Eskiz moderation).</summary>
public class SmsTemplate : Entity
{
    public SmsEvent Event { get; set; }
    /// <summary>"ru" or "uz" (Uzbek, Latin script).</summary>
    public required string Language { get; set; }
    public required string Text { get; set; }
    /// <summary>The administrator confirmed that this text passed moderation in the provider's cabinet.</summary>
    public bool IsApproved { get; set; }
    public DateTimeOffset? ApprovedAt { get; set; }
    public Guid? UpdatedByUserId { get; set; }
    /// <summary>Optimistic concurrency token (PostgreSQL xmin).</summary>
    public uint Version { get; set; }
}

/// <summary>
/// The SMS gateway settings from the admin panel (a single row). The provider's secret key is kept encrypted
/// (AES-256-GCM, like the other integration secrets) and is never returned by the API.
/// </summary>
public class SmsSettings : Entity
{
    public bool IsEnabled { get; set; }
    /// <summary>Eskiz account e-mail. Empty: from the server configuration (ESKIZ_EMAIL).</summary>
    public string? Email { get; set; }
    public string? SecretKeyCiphertext { get; set; }
    public DateTimeOffset? SecretKeySetAt { get; set; }
    /// <summary>Approved alpha name or short number ("4546" is Eskiz's default). Empty: from the configuration.</summary>
    public string? SenderId { get; set; }
    /// <summary>Bearer token from the last login (encrypted); reused until it expires so a restart does not log in again.</summary>
    public string? TokenCiphertext { get; set; }
    public DateTimeOffset? TokenObtainedAt { get; set; }
    /// <summary>Random secret in the delivery report URL; generated on first use, never shown.</summary>
    public string? CallbackToken { get; set; }

    /// <summary>Registration in the app requires a code sent to the phone.</summary>
    public bool RegistrationRequiresCode { get; set; }
    /// <summary>Clients may sign in with a code instead of the password.</summary>
    public bool LoginByCodeEnabled { get; set; }
    /// <summary>"Forgot password" sends a code instead of sending the client to the reception desk.</summary>
    public bool PasswordResetEnabled { get; set; }
    /// <summary>
    /// A client or trainer whose number is not confirmed must confirm it by SMS code at the next sign-in; until then
    /// the API allows only the confirmation itself (and changing the number, the password, signing out, deleting the account).
    /// </summary>
    public bool LoginRequiresConfirmedPhone { get; set; }

    /// <summary>Events switched off in the admin panel (JSON array of event names). Codes cannot be switched off.</summary>
    public string DisabledEventsJson { get; set; } = "[]";
    /// <summary>Reminder that a membership ends in this many days (besides "tomorrow").</summary>
    public int ExpiringSoonDays { get; set; } = 3;
    /// <summary>Club-local hour when membership reminders go out.</summary>
    public int ReminderHour { get; set; } = 10;
    /// <summary>No SMS except codes and account notices between these club-local hours (start inclusive, end exclusive).</summary>
    public int QuietHoursStart { get; set; } = 22;
    public int QuietHoursEnd { get; set; } = 9;
    /// <summary>At most this many SMS a day, codes excluded (0: no limit). The rest wait for the next day.</summary>
    public int DailyLimit { get; set; } = 1000;
    /// <summary>At most this many SMS to one number a day, codes excluded.</summary>
    public int PerPhoneDailyLimit { get; set; } = 5;
    /// <summary>Price of one SMS part in UZS for the cost estimate; null: unknown.</summary>
    public decimal? PricePerPart { get; set; }
    /// <summary>Warn in the admin panel when the provider balance falls below this (UZS).</summary>
    public decimal? LowBalanceThreshold { get; set; }

    public DateTimeOffset? LastCheckAt { get; set; }
    public bool? LastCheckOk { get; set; }
    public string? LastCheckMessage { get; set; }
    public decimal? Balance { get; set; }
    public DateTimeOffset? BalanceCheckedAt { get; set; }
    public DateTimeOffset? LastErrorAt { get; set; }
    public string? LastError { get; set; }

    // ---- Codes through Telegram Gateway (gatewayapi.telegram.org) ----

    /// <summary>Codes may be sent to Telegram (the app offers it; the client can switch to SMS).</summary>
    public bool TelegramEnabled { get; set; }
    /// <summary>Gateway API token (encrypted like the Eskiz key, never returned). Empty: TELEGRAM_GATEWAY_TOKEN.</summary>
    public string? TelegramTokenCiphertext { get; set; }
    public DateTimeOffset? TelegramTokenSetAt { get; set; }
    /// <summary>When Telegram cannot take a code (no Telegram on the number, an error), the same code goes by SMS.</summary>
    public bool TelegramSmsFallback { get; set; } = true;
    /// <summary>Gateway balance in its credits (USD), as reported by the last paid request.</summary>
    public decimal? TelegramBalance { get; set; }
    public DateTimeOffset? TelegramBalanceAt { get; set; }
    public DateTimeOffset? TelegramCheckAt { get; set; }
    public bool? TelegramCheckOk { get; set; }
    public string? TelegramCheckMessage { get; set; }
    public DateTimeOffset? TelegramErrorAt { get; set; }
    public string? TelegramError { get; set; }

    public DateTimeOffset? ConfigChangedAt { get; set; }
    public Guid? UpdatedByUserId { get; set; }
    /// <summary>
    /// Bumped by every change made in the admin panel; a save with an older version is rejected. Not the row version:
    /// the dispatcher writes the balance and the last error to this row, which must not invalidate an open form.
    /// </summary>
    public int Version { get; set; }
}

/// <summary>
/// A client's SMS choices. Codes and account notices are always sent; reminders can be switched off; promotions are
/// sent only after an explicit "yes" (separate consent, withdrawable at any time).
/// </summary>
public class SmsConsent
{
    public Guid UserId { get; set; }
    public User User { get; set; } = null!;
    /// <summary>Membership reminders, visit and purchase notices.</summary>
    public bool RemindersAllowed { get; set; } = true;
    public bool MarketingAllowed { get; set; }
    public DateTimeOffset? MarketingChangedAt { get; set; }
    /// <summary>"ru" or "uz": the language of SMS to this client.</summary>
    public string Language { get; set; } = "ru";
    public DateTimeOffset UpdatedAt { get; set; }
}
