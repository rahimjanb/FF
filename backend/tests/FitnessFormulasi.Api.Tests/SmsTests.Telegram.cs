using System.Net;
using System.Net.Http.Json;
using FitnessFormulasi.Api.Auth;
using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features.Sms;
using FitnessFormulasi.Api.Tests.Infrastructure;
using Microsoft.EntityFrameworkCore;

namespace FitnessFormulasi.Api.Tests;

/// <summary>
/// Codes in Telegram (Telegram Gateway): the client picks Telegram or SMS and may switch; a code Telegram cannot take
/// goes by SMS when the club allows it; Telegram alone works while SMS is off; the token is write-only.
/// </summary>
public partial class SmsTests
{
    private FakeTelegramGateway Telegram => factory.Telegram;

    private async Task<SmsSettingsDto> TelegramSwitchAsync(bool enabled, bool fallback = true)
    {
        var s = await SettingsAsync();
        return await ReadAsync<SmsSettingsDto>(await _admin.PutAsJsonAsync("/api/admin/sms/telegram",
            new { enabled, smsFallback = fallback, version = s.Version }, Json));
    }

    /// <summary>The fake gateway's token in the admin panel and codes in Telegram switched on.</summary>
    private async Task<SmsSettingsDto> TelegramOnAsync(bool fallback = true)
    {
        if ((await SettingsAsync()).Telegram is not { TokenSet: true })
            (await _admin.PutAsJsonAsync("/api/admin/sms/telegram/token", new { value = FakeTelegramGateway.Token }, Json)).EnsureSuccessStatusCode();
        return await TelegramSwitchAsync(true, fallback);
    }

    private Task<HttpResponseMessage> RequestCodeViaAsync(string phone, string purpose, string? channel) =>
        factory.CreateClient().PostAsJsonAsync("/api/auth/otp", new { phone, purpose, channel }, Json);

    private Task<HttpResponseMessage> RegisterAsync(string phone, string code) =>
        factory.CreateClient().PostAsJsonAsync("/api/auth/register",
            new { phone, password = Scenario.Password, firstName = "Telegram", lastName = "Client", code }, Json);

    [Fact]
    public async Task A_code_in_Telegram_registers_and_the_token_is_never_returned()
    {
        var settings = await TelegramOnAsync();
        Assert.True(settings.Telegram!.IsActive);
        Assert.Equal("Telegram Gateway", settings.Telegram.Sender);
        Assert.Equal("••••6789", settings.Telegram.TokenMask);
        var raw = await (await _admin.GetAsync("/api/admin/sms")).Content.ReadAsStringAsync();
        Assert.DoesNotContain(FakeTelegramGateway.Token, raw);
        var stored = await WithDbAsync(db => db.SmsSettings.AsNoTracking().FirstAsync());
        Assert.DoesNotContain(FakeTelegramGateway.Token, stored.TelegramTokenCiphertext!);

        var options = await factory.CreateClient().GetFromJsonAsync<AuthOptionsDto>("/api/auth/options", Json);
        Assert.Equal(new[] { MessageChannel.Telegram, MessageChannel.Sms }, options!.CodeChannels);
        Assert.True(options.TelegramSmsFallback);

        var phone = ApiFactory.NewPhone();
        var res = await RequestCodeViaAsync(phone, "Registration", "Telegram");
        Assert.Equal(MessageChannel.Telegram, (await ReadAsync<OtpRequestResult>(res)).Channel);
        await DispatchAsync();
        var sent = Telegram.To(phone).Single();
        Assert.Matches(@"^\d{6}$", sent.Value);
        Assert.InRange(sent.Ttl!.Value, 240, 300); // until the code expires: an undelivered code is refunded
        Assert.Empty(Eskiz.To(phone));

        var message = (await MessagesToAsync(phone)).Single();
        Assert.Equal(MessageChannel.Telegram, message.Channel);
        Assert.Equal(SmsStatus.Sent, message.Status);
        Assert.Equal(sent.RequestId, message.ProviderRequestId);
        Assert.Equal(message.Id.ToString("N"), sent.Payload);
        Assert.DoesNotContain(sent.Value, message.Text);
        Assert.Null(message.PayloadCiphertext);
        Assert.DoesNotContain(sent.Value, string.Join("\n", factory.Logs.Lines));
        Assert.DoesNotContain(FakeTelegramGateway.Token, string.Join("\n", factory.Logs.Lines));
        Assert.Equal<decimal?>(9.99m, (await SettingsAsync()).Telegram!.Balance);

        var auth = await ReadAsync<AuthResponse>(await RegisterAsync(phone, sent.Value));
        Assert.True(auth.User.PhoneConfirmed);

        // Delivery is asked about a minute later; Telegram codes do not count in the SMS statistics.
        factory.Clock.Now = factory.Clock.Now.AddMinutes(2);
        await DispatchAsync();
        Assert.Equal(SmsStatus.Delivered, (await MessagesToAsync(phone)).Single().Status);
        var after = await SettingsAsync();
        Assert.True(after.Telegram!.Month.Delivered >= 1);
        var history = await _admin.GetFromJsonAsync<PagedResult<SmsMessageDto>>($"/api/admin/sms/messages?channel=Telegram&phone={phone[1..]}", Json);
        Assert.Equal(MessageChannel.Telegram, history!.Items.Single().Channel);
    }

