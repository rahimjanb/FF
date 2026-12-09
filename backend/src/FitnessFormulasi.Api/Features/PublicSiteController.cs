using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features.Banners;
using FitnessFormulasi.Api.Features.Legal;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace FitnessFormulasi.Api.Features;

/// <summary>
/// The club's details for the public website (section "Site"). Address, phone, e-mail and Telegram fall back to the
/// "Legal" section, which the privacy page already uses. Anything not set is simply not shown on the site.
/// </summary>
public sealed class SiteOptions
{
    public const string Section = "Site";

    public string? Address { get; set; }
    public string? Phone { get; set; }
    public string? Email { get; set; }
    public string? Telegram { get; set; }
    public string? Instagram { get; set; }
    /// <summary>Opening hours as the club writes them, per language, e.g. "Пн–Сб 7:00–23:00, Вс 9:00–21:00".</summary>
    public string? HoursRu { get; set; }
    public string? HoursUz { get; set; }
    /// <summary>Link to the club on a map (Yandex Maps, Google Maps).</summary>
    public string? MapUrl { get; set; }
    public string? AppStoreUrl { get; set; }
    public string? GooglePlayUrl { get; set; }
}

public record SiteClubDto(
    string Name, string? Address, string? Phone, string? Email, string? Telegram, string? Instagram, string? HoursRu, string? HoursUz,
    string? MapUrl, string? AppStoreUrl, string? GooglePlayUrl);

public record SitePlanDto(Guid Id, string Name, string? Description, MembershipPlanType Type, int DurationDays, int? VisitLimit, decimal Price);

/// <summary>A trainer as the website shows them: no contacts (clients see those in the app after a request).</summary>
public record SiteTrainerDto(Guid Id, string FirstName, string LastName, string? Specialization, string? Bio, int? ExperienceYears, string? PhotoUrl);

/// <summary>
/// Read-only data for the club's public website: the club's contacts, the plans on sale, the active trainers and the
/// current promotions — the same data the app shows, nothing personal. Anonymous and cacheable for a few minutes.
/// </summary>
[ApiController]
[Route("api/public")]
[AllowAnonymous]
[Produces("application/json")]
public class PublicSiteController(AppDbContext db, IOptions<SiteOptions> site, IOptions<LegalOptions> legal, IOptions<Common.ClubOptions> club)
    : ControllerBase
{
    [HttpGet("club")]
    public SiteClubDto Club()
    {
        Cache();
        var s = site.Value;
        var l = legal.Value;
        return new SiteClubDto(club.Value.Name, Blank(s.Address) ?? Blank(l.Address), Blank(s.Phone) ?? Blank(l.Phone),
            Blank(s.Email) ?? Blank(l.Email), Blank(s.Telegram) ?? Blank(l.Telegram), Blank(s.Instagram), Blank(s.HoursRu), Blank(s.HoursUz),
            Blank(s.MapUrl), Blank(s.AppStoreUrl), Blank(s.GooglePlayUrl));
    }

    /// <summary>Plans on sale, cheapest first.</summary>
    [HttpGet("plans")]
    public async Task<List<SitePlanDto>> Plans(CancellationToken ct)
    {
        Cache();
        return await db.MembershipPlans.AsNoTracking().Where(p => p.IsActive).OrderBy(p => p.Price).ThenBy(p => p.DurationDays)
            .Select(p => new SitePlanDto(p.Id, p.Name, p.Description, p.Type, p.DurationDays, p.VisitLimit, p.Price))
            .ToListAsync(ct);
    }

    [HttpGet("trainers")]
    public async Task<List<SiteTrainerDto>> Trainers(CancellationToken ct)
    {
        Cache();
        var rows = await db.TrainerProfiles.AsNoTracking().Where(t => t.IsActive && t.User.Status == UserStatus.Active)
            .OrderBy(t => t.User.FirstName).ThenBy(t => t.User.LastName)
            .Select(t => new { t.Id, t.User.FirstName, t.User.LastName, t.Specialization, t.Bio, t.ExperienceYears, t.PhotoVersion })
            .ToListAsync(ct);
        return rows.Select(t => new SiteTrainerDto(t.Id, t.FirstName, t.LastName, t.Specialization, t.Bio, t.ExperienceYears,
            t.PhotoVersion > 0 ? $"/api/trainers/{t.Id}/photo?v={t.PhotoVersion}" : null)).ToList();
    }

    /// <summary>Current promotions, in the order of the app's carousel.</summary>
    [HttpGet("banners")]
    public async Task<List<BannerDto>> Banners(CancellationToken ct)
    {
        Cache();
        var banners = await db.Banners.AsNoTracking().Include(b => b.Media).Where(b => b.IsActive)
            .OrderBy(b => b.SortOrder).ThenByDescending(b => b.CreatedAt).ToListAsync(ct);
        return banners.Select(BannerMapping.ToDto).ToList();
    }

    private void Cache() => Response.Headers.CacheControl = "public, max-age=300";

    private static string? Blank(string? s) => string.IsNullOrWhiteSpace(s) ? null : s.Trim();
}
