using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features.Sms;

namespace FitnessFormulasi.Api.Features.Payments;

public enum PaymentSmsOutcome { Succeeded, Failed, Refunded, RecurringSucceeded, RecurringFailed }

/// <summary>
/// SMS about online payments. NOT CALLED YET: online payments (Click, Payme) are not accepted in this version — the
/// protocol handlers exist, but there are no orders, no transaction storage and no payment endpoints. When they are
/// added, call this from inside the same database transaction that:
/// <list type="bullet">
/// <item>Succeeded: Click Complete with error = 0 and a valid signature (<see cref="IClickTransactionStore.CompleteAsync"/>),
/// or Payme PerformTransaction (<see cref="IPaymeTransactionStore.PerformAsync"/>). Never on a redirect from the app or
/// when an order is merely created.</item>
/// <item>Failed: Click Complete with a negative error, or a declined automatic charge (bank refusal).</item>
/// <item>Refunded: Payme CancelTransaction after perform (state -2).</item>
/// </list>
/// The idempotency key is the payment id and the outcome, so a repeated Complete/Perform from the provider (they do
/// repeat) never sends a second SMS. Extending the membership stays the payment code's job and must be idempotent too.
/// </summary>
public sealed class PaymentSmsNotifier(SmsService sms)
{
    public Task<SmsMessage?> NotifyAsync(
        string paymentId, Guid userId, PaymentSmsOutcome outcome, decimal amountUzs, DateOnly paidDate,
        string? planName, DateOnly? endDate, CancellationToken ct)
    {
        var ev = outcome switch
        {
            PaymentSmsOutcome.Succeeded => SmsEvent.PaymentSucceeded,
            PaymentSmsOutcome.Failed => SmsEvent.PaymentFailed,
            PaymentSmsOutcome.Refunded => SmsEvent.PaymentRefunded,
            PaymentSmsOutcome.RecurringSucceeded => SmsEvent.RecurringPaymentSucceeded,
            _ => SmsEvent.RecurringPaymentFailed,
        };
        return sms.SendTemplateAsync(ev, userId, new Dictionary<string, string?>
        {
            ["Amount"] = SmsText.Money(amountUzs),
            ["PaymentDate"] = SmsText.Date(paidDate),
            ["SubscriptionName"] = planName,
            ["EndDate"] = endDate is { } end ? SmsText.Date(end) : null,
        }, $"payment:{paymentId}:{outcome}", ct);
    }
}
