using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.RegularExpressions;
using FitnessFormulasi.Api.Auth;
using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features;
using FitnessFormulasi.Api.Features.Payments;
using FitnessFormulasi.Api.Features.Sms;
using FitnessFormulasi.Api.Tests.Infrastructure;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;

namespace FitnessFormulasi.Api.Tests;

/// <summary>
/// SMS through Eskiz end to end: settings, codes (registration, sign-in, password reset, phone change), membership and
/// visit notices, reminders, the queue (retries, unknown outcomes, token expiry, balance), delivery reports, consent,
/// languages and limits; codes in Telegram (SmsTests.Telegram.cs). The Eskiz API is <see cref="FakeEskiz"/> and Telegram
/// Gateway is <see cref="FakeTelegramGateway"/>; no real SMS or Telegram message is sent.
/// </summary>
[Collection(SmsCollection.Name)]
public partial class SmsTests(ApiFactory factory) : IAsyncLifetime
{
    private readonly Scenario _s = new(factory);
    private static JsonSerializerOptions Json => ApiFactory.Json;
    private FakeEskiz Eskiz => factory.Eskiz;
    private HttpClient _admin = null!;

    public async Task InitializeAsync()
    {
        factory.Clock.Now = DateTimeOffset.UtcNow;
        Eskiz.Reset();
        factory.Telegram.Reset();
        _admin = await factory.AdminAsync();
        await WithDbAsync(db => db.SmsMessages.Where(m => m.Status == SmsStatus.Queued || m.Status == SmsStatus.Unknown)
            .ExecuteUpdateAsync(s => s.SetProperty(m => m.Status, SmsStatus.Cancelled)));
        await ConfigureAsync();
        // Codes in Telegram stay off unless a test switches them on.
        if ((await SettingsAsync()).Telegram is { Enabled: true }) await TelegramSwitchAsync(false);
    }

    public Task DisposeAsync()
    {
        factory.Clock.Now = DateTimeOffset.UtcNow;
        return Task.CompletedTask;
    }

    // ---- helpers ----

    private async Task<SmsSettingsDto> SettingsAsync() => (await _admin.GetFromJsonAsync<SmsSettingsDto>("/api/admin/sms", Json))!;

    private async Task<SmsSettingsDto> SaveAsync(Action<Dictionary<string, object?>> change)
    {
        var s = await SettingsAsync();
        var body = new Dictionary<string, object?>
        {
            ["isEnabled"] = s.IsEnabled, ["email"] = s.Email, ["senderId"] = s.SenderId,
            ["registrationRequiresCode"] = s.RegistrationRequiresCode, ["loginByCodeEnabled"] = s.LoginByCodeEnabled,
            ["passwordResetEnabled"] = s.PasswordResetEnabled, ["loginRequiresConfirmedPhone"] = s.LoginRequiresConfirmedPhone,
            ["disabledEvents"] = s.Events.Where(e => !e.Enabled).Select(e => e.Event.ToString()).ToList(),
            ["expiringSoonDays"] = s.ExpiringSoonDays, ["reminderHour"] = s.ReminderHour, ["quietHoursStart"] = s.QuietHoursStart,
            ["quietHoursEnd"] = s.QuietHoursEnd, ["dailyLimit"] = s.DailyLimit, ["perPhoneDailyLimit"] = s.PerPhoneDailyLimit,
            ["pricePerPart"] = s.PricePerPart, ["lowBalanceThreshold"] = s.LowBalanceThreshold, ["version"] = s.Version,
        };
        change(body);
        var res = await _admin.PutAsJsonAsync("/api/admin/sms", body, Json);
        Assert.True(res.IsSuccessStatusCode, $"{res.StatusCode}: {await res.Content.ReadAsStringAsync()}");
        return (await res.Content.ReadFromJsonAsync<SmsSettingsDto>(Json))!;
    }

    /// <summary>SMS on with the fake Eskiz account, every text approved, no quiet hours; codes by SMS allowed everywhere.</summary>
    private async Task ConfigureAsync()
    {
        var s = await SettingsAsync();
        if (!s.SecretSet)
            (await _admin.PutAsJsonAsync("/api/admin/sms/secret", new { value = FakeEskiz.Secret }, Json)).EnsureSuccessStatusCode();
        await SaveAsync(b =>
        {
            b["isEnabled"] = true; b["email"] = FakeEskiz.Email; b["senderId"] = "FitnessF"; b["registrationRequiresCode"] = false;
            b["loginByCodeEnabled"] = true; b["passwordResetEnabled"] = true; b["disabledEvents"] = new List<string>();
            b["quietHoursStart"] = 0; b["quietHoursEnd"] = 0; b["reminderHour"] = 0; b["expiringSoonDays"] = 3; b["dailyLimit"] = 1000;
            b["perPhoneDailyLimit"] = 5; b["pricePerPart"] = 50m;
        });
        var templates = (await _admin.GetFromJsonAsync<List<SmsTemplateDto>>("/api/admin/sms/templates", Json))!;
        foreach (var t in templates.Where(t => !t.IsApproved))
            (await _admin.PutAsJsonAsync($"/api/admin/sms/templates/{t.Event}/{t.Language}",
                new { text = t.Text, isApproved = true, version = t.Version }, Json)).EnsureSuccessStatusCode();
    }

    private async Task<int> DispatchAsync()
    {
        await using var scope = factory.Services.CreateAsyncScope();
        return await scope.ServiceProvider.GetRequiredService<SmsDispatcher>().RunOnceAsync(default);
    }

    private async Task<T> WithDbAsync<T>(Func<AppDbContext, Task<T>> work)
    {
        await using var scope = factory.Services.CreateAsyncScope();
        return await work(scope.ServiceProvider.GetRequiredService<AppDbContext>());
    }

    private Task<List<SmsMessage>> MessagesToAsync(string phone) =>
        WithDbAsync(db => db.SmsMessages.AsNoTracking().Where(m => m.Phone == phone).OrderBy(m => m.CreatedAt).ThenBy(m => m.Id).ToListAsync());

    private Task<HttpResponseMessage> RequestCodeAsync(string phone, string purpose, string? language = null) =>
        factory.CreateClient().PostAsJsonAsync("/api/auth/otp", new { phone, purpose, language }, Json);

