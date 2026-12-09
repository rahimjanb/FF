using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using FitnessFormulasi.Api.Features;
using FitnessFormulasi.Api.Tests.Infrastructure;

namespace FitnessFormulasi.Api.Tests;

/// <summary>The public website's data: anonymous, only what anyone may see, cacheable.</summary>
[Collection(ApiCollection.Name)]
public class PublicSiteTests(ApiFactory factory)
{
    private readonly Scenario _s = new(factory);
    private static JsonSerializerOptions Json => ApiFactory.Json;

    [Fact]
    public async Task Plans_on_sale_and_active_trainers_are_public_without_contacts()
    {
        var admin = await factory.AdminAsync();
        var onSale = await _s.CreatePlanAsync(admin, days: 30);
        var hidden = await _s.CreatePlanAsync(admin, days: 60);
        (await admin.PutAsJsonAsync($"/api/admin/membership-plans/{hidden.Id}", new
        {
            name = hidden.Name, type = "Unlimited", durationDays = 60, price = 300000, isActive = false,
        }, Json)).EnsureSuccessStatusCode();
        var (_, trainer) = await _s.CreateTrainerAsync(admin);

        var anonymous = factory.CreateClient();
        var res = await anonymous.GetAsync("/api/public/plans");
        Assert.Equal(HttpStatusCode.OK, res.StatusCode);
        Assert.Contains("max-age=300", res.Headers.CacheControl?.ToString());
        var plans = (await res.Content.ReadFromJsonAsync<List<SitePlanDto>>(Json))!;
        Assert.Contains(plans, p => p.Id == onSale.Id && p.Price == 300000);
        Assert.DoesNotContain(plans, p => p.Id == hidden.Id);

        var trainersJson = await anonymous.GetStringAsync("/api/public/trainers");
        Assert.Contains(trainer.Id.ToString(), trainersJson);
        Assert.DoesNotContain("telegram", trainersJson, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("phone", trainersJson, StringComparison.OrdinalIgnoreCase);

        (await anonymous.GetAsync("/api/public/banners")).EnsureSuccessStatusCode();
        var club = await anonymous.GetFromJsonAsync<SiteClubDto>("/api/public/club", Json);
        Assert.Equal("Fitness Formula", club!.Name);
    }
}
