using FitnessFormulasi.Api.Domain;

namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>
/// Accepted: the provider took the message (not yet delivered). Rejected: refused for good (bad number, text not
/// allowed). Transient: not taken, worth repeating (network, provider down, no balance, wrong credentials).
/// Unknown: the request may have reached the provider (timeout after sending): it must be checked before a repeat.
/// </summary>
public enum SmsSendOutcome { Accepted, Rejected, Transient, Unknown }

public sealed record SmsSendRequest(string Phone, string Text, string? CallbackUrl);

/// <summary><see cref="Balance"/>: what is left on the account after this message, when the provider says (Telegram Gateway).</summary>
public sealed record SmsSendResult(
    SmsSendOutcome Outcome, string? RequestId, string? ProviderStatus, string? ErrorCode, string? Error, decimal? Balance = null)
{
    public static SmsSendResult Accepted(string requestId, string? status, decimal? balance = null) =>
        new(SmsSendOutcome.Accepted, requestId, status, null, null, balance);
    public static SmsSendResult Fail(SmsSendOutcome outcome, string code, string? error) => new(outcome, null, null, code, error);
}

/// <summary>What the provider says about an accepted message. <see cref="Status"/>: Sent (still on its way), Delivered or Failed.</summary>
public sealed record SmsDeliveryInfo(SmsStatus Status, string? ProviderStatus, string? MessageId, decimal? Cost, int? Parts);

/// <summary>Result of looking for a message whose sending outcome is unknown.</summary>
public sealed record SmsLookupResult(bool Found, string? RequestId, string? MessageId, string? ProviderStatus);

public sealed record SmsAccountInfo(string? Name, string? AccountStatus, decimal? Balance, IReadOnlyList<string> Senders);

public sealed record SmsProviderTemplate(string Id, string Text, string Status);

/// <summary>A provider call failed. <see cref="Code"/> is stable (auth_failed, network_error, provider_error, ...).</summary>
public sealed class SmsProviderException(string code, string message) : Exception(message)
{
    public string Code { get; } = code;
}

/// <summary>
/// An SMS gateway. Business code never calls it directly: messages go through <see cref="SmsService"/> and the queue,
/// so another provider can be added without touching the rest.
/// </summary>
public interface ISmsProvider
{
    string Name { get; }
    /// <summary>The provider sends only texts that passed its moderation (Eskiz does).</summary>
    bool RequiresApprovedTemplates { get; }
    Task<SmsSendResult> SendAsync(SmsSendRequest request, CancellationToken ct);
    /// <summary>Current status of an accepted message; throws <see cref="SmsProviderException"/> when the provider cannot be asked.</summary>
    Task<SmsDeliveryInfo> GetStatusAsync(string requestId, CancellationToken ct);
    /// <summary>Looks for a message to <paramref name="phone"/> with exactly <paramref name="text"/> accepted between the two instants.</summary>
    Task<SmsLookupResult> FindAsync(string phone, string text, DateTimeOffset from, DateTimeOffset to, CancellationToken ct);
    Task<decimal?> GetBalanceAsync(CancellationToken ct);
    /// <summary>Signs in afresh and reads the account: proves the credentials work.</summary>
    Task<SmsAccountInfo> CheckAsync(CancellationToken ct);
    Task<IReadOnlyList<SmsProviderTemplate>> GetTemplatesAsync(CancellationToken ct);
}
