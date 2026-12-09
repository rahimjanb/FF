using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features.Sms;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Filters;
using Microsoft.AspNetCore.Mvc.Infrastructure;

namespace FitnessFormulasi.Api.Auth;

/// <summary>Marks endpoints a user may call before confirming the phone number.</summary>
[AttributeUsage(AttributeTargets.Method | AttributeTargets.Class)]
public sealed class AllowWithPendingPhoneConfirmationAttribute : Attribute;

/// <summary>
/// When the club requires confirmed numbers (Settings → SMS → "confirm the number at sign-in") and SMS works, a client
/// or trainer with an unconfirmed number gets 403 <c>phone_confirmation_required</c> from every endpoint except the
/// confirmation itself, changing the number or the password, signing out and deleting the account. Administrators are
/// not affected (the admin panel has no code entry). While SMS is off nobody is blocked.
/// The "unconfirmed" flag is read once per request in JwtBearer OnTokenValidated (see Program.cs).
/// </summary>
public sealed class PhoneConfirmationGate(SmsConnectionProvider connections, ProblemDetailsFactory problems) : IAsyncAuthorizationFilter
{
    public const string ItemKey = "ff.phoneUnconfirmed";

    public static bool Applies(string role, bool phoneConfirmed) => !phoneConfirmed && role != RoleNames.Admin;

    /// <summary>Whether the club requires a confirmed number now (switched on and SMS available).</summary>
    public async Task<bool> RequiredAsync(CancellationToken ct)
    {
        var c = await connections.GetAsync(ct);
        return c.CodesAvailable && c.Rules.LoginRequiresConfirmedPhone;
    }

    public async Task OnAuthorizationAsync(AuthorizationFilterContext context)
    {
        var http = context.HttpContext;
        if (http.Items[ItemKey] is not true) return;
        if (context.ActionDescriptor.EndpointMetadata.OfType<AllowWithPendingPhoneConfirmationAttribute>().Any()) return;
        if (!await RequiredAsync(http.RequestAborted)) return;

        var problem = problems.CreateProblemDetails(http, StatusCodes.Status403Forbidden, "Confirm your phone number to continue.");
        problem.Extensions["code"] = "phone_confirmation_required";
        context.Result = new ObjectResult(problem) { StatusCode = StatusCodes.Status403Forbidden, ContentTypes = { "application/problem+json" } };
    }
}
