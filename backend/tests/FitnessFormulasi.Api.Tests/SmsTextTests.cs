using FitnessFormulasi.Api.Domain;
using FitnessFormulasi.Api.Features.Sms;

namespace FitnessFormulasi.Api.Tests;

/// <summary>Texts, variables, SMS parts and Eskiz status mapping (no database).</summary>
public class SmsTextTests
{
    [Fact]
    public void Default_texts_exist_in_both_languages_and_use_only_their_events_variables()
    {
        foreach (var e in SmsText.Events.Values)
        {
            Assert.False(string.IsNullOrWhiteSpace(e.Ru));
            Assert.False(string.IsNullOrWhiteSpace(e.Uz));
            Assert.Empty(SmsText.UnknownVariables(e.Event, e.Ru));
            Assert.Empty(SmsText.UnknownVariables(e.Event, e.Uz));
            if (e.Category == SmsCategory.Otp)
            {
                Assert.Contains("{Code}", e.Ru);
                Assert.Contains("{Code}", e.Uz);
                Assert.False(e.CanDisable);
            }
        }
        Assert.Equal(Enum.GetValues<SmsEvent>().Length, SmsText.Events.Count);
    }

    [Fact]
    public void The_example_texts_render_as_specified()
    {
        var values = new Dictionary<string, string?> { ["SubscriptionName"] = "Gold", ["EndDate"] = "31.12.2026", ["Name"] = "Aziz", ["Code"] = "123456" };
        Assert.Equal("Fitness Formula. Код подтверждения: 123456. Никому не сообщайте его.",
            SmsText.Render(SmsText.Events[SmsEvent.LoginOtp].Ru, values));
        Assert.Equal("Fitness Formula. Tasdiqlash kodi: 123456. Uni hech kimga bermang.",
            SmsText.Render(SmsText.Events[SmsEvent.LoginOtp].Uz, values));
        Assert.Equal("Fitness Formula: Aziz, Gold abonementingiz 31.12.2026 sanasigacha amal qiladi. Uni resepshnda yoki ilovada uzaytiring.",
            SmsText.Render(SmsText.Events[SmsEvent.SubscriptionExpiringSoon].Uz, values));
        Assert.Equal("Hi {Unknown}", SmsText.Render("Hi {Unknown}", values));
        Assert.Equal(["Pin"], SmsText.UnknownVariables(SmsEvent.LoginOtp, "Code {Pin} {Code}"));
    }

    [Theory]
    [InlineData(160, false, 1)]
    [InlineData(161, false, 2)]
    [InlineData(306, false, 2)]
    [InlineData(307, false, 3)]
    public void Latin_text_takes_160_characters_then_153_per_part(int length, bool unicode, int parts)
    {
        var m = SmsText.Measure(new string('a', length));
        Assert.Equal((unicode, length, parts), m);
    }

    [Fact]
    public void Cyrillic_or_curly_apostrophes_switch_to_70_then_67_per_part()
    {
        Assert.Equal((true, 70, 1), SmsText.Measure(new string('ж', 70)));
        Assert.Equal((true, 71, 2), SmsText.Measure(new string('ж', 71)));
        Assert.True(SmsText.Measure("Ro‘yxatdan o‘ting").Unicode);
        Assert.False(SmsText.Measure("Ro'yxatdan o'ting").Unicode);
        // The default Uzbek texts stay in the cheaper encoding.
        Assert.All(SmsText.Events.Values, e => Assert.False(SmsText.Measure(e.Uz).Unicode, e.Event.ToString()));
        Assert.Equal(2, SmsText.Measure("€").Length);
    }

    [Fact]
    public void Phones_and_codes_are_masked()
    {
        Assert.Equal("+99890*****67", SmsText.MaskPhone("+998901234567"));
        Assert.Equal("Код: ******.", SmsText.MaskCode("Код: 482915.", "482915"));
        Assert.Equal("300 000", SmsText.Money(300000m));
        Assert.Equal("uz", SmsText.NormalizeLanguage("UZ"));
        Assert.Equal("ru", SmsText.NormalizeLanguage("en"));
    }

    [Theory]
    [InlineData("DELIVRD", SmsStatus.Delivered)]
    [InlineData("UNDELIV", SmsStatus.Failed)]
    [InlineData("UNDELIVERABLE", SmsStatus.Failed)]
    [InlineData("EXPIRED", SmsStatus.Failed)]
    [InlineData("REJECTD", SmsStatus.Failed)]
    [InlineData("DELETED", SmsStatus.Failed)]
    [InlineData("ACCEPTED", SmsStatus.Sent)]
    [InlineData("ENROUTE", SmsStatus.Sent)]
    [InlineData(null, SmsStatus.Sent)]
    public void Eskiz_delivery_states_map_to_statuses(string? state, SmsStatus expected) =>
        Assert.Equal(expected, EskizSmsProvider.MapDeliveryReport(state));

    [Theory]
    [InlineData("Недостаточно средств на балансе", true)]
    [InlineData("Insufficient balance", true)]
    [InlineData("Hisobingizda mablag' yetarli emas", true)]
    [InlineData("Неверный номер", false)]
    public void Balance_errors_are_recognised(string message, bool expected) => Assert.Equal(expected, EskizSmsProvider.IsBalanceError(message));

    [Fact]
    public void Quiet_hours_wrap_around_midnight()
    {
        var rules = new SmsRules(false, false, false, new HashSet<SmsEvent>(), 3, 10, 22, 9, 0, 5, null);
        Assert.True(rules.IsQuiet(23));
        Assert.True(rules.IsQuiet(3));
        Assert.False(rules.IsQuiet(9));
        Assert.False(rules.IsQuiet(21));
        Assert.False((rules with { QuietHoursStart = 0, QuietHoursEnd = 0 }).IsQuiet(3));
        Assert.True(rules.IsEventEnabled(SmsEvent.LoginOtp));
        Assert.False((rules with { DisabledEvents = new HashSet<SmsEvent> { SmsEvent.FirstVisit, SmsEvent.LoginOtp } }).IsEventEnabled(SmsEvent.FirstVisit));
        Assert.True((rules with { DisabledEvents = new HashSet<SmsEvent> { SmsEvent.LoginOtp } }).IsEventEnabled(SmsEvent.LoginOtp));
    }
}