    /// <summary>Requests a code, sends the queue and reads the code from the SMS that reached Eskiz.</summary>
    private async Task<string> CodeAsync(string phone, string purpose, string? language = null)
    {
        var res = await RequestCodeAsync(phone, purpose, language);
        Assert.True(res.StatusCode == HttpStatusCode.Accepted, $"{res.StatusCode}: {await res.Content.ReadAsStringAsync()}");
        await DispatchAsync();
        var sms = Eskiz.To(phone).LastOrDefault() ?? throw new Xunit.Sdk.XunitException("No SMS reached Eskiz");
        return SixDigits().Match(sms.Text).Value;
    }

    private static async Task<T> ReadAsync<T>(HttpResponseMessage res)
    {
        Assert.True(res.IsSuccessStatusCode, $"{res.StatusCode}: {await res.Content.ReadAsStringAsync()}");
        return (await res.Content.ReadFromJsonAsync<T>(Json))!;
    }

    [GeneratedRegex(@"\b\d{6}\b")]
    private static partial Regex SixDigits();

    // ---- settings ----

    [Fact]
    public async Task Settings_never_return_the_secret_and_the_check_signs_in_to_eskiz()
    {
        var before = Eskiz.Logins;
        var checkedSettings = await ReadAsync<SmsSettingsDto>(await _admin.PostAsync("/api/admin/sms/check", null));
        Assert.True(Eskiz.Logins > before, "the check must sign in afresh");
        Assert.True(checkedSettings.LastCheck!.Ok, checkedSettings.LastCheck.Message);
        Assert.Contains("Fitness Club", checkedSettings.LastCheck.Message);
        Assert.Equal(125000, checkedSettings.Balance);
        Assert.True(checkedSettings.IsActive);
        Assert.Equal("Eskiz", checkedSettings.Provider);
        Assert.Equal("FitnessF", checkedSettings.EffectiveSenderId);
        Assert.True(checkedSettings.CallbackConfigured);
        Assert.Equal("••••-123", checkedSettings.SecretMask);

        var raw = await (await _admin.GetAsync("/api/admin/sms")).Content.ReadAsStringAsync();
        Assert.DoesNotContain(FakeEskiz.Secret, raw);
        Assert.DoesNotContain(FakeEskiz.Secret, string.Join("\n", factory.Logs.Lines));
        Assert.DoesNotContain("tok-", string.Join("\n", factory.Logs.Lines));
        var stored = await WithDbAsync(db => db.SmsSettings.AsNoTracking().FirstAsync());
        Assert.DoesNotContain(FakeEskiz.Secret, stored.SecretKeyCiphertext!);

        // Other roles cannot read SMS settings.
        var trainer = await _s.CreateTrainerAsync(_admin);
        Assert.Equal(HttpStatusCode.Forbidden, (await trainer.Http.GetAsync("/api/admin/sms")).StatusCode);
    }

    [Fact]
    public async Task Wrong_secret_shows_up_in_the_check_and_switching_on_needs_credentials()
    {
        (await _admin.PutAsJsonAsync("/api/admin/sms/secret", new { value = "wrong-secret-0000" }, Json)).EnsureSuccessStatusCode();
        try
        {
            var s = await ReadAsync<SmsSettingsDto>(await _admin.PostAsync("/api/admin/sms/check", null));
            Assert.False(s.LastCheck!.Ok);
            Assert.StartsWith("auth_failed", s.LastCheck.Message);
            Assert.DoesNotContain("wrong-secret", s.LastCheck.Message);
        }
        finally
        {
            (await _admin.PutAsJsonAsync("/api/admin/sms/secret", new { value = FakeEskiz.Secret }, Json)).EnsureSuccessStatusCode();
        }

        var stale = await SettingsAsync();
        await SaveAsync(b => b["dailyLimit"] = 999);
        var conflict = await _admin.PutAsJsonAsync("/api/admin/sms", new { isEnabled = true, version = stale.Version }, Json);
        Assert.Equal(HttpStatusCode.Conflict, conflict.StatusCode);
    }

    // ---- codes ----

    [Fact]
    public async Task Registration_with_a_code_confirms_the_phone_and_the_code_is_stored_only_as_a_hash()
    {
        await SaveAsync(b => b["registrationRequiresCode"] = true);
        try
        {
            var options = await factory.CreateClient().GetFromJsonAsync<AuthOptionsDto>("/api/auth/options", Json);
            Assert.True(options!.RegistrationRequiresCode);

            var phone = ApiFactory.NewPhone();
            var http = factory.CreateClient();
            var noCode = await http.PostAsJsonAsync("/api/auth/register",
                new { phone, password = Scenario.Password, firstName = "Ali", lastName = "V" }, Json);
            Assert.Equal(HttpStatusCode.BadRequest, noCode.StatusCode);
            Assert.Equal("code_required", await Scenario.ErrorCodeAsync(noCode));

            var code = await CodeAsync(phone, "Registration");
            var sms = Eskiz.To(phone).Single();
            Assert.Equal($"Fitness Formula. Код подтверждения: {code}. Никому не сообщайте его.", sms.Text);
            Assert.Equal("FitnessF", sms.From);
            Assert.StartsWith("https://api.club.test/api/sms/eskiz/callback/", sms.CallbackUrl);

            // Nothing stored reveals the code.
            var entry = await WithDbAsync(db => db.PhoneVerificationCodes.AsNoTracking().SingleAsync(c => c.Phone == phone));
            Assert.DoesNotContain(code, entry.CodeHash);
            Assert.Equal(64, entry.CodeHash.Length);
            var message = (await MessagesToAsync(phone)).Single();
            Assert.DoesNotContain(code, message.Text);
            Assert.Contains("******", message.Text);
            Assert.Null(message.PayloadCiphertext);
            Assert.Equal(SmsStatus.Sent, message.Status);
            Assert.DoesNotContain(code, string.Join("\n", factory.Logs.Lines));

            var wrong = await http.PostAsJsonAsync("/api/auth/register",
                new { phone, password = Scenario.Password, firstName = "Ali", lastName = "V", code = code == "000000" ? "111111" : "000000" }, Json);
            Assert.Equal("invalid_code", await Scenario.ErrorCodeAsync(wrong));
            var auth = await ReadAsync<AuthResponse>(await http.PostAsJsonAsync("/api/auth/register",
                new { phone, password = Scenario.Password, firstName = "Ali", lastName = "V", code, language = "uz" }, Json));
            Assert.True(auth.User.PhoneConfirmed);

            // The code works once.
            var again = await http.PostAsJsonAsync("/api/auth/register",
                new { phone = ApiFactory.NewPhone(), password = Scenario.Password, firstName = "B", lastName = "C", code }, Json);
            Assert.Equal(HttpStatusCode.BadRequest, again.StatusCode);
        }
        finally
        {
            await SaveAsync(b => b["registrationRequiresCode"] = false);
        }
    }