    [Fact]
    public async Task A_number_without_Telegram_gets_the_same_code_by_SMS()
    {
        await TelegramOnAsync(fallback: true);
        var phone = ApiFactory.NewPhone();
        Telegram.NotOnTelegram.Add(phone);

        // The answer does not tell whether the number is on Telegram.
        var res = await RequestCodeViaAsync(phone, "Registration", "Telegram");
        Assert.Equal(MessageChannel.Telegram, (await ReadAsync<OtpRequestResult>(res)).Channel);
        await DispatchAsync();
        await DispatchAsync();

        var messages = await MessagesToAsync(phone);
        Assert.Equal(2, messages.Count);
        var inTelegram = messages.Single(m => m.Channel == MessageChannel.Telegram);
        Assert.Equal((SmsStatus.Failed, "provider_rejected"), (inTelegram.Status, inTelegram.ErrorCode));
        Assert.Equal(SmsStatus.Sent, messages.Single(m => m.Channel == MessageChannel.Sms).Status);
        var code = SixDigits().Match(Eskiz.To(phone).Single().Text).Value;
        Assert.Equal(HttpStatusCode.OK, (await RegisterAsync(phone, code)).StatusCode);
        Assert.StartsWith("provider_rejected: PHONE_NUMBER_NOT_FOUND", (await SettingsAsync()).Telegram!.LastError);
    }

    [Fact]
    public async Task Without_the_fallback_Telegram_errors_are_repeated_and_refusals_are_not_sent_by_SMS()
    {
        await TelegramOnAsync(fallback: false);
        var refused = ApiFactory.NewPhone();
        Telegram.NotOnTelegram.Add(refused);
        Assert.Equal(HttpStatusCode.Accepted, (await RequestCodeViaAsync(refused, "Registration", "Telegram")).StatusCode);
        await DispatchAsync();
        await DispatchAsync();
        Assert.Empty(Eskiz.To(refused));
        Assert.Equal(SmsStatus.Failed, (await MessagesToAsync(refused)).Single().Status);

        // Telegram down: the code waits and goes out on the next attempt.
        var phone = ApiFactory.NewPhone();
        Telegram.Faults.Enqueue(FakeTelegramGateway.Fault.Unavailable);
        Assert.Equal(HttpStatusCode.Accepted, (await RequestCodeViaAsync(phone, "Registration", "Telegram")).StatusCode);
        await DispatchAsync();
        var waiting = (await MessagesToAsync(phone)).Single();
        Assert.Equal((SmsStatus.Queued, "provider_unavailable"), (waiting.Status, waiting.ErrorCode));
        Assert.Empty(Telegram.To(phone));
        factory.Clock.Now = factory.Clock.Now.AddSeconds(31);
        await DispatchAsync();
        Assert.Single(Telegram.To(phone));
        Assert.Equal(SmsStatus.Sent, (await MessagesToAsync(phone)).Single().Status);
        Assert.Empty(Eskiz.To(phone));
    }

