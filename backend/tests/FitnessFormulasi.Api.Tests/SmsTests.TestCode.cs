using System.Net;
using System.Net.Http.Json;
using FitnessFormulasi.Api.Auth;
using FitnessFormulasi.Api.Features.Sms;
using FitnessFormulasi.Api.Tests.Infrastructure;
using Microsoft.AspNetCore.Hosting;
using Microsoft.Extensions.FileProviders;
using Microsoft.Extensions.Hosting;

namespace FitnessFormulasi.Api.Tests;

/// <summary>The universal test code (Sms:Otp:TestCode) for testers: Development only, off unless set.</summary>
public partial class SmsTests
{
    private const string TestCode = "000000";

    [Fact]
    public async Task The_universal_test_code_signs_in_only_when_set_and_only_after_a_code_was_requested()
    {
        // Not set (the normal case): the digits are just a wrong code.
        var (_, plain) = await _s.RegisterClientAsync();
        var real = await CodeAsync(plain.User.Phone, "Login");
        if (real != TestCode)
        {
            var refused = await factory.CreateClient().PostAsJsonAsync("/api/auth/login-code", new { phone = plain.User.Phone, code = TestCode }, Json);
            Assert.Equal(HttpStatusCode.BadRequest, refused.StatusCode);
        }

        await using var withCode = factory.WithWebHostBuilder(b => b.UseSetting("Sms:Otp:TestCode", TestCode));
        var http = withCode.CreateClient();
        var (_, auth) = await _s.RegisterClientAsync();

        // A code must have been requested first.
        var notRequested = await http.PostAsJsonAsync("/api/auth/login-code", new { phone = auth.User.Phone, code = TestCode }, Json);
        Assert.Equal(HttpStatusCode.BadRequest, notRequested.StatusCode);

        Assert.Equal(HttpStatusCode.Accepted,
            (await http.PostAsJsonAsync("/api/auth/otp", new { phone = auth.User.Phone, purpose = "Login", channel = "Telegram" }, Json)).StatusCode);
        var login = await http.PostAsJsonAsync("/api/auth/login-code", new { phone = auth.User.Phone, code = TestCode }, Json);
        Assert.True((await ReadAsync<AuthResponse>(login)).User.PhoneConfirmed);
        // The admin panel shows that the test code is on (same signing key: the main server's admin token works here).
        var admin = withCode.CreateClient();
        admin.DefaultRequestHeaders.Authorization = _admin.DefaultRequestHeaders.Authorization;
        Assert.True((await admin.GetFromJsonAsync<SmsSettingsDto>("/api/admin/sms", Json))!.TestCodeEnabled);
        Assert.Contains(factory.Logs.Lines, l => l.Contains("Universal test code accepted"));

        // Used once, like any code.
        var again = await http.PostAsJsonAsync("/api/auth/login-code", new { phone = auth.User.Phone, code = TestCode }, Json);
        Assert.Equal(HttpStatusCode.BadRequest, again.StatusCode);
        Assert.False((await SettingsAsync()).TestCodeEnabled, "the main test server has no test code");
    }

    [Theory]
    [InlineData("Development", "000000", "000000")]
    [InlineData("Testing", "123456", "123456")]
    [InlineData("Production", "000000", null)]
    [InlineData("Staging", "000000", null)]
    [InlineData("Development", "", null)]
    [InlineData("Development", "12345", null)]
    [InlineData("Development", "12a456", null)]
    public void The_universal_test_code_never_works_outside_development(string environment, string configured, string? expected)
    {
        var options = new SmsOptions { Otp = { TestCode = configured } };
        Assert.Equal(expected, OtpService.TestCodeFor(options, new Env(environment)));
    }

    private sealed class Env(string name) : IHostEnvironment
    {
        public string EnvironmentName { get; set; } = name;
        public string ApplicationName { get; set; } = "test";
        public string ContentRootPath { get; set; } = "/";
        public IFileProvider ContentRootFileProvider { get; set; } = new NullFileProvider();
    }
}
