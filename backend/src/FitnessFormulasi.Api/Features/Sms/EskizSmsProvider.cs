using System.Collections.Concurrent;
using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features.Integrations;
using Microsoft.EntityFrameworkCore;

namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>Eskiz account the adapter works with. <see cref="Account"/> identifies the credentials without revealing them.</summary>
public sealed record EskizCredentials(string BaseUrl, string Email, string SecretKey, string SenderId, int TimeoutSeconds)
{
    public string Account { get; } = Convert.ToHexStringLower(
        SHA256.HashData(Encoding.UTF8.GetBytes(Email.Trim().ToLowerInvariant() + "\n" + SecretKey)))[..24];
}

/// <summary>
/// Eskiz bearer tokens (valid 30 days). Kept in memory and, encrypted, in the settings row so a restart does not sign
/// in again. A token is bound to the credentials it was issued for: after the e-mail or key changes it is ignored.
/// </summary>
public sealed class EskizTokenStore(IServiceScopeFactory scopes, SecretProtector protector, TimeProvider time)
{
    private readonly ConcurrentDictionary<string, (string Token, DateTimeOffset At)> _tokens = new();

    public async Task<(string Token, DateTimeOffset At)?> GetAsync(string account, CancellationToken ct)
    {
        if (_tokens.TryGetValue(account, out var hit)) return hit;
        if (!protector.IsConfigured) return null;
        await using var scope = scopes.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<AppDbContext>();
        var row = await db.SmsSettings.AsNoTracking().OrderBy(s => s.CreatedAt)
            .Select(s => new { s.TokenCiphertext, s.TokenObtainedAt }).FirstOrDefaultAsync(ct);
        var token = row?.TokenCiphertext is null ? null : protector.Unprotect(row.TokenCiphertext, Context(account));
        if (token is null) return null;
        var stored = (token, row!.TokenObtainedAt ?? DateTimeOffset.MinValue);
        _tokens[account] = stored;
        return stored;
    }

    public async Task SaveAsync(string account, string token, CancellationToken ct)
    {
        var now = time.GetUtcNow();
        _tokens[account] = (token, now);
        if (!protector.IsConfigured) return;
        await using var scope = scopes.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<AppDbContext>();
        var ciphertext = protector.Protect(token, Context(account));
        // A direct update: the token is runtime state and must not touch the admin form's version.
        await db.SmsSettings.ExecuteUpdateAsync(s => s
            .SetProperty(x => x.TokenCiphertext, ciphertext).SetProperty(x => x.TokenObtainedAt, now), ct);
    }

    public void Forget(string account) => _tokens.TryRemove(account, out _);

    private static string Context(string account) => $"sms/eskiz/token/{account}";
}