    [Fact]
    public async Task A_new_code_only_after_a_minute_wrong_codes_burn_it_and_it_expires()
    {
        var phone = ApiFactory.NewPhone();
        await CodeAsync(phone, "Registration");
        var tooSoon = await RequestCodeAsync(phone, "Registration");
        Assert.Equal(HttpStatusCode.TooManyRequests, tooSoon.StatusCode);
        var body = await tooSoon.Content.ReadFromJsonAsync<JsonElement>(Json);
        Assert.Equal("otp_resend_too_soon", body.GetProperty("code").GetString());
        Assert.InRange(body.GetProperty("retryAfter").GetInt32(), 1, 60);
        Assert.NotNull(tooSoon.Headers.RetryAfter);

        factory.Clock.Now = factory.Clock.Now.AddSeconds(61);
        var code = await CodeAsync(phone, "Registration");
        var http = factory.CreateClient();
        object Register(string c) => new { phone, password = Scenario.Password, firstName = "A", lastName = "B", code = c };
        var wrong = code == "000000" ? "111111" : "000000";
        for (var i = 0; i < 4; i++)
            Assert.Equal("invalid_code", await Scenario.ErrorCodeAsync(await http.PostAsJsonAsync("/api/auth/register", Register(wrong), Json)));
        Assert.Equal("code_attempts_exceeded", await Scenario.ErrorCodeAsync(await http.PostAsJsonAsync("/api/auth/register", Register(wrong), Json)));
        // Burnt: even the right code no longer works.
        Assert.Equal("invalid_code", await Scenario.ErrorCodeAsync(await http.PostAsJsonAsync("/api/auth/register", Register(code), Json)));

        factory.Clock.Now = factory.Clock.Now.AddSeconds(61);
        var fresh = await CodeAsync(phone, "Registration");
        factory.Clock.Now = factory.Clock.Now.AddMinutes(6);
        Assert.Equal("code_expired", await Scenario.ErrorCodeAsync(await http.PostAsJsonAsync("/api/auth/register", Register(fresh), Json)));
    }

    [Fact]
    public async Task Codes_are_limited_per_number_against_sms_bombing()
    {
        var phone = ApiFactory.NewPhone();
        for (var i = 0; i < 5; i++)
        {
            Assert.Equal(HttpStatusCode.Accepted, (await RequestCodeAsync(phone, "Registration")).StatusCode);
            factory.Clock.Now = factory.Clock.Now.AddSeconds(61);
        }
        var limited = await RequestCodeAsync(phone, "Registration");
        Assert.Equal(HttpStatusCode.TooManyRequests, limited.StatusCode);
        Assert.Equal("otp_limit_phone", await Scenario.ErrorCodeAsync(limited));
    }

    [Fact]
    public async Task Codes_are_limited_per_ip_address()
    {
        await using var scope = factory.Services.CreateAsyncScope();
        var otp = scope.ServiceProvider.GetRequiredService<OtpService>();
        var ip = $"10.9.{Random.Shared.Next(255)}.{Random.Shared.Next(255)}";
        for (var i = 0; i < 10; i++) await otp.RequestAsync(ApiFactory.NewPhone(), VerificationPurpose.Registration, "ru", ip, null, default);
        var e = await Assert.ThrowsAsync<ApiException>(() =>
            otp.RequestAsync(ApiFactory.NewPhone(), VerificationPurpose.Registration, "ru", ip, null, default));
        Assert.Equal("otp_limit_ip", e.Code);
        // The address itself is not stored.
        Assert.False(await WithDbAsync(db => db.PhoneVerificationCodes.AnyAsync(c => c.RequestIpHash == ip)));
    }

    [Fact]
    public async Task Sign_in_by_code_and_no_sms_for_unknown_numbers()
    {
        var phone = ApiFactory.NewPhone();
        await _s.RegisterClientAsync(phone);
        var code = await CodeAsync(phone, "Login");
        var auth = await ReadAsync<AuthResponse>(await factory.CreateClient().PostAsJsonAsync("/api/auth/login-code", new { phone, code }, Json));
        Assert.Equal(RoleNames.Client, auth.User.Role);
        Assert.True(auth.User.PhoneConfirmed);
        var reuse = await factory.CreateClient().PostAsJsonAsync("/api/auth/login-code", new { phone, code }, Json);
        Assert.Equal(HttpStatusCode.BadRequest, reuse.StatusCode);

        // Same answer for a number without an account, but nothing is sent.
        var stranger = ApiFactory.NewPhone();
        Assert.Equal(HttpStatusCode.Accepted, (await RequestCodeAsync(stranger, "Login")).StatusCode);
        await DispatchAsync();
        Assert.Empty(Eskiz.To(stranger));
        Assert.Empty(await MessagesToAsync(stranger));

        await SaveAsync(b => b["loginByCodeEnabled"] = false);
        try
        {
            Assert.Equal(HttpStatusCode.Forbidden, (await RequestCodeAsync(ApiFactory.NewPhone(), "Login")).StatusCode);
            Assert.False((await factory.CreateClient().GetFromJsonAsync<AuthOptionsDto>("/api/auth/options", Json))!.LoginByCode);
        }
        finally
        {
            await SaveAsync(b => b["loginByCodeEnabled"] = true);
        }
    }

    [Fact]
    public async Task Password_reset_by_code_replaces_the_password_and_signs_out_other_sessions()
    {
        var phone = ApiFactory.NewPhone();
        var (old, _) = await _s.RegisterClientAsync(phone);
        var code = await CodeAsync(phone, "PasswordReset");
        var auth = await ReadAsync<AuthResponse>(await factory.CreateClient().PostAsJsonAsync("/api/auth/password-reset",
            new { phone, code, newPassword = "NewSecret456" }, Json));
        Assert.False(auth.User.MustChangePassword);
        Assert.Equal(HttpStatusCode.Unauthorized,
            (await factory.CreateClient().PostAsJsonAsync("/api/auth/login", new { phone, password = Scenario.Password }, Json)).StatusCode);
        (await factory.CreateClient().PostAsJsonAsync("/api/auth/login", new { phone, password = "NewSecret456" }, Json)).EnsureSuccessStatusCode();
    }

