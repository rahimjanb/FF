using System.Net;
using System.Net.Http.Json;
using FitnessFormulasi.Api.Tests.Infrastructure;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;

namespace FitnessFormulasi.Api.Tests;

/// <summary>Behind the reverse proxy the limits count each client's own address, and a made-up header changes nothing.</summary>
[Collection(ApiCollection.Name)]
public class ReverseProxyTests(ApiFactory factory)
{
    private static System.Text.Json.JsonSerializerOptions Json => ApiFactory.Json;

    [Fact]
    public async Task Behind_the_proxy_each_client_address_has_its_own_sign_in_limit()
    {
        await using var api = Api(connectionFrom: "172.18.0.5", proxyEnabled: true);
        var http = api.CreateClient();
        Assert.NotEqual(HttpStatusCode.TooManyRequests, await LoginAsync(http, "203.0.113.10"));
        Assert.NotEqual(HttpStatusCode.TooManyRequests, await LoginAsync(http, "203.0.113.10"));
        Assert.Equal(HttpStatusCode.TooManyRequests, await LoginAsync(http, "203.0.113.10"));
        // Another client behind the same proxy keeps its own limit.
        Assert.NotEqual(HttpStatusCode.TooManyRequests, await LoginAsync(http, "203.0.113.11"));
    }

    [Theory]
    [InlineData("198.51.100.7", true)]  // not from the proxy's networks: someone talking to the API directly
    [InlineData("172.18.0.5", false)]   // proxy support off
    public async Task The_header_counts_only_from_the_proxy(string connectionFrom, bool proxyEnabled)
    {
        await using var api = Api(connectionFrom, proxyEnabled);
        var http = api.CreateClient();
        Assert.NotEqual(HttpStatusCode.TooManyRequests, await LoginAsync(http, "203.0.113.20"));
        Assert.NotEqual(HttpStatusCode.TooManyRequests, await LoginAsync(http, "203.0.113.21"));
        // A different made-up address does not get a fresh limit: all three count against the connection's address.
        Assert.Equal(HttpStatusCode.TooManyRequests, await LoginAsync(http, "203.0.113.22"));
    }

    [Fact]
    public void Proxy_support_needs_valid_networks()
    {
        Assert.Null(Common.ReverseProxy.Options(Config(("ReverseProxy:Enabled", "false"))));
        Assert.Throws<InvalidOperationException>(() => Common.ReverseProxy.Options(Config(("ReverseProxy:Enabled", "true"))));
        Assert.Throws<FormatException>(() => Common.ReverseProxy.Options(
            Config(("ReverseProxy:Enabled", "true"), ("ReverseProxy:KnownNetworks:0", "172.16.0.0/40"))));
        var ok = Common.ReverseProxy.Options(
            Config(("ReverseProxy:Enabled", "true"), ("ReverseProxy:KnownNetworks:0", "172.16.0.0/12")))!;
        Assert.Single(ok.KnownIPNetworks);
        Assert.Empty(ok.KnownProxies);
    }

    /// <summary>The API with two sign-ins a minute per address, every connection arriving from <paramref name="connectionFrom"/>.</summary>
    private WebApplicationFactory<Program> Api(string connectionFrom, bool proxyEnabled) => factory.WithWebHostBuilder(b =>
    {
        b.UseSetting("RateLimiting:AuthPermitPerMinute", "2");
        b.UseSetting("ReverseProxy:Enabled", proxyEnabled ? "true" : "false");
        b.UseSetting("ReverseProxy:KnownNetworks:0", "172.16.0.0/12");
        b.ConfigureServices(s => s.AddSingleton<IStartupFilter>(new ConnectionFrom(IPAddress.Parse(connectionFrom))));
    });

    private static async Task<HttpStatusCode> LoginAsync(HttpClient http, string clientAddress)
    {
        using var req = new HttpRequestMessage(HttpMethod.Post, "/api/auth/login")
        {
            Content = JsonContent.Create(new { phone = ApiFactory.NewPhone(), password = "Wrong-password-1" }, options: Json),
        };
        req.Headers.Add("X-Forwarded-For", clientAddress);
        return (await http.SendAsync(req)).StatusCode;
    }

    private static IConfiguration Config(params (string Key, string Value)[] values) =>
        new ConfigurationBuilder().AddInMemoryCollection(values.ToDictionary(v => v.Key, v => (string?)v.Value)).Build();

    /// <summary>The test server has no network connection: gives every request the address it would come from.</summary>
    private sealed class ConnectionFrom(IPAddress address) : IStartupFilter
    {
        public Action<IApplicationBuilder> Configure(Action<IApplicationBuilder> next) => app =>
        {
            app.Use((ctx, nextMiddleware) =>
            {
                ctx.Connection.RemoteIpAddress = address;
                return nextMiddleware(ctx);
            });
            next(app);
        };
    }
}
