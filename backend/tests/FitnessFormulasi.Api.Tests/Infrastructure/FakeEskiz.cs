using System.Collections.Concurrent;
using System.Net;
using System.Text;
using System.Text.Json.Nodes;

namespace FitnessFormulasi.Api.Tests.Infrastructure;

/// <summary>
/// An in-memory Eskiz (notify.eskiz.uz/api) behind the "eskiz" HTTP client: sign-in with e-mail and secret key,
/// bearer tokens that can be expired, sending, statuses, the message list, balance, senders and templates.
/// Faults are queued per send call. No network, no paid SMS.
/// </summary>
public sealed class FakeEskiz : HttpMessageHandler
{
    public const string Email = "club@example.uz";
    public const string Secret = "eskiz-secret-key-123";

    public enum Fault
    {
        /// <summary>503 from Eskiz: not accepted.</summary>
        Unavailable,
        /// <summary>No connection at all: not accepted.</summary>
        ConnectionRefused,
        /// <summary>Accepted, then the connection dropped before the answer: outcome unknown to the client.</summary>
        AcceptThenDrop,
        /// <summary>The connection dropped before Eskiz accepted it: outcome unknown, not sent.</summary>
        DropBeforeAccept,
        /// <summary>400: not enough money on the balance.</summary>
        NoBalance,
        /// <summary>400: invalid number (a permanent refusal).</summary>
        Rejected,
    }

    public sealed record Sms(string RequestId, long Id, string Phone, string Text, string From, string? CallbackUrl, DateTimeOffset At)
    {
        public string Status { get; set; } = "ACCEPTED";
    }

    public ConcurrentQueue<Fault> Faults { get; } = new();
    public ConcurrentQueue<Sms> Sent { get; } = new();
    public ConcurrentQueue<string> Calls { get; } = new();
    public int Logins => _logins;
    public decimal Balance { get; set; } = 125000;
    public List<string> Senders { get; set; } = ["4546", "FitnessF"];
    /// <summary>Status reported by status_by_id for accepted messages.</summary>
    public string StatusReport { get; set; } = "DELIVERED";
    public bool ListAvailable { get; set; } = true;

    private readonly ConcurrentDictionary<string, bool> _tokens = new();
    private int _logins;
    private long _nextId = 4_385_000;

    public void Reset()
    {
        Faults.Clear();
        Sent.Clear();
        Calls.Clear();
        Balance = 125000;
        StatusReport = "DELIVERED";
        ListAvailable = true;
    }

    /// <summary>Every token issued so far stops working (expired after 30 days or revoked).</summary>
    public void ExpireTokens() => _tokens.Clear();

    public IReadOnlyList<Sms> To(string phone) => Sent.Where(s => s.Phone == phone.TrimStart('+')).ToList();

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        var path = request.RequestUri!.AbsolutePath.Replace("/api/", "");
        Calls.Enqueue($"{request.Method} {path}");
        var form = await FormAsync(request.Content, ct);

        if (path == "auth/login")
        {
            if (form.GetValueOrDefault("email") != Email || form.GetValueOrDefault("password") != Secret)
                return Json(401, new JsonObject { ["message"] = "Invalid credentials", ["status"] = "error" });
            Interlocked.Increment(ref _logins);
            var token = "tok-" + Guid.NewGuid().ToString("N");
            _tokens[token] = true;
            return Json(200, new JsonObject { ["message"] = "token_generated", ["data"] = new JsonObject { ["token"] = token }, ["token_type"] = "bearer" });
        }

        var bearer = request.Headers.Authorization?.Parameter;
        if (bearer is null || !_tokens.ContainsKey(bearer)) return Json(401, new JsonObject { ["message"] = "Expired", ["status"] = "token-invalid" });