    [Fact]
    public async Task Phone_change_moves_the_account_and_tells_the_old_number()
    {
        var phone = ApiFactory.NewPhone();
        var (http, _) = await _s.RegisterClientAsync(phone);
        var newPhone = ApiFactory.NewPhone();
        var taken = await http.PostAsJsonAsync("/api/auth/phone-change/request", new { phone }, Json);
        Assert.Equal("phone_unchanged", await Scenario.ErrorCodeAsync(taken));

        Assert.Equal(HttpStatusCode.Accepted, (await http.PostAsJsonAsync("/api/auth/phone-change/request", new { phone = newPhone }, Json)).StatusCode);
        await DispatchAsync();
        var code = SixDigits().Match(Eskiz.To(newPhone).Single().Text).Value;

        // Someone else cannot use the code sent for this account.
        var (other, _) = await _s.RegisterClientAsync();
        Assert.Equal(HttpStatusCode.BadRequest,
            (await other.PostAsJsonAsync("/api/auth/phone-change/confirm", new { phone = newPhone, code }, Json)).StatusCode);

        var auth = await ReadAsync<AuthResponse>(await http.PostAsJsonAsync("/api/auth/phone-change/confirm", new { phone = newPhone, code }, Json));
        Assert.Equal(newPhone, auth.User.Phone);
        Assert.True(auth.User.PhoneConfirmed);
        await DispatchAsync();
        var notice = Eskiz.To(phone).Single();
        Assert.Contains("номер аккаунта изменён", notice.Text);
        Assert.Contains(SmsText.MaskPhone(newPhone), notice.Text);
        (await factory.CreateClient().PostAsJsonAsync("/api/auth/login", new { phone = newPhone, password = Scenario.Password }, Json))
            .EnsureSuccessStatusCode();
    }

    [Fact]
    public async Task Phone_confirmation_of_a_signed_in_user()
    {
        var phone = ApiFactory.NewPhone();
        var (http, _) = await _s.RegisterClientAsync(phone);
        Assert.Equal(HttpStatusCode.Accepted, (await http.PostAsync("/api/auth/phone-verification/request", null)).StatusCode);
        await DispatchAsync();
        var code = SixDigits().Match(Eskiz.To(phone).Single().Text).Value;
        Assert.Equal(HttpStatusCode.NoContent, (await http.PostAsJsonAsync("/api/auth/phone-verification/confirm", new { code }, Json)).StatusCode);
        Assert.True((await http.GetFromJsonAsync<AuthUserDto>("/api/auth/me", Json))!.PhoneConfirmed);
    }

    [Fact]
    public async Task An_unconfirmed_number_must_be_confirmed_at_sign_in_when_the_club_requires_it()
    {
        var phone = ApiFactory.NewPhone();
        await _s.RegisterClientAsync(phone);
        await SaveAsync(b => b["loginRequiresConfirmedPhone"] = true);
        try
        {
            Assert.True((await factory.CreateClient().GetFromJsonAsync<AuthOptionsDto>("/api/auth/options", Json))!.PhoneConfirmationAtLogin);
            var (http, auth) = await factory.RawLoginAsync(phone, Scenario.Password);
            Assert.True(auth.User.PhoneConfirmationRequired);

            // Everything else is closed until the number is confirmed.
            var blocked = await http.GetAsync("/api/me/profile");
            Assert.Equal(HttpStatusCode.Forbidden, blocked.StatusCode);
            Assert.Equal("phone_confirmation_required", await Scenario.ErrorCodeAsync(blocked));
            Assert.True((await http.GetFromJsonAsync<AuthUserDto>("/api/auth/me", Json))!.PhoneConfirmationRequired);
            (await http.GetAsync("/api/me/sms-preferences")).EnsureSuccessStatusCode();

            Assert.Equal(HttpStatusCode.Accepted, (await http.PostAsync("/api/auth/phone-verification/request", null)).StatusCode);
            await DispatchAsync();
            var code = SixDigits().Match(Eskiz.To(phone).Single().Text).Value;
            Assert.Equal(HttpStatusCode.NoContent,
                (await http.PostAsJsonAsync("/api/auth/phone-verification/confirm", new { code }, Json)).StatusCode);
            (await http.GetAsync("/api/me/profile")).EnsureSuccessStatusCode();
            var me = await http.GetFromJsonAsync<AuthUserDto>("/api/auth/me", Json);
            Assert.True(me!.PhoneConfirmed);
            Assert.False(me.PhoneConfirmationRequired);

            // Administrators are not affected: the admin panel has no code entry.
            Assert.False((await _admin.GetFromJsonAsync<AuthUserDto>("/api/auth/me", Json))!.PhoneConfirmationRequired);
            (await _admin.GetAsync("/api/admin/clients")).EnsureSuccessStatusCode();
        }
        finally
        {
            await SaveAsync(b => b["loginRequiresConfirmedPhone"] = false);
        }

        // Switched off: an unconfirmed client works as before.
        var other = ApiFactory.NewPhone();
        var (otherHttp, otherAuth) = await _s.RegisterClientAsync(other);
        Assert.False(otherAuth.User.PhoneConfirmationRequired);
        (await otherHttp.GetAsync("/api/me/profile")).EnsureSuccessStatusCode();
    }

    [Fact]
    public async Task Codes_go_out_even_when_eskiz_is_down_for_a_moment()
    {
        var phone = ApiFactory.NewPhone();
        Eskiz.FailNext(FakeEskiz.Fault.Unavailable);
        Assert.Equal(HttpStatusCode.Accepted, (await RequestCodeAsync(phone, "Registration")).StatusCode);
        await DispatchAsync();
        var message = (await MessagesToAsync(phone)).Single();
        Assert.Equal(SmsStatus.Queued, message.Status);
        Assert.Equal("provider_unavailable", message.ErrorCode);
        Assert.Equal(factory.Clock.Now.AddSeconds(30), message.NextAttemptAt);
        Assert.NotNull(message.PayloadCiphertext);

        factory.Clock.Now = factory.Clock.Now.AddSeconds(31);
        await DispatchAsync();
        Assert.Single(Eskiz.To(phone));
        Assert.Equal(SmsStatus.Sent, (await MessagesToAsync(phone)).Single().Status);
        var settings = await SettingsAsync();
        Assert.StartsWith("provider_unavailable", settings.LastError);
    }

