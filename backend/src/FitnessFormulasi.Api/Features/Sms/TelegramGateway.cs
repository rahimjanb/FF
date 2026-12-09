using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;
using FitnessFormulasi.Api.Domain;

namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>A code for one number. <see cref="Payload"/>: our message id, echoed back by Telegram (not shown to the user).</summary>
public sealed record TelegramCodeRequest(string Phone, string Code, int TtlSeconds, string? Payload);

/// <summary>
/// Sends one-time codes to Telegram by phone number. Business code never calls it directly: codes are queued as
/// messages with <see cref="MessageChannel.Telegram"/> and the dispatcher sends them, like SMS.
/// </summary>
public interface ITelegramCodeSender
{
    string Name { get; }
    /// <summary>
    /// Accepted: Telegram took the code (RequestId is its request_id). Rejected: Telegram cannot take it (for example the
    /// number is not on Telegram). Transient: worth repeating (network, Telegram down, token or balance problem).
    /// </summary>
    Task<SmsSendResult> SendCodeAsync(TelegramCodeRequest request, CancellationToken ct);
    /// <summary>Delivery of an accepted code; throws <see cref="SmsProviderException"/> when Telegram cannot be asked.</summary>
    Task<SmsDeliveryInfo> GetStatusAsync(string requestId, CancellationToken ct);
    /// <summary>Proves that Telegram accepts the token, without sending anything and without a charge.</summary>
    Task<string> CheckAsync(CancellationToken ct);
}

/// <summary>
/// DEVELOPMENT ONLY. Writes the code to the application log instead of sending it. Used when
/// ASPNETCORE_ENVIRONMENT=Development and no Telegram Gateway token is set; never registered in other environments.
/// </summary>
public sealed class LogTelegramCodeSender(ILogger logger) : ITelegramCodeSender
{
    public string Name => "Log";

    public Task<SmsSendResult> SendCodeAsync(TelegramCodeRequest request, CancellationToken ct)
    {
        logger.LogWarning("[DEV TELEGRAM — not sent] To {Phone}: code {Code}", request.Phone, request.Code);
        return Task.FromResult(SmsSendResult.Accepted("tg-log-" + Guid.NewGuid().ToString("N")[..12], "sent"));
    }

    public Task<SmsDeliveryInfo> GetStatusAsync(string requestId, CancellationToken ct) =>
        Task.FromResult(new SmsDeliveryInfo(SmsStatus.Delivered, "read", null, null, null));

    public Task<string> CheckAsync(CancellationToken ct) => Task.FromResult("Режим разработки: коды пишутся в журнал сервера.");
}

