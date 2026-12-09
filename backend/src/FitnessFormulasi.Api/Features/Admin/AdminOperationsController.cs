using System.ComponentModel.DataAnnotations;
using FitnessFormulasi.Api.Common;
using FitnessFormulasi.Api.Data;
using FitnessFormulasi.Api.Domain;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace FitnessFormulasi.Api.Features.Admin;

public class RecordVisitRequest
{
    [Required] public Guid ClientId { get; set; }
    /// <summary>Defaults to now. Must not be in the future.</summary>
    public DateTimeOffset? VisitedAt { get; set; }
}

public class TrainerRequestListQuery : PageQuery
{
    public TrainerRequestStatus? Status { get; set; }
    public Guid? TrainerId { get; set; }
}

public class VisitListQuery : PageQuery
{
    public Guid? ClientId { get; set; }
    /// <summary>First club-local day, inclusive.</summary>
    public DateOnly? From { get; set; }
    /// <summary>Last club-local day, inclusive.</summary>
    public DateOnly? To { get; set; }
    public VisitSource? Source { get; set; }
}

public class SessionListQuery : PageQuery
{
    public Guid? TrainerId { get; set; }
    public Guid? ClientId { get; set; }
    public TrainingSessionStatus? Status { get; set; }
}

[ApiController]
[Route("api/admin")]
[Authorize(Roles = RoleNames.Admin)]
[Produces("application/json")]
public class AdminOperationsController(
    AppDbContext db, IClubClock clock, ICurrentUser currentUser, TrainerRequestService requests, Sms.SmsService sms) : ControllerBase
{
    [HttpGet("trainer-requests")]
    public Task<PagedResult<TrainerRequestDto>> TrainerRequests([FromQuery] TrainerRequestListQuery query, CancellationToken ct)
    {
        var q = db.TrainerRequests.AsQueryable();
        if (query.Status is not null) q = q.Where(r => r.Status == query.Status);
        if (query.TrainerId is not null) q = q.Where(r => r.TrainerProfileId == query.TrainerId);
        return q.OrderByDescending(r => r.CreatedAt).ThenBy(r => r.Id).Select(Projections.Request).ToPagedAsync(query, ct);
    }

    [HttpPost("trainer-requests/{id:guid}/accept")]
    public Task<TrainerRequestDto> Accept(Guid id, RespondTrainerRequest req, CancellationToken ct) =>
        requests.RespondAsync(id, true, req.Comment, trainerId: null, ct);

    [HttpPost("trainer-requests/{id:guid}/reject")]
    public Task<TrainerRequestDto> Reject(Guid id, RespondTrainerRequest req, CancellationToken ct) =>
        requests.RespondAsync(id, false, req.Comment, trainerId: null, ct);

    [HttpGet("training-sessions")]
    public Task<PagedResult<TrainingSessionDto>> Sessions([FromQuery] SessionListQuery query, CancellationToken ct)
    {
        var q = db.TrainingSessions.AsQueryable();
        if (query.TrainerId is not null) q = q.Where(s => s.TrainerProfileId == query.TrainerId);
        if (query.ClientId is not null) q = q.Where(s => s.ClientProfileId == query.ClientId);
        if (query.Status is not null) q = q.Where(s => s.Status == query.Status);
        return q.OrderByDescending(s => s.StartsAt).ThenBy(s => s.Id).Select(Projections.Session).ToPagedAsync(query, ct);
    }

    /// <summary>
    /// Visits, newest first. <c>from</c>/<c>to</c> are club-local days (Tashkent), inclusive, like the reports;
    /// <c>source</c> narrows to the desk scanner, the face terminal or manual entries.
    /// </summary>
    [HttpGet("visits")]
    public Task<PagedResult<VisitDto>> Visits([FromQuery] VisitListQuery query, CancellationToken ct)
    {
        if (query is { From: { } f, To: { } t } && t < f)
            throw ApiException.BadRequest("invalid_range", "The end date must not be before the start date.");
        var q = db.Visits.AsQueryable();
        if (query.ClientId is not null) q = q.Where(v => v.ClientProfileId == query.ClientId);
        if (query.From is { } from)
        {
            var start = clock.StartOfDayUtc(from);
            q = q.Where(v => v.VisitedAt >= start);
        }
        if (query.To is { } to)
        {
            var end = clock.StartOfDayUtc(to.AddDays(1));
            q = q.Where(v => v.VisitedAt < end);
        }
        if (query.Source is not null) q = q.Where(v => v.Source == query.Source);
        return q.OrderByDescending(v => v.VisitedAt).ThenBy(v => v.Id).Select(Projections.VisitExpr).ToPagedAsync(query, ct);
    }

    /// <summary>
    /// Records a visit entered by staff and links it to the membership valid on that day. Refused for a blocked or
    /// deleted account, like the QR pass and the face terminal. Visits of one client are recorded one at a time, so a
    /// double click or two desks at once cannot go past the visit limit.
    /// Passes through the face terminals are recorded automatically (Features/Access).
    /// </summary>
    [HttpPost("visits")]
    public async Task<ActionResult<VisitDto>> RecordVisit(RecordVisitRequest req, CancellationToken ct)
    {
        var visitedAt = (req.VisitedAt ?? clock.UtcNow).ToUniversalTime();
        if (visitedAt > clock.UtcNow.AddMinutes(5))
            throw ApiException.BadRequest("visit_in_future", "Visit time must not be in the future.");

        await using var tx = await db.Database.BeginTransactionAsync(ct);
        var locked = await db.ClientProfiles.FromSql($"SELECT * FROM \"ClientProfiles\" WHERE \"Id\" = {req.ClientId} FOR UPDATE")
            .AnyAsync(ct);
        if (!locked) throw ApiException.NotFound("Client");
        var status = await db.ClientProfiles.Where(c => c.Id == req.ClientId).Select(c => c.User.Status).SingleAsync(ct);
        if (status == UserStatus.Deleted) throw ApiException.Conflict("client_deleted", "The client's account has been deleted.");
        if (status != UserStatus.Active) throw ApiException.Conflict(CheckInDenials.ClientBlocked, "The client's account is blocked.");

        var day = clock.ToClubDate(visitedAt);
        var candidates = await db.Memberships
            .Where(m => m.ClientProfileId == req.ClientId && m.Status == MembershipStatus.Active && m.StartDate <= day && m.EndDate >= day)
            .Select(Projections.MembershipRowExpr).ToListAsync(ct);
        var membership = candidates.Select(r => r.ToDto(day)).FirstOrDefault(m => m.EffectiveStatus == MembershipEffectiveStatus.Active)
            ?? throw ApiException.Conflict("no_active_membership", "The client has no valid membership for this date.");

        var visit = new Visit { ClientProfileId = req.ClientId, MembershipId = membership.Id, VisitedAt = visitedAt, RecordedByUserId = currentUser.Id };
        db.Visits.Add(visit);
        // A visit entered afterwards (yesterday's, for example) does not send a welcome or a "last visit" SMS now.
        if (visitedAt > clock.UtcNow.AddHours(-1)) await sms.NotifyVisitAsync(req.ClientId, membership.Id, ct);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        var dto = await db.Visits.Where(v => v.Id == visit.Id).Select(Projections.VisitExpr).SingleAsync(ct);
        return StatusCode(StatusCodes.Status201Created, dto);
    }
}