    // ---- business events ----

    [Fact]
    public async Task Membership_purchase_and_renewal_send_one_sms_each_in_the_clients_language()
    {
        var phone = ApiFactory.NewPhone();
        var (http, _) = await _s.RegisterClientAsync(phone);
        (await http.PutAsJsonAsync("/api/me/sms-preferences", new { remindersAllowed = true, marketingAllowed = false, language = "uz" }, Json))
            .EnsureSuccessStatusCode();
        var clientId = await _s.ClientIdAsync(http);
        var plan = await _s.CreatePlanAsync(_admin, days: 30);
        var first = await ReadAsync<MembershipDto>(await _s.AssignAsync(_admin, clientId, plan.Id));
        await _s.AssignAsync(_admin, clientId, plan.Id, first.EndDate.AddDays(1));
        await DispatchAsync();

        var texts = Eskiz.To(phone).Select(s => s.Text).ToList();
        Assert.Equal(2, texts.Count);
        Assert.Equal($"Fitness Formula: Test, {plan.Name} abonementi rasmiylashtirildi. {first.EndDate:dd.MM.yyyy} gacha amal qiladi.", texts[0]);
        Assert.Contains("uzaytirildi", texts[1]);
        var events = (await MessagesToAsync(phone)).Select(m => m.Event).ToList();
        Assert.Equal([SmsEvent.SubscriptionPurchased, SmsEvent.SubscriptionRenewed], events);
    }

    [Fact]
    public async Task Unapproved_or_switched_off_texts_are_not_sent()
    {
        var phone = ApiFactory.NewPhone();
        var (http, _) = await _s.RegisterClientAsync(phone);
        var clientId = await _s.ClientIdAsync(http);
        var plan = await _s.CreatePlanAsync(_admin);
        var template = (await _admin.GetFromJsonAsync<List<SmsTemplateDto>>("/api/admin/sms/templates", Json))!
            .Single(t => t.Event == SmsEvent.SubscriptionPurchased && t.Language == "ru");
        (await _admin.PutAsJsonAsync("/api/admin/sms/templates/SubscriptionPurchased/ru",
            new { text = template.Text, isApproved = false, version = template.Version }, Json)).EnsureSuccessStatusCode();
        try
        {
            await _s.AssignAsync(_admin, clientId, plan.Id);
            await DispatchAsync();
            Assert.Empty(Eskiz.To(phone));
            var m = (await MessagesToAsync(phone)).Single();
            Assert.Equal(SmsStatus.Cancelled, m.Status);
            Assert.Equal("template_not_approved", m.ErrorCode);
        }
        finally
        {
            await ConfigureAsync();
        }

        var phone2 = ApiFactory.NewPhone();
        var (http2, _) = await _s.RegisterClientAsync(phone2);
        await SaveAsync(b => b["disabledEvents"] = new List<string> { "SubscriptionPurchased" });
        try
        {
            await _s.AssignAsync(_admin, await _s.ClientIdAsync(http2), plan.Id);
            Assert.Empty(await MessagesToAsync(phone2));
        }
        finally
        {
            await SaveAsync(b => b["disabledEvents"] = new List<string>());
        }

        // Unknown variables and a code text without {Code} are refused.
        var bad = await _admin.PutAsJsonAsync("/api/admin/sms/templates/LoginOtp/ru", new { text = "Код {Pin}", isApproved = true, version = 0 }, Json);
        Assert.Equal("template_unknown_variables", await Scenario.ErrorCodeAsync(bad));
    }

    [Fact]
    public async Task First_visit_and_last_visit_on_a_limited_plan_but_not_every_visit()
    {
        var phone = ApiFactory.NewPhone();
        var (http, _) = await _s.RegisterClientAsync(phone);
        var clientId = await _s.ClientIdAsync(http);
        var plan = await _s.CreatePlanAsync(_admin, days: 30, visitLimit: 3);
        // Started yesterday: just after midnight "30 minutes ago" is still yesterday, before a membership starting today.
        (await _s.AssignAsync(_admin, clientId, plan.Id, Scenario.Today(factory).AddDays(-1))).EnsureSuccessStatusCode();
        for (var i = 0; i < 3; i++)
        {
            (await _admin.PostAsJsonAsync("/api/admin/visits", new { clientId, visitedAt = factory.Clock.Now.AddMinutes(-30 + i) }, Json))
                .EnsureSuccessStatusCode();
        }
        var events = (await MessagesToAsync(phone)).Select(m => m.Event).ToList();
        Assert.Equal([SmsEvent.SubscriptionPurchased, SmsEvent.FirstVisit, SmsEvent.ImportantVisitNotification], events);
    }

