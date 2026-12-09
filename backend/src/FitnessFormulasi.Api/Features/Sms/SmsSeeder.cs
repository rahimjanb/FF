using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using Microsoft.EntityFrameworkCore;

namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>
/// Creates the SMS settings row (switch from Sms:Enabled, a random secret for delivery reports) and the default
/// Russian and Uzbek texts of every event, marked as not approved. Existing rows are never changed.
/// </summary>
public static class SmsSeeder
{
    public static async Task SeedAsync(AppDbContext db, SmsOptions options, ILogger logger, CancellationToken ct)
    {
        if (!await db.SmsSettings.AnyAsync(ct)) db.SmsSettings.Add(SmsAdminService.NewSettings(options));
        var existing = await db.SmsTemplates.Select(t => new { t.Event, t.Language }).ToListAsync(ct);
        var added = 0;
        foreach (var info in SmsText.Events.Values)
        foreach (var language in SmsText.Languages)
        {
            if (existing.Any(e => e.Event == info.Event && e.Language == language)) continue;
            db.SmsTemplates.Add(new SmsTemplate { Event = info.Event, Language = language, Text = language == SmsText.Uz ? info.Uz : info.Ru });
            added++;
        }
        await db.SaveChangesAsync(ct);
        if (added > 0) logger.LogInformation("Added {Count} default SMS templates (not approved yet)", added);
    }
}
