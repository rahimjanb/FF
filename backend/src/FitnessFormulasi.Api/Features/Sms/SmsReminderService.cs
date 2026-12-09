using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using Microsoft.EntityFrameworkCore;

namespace FitnessFormulasi.Api.Features.Sms;

/// <summary>
/// Membership reminders, sent from the reminder hour until the quiet hours (club time): the membership ends in
/// <see cref="SmsSettings.ExpiringSoonDays"/> days, ends tomorrow, or ended yesterday. Only memberships that are really
/// running out are reminded about: not cancelled, visits left, and no next membership already bought. Each reminder has
/// an idempotency key, so a second pass the same day (or a restart) sends nothing twice.
/// </summary>
public sealed class SmsReminderService(AppDbContext db, SmsConnectionProvider connections, SmsService sms, IClubClock clock)
{
    public async Task<int> RunAsync(CancellationToken ct)
    {
        var connection = await connections.GetAsync(ct);
        if (!connection.IsActive) return 0;
        var rules = connection.Rules;
        var hour = TimeZoneInfo.ConvertTime(clock.UtcNow, clock.TimeZone).Hour;
        if (hour < rules.ReminderHour || rules.IsQuiet(hour)) return 0;

        var today = clock.Today;
        var queued = await RemindAsync(SmsEvent.SubscriptionExpiresTomorrow, today, today.AddDays(1), ct);
        if (rules.ExpiringSoonDays > 1)
            queued += await RemindAsync(SmsEvent.SubscriptionExpiringSoon, today, today.AddDays(rules.ExpiringSoonDays), ct);
        queued += await RemindAsync(SmsEvent.SubscriptionExpired, today, today.AddDays(-1), ct);
        await db.SaveChangesAsync(ct);
        return queued;
    }

    private async Task<int> RemindAsync(SmsEvent ev, DateOnly today, DateOnly endDate, CancellationToken ct)
    {
        var expired = ev == SmsEvent.SubscriptionExpired;
        var due = await db.Memberships
            .Where(m => m.EndDate == endDate && m.Status == MembershipStatus.Active && m.StartDate <= (expired ? endDate : today)
                        && m.ClientProfile.User.Status == UserStatus.Active
                        && (m.VisitLimit == null || db.Visits.Count(v => v.MembershipId == m.Id) < m.VisitLimit)
                        // Already renewed or replaced: nothing to remind about.
                        && !db.Memberships.Any(n => n.ClientProfileId == m.ClientProfileId && n.Id != m.Id
                                                    && n.Status != MembershipStatus.Cancelled && n.EndDate > m.EndDate))
            .Select(m => new { m.Id, m.ClientProfile.UserId, PlanName = m.Plan.Name, m.EndDate })
            .ToListAsync(ct);
        var queued = 0;
        foreach (var m in due)
        {
            var message = await sms.SendTemplateAsync(ev, m.UserId,
                new Dictionary<string, string?> { ["SubscriptionName"] = m.PlanName, ["EndDate"] = SmsText.Date(m.EndDate) },
                $"membership:{m.Id}:{ev}:{m.EndDate:yyyy-MM-dd}", ct);
            if (message is not null) queued++;
        }
        return queued;
    }
}