    [Fact]
    public async Task Reminders_before_and_after_the_end_once_and_only_for_memberships_running_out()
    {
        var plan = await _s.CreatePlanAsync(_admin, days: 10);
        var today = Scenario.Today(factory);
        async Task<(string Phone, Guid ClientId, HttpClient Http)> ClientWithEndAsync(int endInDays)
        {
            var phone = ApiFactory.NewPhone();
            var (http, _) = await _s.RegisterClientAsync(phone);
            var clientId = await _s.ClientIdAsync(http);
            (await _s.AssignAsync(_admin, clientId, plan.Id, today.AddDays(endInDays - 9))).EnsureSuccessStatusCode();
            return (phone, clientId, http);
        }
        var soon = await ClientWithEndAsync(3);
        var tomorrow = await ClientWithEndAsync(1);
        var ended = await ClientWithEndAsync(-1);
        var renewed = await ClientWithEndAsync(1);
        (await _s.AssignAsync(_admin, renewed.ClientId, plan.Id, today.AddDays(2))).EnsureSuccessStatusCode();
        var optedOut = await ClientWithEndAsync(1);
        (await optedOut.Http.PutAsJsonAsync("/api/me/sms-preferences", new { remindersAllowed = false, marketingAllowed = false, language = "ru" }, Json))
            .EnsureSuccessStatusCode();

        async Task<int> RemindAsync()
        {
            await using var scope = factory.Services.CreateAsyncScope();
            return await scope.ServiceProvider.GetRequiredService<SmsReminderService>().RunAsync(default);
        }
        Assert.True(await RemindAsync() >= 3);
        Assert.Equal(0, await RemindAsync()); // a second pass sends nothing twice

        async Task<List<SmsEvent>> Reminders(string phone) => (await MessagesToAsync(phone))
            .Where(m => m.Event is SmsEvent.SubscriptionExpiringSoon or SmsEvent.SubscriptionExpiresTomorrow or SmsEvent.SubscriptionExpired)
            .Select(m => m.Event).ToList();
        Assert.Equal([SmsEvent.SubscriptionExpiringSoon], await Reminders(soon.Phone));
        Assert.Equal([SmsEvent.SubscriptionExpiresTomorrow], await Reminders(tomorrow.Phone));
        Assert.Equal([SmsEvent.SubscriptionExpired], await Reminders(ended.Phone));
        Assert.Empty(await Reminders(renewed.Phone));
        Assert.Empty(await Reminders(optedOut.Phone));
        await DispatchAsync();
        Assert.Contains("заканчивается завтра", Eskiz.To(tomorrow.Phone).Single(s => s.Text.Contains("завтра")).Text);
    }

    [Fact]
    public async Task Staff_password_reset_is_reported_to_the_client()
    {
        var phone = ApiFactory.NewPhone();
        var (http, _) = await _s.RegisterClientAsync(phone);
        var clientId = await _s.ClientIdAsync(http);
        (await _admin.PostAsJsonAsync($"/api/admin/clients/{clientId}/reset-password", new { newPassword = "Temp12345" }, Json))
            .EnsureSuccessStatusCode();
        var m = (await MessagesToAsync(phone)).Single();
        Assert.Equal(SmsEvent.ImportantAccountNotification, m.Event);
        Assert.Contains("пароль вашего аккаунта сброшен в клубе", m.Text);
    }

    [Fact]
    public async Task A_payment_sends_one_sms_however_often_the_provider_repeats_it()
    {
        var phone = ApiFactory.NewPhone();
        var (_, auth) = await _s.RegisterClientAsync(phone);
        for (var i = 0; i < 3; i++)
        {
            await using var scope = factory.Services.CreateAsyncScope();
            var notifier = scope.ServiceProvider.GetRequiredService<PaymentSmsNotifier>();
            await notifier.NotifyAsync("payme-6553e3", auth.User.Id, PaymentSmsOutcome.Succeeded, 300000m, Scenario.Today(factory), "Gold", null, default);
            await scope.ServiceProvider.GetRequiredService<AppDbContext>().SaveChangesAsync();
        }
        var messages = await MessagesToAsync(phone);
        Assert.Single(messages);
        Assert.Contains("оплата 300 000 сум получена", messages[0].Text);
    }

    // ---- queue ----

    [Fact]
    public async Task Temporary_errors_are_repeated_three_times_with_growing_pauses_then_the_message_fails()
    {
        var phone = ApiFactory.NewPhone();
        await SendAdminMessageAsync(phone);
        for (var i = 0; i < 4; i++) Eskiz.FailNext(FakeEskiz.Fault.ConnectionRefused);
        var pauses = new List<TimeSpan>();
        for (var i = 0; i < 4; i++)
        {
            await DispatchAsync();
            var m = (await MessagesToAsync(phone)).Single();
            if (m.Status == SmsStatus.Queued) pauses.Add(m.NextAttemptAt - factory.Clock.Now);
            factory.Clock.Now = m.NextAttemptAt.AddSeconds(1);
        }
        Assert.Equal([TimeSpan.FromSeconds(30), TimeSpan.FromMinutes(2), TimeSpan.FromMinutes(8)], pauses);
        var failed = (await MessagesToAsync(phone)).Single();
        Assert.Equal(SmsStatus.Failed, failed.Status);
        Assert.Equal(4, failed.Attempts);
        Assert.Equal("network_error", failed.ErrorCode);
        Assert.Empty(Eskiz.To(phone));
    }

    [Fact]
    public async Task An_unknown_outcome_is_checked_with_eskiz_before_any_repeat()
    {
        // Accepted, but the answer was lost: found at Eskiz, never sent twice.
        var phone = ApiFactory.NewPhone();
        await SendAdminMessageAsync(phone);
        Eskiz.FailNext(FakeEskiz.Fault.AcceptThenDrop);
        await DispatchAsync();
        Assert.Equal(SmsStatus.Unknown, (await MessagesToAsync(phone)).Single().Status);
        await DispatchAsync();
        Assert.Equal(SmsStatus.Unknown, (await MessagesToAsync(phone)).Single().Status); // not before a minute
        factory.Clock.Now = factory.Clock.Now.AddMinutes(1);
        await DispatchAsync();
        var found = (await MessagesToAsync(phone)).Single();
        Assert.Equal(SmsStatus.Sent, found.Status);
        Assert.Equal(Eskiz.To(phone).Single().RequestId, found.ProviderRequestId);
        Assert.Single(Eskiz.To(phone));

        // Lost before Eskiz took it: not found, so sent again — once.
        var phone2 = ApiFactory.NewPhone();
        await SendAdminMessageAsync(phone2);
        Eskiz.FailNext(FakeEskiz.Fault.DropBeforeAccept);
        await DispatchAsync();
        factory.Clock.Now = factory.Clock.Now.AddMinutes(1);
        await DispatchAsync();
        Assert.Single(Eskiz.To(phone2));
        Assert.Equal(SmsStatus.Sent, (await MessagesToAsync(phone2)).Single().Status);

        // Eskiz cannot be asked: the message waits, and is never repeated blindly.
        var phone3 = ApiFactory.NewPhone();
        await SendAdminMessageAsync(phone3);
        Eskiz.FailNext(FakeEskiz.Fault.DropBeforeAccept);
        Eskiz.ListAvailable = false;
        await DispatchAsync();
        for (var i = 0; i < 6; i++)
        {
            factory.Clock.Now = factory.Clock.Now.AddMinutes(40);
            await DispatchAsync();
        }
        var gaveUp = (await MessagesToAsync(phone3)).Single();
        Assert.Equal(SmsStatus.Failed, gaveUp.Status);
        Assert.Equal("unknown_outcome", gaveUp.ErrorCode);
        Assert.Empty(Eskiz.To(phone3));
    }