/// <summary>
/// Adapter for Telegram Gateway (https://core.telegram.org/gateway/api): POST {base}/METHOD with a JSON body and
/// "Authorization: Bearer token"; every answer is {"ok": true, "result": RequestStatus} or {"ok": false, "error": "..."}.
/// <list type="bullet">
/// <item>sendVerificationMessage(phone_number, code, ttl, payload): the code is ours (OtpService keeps only its hash and
/// checks it), Telegram only delivers it. A code not delivered within ttl is refunded by Telegram.</item>
/// <item>checkVerificationStatus(request_id): delivery status (sent, delivered, read, expired, revoked).</item>
/// </list>
/// Logs never contain the token or the code, and phone numbers are masked.
/// </summary>
public sealed class TelegramGatewayClient(
    string baseUrl, string token, int timeoutSeconds, IHttpClientFactory httpFactory, ILogger logger) : ITelegramCodeSender
{
    public const string HttpClientName = "telegram-gateway";

    public string Name => "Telegram Gateway";

    public async Task<SmsSendResult> SendCodeAsync(TelegramCodeRequest request, CancellationToken ct)
    {
        Response res;
        try
        {
            res = await CallAsync("sendVerificationMessage", new Dictionary<string, object?>
            {
                ["phone_number"] = request.Phone,
                ["code"] = request.Code,
                ["ttl"] = Math.Clamp(request.TtlSeconds, 30, 3600),
                ["payload"] = request.Payload,
            }, ct);
        }
        catch (TransportException e)
        {
            logger.LogWarning("Telegram Gateway send to {Phone}: {Code}", SmsText.MaskPhone(request.Phone), e.Code);
            return SmsSendResult.Fail(e.Delivered ? SmsSendOutcome.Unknown : SmsSendOutcome.Transient, e.Code, e.Message);
        }

        if (res.Result is { } result)
        {
            var id = Str(result["request_id"]);
            if (string.IsNullOrEmpty(id))
                return SmsSendResult.Fail(SmsSendOutcome.Unknown, "no_request_id", "Telegram Gateway answered without a request id.");
            return SmsSendResult.Accepted(id, Str(result["delivery_status"]?["status"]) ?? "sent", Dec(result["remaining_balance"]));
        }

        var error = res.Error ?? $"HTTP {(int)res.Status}";
        logger.LogWarning("Telegram Gateway refused a code to {Phone}: {Error}", SmsText.MaskPhone(request.Phone), error);
        var upper = error.ToUpperInvariant();
        return upper switch
        {
            _ when upper.StartsWith("ACCESS_TOKEN") || res.Status == HttpStatusCode.Unauthorized =>
                SmsSendResult.Fail(SmsSendOutcome.Transient, "auth_failed", error),
            _ when upper.Contains("BALANCE") => SmsSendResult.Fail(SmsSendOutcome.Transient, "insufficient_balance", error),
            _ when upper.Contains("FLOOD") || upper.Contains("TOO_MANY") || res.Status == HttpStatusCode.TooManyRequests =>
                SmsSendResult.Fail(SmsSendOutcome.Transient, "rate_limited", error),
            _ when (int)res.Status >= 500 => SmsSendResult.Fail(SmsSendOutcome.Transient, "provider_unavailable", error),
            _ => SmsSendResult.Fail(SmsSendOutcome.Rejected, "provider_rejected", error),
        };
    }

    public async Task<SmsDeliveryInfo> GetStatusAsync(string requestId, CancellationToken ct)
    {
        Response res;
        try { res = await CallAsync("checkVerificationStatus", new Dictionary<string, object?> { ["request_id"] = requestId }, ct); }
        catch (TransportException e) { throw new SmsProviderException(e.Code, e.Message); }
        if (res.Result is not { } result)
            throw new SmsProviderException(IsTokenError(res) ? "auth_failed" : "provider_error", res.Error ?? $"HTTP {(int)res.Status}");
        var status = Str(result["delivery_status"]?["status"])?.ToLowerInvariant();
        return new SmsDeliveryInfo(MapDelivery(status), status, null, null, null);
    }

    public async Task<string> CheckAsync(CancellationToken ct)
    {
        // There is no "who am I" method. Asking about a request that does not exist costs nothing: a bad token is
        // refused as such (ACCESS_TOKEN_INVALID), a good one gets an answer about the request id.
        Response res;
        try { res = await CallAsync("checkVerificationStatus", new Dictionary<string, object?> { ["request_id"] = "0" }, ct); }
        catch (TransportException e) { throw new SmsProviderException(e.Code, e.Message); }
        if (IsTokenError(res)) throw new SmsProviderException("auth_failed", "Telegram Gateway не принял токен.");
        if ((int)res.Status >= 500) throw new SmsProviderException("provider_unavailable", res.Error ?? $"HTTP {(int)res.Status}");
        return "Токен принят Telegram Gateway.";
    }

    /// <summary>sent: on the way; delivered, read: on the phone; expired (not delivered in time, refunded), revoked: not delivered.</summary>
    public static SmsStatus MapDelivery(string? status) => status switch
    {
        "delivered" or "read" => SmsStatus.Delivered,
        "expired" or "revoked" => SmsStatus.Failed,
        _ => SmsStatus.Sent,
    };

    private static bool IsTokenError(Response res) =>
        res.Status == HttpStatusCode.Unauthorized || (res.Error?.StartsWith("ACCESS_TOKEN", StringComparison.OrdinalIgnoreCase) ?? false);

    private sealed record Response(HttpStatusCode Status, JsonObject? Result, string? Error);

    private sealed class TransportException(string code, string message, bool delivered) : Exception(message)
    {
        public string Code { get; } = code;
        /// <summary>The request may have reached Telegram.</summary>
        public bool Delivered { get; } = delivered;
    }

    private async Task<Response> CallAsync(string method, Dictionary<string, object?> body, CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(Math.Max(1, timeoutSeconds)));
        using var request = new HttpRequestMessage(HttpMethod.Post, baseUrl.TrimEnd('/') + "/" + method)
        {
            Content = JsonContent.Create(body.Where(p => p.Value is not null).ToDictionary(p => p.Key, p => p.Value)),
        };
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        try
        {
            using var res = await httpFactory.CreateClient(HttpClientName).SendAsync(request, timeout.Token);
            var text = await res.Content.ReadAsStringAsync(timeout.Token);
            JsonNode? json = null;
            try { json = string.IsNullOrWhiteSpace(text) ? null : JsonNode.Parse(text); }
            catch (JsonException) { /* not JSON (an HTML error page): the status code decides */ }
            if (json?["ok"]?.GetValueKind() == JsonValueKind.True && json["result"] is JsonObject result)
                return new Response(res.StatusCode, result, null);
            var error = Str(json?["error"]);
            return new Response(res.StatusCode, null, error is { Length: > 300 } ? error[..300] : error);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            throw new TransportException("timeout", "Telegram Gateway did not answer in time.", delivered: true);
        }
        catch (HttpRequestException e)
        {
            // Only a connection that was never made proves the request did not reach Telegram.
            var notConnected = e.HttpRequestError is HttpRequestError.NameResolutionError or HttpRequestError.ConnectionError
                or HttpRequestError.SecureConnectionError or HttpRequestError.ProxyTunnelError;
            throw new TransportException("network_error", "Telegram Gateway is unreachable: " + e.HttpRequestError, delivered: !notConnected);
        }
    }

    private static string? Str(JsonNode? n) => n switch
    {
        JsonValue v when v.TryGetValue<string>(out var s) => s,
        JsonValue v => v.ToJsonString().Trim('"'),
        _ => null,
    };

    private static decimal? Dec(JsonNode? n) =>
        decimal.TryParse(Str(n), NumberStyles.Number | NumberStyles.AllowExponent, CultureInfo.InvariantCulture, out var d) ? d : null;
}
