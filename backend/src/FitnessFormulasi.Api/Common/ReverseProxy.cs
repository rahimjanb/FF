using Microsoft.AspNetCore.HttpOverrides;

namespace FitnessFormulasi.Api.Common;

/// <summary>
/// Behind the reverse proxy on the server (Caddy, docs/OPERATIONS.md, section 8) every request comes from the proxy. The
/// client's address and scheme are then taken from X-Forwarded-For/-Proto, but only when the request came from the
/// proxy's networks (<c>ReverseProxy:KnownNetworks</c>, CIDR). Without this the rate limits and the per-address code
/// limits would see one address, the proxy's, for everybody. Off by default (<c>ReverseProxy:Enabled</c>).
/// </summary>
public static class ReverseProxy
{
    public const string Section = "ReverseProxy";

    /// <summary>Forwarded-header settings when the API runs behind the proxy, otherwise null. A malformed network throws.</summary>
    public static ForwardedHeadersOptions? Options(IConfiguration config)
    {
        var section = config.GetSection(Section);
        if (!section.GetValue<bool>("Enabled")) return null;
        var networks = (section.GetSection("KnownNetworks").Get<string[]>() ?? [])
            .Where(n => !string.IsNullOrWhiteSpace(n))
            .Select(n => System.Net.IPNetwork.Parse(n.Trim()))
            .ToList();
        if (networks.Count == 0)
            throw new InvalidOperationException("ReverseProxy:Enabled needs ReverseProxy:KnownNetworks (the proxy's networks, CIDR).");

        var options = new ForwardedHeadersOptions
        {
            ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto,
            ForwardLimit = 1, // the proxy replaces X-Forwarded-For, so only its own entry counts
        };
        options.KnownProxies.Clear();
        options.KnownIPNetworks.Clear();
        foreach (var network in networks) options.KnownIPNetworks.Add(network);
        return options;
    }
}
