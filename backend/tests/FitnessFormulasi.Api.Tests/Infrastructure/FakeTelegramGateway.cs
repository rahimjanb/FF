using System.Collections.Concurrent;
using System.Net;
using System.Text;
using System.Text.Json.Nodes;

namespace FitnessFormulasi.Api.Tests.Infrastructure;

/// <summary>
/// An in-memory Telegram Gateway (gatewayapi.telegram.org) behind the "telegram-gateway" HTTP client:
/// sendVerificationMessage and checkVerificationStatus with a bearer token, numbers that are not on Telegram, faults
/// per send call and a balance in credits. No network, nothing is charged.
/// </summary>
public sealed class FakeTelegramGateway : HttpMessageHandler
{
    public const string Token = "AAEtelegram-gateway-test-token-0123456789";
    public const decimal Price = 0.01m;

    public enum Fault
    {
        /// <summary>502 from the gateway: not accepted.</summary>
        Unavailable,
        /// <summary>No connection at all: not accepted.</summary>
        ConnectionRefused,
    }

    public sealed record Code(string RequestId, string Phone, string Value, int? Ttl, string? Payload, DateTimeOffset At)
    {
        public string Status { get; set; } = "sent";
    }

    public ConcurrentQueue<Fault> Faults { get; } = new();
    public ConcurrentQueue<Code> Sent { get; } = new();
    public ConcurrentQueue<string> Calls { get; } = new();
    /// <summary>Numbers (E.164) that have no Telegram account: the gateway refuses codes to them.</summary>
    public HashSet<string> NotOnTelegram { get; } = [];
    public decimal Balance { get; set; } = 10m;
    /// <summary>Delivery status that checkVerificationStatus reports for sent codes.</summary>
    public string StatusReport { get; set; } = "read";

    public void Reset()
    {
        Faults.Clear();
        Sent.Clear();
        Calls.Clear();
        NotOnTelegram.Clear();
        Balance = 10m;
        StatusReport = "read";
    }

    public IReadOnlyList<Code> To(string phone) => Sent.Where(c => c.Phone == phone).ToList();

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        var method = request.RequestUri!.AbsolutePath.Trim('/');
        Calls.Enqueue(method);
        var body = request.Content is null ? null : JsonNode.Parse(await request.Content.ReadAsStringAsync(ct)) as JsonObject;
        if (request.Headers.Authorization is not { Scheme: "Bearer", Parameter: Token })
            return Json(401, new JsonObject { ["ok"] = false, ["error"] = "ACCESS_TOKEN_INVALID" });

        switch (method)
        {
            case "sendVerificationMessage":
            {
                switch (Faults.TryDequeue(out var fault) ? fault : (Fault?)null)
                {
                    case Fault.Unavailable: return Json(502, new JsonObject { ["ok"] = false, ["error"] = "Bad Gateway" });
                    case Fault.ConnectionRefused: throw new HttpRequestException(HttpRequestError.ConnectionError, "Connection refused");
                }
                var phone = body?["phone_number"]?.GetValue<string>() ?? "";
                if (NotOnTelegram.Contains(phone)) return Json(400, new JsonObject { ["ok"] = false, ["error"] = "PHONE_NUMBER_NOT_FOUND" });
                if (Balance < Price) return Json(400, new JsonObject { ["ok"] = false, ["error"] = "BALANCE_NOT_ENOUGH" });
                Balance -= Price;
                var code = new Code(Guid.NewGuid().ToString("N")[..16], phone, body?["code"]?.GetValue<string>() ?? "",
                    body?["ttl"]?.GetValue<int>(), body?["payload"]?.GetValue<string>(), DateTimeOffset.UtcNow);
                Sent.Enqueue(code);
                return Json(200, new JsonObject { ["ok"] = true, ["result"] = Status(code, withBalance: true) });
            }
            case "checkVerificationStatus":
            {
                var id = body?["request_id"]?.GetValue<string>();
                var code = Sent.FirstOrDefault(c => c.RequestId == id);
                if (code is null) return Json(400, new JsonObject { ["ok"] = false, ["error"] = "REQUEST_ID_INVALID" });
                code.Status = StatusReport;
                return Json(200, new JsonObject { ["ok"] = true, ["result"] = Status(code, withBalance: false) });
            }
            default:
                return Json(404, new JsonObject { ["ok"] = false, ["error"] = "METHOD_NOT_FOUND" });
        }
    }

    private JsonObject Status(Code code, bool withBalance)
    {
        var status = new JsonObject
        {
            ["request_id"] = code.RequestId, ["phone_number"] = code.Phone, ["request_cost"] = Price,
            ["delivery_status"] = new JsonObject { ["status"] = code.Status, ["updated_at"] = code.At.ToUnixTimeSeconds() },
        };
        if (withBalance) status["remaining_balance"] = Balance;
        if (code.Payload is not null) status["payload"] = code.Payload;
        return status;
    }

    private static HttpResponseMessage Json(int status, JsonNode body) =>
        new((HttpStatusCode)status) { Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json") };
}