    [Fact]
    public async Task The_client_can_switch_from_Telegram_to_SMS_and_only_the_newest_code_works()
    {
        await TelegramOnAsync();
        var phone = ApiFactory.NewPhone();
        Assert.Equal(HttpStatusCode.Accepted, (await RequestCodeViaAsync(phone, "Registration", "Telegram")).StatusCode);
        await DispatchAsync();
        var telegramCode = Telegram.To(phone).Single().Value;

        // Switching is a new code: the same pause applies.
        var tooSoon = await RequestCodeViaAsync(phone, "Registration", "Sms");
        Assert.Equal(HttpStatusCode.TooManyRequests, tooSoon.StatusCode);
        Assert.Equal("otp_resend_too_soon", await Scenario.ErrorCodeAsync(tooSoon));

        factory.Clock.Now = factory.Clock.Now.AddSeconds(61);
        var res = await RequestCodeViaAsync(phone, "Registration", "Sms");
        Assert.Equal(MessageChannel.Sms, (await ReadAsync<OtpRequestResult>(res)).Channel);
        await DispatchAsync();
        var smsCode = SixDigits().Match(Eskiz.To(phone).Single().Text).Value;

        if (smsCode != telegramCode)
        {
            var old = await RegisterAsync(phone, telegramCode);
            Assert.Equal(HttpStatusCode.BadRequest, old.StatusCode);
        }
        Assert.Equal(HttpStatusCode.OK, (await RegisterAsync(phone, smsCode)).StatusCode);

        // Older apps send no channel: they keep getting SMS.
        var other = ApiFactory.NewPhone();
        var legacy = await RequestCodeAsync(other, "Registration");
        Assert.Equal(MessageChannel.Sms, (await ReadAsync<OtpRequestResult>(legacy)).Channel);
    }

    [Fact]
    public async Task Telegram_alone_sends_codes_while_SMS_is_off()
    {
        await TelegramOnAsync();
        await SaveAsync(b => { b["isEnabled"] = false; b["loginRequiresConfirmedPhone"] = true; });
        try
        {
            var options = await factory.CreateClient().GetFromJsonAsync<AuthOptionsDto>("/api/auth/options", Json);
            Assert.True(options!.Sms);
            Assert.True(options.LoginByCode);
            Assert.True(options.PhoneConfirmationAtLogin);
            Assert.Equal(new[] { MessageChannel.Telegram }, options.CodeChannels);
            Assert.False(options.TelegramSmsFallback);

            // SMS asked for, Telegram used.
            var (http, auth) = await _s.RegisterClientAsync();
            var res = await RequestCodeViaAsync(auth.User.Phone, "Login", "Sms");
            Assert.Equal(MessageChannel.Telegram, (await ReadAsync<OtpRequestResult>(res)).Channel);
            await DispatchAsync();
            var code = Telegram.To(auth.User.Phone).Single().Value;
            var login = await factory.CreateClient().PostAsJsonAsync("/api/auth/login-code", new { phone = auth.User.Phone, code }, Json);
            Assert.True((await ReadAsync<AuthResponse>(login)).User.PhoneConfirmed);

            // Only codes go to Telegram: other SMS are not queued while SMS is off.
            var clientId = await _s.ClientIdAsync(http);
            var notice = await _admin.PostAsJsonAsync($"/api/admin/clients/{clientId}/sms", new { text = "Привет" }, Json);
            Assert.Equal(HttpStatusCode.ServiceUnavailable, notice.StatusCode);
            Assert.Empty(Eskiz.To(auth.User.Phone));
        }
        finally
        {
            await SaveAsync(b => { b["isEnabled"] = true; b["loginRequiresConfirmedPhone"] = false; });
        }
    }

