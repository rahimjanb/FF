using System.ComponentModel.DataAnnotations;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using FitnessFormulasi.Api.Auth;
using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features.Integrations;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>
/// SMS gateway settings, templates, test messages and the mailing: administrators marked with <c>CanManageIntegrations</c>.
/// The history and messages to one client: any administrator.
/// </summary>
[ApiController]
[Authorize(Roles = RoleNames.Admin)]
[Produces("application/json")]
public class AdminSmsController(SmsAdminService admin, SmsService sms) : ControllerBase
{
    [HttpGet("api/admin/sms")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsSettingsDto> Get(CancellationToken ct) => admin.GetAsync(ct);

    /// <summary>Switch, account e-mail, sender, sign-in options, notices, timing and limits. The secret key is not accepted here.</summary>
    [HttpPut("api/admin/sms")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsSettingsDto> Update(UpdateSmsSettingsRequest req, CancellationToken ct) => admin.UpdateAsync(req, ct);

    /// <summary>Sets or replaces the Eskiz secret key (encrypted; never returned).</summary>
    [HttpPut("api/admin/sms/secret")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsSettingsDto> SetSecret(SetSmsSecretRequest req, CancellationToken ct) => admin.SetSecretAsync(req.Value, ct);

    [HttpDelete("api/admin/sms/secret")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsSettingsDto> DeleteSecret(CancellationToken ct) => admin.DeleteSecretAsync(ct);

    /// <summary>Signs in to Eskiz and reads the account, balance and senders. Sends no SMS.</summary>
    [HttpPost("api/admin/sms/check")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsSettingsDto> Check(CancellationToken ct) => admin.CheckAsync(ct);

    /// <summary>Sends one real SMS now (paid). In Eskiz test mode only the fixed test text is delivered.</summary>
    [HttpPost("api/admin/sms/test")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsMessageDto> Test(SmsTestRequest req, CancellationToken ct) => admin.SendTestAsync(req, ct);

    /// <summary>Codes in Telegram: switch and SMS fallback. The token is not accepted here.</summary>
    [HttpPut("api/admin/sms/telegram")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsSettingsDto> UpdateTelegram(UpdateTelegramSettingsRequest req, CancellationToken ct) => admin.UpdateTelegramAsync(req, ct);

    /// <summary>Sets or replaces the Telegram Gateway token (encrypted; never returned).</summary>
    [HttpPut("api/admin/sms/telegram/token")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsSettingsDto> SetTelegramToken(SetSmsSecretRequest req, CancellationToken ct) => admin.SetTelegramTokenAsync(req.Value, ct);

    [HttpDelete("api/admin/sms/telegram/token")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsSettingsDto> DeleteTelegramToken(CancellationToken ct) => admin.DeleteTelegramTokenAsync(ct);

    /// <summary>Asks Telegram Gateway whether it accepts the token. Sends nothing.</summary>
    [HttpPost("api/admin/sms/telegram/check")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsSettingsDto> CheckTelegram(CancellationToken ct) => admin.CheckTelegramAsync(ct);

    /// <summary>Sends a test code to Telegram now: free to the gateway account's own number, otherwise paid like a code.</summary>
    [HttpPost("api/admin/sms/telegram/test")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsMessageDto> TestTelegram(TelegramTestRequest req, CancellationToken ct) => admin.SendTelegramTestAsync(req, ct);

    [HttpGet("api/admin/sms/templates")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<List<SmsTemplateDto>> Templates(CancellationToken ct) => admin.TemplatesAsync(ct);

    /// <summary>Text of an event in a language ("ru", "uz") and whether Eskiz approved it. Unapproved texts are not sent.</summary>
    [HttpPut("api/admin/sms/templates/{ev}/{language}")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsTemplateDto> UpdateTemplate(SmsEvent ev, string language, UpdateSmsTemplateRequest req, CancellationToken ct) =>
        admin.UpdateTemplateAsync(ev, language, req, ct);

    /// <summary>Templates in the Eskiz cabinet with their moderation status.</summary>
    [HttpGet("api/admin/sms/provider-templates")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<IReadOnlyList<SmsProviderTemplate>> ProviderTemplates(CancellationToken ct) => admin.ProviderTemplatesAsync(ct);

    /// <summary>Promotional SMS to clients who agreed to them (DryRun: only the number of recipients).</summary>
    [HttpPost("api/admin/sms/broadcast")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<SmsBroadcastDto> Broadcast(SmsBroadcastRequest req, CancellationToken ct) => admin.BroadcastAsync(req, ct);

    [HttpGet("api/admin/sms/audit")]
    [Authorize(Policy = Permissions.ManageIntegrations)]
    public Task<List<AuditEntryDto>> Audit(CancellationToken ct) => admin.AuditAsync(ct);

    /// <summary>History, newest first.</summary>
    [HttpGet("api/admin/sms/messages")]
    public Task<PagedResult<SmsMessageDto>> Messages([FromQuery] SmsMessageQuery query, CancellationToken ct) => admin.MessagesAsync(query, ct);

    /// <summary>One message; <c>refresh=true</c> asks the provider for the delivery status first.</summary>
    [HttpGet("api/admin/sms/messages/{id:guid}")]
    public Task<SmsMessageDto> Message(Guid id, [FromQuery] bool refresh, CancellationToken ct) => sms.GetMessageStatusAsync(id, refresh, ct);

    /// <summary>A message from the club to one client.</summary>
    [HttpPost("api/admin/clients/{clientId:guid}/sms")]
    public async Task<ActionResult<SmsMessageDto>> SendToClient(Guid clientId, ClientSmsRequest req, CancellationToken ct) =>
        StatusCode(StatusCodes.Status201Created, await admin.SendToClientAsync(clientId, req.Text, ct));
}

/// <summary>
/// Delivery reports from Eskiz. The address carries a random secret that only this server and the messages it sent
/// know; a report changes only a message sent to exactly the reported number. Always answers quickly.
/// </summary>
[ApiController]
[Route("api/sms/eskiz/callback")]
[AllowAnonymous]
public class SmsCallbackController(AppDbContext db, SmsService sms, ILogger<SmsCallbackController> logger) : ControllerBase
{
    [HttpPost("{token}")]
    [RequestSizeLimit(16_384)]
    public async Task<IActionResult> Eskiz(string token, CancellationToken ct)
    {
        var expected = await db.SmsSettings.OrderBy(s => s.CreatedAt).Select(s => s.CallbackToken).FirstOrDefaultAsync(ct);
        if (expected is null || !CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(token), Encoding.UTF8.GetBytes(expected)))
            return NotFound();

        var report = new EskizCallback();
        try
        {
            if (Request.HasFormContentType)
            {
                var form = await Request.ReadFormAsync(ct);
                report.request_id = form["request_id"];
                report.message_id = form["message_id"];
                report.user_sms_id = form["user_sms_id"];
                report.phone_number = form["phone_number"];
                report.sms_count = form["sms_count"];
                report.status = form["status"];
                report.status_date = form["status_date"];
            }
            else
            {
                using var reader = new StreamReader(Request.Body, Encoding.UTF8);
                var body = JsonNode.Parse(await reader.ReadToEndAsync(ct)) as JsonObject;
                string? Field(string name) => body?[name] switch
                {
                    JsonValue v when v.TryGetValue<string>(out var s) => s,
                    JsonValue v => v.ToJsonString(),
                    _ => null,
                };
                report.request_id = Field("request_id");
                report.message_id = Field("message_id");
                report.user_sms_id = Field("user_sms_id");
                report.phone_number = Field("phone_number");
                report.sms_count = Field("sms_count");
                report.status = Field("status");
                report.status_date = Field("status_date");
            }
        }
        catch (JsonException)
        {
            return BadRequest();
        }
        if (string.IsNullOrWhiteSpace(report.status) || report.status.Length > 32) return BadRequest();

        var matched = await sms.ProcessCallbackAsync(report, ct);
        if (!matched) logger.LogInformation("Eskiz delivery report for an unknown message ignored");
        return Ok(new { matched });
    }
}

public record SmsPreferencesDto(bool RemindersAllowed, bool MarketingAllowed, string Language, DateTimeOffset? MarketingChangedAt);

public class UpdateSmsPreferencesRequest
{
    public bool RemindersAllowed { get; set; } = true;
    public bool MarketingAllowed { get; set; }
    [Required, RegularExpression("^(ru|uz)$")] public string Language { get; set; } = "ru";
}

/// <summary>
/// The signed-in user's SMS choices: membership reminders (on by default), promotions (only after an explicit yes,
/// withdrawable at any time) and the language of SMS. Codes and account notices are always sent.
/// </summary>
[ApiController]
[Route("api/me/sms-preferences")]
[Authorize, AllowWithPendingPhoneConfirmation]
[Produces("application/json")]
public class SmsPreferencesController(AppDbContext db, ICurrentUser currentUser, IClubClock clock) : ControllerBase
{
    [HttpGet]
    public async Task<SmsPreferencesDto> Get(CancellationToken ct)
    {
        var c = await db.SmsConsents.AsNoTracking().SingleOrDefaultAsync(x => x.UserId == currentUser.Id, ct);
        return c is null ? new SmsPreferencesDto(true, false, SmsText.Ru, null)
            : new SmsPreferencesDto(c.RemindersAllowed, c.MarketingAllowed, c.Language, c.MarketingChangedAt);
    }

    [HttpPut]
    public async Task<SmsPreferencesDto> Update(UpdateSmsPreferencesRequest req, CancellationToken ct)
    {
        var c = await db.SmsConsents.SingleOrDefaultAsync(x => x.UserId == currentUser.Id, ct);
        if (c is null) db.SmsConsents.Add(c = new SmsConsent { UserId = currentUser.Id });
        var now = clock.UtcNow;
        if (c.MarketingAllowed != req.MarketingAllowed)
        {
            c.MarketingChangedAt = now;
            db.AuditLog.Add(new AuditLogEntry
            {
                UserId = currentUser.Id, Action = req.MarketingAllowed ? "sms_marketing_consent_given" : "sms_marketing_consent_withdrawn",
                Target = $"user:{currentUser.Id}",
            });
        }
        c.RemindersAllowed = req.RemindersAllowed;
        c.MarketingAllowed = req.MarketingAllowed;
        c.Language = SmsText.NormalizeLanguage(req.Language);
        c.UpdatedAt = now;
        await db.SaveChangesAsync(ct);
        return new SmsPreferencesDto(c.RemindersAllowed, c.MarketingAllowed, c.Language, c.MarketingChangedAt);
    }
}