        if (path == "auth/refresh" && request.Method == HttpMethod.Patch)
        {
            _tokens.TryRemove(bearer, out _);
            var token = "tok-" + Guid.NewGuid().ToString("N");
            _tokens[token] = true;
            return Json(200, new JsonObject { ["message"] = "token_generated", ["data"] = new JsonObject { ["token"] = token } });
        }
        if (path == "auth/user")
            return Json(200, new JsonObject
            {
                ["status"] = "success",
                ["data"] = new JsonObject { ["id"] = 378, ["name"] = "Fitness Club", ["email"] = Email, ["status"] = "active", ["balance"] = Balance },
            });
        if (path == "user/get-limit") return Json(200, new JsonObject { ["data"] = new JsonObject { ["balance"] = Balance }, ["status"] = "success" });
        if (path == "nick/me") return Json(200, new JsonArray(Senders.Select(s => (JsonNode)JsonValue.Create(s)!).ToArray()));
        if (path == "user/templates")
            return Json(200, new JsonObject
            {
                ["success"] = true,
                ["result"] = new JsonArray(new JsonObject { ["id"] = 1, ["template"] = "", ["original_text"] = "Fitness Formula. Kod: %d", ["status"] = "service" }),
            });

        if (path == "message/sms/send")
        {
            Fault? fault = Faults.TryDequeue(out var next) ? next : null;
            switch (fault)
            {
                case Fault.Unavailable: return Json(503, new JsonObject { ["message"] = "Service unavailable" });
                case Fault.ConnectionRefused: throw new HttpRequestException(HttpRequestError.ConnectionError, "Connection refused");
                case Fault.DropBeforeAccept: throw new HttpRequestException(HttpRequestError.ResponseEnded, "Connection reset");
                case Fault.NoBalance: return Json(400, new JsonObject { ["message"] = "Недостаточно средств на балансе", ["status"] = "error" });
                case Fault.Rejected: return Json(400, new JsonObject { ["message"] = new JsonObject { ["mobile_phone"] = new JsonArray("Неверный номер") } });
            }
            var sms = new Sms(Guid.NewGuid().ToString(), Interlocked.Increment(ref _nextId), form["mobile_phone"], form["message"], form["from"],
                form.GetValueOrDefault("callback_url"), DateTimeOffset.UtcNow);
            Sent.Enqueue(sms);
            if (fault == Fault.AcceptThenDrop) throw new HttpRequestException(HttpRequestError.ResponseEnded, "Connection reset");
            return Json(200, new JsonObject { ["id"] = sms.RequestId, ["message"] = "Waiting for SMS provider", ["status"] = "waiting" });
        }
        if (path.StartsWith("message/sms/status_by_id/"))
        {
            var id = path["message/sms/status_by_id/".Length..];
            var sms = Sent.FirstOrDefault(s => s.RequestId == id);
            if (sms is null) return Json(404, new JsonObject { ["message"] = "Not found" });
            return Json(200, new JsonObject
            {
                ["status"] = "success",
                ["data"] = new JsonObject
                {
                    ["id"] = sms.Id, ["request_id"] = sms.RequestId, ["price"] = 50, ["total_price"] = 100, ["parts_count"] = 2,
                    ["status"] = StatusReport, ["to"] = sms.Phone, ["message"] = sms.Text,
                },
            });
        }
        if (path == "message/sms/get-user-messages")
        {
            if (!ListAvailable) return Json(503, new JsonObject { ["message"] = "Try later" });
            var rows = new JsonArray(Sent.Select(s => (JsonNode)new JsonObject
            {
                ["id"] = s.Id, ["request_id"] = s.RequestId, ["to"] = s.Phone, ["message"] = s.Text, ["status"] = s.Status,
            }).ToArray());
            return Json(200, new JsonObject { ["data"] = new JsonObject { ["current_page"] = 1, ["total"] = rows.Count, ["result"] = rows }, ["status"] = "success" });
        }
        return Json(404, new JsonObject { ["message"] = "Unknown endpoint " + path });
    }

    /// <summary>Queues a fault for the next send call.</summary>
    public void FailNext(Fault fault) => Faults.Enqueue(fault);

    private static async Task<Dictionary<string, string>> FormAsync(HttpContent? content, CancellationToken ct)
    {
        var form = new Dictionary<string, string>();
        if (content is MultipartFormDataContent multipart)
            foreach (var part in multipart)
                form[part.Headers.ContentDisposition!.Name!.Trim('"')] = await part.ReadAsStringAsync(ct);
        return form;
    }

    private static HttpResponseMessage Json(int status, JsonNode body) =>
        new((HttpStatusCode)status) { Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json") };

    protected override void Dispose(bool disposing) { }
}