    [Fact]
    public async Task Telegram_codes_for_unknown_numbers_get_the_same_answer_and_are_not_sent()
    {
        await TelegramOnAsync();
        var stranger = ApiFactory.NewPhone();
        var res = await RequestCodeViaAsync(stranger, "Login", "Telegram");
        Assert.Equal(MessageChannel.Telegram, (await ReadAsync<OtpRequestResult>(res)).Channel);
        await DispatchAsync();
        Assert.Empty(Telegram.To(stranger));
        Assert.Empty(await MessagesToAsync(stranger));

        // A signed-in user may ask for the confirmation code in Telegram; an empty body still means SMS.
        var (http, auth) = await _s.RegisterClientAsync();
        var mine = await http.PostAsJsonAsync("/api/auth/phone-verification/request", new { channel = "Telegram" }, Json);
        Assert.Equal(MessageChannel.Telegram, (await ReadAsync<OtpRequestResult>(mine)).Channel);
        await DispatchAsync();
        var code = Telegram.To(auth.User.Phone).Single().Value;
        var confirm = await http.PostAsJsonAsync("/api/auth/phone-verification/confirm", new { code }, Json);
        Assert.Equal(HttpStatusCode.NoContent, confirm.StatusCode);
    }

    [Fact]
    public async Task Telegram_needs_a_token_the_check_sends_nothing_and_the_test_sends_one_code()
    {
        var current = await SettingsAsync();
        if (current.Telegram!.TokenSet)
            (await _admin.DeleteAsync("/api/admin/sms/telegram/token")).EnsureSuccessStatusCode();
        var noToken = await _admin.PutAsJsonAsync("/api/admin/sms/telegram",
            new { enabled = true, smsFallback = true, version = (await SettingsAsync()).Version }, Json);
        Assert.Equal(HttpStatusCode.Conflict, noToken.StatusCode);
        Assert.Equal("telegram_token_missing", await Scenario.ErrorCodeAsync(noToken));
        Assert.Equal(HttpStatusCode.Conflict, (await _admin.PostAsync("/api/admin/sms/telegram/check", null)).StatusCode);

        (await _admin.PutAsJsonAsync("/api/admin/sms/telegram/token", new { value = "AAEwrong-token-000000000000" }, Json)).EnsureSuccessStatusCode();
        var wrong = await ReadAsync<SmsSettingsDto>(await _admin.PostAsync("/api/admin/sms/telegram/check", null));
        Assert.False(wrong.Telegram!.LastCheck!.Ok);
        Assert.StartsWith("auth_failed", wrong.Telegram.LastCheck.Message);
        Assert.DoesNotContain("wrong-token", wrong.Telegram.LastCheck.Message);

        (await _admin.PutAsJsonAsync("/api/admin/sms/telegram/token", new { value = FakeTelegramGateway.Token }, Json)).EnsureSuccessStatusCode();
        var ok = await ReadAsync<SmsSettingsDto>(await _admin.PostAsync("/api/admin/sms/telegram/check", null));
        Assert.True(ok.Telegram!.LastCheck!.Ok, ok.Telegram.LastCheck.Message);
        Assert.Empty(Telegram.Sent);

        // Works before Telegram is switched on; nothing is queued.
        var phone = ApiFactory.NewPhone();
        var test = await ReadAsync<SmsMessageDto>(await _admin.PostAsJsonAsync("/api/admin/sms/telegram/test", new { phone }, Json));
        Assert.Equal((MessageChannel.Telegram, SmsEvent.Test, SmsStatus.Sent), (test.Channel, test.Event, test.Status));
        Assert.Single(Telegram.To(phone));
        Assert.False((await SettingsAsync()).Telegram!.Enabled);

        // The token in use cannot be removed while Telegram is on.
        await TelegramSwitchAsync(true);
        Assert.Equal(HttpStatusCode.Conflict, (await _admin.DeleteAsync("/api/admin/sms/telegram/token")).StatusCode);
        var audit = await _admin.GetFromJsonAsync<List<FitnessFormulasi.Api.Features.Integrations.AuditEntryDto>>("/api/admin/sms/audit", Json);
        Assert.Contains(audit!, a => a.Action == "telegram_token_set" || a.Action == "telegram_token_replaced");
        Assert.DoesNotContain(audit!, a => (a.Details ?? "").Contains(FakeTelegramGateway.Token));
    }
}