    [Fact]
    public async Task An_expired_token_signs_in_again_and_the_sms_still_goes_out()
    {
        await SendAdminMessageAsync(ApiFactory.NewPhone());
        await DispatchAsync();
        var logins = Eskiz.Logins;
        Eskiz.ExpireTokens();
        var phone = ApiFactory.NewPhone();
        await SendAdminMessageAsync(phone);
        await DispatchAsync();
        Assert.Equal(logins + 1, Eskiz.Logins);
        Assert.Equal(SmsStatus.Sent, (await MessagesToAsync(phone)).Single().Status);
    }

    [Fact]
    public async Task Zero_balance_and_refusals_are_recorded()
    {
        var phone = ApiFactory.NewPhone();
        await SendAdminMessageAsync(phone);
        Eskiz.FailNext(FakeEskiz.Fault.NoBalance);
        await DispatchAsync();
        var m = (await MessagesToAsync(phone)).Single();
        Assert.Equal(SmsStatus.Queued, m.Status); // the balance may be topped up: repeated later
        Assert.Equal("insufficient_balance", m.ErrorCode);
        Assert.StartsWith("insufficient_balance", (await SettingsAsync()).LastError);

        // A refusal is final: no repeat. (The first message waits 30 s for its repeat, so only this one is due.)
        var rejected = ApiFactory.NewPhone();
        await SendAdminMessageAsync(rejected);
        Eskiz.FailNext(FakeEskiz.Fault.Rejected);
        await DispatchAsync();
        var r = (await MessagesToAsync(rejected)).Single();
        Assert.Equal(SmsStatus.Failed, r.Status);
        Assert.Equal("provider_rejected", r.ErrorCode);
        Assert.Contains("Неверный номер", r.Error);
        Assert.Equal(1, r.Attempts);

        // A low balance is flagged in the admin panel.
        Eskiz.Balance = 0;
        var s = await SaveAsync(b => b["lowBalanceThreshold"] = 10000m);
        s = await ReadAsync<SmsSettingsDto>(await _admin.PostAsync("/api/admin/sms/check", null));
        Assert.Equal(0, s.Balance);
        Assert.True(s.LowBalance);
    }