/// <summary>
/// Adapter for the Eskiz SMS gateway (https://notify.eskiz.uz/api, documented in Eskiz's Postman collection):
/// <list type="bullet">
/// <item>POST auth/login (form: email, password = the gateway secret key) gives a bearer token valid 30 days;
/// PATCH auth/refresh renews it; a 401 signs in again once.</item>
/// <item>POST message/sms/send (form: mobile_phone 998XXXXXXXXX, message, from, callback_url) answers
/// {"id": request UUID, "status": "waiting"}: accepted, not delivered.</item>
/// <item>GET message/sms/status_by_id/{id}; POST message/sms/get-user-messages to find a message whose sending outcome
/// is unknown; GET user/get-limit (balance); GET auth/user; GET nick/me (senders); GET user/templates.</item>
/// </list>
/// Logs never contain the token, the key or the message text, and phone numbers are masked.
/// </summary>
public sealed class EskizSmsProvider(
    EskizCredentials credentials, IHttpClientFactory httpFactory, EskizTokenStore tokens, TimeProvider time, ILogger logger) : ISmsProvider
{
    public const string HttpClientName = "eskiz";
    /// <summary>The token lives 30 days; it is renewed a few days early.</summary>
    public static readonly TimeSpan TokenRefreshAge = TimeSpan.FromDays(25);
    private static readonly TimeZoneInfo Tashkent = TimeZoneInfo.FindSystemTimeZoneById("Asia/Tashkent");
    private readonly SemaphoreSlim _login = new(1, 1);

    public string Name => "Eskiz";
    public bool RequiresApprovedTemplates => true;

    public async Task<SmsSendResult> SendAsync(SmsSendRequest request, CancellationToken ct)
    {
        Response res;
        try
        {
            res = await CallAsync(HttpMethod.Post, "message/sms/send", () =>
            {
                var form = new MultipartFormDataContent
                {
                    { new StringContent(Digits(request.Phone)), "mobile_phone" },
                    { new StringContent(request.Text), "message" },
                    { new StringContent(credentials.SenderId), "from" },
                };
                if (!string.IsNullOrEmpty(request.CallbackUrl)) form.Add(new StringContent(request.CallbackUrl), "callback_url");
                return form;
            }, ct);
        }
        catch (TransportException e)
        {
            logger.LogWarning("Eskiz send to {Phone}: {Code}", SmsText.MaskPhone(request.Phone), e.Code);
            return SmsSendResult.Fail(e.Delivered ? SmsSendOutcome.Unknown : SmsSendOutcome.Transient, e.Code, e.Message);
        }
        catch (SmsProviderException e)
        {
            return SmsSendResult.Fail(SmsSendOutcome.Transient, e.Code, e.Message);
        }

        if (res.Ok)
        {
            var id = Str(res.Body?["id"]);
            if (string.IsNullOrEmpty(id))
                return SmsSendResult.Fail(SmsSendOutcome.Unknown, "no_request_id", "Eskiz answered without a message id.");
            return SmsSendResult.Accepted(id, Str(res.Body?["status"]));
        }

        var message = ErrorText(res.Body) ?? $"HTTP {(int)res.Status}";
        logger.LogWarning("Eskiz refused SMS to {Phone}: HTTP {Status}", SmsText.MaskPhone(request.Phone), (int)res.Status);
        return res.Status switch
        {
            HttpStatusCode.Unauthorized => SmsSendResult.Fail(SmsSendOutcome.Transient, "auth_failed", message),
            HttpStatusCode.TooManyRequests => SmsSendResult.Fail(SmsSendOutcome.Transient, "rate_limited", message),
            // The gateway timed out in front of Eskiz: the message may have been taken.
            HttpStatusCode.GatewayTimeout => SmsSendResult.Fail(SmsSendOutcome.Unknown, "provider_timeout", message),
            >= HttpStatusCode.InternalServerError => SmsSendResult.Fail(SmsSendOutcome.Transient, "provider_unavailable", message),
            _ when IsBalanceError(message) => SmsSendResult.Fail(SmsSendOutcome.Transient, "insufficient_balance", message),
            _ => SmsSendResult.Fail(SmsSendOutcome.Rejected, "provider_rejected", message),
        };
    }

    public async Task<SmsDeliveryInfo> GetStatusAsync(string requestId, CancellationToken ct)
    {
        var res = await RequireAsync(HttpMethod.Get, $"message/sms/status_by_id/{Uri.EscapeDataString(requestId)}", null, ct);
        var data = res["data"] as JsonObject ?? throw new SmsProviderException("provider_error", "Eskiz answered without status data.");
        var status = Str(data["status"]);
        var parts = data["parts"] as JsonObject;
        var dlr = parts?.Select(p => Str(p.Value?["dlr_state"])).Where(s => !string.IsNullOrEmpty(s)).ToList() ?? [];
        var mapped = (status ?? "").ToUpperInvariant() switch
        {
            "DELIVERED" or "PARTDELIVERED" => SmsStatus.Delivered,
            "REJECTED" => SmsStatus.Failed,
            _ when dlr.Count > 0 && dlr.All(d => MapDeliveryReport(d) == SmsStatus.Failed) => SmsStatus.Failed,
            _ when dlr.Count > 0 && dlr.Any(d => MapDeliveryReport(d) == SmsStatus.Delivered) => SmsStatus.Delivered,
            _ => SmsStatus.Sent,
        };
        var raw = mapped == SmsStatus.Failed && dlr.Count > 0 && status is not "REJECTED" ? dlr.Last() : status;
        return new SmsDeliveryInfo(mapped, raw, Str(data["id"]), Dec(data["total_price"]) ?? Dec(data["price"]), Int(data["parts_count"]));
    }

    public async Task<SmsLookupResult> FindAsync(string phone, string text, DateTimeOffset from, DateTimeOffset to, CancellationToken ct)
    {
        string Local(DateTimeOffset t) => TimeZoneInfo.ConvertTime(t, Tashkent).ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture);
        var start = Local(from.AddMinutes(-2));
        var end = Local(to.AddMinutes(2));
        var body = await RequireAsync(HttpMethod.Post, "message/sms/get-user-messages", () => new MultipartFormDataContent
        {
            { new StringContent(start), "start_date" },
            // The documentation names the field to_date in the request and end_date in its sample answer: both are sent.
            { new StringContent(end), "to_date" },
            { new StringContent(end), "end_date" },
            { new StringContent("200"), "page_size" },
            { new StringContent("0"), "count" },
        }, ct);
        var rows = (body["data"]?["result"] as JsonArray) ?? (body["data"] as JsonArray) ?? [];
        var digits = Digits(phone);
        foreach (var row in rows)
        {
            if (Digits(Str(row?["to"]) ?? "") != digits || Str(row?["message"]) != text) continue;
            return new SmsLookupResult(true, Str(row?["request_id"]), Str(row?["id"]), Str(row?["status"]));
        }
        return new SmsLookupResult(false, null, null, null);
    }

    public async Task<decimal?> GetBalanceAsync(CancellationToken ct)
    {
        var body = await RequireAsync(HttpMethod.Get, "user/get-limit", null, ct);
        return Dec(body["data"]?["balance"]);
    }

    public async Task<SmsAccountInfo> CheckAsync(CancellationToken ct)
    {
        // A fresh sign-in, so wrong credentials show up now and not at the next SMS.
        await _login.WaitAsync(ct);
        try
        {
            var token = await LoginAsync(ct);
            await tokens.SaveAsync(credentials.Account, token, ct);
        }
        finally
        {
            _login.Release();
        }
        var user = await RequireAsync(HttpMethod.Get, "auth/user", null, ct);
        var data = user["data"];
        var senders = new List<string>();
        try
        {
            var nicks = await RequireAsync(HttpMethod.Get, "nick/me", null, ct);
            var list = nicks as JsonArray ?? nicks["data"] as JsonArray ?? [];
            senders.AddRange(list.Select(n => Str(n) ?? Str(n?["nick"]) ?? Str(n?["name"])).Where(n => !string.IsNullOrEmpty(n))!);
        }
        catch (SmsProviderException e)
        {
            logger.LogInformation("Eskiz sender list unavailable: {Code}", e.Code);
        }
        return new SmsAccountInfo(Str(data?["name"]), Str(data?["status"]), Dec(data?["balance"]), senders);
    }

    public async Task<IReadOnlyList<SmsProviderTemplate>> GetTemplatesAsync(CancellationToken ct)
    {
        var body = await RequireAsync(HttpMethod.Get, "user/templates", null, ct);
        var rows = body["result"] as JsonArray ?? body["data"] as JsonArray ?? [];
        return rows.Select(r => new SmsProviderTemplate(Str(r?["id"]) ?? "", Str(r?["original_text"]) ?? Str(r?["template"]) ?? "",
            Str(r?["status"]) ?? "")).ToList();
    }

    /// <summary>Eskiz per-part delivery state (callbacks and status parts): DELIVRD, UNDELIV, EXPIRED, REJECTD, ...</summary>
    public static SmsStatus MapDeliveryReport(string? state) => (state ?? "").ToUpperInvariant() switch
    {
        "DELIVRD" or "DELIVERED" => SmsStatus.Delivered,
        "UNDELIV" or "UNDELIVERABLE" or "EXPIRED" or "REJECTD" or "REJECTED" or "DELETED" => SmsStatus.Failed,
        _ => SmsStatus.Sent,
    };

    public static bool IsBalanceError(string message)
    {
        var m = message.ToLowerInvariant();
        return m.Contains("balance") || m.Contains("баланс") || m.Contains("средств") || m.Contains("mablag") || m.Contains("limit")
               || m.Contains("лимит") || m.Contains("insufficient");
    }

    // ---- HTTP ----

    private sealed record Response(HttpStatusCode Status, JsonNode? Body)
    {
        public bool Ok => (int)Status is >= 200 and < 300;
    }

    /// <summary>
    /// The request failed before an answer. <see cref="Delivered"/>: it may have reached Eskiz (timeout, connection
    /// lost after sending); false only when no connection was made at all.
    /// </summary>
    private sealed class TransportException(string code, string message, bool delivered) : Exception(message)
    {
        public string Code { get; } = code;
        public bool Delivered { get; } = delivered;
    }

    /// <summary>A successful call's JSON; any other answer becomes an <see cref="SmsProviderException"/>.</summary>
    private async Task<JsonNode> RequireAsync(HttpMethod method, string path, Func<HttpContent>? content, CancellationToken ct)
    {
        Response res;
        try { res = await CallAsync(method, path, content, ct); }
        catch (TransportException e) { throw new SmsProviderException(e.Code, e.Message); }
        if (res.Ok) return res.Body ?? new JsonObject();
        var message = ErrorText(res.Body) ?? $"HTTP {(int)res.Status}";
        throw new SmsProviderException(res.Status switch
        {
            HttpStatusCode.Unauthorized => "auth_failed",
            HttpStatusCode.TooManyRequests => "rate_limited",
            >= HttpStatusCode.InternalServerError => "provider_unavailable",
            _ => "provider_error",
        }, message);
    }

    /// <summary>An authorized call; a 401 (token expired or revoked) signs in again and repeats it once.</summary>
    private async Task<Response> CallAsync(HttpMethod method, string path, Func<HttpContent>? content, CancellationToken ct)
    {
        var token = await TokenAsync(null, ct);
        var res = await RawAsync(method, path, content?.Invoke(), token, ct);
        if (res.Status != HttpStatusCode.Unauthorized) return res;
        logger.LogInformation("Eskiz token rejected; signing in again");
        token = await TokenAsync(token, ct);
        return await RawAsync(method, path, content?.Invoke(), token, ct);
    }

    /// <summary>A valid token: the stored one while it is young enough, a refreshed one, or a new sign-in.</summary>
    private async Task<string> TokenAsync(string? rejected, CancellationToken ct)
    {
        var stored = await tokens.GetAsync(credentials.Account, ct);
        var now = time.GetUtcNow();
        if (stored is { } s && s.Token != rejected && now - s.At < TokenRefreshAge) return s.Token;

        await _login.WaitAsync(ct);
        try
        {
            // Another call may have signed in while this one waited.
            stored = await tokens.GetAsync(credentials.Account, ct);
            if (stored is { } again && again.Token != rejected && now - again.At < TokenRefreshAge) return again.Token;

            if (stored is { } old && old.Token != rejected)
            {
                var refreshed = await TryRefreshAsync(old.Token, ct);
                if (refreshed is not null)
                {
                    await tokens.SaveAsync(credentials.Account, refreshed, ct);
                    return refreshed;
                }
            }
            var token = await LoginAsync(ct);
            await tokens.SaveAsync(credentials.Account, token, ct);
            return token;
        }
        finally
        {
            _login.Release();
        }
    }

    private async Task<string?> TryRefreshAsync(string token, CancellationToken ct)
    {
        try
        {
            var res = await RawAsync(HttpMethod.Patch, "auth/refresh", null, token, ct);
            var refreshed = res.Ok ? Str(res.Body?["data"]?["token"]) : null;
            if (refreshed is null) logger.LogInformation("Eskiz token refresh refused (HTTP {Status}); signing in", (int)res.Status);
            return refreshed;
        }
        catch (TransportException e)
        {
            logger.LogInformation("Eskiz token refresh failed: {Code}", e.Code);
            return null;
        }
    }

    private async Task<string> LoginAsync(CancellationToken ct)
    {
        Response res;
        try
        {
            res = await RawAsync(HttpMethod.Post, "auth/login", new MultipartFormDataContent
            {
                { new StringContent(credentials.Email), "email" },
                { new StringContent(credentials.SecretKey), "password" },
            }, null, ct);
        }
        catch (TransportException e)
        {
            throw new SmsProviderException(e.Code, e.Message);
        }
        var token = res.Ok ? Str(res.Body?["data"]?["token"]) : null;
        if (token is not null) return token;
        logger.LogWarning("Eskiz sign-in failed: HTTP {Status}", (int)res.Status);
        if ((int)res.Status >= 500)
            throw new SmsProviderException("provider_unavailable", ErrorText(res.Body) ?? $"HTTP {(int)res.Status}");
        throw new SmsProviderException("auth_failed", "Eskiz did not accept the e-mail or secret key.");
    }

    private async Task<Response> RawAsync(HttpMethod method, string path, HttpContent? content, string? token, CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(Math.Max(1, credentials.TimeoutSeconds)));
        using var request = new HttpRequestMessage(method, credentials.BaseUrl.TrimEnd('/') + "/" + path) { Content = content };
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        if (token is not null) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        try
        {
            using var res = await httpFactory.CreateClient(HttpClientName).SendAsync(request, timeout.Token);
            var text = await res.Content.ReadAsStringAsync(timeout.Token);
            JsonNode? body = null;
            try { body = string.IsNullOrWhiteSpace(text) ? null : JsonNode.Parse(text); }
            catch (JsonException) { /* not JSON (an HTML error page): the status code decides */ }
            return new Response(res.StatusCode, body);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            throw new TransportException("timeout", "Eskiz did not answer in time.", delivered: true);
        }
        catch (HttpRequestException e)
        {
            // Only a connection that was never made proves the request did not reach Eskiz.
            var notConnected = e.HttpRequestError is HttpRequestError.NameResolutionError or HttpRequestError.ConnectionError
                or HttpRequestError.SecureConnectionError or HttpRequestError.ProxyTunnelError;
            throw new TransportException("network_error", "Eskiz is unreachable: " + e.HttpRequestError, delivered: !notConnected);
        }
    }

    private static string? ErrorText(JsonNode? body)
    {
        var m = body?["message"];
        return m switch
        {
            null => Str(body?["error"]),
            JsonValue v => v.ToString(),
            JsonObject o => string.Join("; ", o.Select(p => p.Value is JsonArray a ? string.Join(", ", a.Select(x => x?.ToString())) : p.Value?.ToString())),
            _ => m.ToJsonString(),
        } is { Length: > 0 } s ? (s.Length > 300 ? s[..300] : s) : null;
    }

    private static string? Str(JsonNode? n) => n switch
    {
        JsonValue v when v.TryGetValue<string>(out var s) => s,
        JsonValue v => v.ToJsonString().Trim('"'),
        _ => null,
    };

    private static decimal? Dec(JsonNode? n) =>
        decimal.TryParse(Str(n), NumberStyles.Number, CultureInfo.InvariantCulture, out var d) ? d : null;

    private static int? Int(JsonNode? n) => int.TryParse(Str(n), NumberStyles.Integer, CultureInfo.InvariantCulture, out var i) ? i : null;

    private static string Digits(string phone) => new(phone.Where(char.IsAsciiDigit).ToArray());
}