    [Fact]
    public async Task Delivery_reports_update_only_the_message_they_belong_to()
    {
        var phone = ApiFactory.NewPhone();
        await SendAdminMessageAsync(phone);
        await DispatchAsync();
        var sms = Eskiz.To(phone).Single();
        var anonymous = factory.CreateClient();

        var wrongToken = await anonymous.PostAsJsonAsync("/api/sms/eskiz/callback/not-the-secret", new { request_id = sms.RequestId, status = "DELIVRD" });
        Assert.Equal(HttpStatusCode.NotFound, wrongToken.StatusCode);
        var path = new Uri(sms.CallbackUrl!).AbsolutePath;
        var otherPhone = await anonymous.PostAsJsonAsync(path, new { request_id = sms.RequestId, phone_number = "998900000000", status = "DELIVRD" });
        Assert.False((await otherPhone.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("matched").GetBoolean());
        Assert.Equal(SmsStatus.Sent, (await MessagesToAsync(phone)).Single().Status);

        (await anonymous.PostAsJsonAsync(path, new
        {
            request_id = sms.RequestId, message_id = sms.Id, user_sms_id = (string?)null, country = "UZ", phone_number = sms.Phone,
            sms_count = "1", status = "DELIVRD", status_date = "2026-12-04 10:39:36",
        })).EnsureSuccessStatusCode();
        var delivered = (await MessagesToAsync(phone)).Single();
        Assert.Equal(SmsStatus.Delivered, delivered.Status);
        Assert.Equal(sms.Id.ToString(), delivered.ProviderMessageId);
        Assert.Equal(new DateTimeOffset(2026, 12, 4, 5, 39, 36, TimeSpan.Zero), delivered.DeliveredAt);

        // A late failure report never turns a delivered message back.
        (await anonymous.PostAsJsonAsync(path, new { request_id = sms.RequestId, phone_number = sms.Phone, status = "UNDELIV" })).EnsureSuccessStatusCode();
        Assert.Equal(SmsStatus.Delivered, (await MessagesToAsync(phone)).Single().Status);

        // Form-encoded reports work too; an undelivered one fails the message.
        var phone2 = ApiFactory.NewPhone();
        await SendAdminMessageAsync(phone2);
        await DispatchAsync();
        var sms2 = Eskiz.To(phone2).Single();
        (await anonymous.PostAsync(path, new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["request_id"] = sms2.RequestId, ["phone_number"] = sms2.Phone, ["status"] = "UNDELIV",
        }))).EnsureSuccessStatusCode();
        var undelivered = (await MessagesToAsync(phone2)).Single();
        Assert.Equal(SmsStatus.Failed, undelivered.Status);
        Assert.Equal("undelivered", undelivered.ErrorCode);
    }

    [Fact]
    public async Task Without_a_report_the_status_is_asked_for_after_a_while()
    {
        var phone = ApiFactory.NewPhone();
        await SendAdminMessageAsync(phone);
        await DispatchAsync();
        factory.Clock.Now = factory.Clock.Now.AddMinutes(11);
        await DispatchAsync();
        var m = (await MessagesToAsync(phone)).Single();
        Assert.Equal(SmsStatus.Delivered, m.Status);
        Assert.Equal(100, m.Cost);
        Assert.Equal(2, m.Parts);
    }

    [Fact]
    public async Task Quiet_hours_and_the_per_number_limit_hold_back_notices_but_never_codes()
    {
        var hour = TimeZoneInfo.ConvertTime(factory.Clock.Now, TimeZoneInfo.FindSystemTimeZoneById("Asia/Tashkent")).Hour;
        await SaveAsync(b => { b["quietHoursStart"] = hour; b["quietHoursEnd"] = (hour + 1) % 24; });
        try
        {
            var phone = ApiFactory.NewPhone();
            await SendAdminMessageAsync(phone);
            var code = await CodeAsync(phone, "Login");
            Assert.Matches(@"^\d{6}$", code);
            var notice = (await MessagesToAsync(phone)).Single(m => m.Event == SmsEvent.AdminNotification);
            Assert.Equal(SmsStatus.Queued, notice.Status);
            Assert.True(notice.NextAttemptAt > factory.Clock.Now);
        }
        finally
        {
            await SaveAsync(b => { b["quietHoursStart"] = 0; b["quietHoursEnd"] = 0; });
        }

        var busy = ApiFactory.NewPhone();
        for (var i = 0; i < 6; i++) await SendAdminMessageAsync(busy);
        var statuses = (await MessagesToAsync(busy)).Select(m => m.Status).ToList();
        Assert.Equal(5, statuses.Count(s => s == SmsStatus.Queued));
        var last = (await MessagesToAsync(busy)).Last();
        Assert.Equal("phone_daily_limit", last.ErrorCode);
    }

    // ---- admin, consent, history ----

    [Fact]
    public async Task Admin_messages_history_and_the_test_sms()
    {
        var phone = ApiFactory.NewPhone();
        var message = await SendAdminMessageAsync(phone, "Завтра клуб открывается в 10:00.");
        Assert.Equal("Fitness Formula: Завтра клуб открывается в 10:00.", message.Text);
        Assert.Equal(SmsStatus.Queued, message.Status);
        await DispatchAsync();
        var page = await _admin.GetFromJsonAsync<PagedResult<SmsMessageDto>>(
            $"/api/admin/sms/messages?phone={phone[^7..]}&event=AdminNotification", Json);
        Assert.Equal(SmsStatus.Sent, page!.Items.Single().Status);
        var refreshed = await _admin.GetFromJsonAsync<SmsMessageDto>($"/api/admin/sms/messages/{message.Id}?refresh=true", Json);
        Assert.Equal(SmsStatus.Delivered, refreshed!.Status);

        var testPhone = ApiFactory.NewPhone();
        var test = await ReadAsync<SmsMessageDto>(await _admin.PostAsJsonAsync("/api/admin/sms/test",
            new { phone = testPhone, providerTestText = true, language = "ru" }, Json));
        Assert.Equal(SmsStatus.Sent, test.Status);
        Assert.Equal("Это тест от Eskiz", Eskiz.To(testPhone).Single().Text);

        var stats = (await SettingsAsync()).Stats;
        Assert.True(stats.Today.Total >= 2);
        Assert.Contains(stats.ByEvent, e => e.Event == SmsEvent.Test);
        Assert.NotNull(stats.MonthEstimatedCost);
        var audit = await _admin.GetFromJsonAsync<List<FitnessFormulasi.Api.Features.Integrations.AuditEntryDto>>("/api/admin/sms/audit", Json);
        Assert.Contains(audit!, a => a.Action == "sms_test_sent");
    }

    [Fact]
    public async Task Promotions_go_only_to_clients_who_agreed_and_once_a_day()
    {
        var yes = ApiFactory.NewPhone();
        var (yesHttp, _) = await _s.RegisterClientAsync(yes);
        var prefs = await ReadAsync<SmsPreferencesDto>(await yesHttp.PutAsJsonAsync("/api/me/sms-preferences",
            new { remindersAllowed = true, marketingAllowed = true, language = "ru" }, Json));
        Assert.True(prefs.MarketingAllowed);
        Assert.NotNull(prefs.MarketingChangedAt);
        var no = ApiFactory.NewPhone();
        var (noHttp, _) = await _s.RegisterClientAsync(no);
        Assert.False((await noHttp.GetFromJsonAsync<SmsPreferencesDto>("/api/me/sms-preferences", Json))!.MarketingAllowed);

        await WithDbAsync(db => db.SmsMessages.Where(m => m.Event == SmsEvent.Marketing)
            .ExecuteUpdateAsync(s => s.SetProperty(m => m.CreatedAt, m => m.CreatedAt.AddDays(-2))));
        var dry = await ReadAsync<SmsBroadcastDto>(await _admin.PostAsJsonAsync("/api/admin/sms/broadcast", new { text = "Скидка 20% до пятницы.", dryRun = true }, Json));
        Assert.True(dry.Recipients >= 1);
        Assert.Equal(0, dry.Queued);
        await ReadAsync<SmsBroadcastDto>(await _admin.PostAsJsonAsync("/api/admin/sms/broadcast", new { text = "Скидка 20% до пятницы." }, Json));
        Assert.Contains("Отписаться", (await MessagesToAsync(yes)).Single(m => m.Event == SmsEvent.Marketing).Text);
        Assert.DoesNotContain(await MessagesToAsync(no), m => m.Event == SmsEvent.Marketing);

        var again = await _admin.PostAsJsonAsync("/api/admin/sms/broadcast", new { text = "Ещё одна акция." }, Json);
        Assert.Equal("sms_broadcast_too_soon", await Scenario.ErrorCodeAsync(again));
    }

    [Fact]
    public async Task Deleting_an_account_removes_the_number_and_texts_from_the_sms_history()
    {
        var phone = ApiFactory.NewPhone();
        var (http, _) = await _s.RegisterClientAsync(phone);
        await SendAdminMessageAsync(phone, "Личное сообщение");
        var res = await http.PostAsJsonAsync("/api/me/delete-account", new { password = Scenario.Password }, Json);
        Assert.True(res.IsSuccessStatusCode, $"{res.StatusCode}: {await res.Content.ReadAsStringAsync()}");
        Assert.Empty(await MessagesToAsync(phone));
        Assert.False(await WithDbAsync(db => db.SmsMessages.AnyAsync(m => m.Text.Contains("Личное сообщение"))));
    }

    /// <summary>A club message to a fresh client with this number, queued (not sent yet).</summary>
    private async Task<SmsMessageDto> SendAdminMessageAsync(string phone, string text = "Проверка связи.")
    {
        var exists = await WithDbAsync(db => db.Users.AnyAsync(u => u.Phone == phone));
        if (!exists) await _s.RegisterClientAsync(phone);
        var clientId = await WithDbAsync(db => db.ClientProfiles.Where(c => c.User.Phone == phone).Select(c => c.Id).SingleAsync());
        var res = await _admin.PostAsJsonAsync($"/api/admin/clients/{clientId}/sms", new { text }, Json);
        Assert.Equal(HttpStatusCode.Created, res.StatusCode);
        return (await res.Content.ReadFromJsonAsync<SmsMessageDto>(Json))!;
    }
}
