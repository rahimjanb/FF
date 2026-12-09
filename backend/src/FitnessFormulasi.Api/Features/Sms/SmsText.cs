using System.Globalization;
using System.Text.RegularExpressions;
using FitnessFormulasi.Api.Domain;

namespace FitnessFormulasi.Api.Features.Sms;

public sealed record SmsEventInfo(SmsEvent Event, SmsCategory Category, IReadOnlyList<string> Variables, bool CanDisable, string Ru, string Uz);

/// <summary>
/// Default texts, variables and SMS arithmetic. Default texts are in Russian and Uzbek (Latin script); the Uzbek ones
/// use the plain apostrophe (o'/g') so they stay in the cheaper 160-character Latin encoding.
/// </summary>
public static partial class SmsText
{
    public const string Ru = "ru", Uz = "uz";
    public static readonly IReadOnlyList<string> Languages = [Ru, Uz];

    /// <summary>Variables any template may use; each event lists the ones it fills.</summary>
    public static readonly IReadOnlyList<string> AllVariables =
        ["Name", "Code", "ClubName", "SubscriptionName", "EndDate", "Amount", "PaymentDate", "Text", "Change"];

    private const string Otp = "Fitness Formula. Код подтверждения: {Code}. Никому не сообщайте его.";
    private const string OtpUz = "Fitness Formula. Tasdiqlash kodi: {Code}. Uni hech kimga bermang.";
    private static readonly string[] Base = ["Name", "ClubName"];
    private static readonly string[] Sub = ["Name", "ClubName", "SubscriptionName", "EndDate"];
    private static readonly string[] Pay = ["Name", "ClubName", "Amount", "PaymentDate", "SubscriptionName", "EndDate"];

    public static readonly IReadOnlyDictionary<SmsEvent, SmsEventInfo> Events = new SmsEventInfo[]
    {
        new(SmsEvent.RegistrationOtp, SmsCategory.Otp, ["Code", "ClubName"], false, Otp, OtpUz),
        new(SmsEvent.LoginOtp, SmsCategory.Otp, ["Code", "ClubName"], false, Otp, OtpUz),
        new(SmsEvent.PasswordResetOtp, SmsCategory.Otp, ["Code", "ClubName"], false, Otp, OtpUz),
        new(SmsEvent.PhoneChangeOtp, SmsCategory.Otp, ["Code", "ClubName"], false, Otp, OtpUz),
        new(SmsEvent.PhoneConfirmationOtp, SmsCategory.Otp, ["Code", "ClubName"], false, Otp, OtpUz),

        new(SmsEvent.SubscriptionPurchased, SmsCategory.Transactional, Sub, true,
            "Fitness Formula: {Name}, абонемент {SubscriptionName} оформлен. Действует до {EndDate}.",
            "Fitness Formula: {Name}, {SubscriptionName} abonementi rasmiylashtirildi. {EndDate} gacha amal qiladi."),
        new(SmsEvent.SubscriptionRenewed, SmsCategory.Transactional, Sub, true,
            "Fitness Formula: {Name}, абонемент {SubscriptionName} продлён до {EndDate}.",
            "Fitness Formula: {Name}, {SubscriptionName} abonementi {EndDate} gacha uzaytirildi."),
        new(SmsEvent.SubscriptionExpiringSoon, SmsCategory.Transactional, Sub, true,
            "Fitness Formula: {Name}, ваш абонемент {SubscriptionName} действует до {EndDate}. Продлите его на ресепшн или в приложении.",
            "Fitness Formula: {Name}, {SubscriptionName} abonementingiz {EndDate} sanasigacha amal qiladi. Uni resepshnda yoki ilovada uzaytiring."),
        new(SmsEvent.SubscriptionExpiresTomorrow, SmsCategory.Transactional, Sub, true,
            "Fitness Formula: {Name}, абонемент {SubscriptionName} заканчивается завтра, {EndDate}.",
            "Fitness Formula: {Name}, {SubscriptionName} abonementingiz ertaga, {EndDate} tugaydi."),
        new(SmsEvent.SubscriptionExpired, SmsCategory.Transactional, Sub, true,
            "Fitness Formula: {Name}, абонемент {SubscriptionName} закончился {EndDate}. Ждём вас снова!",
            "Fitness Formula: {Name}, {SubscriptionName} abonementingiz {EndDate} tugadi. Sizni yana kutamiz!"),
        new(SmsEvent.SubscriptionFrozen, SmsCategory.Transactional, Sub, true,
            "Fitness Formula: абонемент {SubscriptionName} заморожен. Новая дата окончания: {EndDate}.",
            "Fitness Formula: {SubscriptionName} abonementi muzlatildi. Yangi tugash sanasi: {EndDate}."),
        new(SmsEvent.SubscriptionUnfrozen, SmsCategory.Transactional, Sub, true,
            "Fitness Formula: заморозка абонемента {SubscriptionName} завершена. Действует до {EndDate}.",
            "Fitness Formula: {SubscriptionName} abonementi muzlatishdan chiqarildi. {EndDate} gacha amal qiladi."),

        new(SmsEvent.PaymentSucceeded, SmsCategory.Transactional, Pay, true,
            "Fitness Formula: оплата {Amount} сум получена {PaymentDate}. Спасибо!",
            "Fitness Formula: {Amount} so'm to'lov {PaymentDate} qabul qilindi. Rahmat!"),
        new(SmsEvent.PaymentFailed, SmsCategory.Transactional, Pay, true,
            "Fitness Formula: оплата {Amount} сум не прошла. Попробуйте снова или обратитесь на ресепшн.",
            "Fitness Formula: {Amount} so'm to'lov amalga oshmadi. Qayta urinib ko'ring yoki resepshnga murojaat qiling."),
        new(SmsEvent.PaymentRefunded, SmsCategory.Transactional, Pay, true,
            "Fitness Formula: возврат {Amount} сум оформлен {PaymentDate}.",
            "Fitness Formula: {Amount} so'm {PaymentDate} qaytarildi."),
        new(SmsEvent.RecurringPaymentSucceeded, SmsCategory.Transactional, Pay, true,
            "Fitness Formula: списано {Amount} сум, абонемент {SubscriptionName} продлён до {EndDate}.",
            "Fitness Formula: {Amount} so'm yechildi, {SubscriptionName} abonementi {EndDate} gacha uzaytirildi."),
        new(SmsEvent.RecurringPaymentFailed, SmsCategory.Transactional, Pay, true,
            "Fitness Formula: не удалось списать {Amount} сум за абонемент {SubscriptionName}. Проверьте карту.",
            "Fitness Formula: {SubscriptionName} abonementi uchun {Amount} so'm yechib bo'lmadi. Kartangizni tekshiring."),

        new(SmsEvent.FirstVisit, SmsCategory.Transactional, Base, true,
            "Fitness Formula: {Name}, добро пожаловать в клуб! Рады вас видеть.",
            "Fitness Formula: {Name}, klubga xush kelibsiz! Sizni ko'rganimizdan xursandmiz."),
        new(SmsEvent.ImportantVisitNotification, SmsCategory.Transactional, Sub, true,
            "Fitness Formula: {Name}, вы использовали последнее посещение по абонементу {SubscriptionName}.",
            "Fitness Formula: {Name}, {SubscriptionName} abonementi bo'yicha oxirgi tashrifdan foydalandingiz."),

        new(SmsEvent.AdminNotification, SmsCategory.Service, ["Text", "Name", "ClubName"], true,
            "Fitness Formula: {Text}", "Fitness Formula: {Text}"),
        new(SmsEvent.ImportantAccountNotification, SmsCategory.Service, ["Change", "Name", "ClubName"], false,
            "Fitness Formula: {Change}. Если это были не вы, срочно обратитесь в клуб.",
            "Fitness Formula: {Change}. Agar bu siz bo'lmasangiz, darhol klubga murojaat qiling."),
        new(SmsEvent.Marketing, SmsCategory.Marketing, ["Text", "Name", "ClubName"], true,
            "Fitness Formula: {Text} Отписаться: Профиль > Уведомления в приложении.",
            "Fitness Formula: {Text} Obunani bekor qilish: ilovada Profil > Bildirishnomalar."),
        new(SmsEvent.Test, SmsCategory.Service, ["ClubName"], false,
            "Fitness Formula: тестовое сообщение.", "Fitness Formula: test xabari."),
    }.ToDictionary(e => e.Event);

    /// <summary>Texts Eskiz accepts while the account is in test mode.</summary>
    public static readonly IReadOnlyList<string> ProviderTestTexts = ["This is test from Eskiz", "Bu Eskiz dan test", "Это тест от Eskiz"];

    /// <summary>Account notices put into {Change}.</summary>
    public static string AccountChange(string kind, string language, string? detail = null) => (kind, language) switch
    {
        ("password_reset_by_staff", Uz) => "akkauntingiz paroli klubda tiklandi",
        ("password_reset_by_staff", _) => "пароль вашего аккаунта сброшен в клубе",
        ("phone_changed", Uz) => $"akkaunt raqami {detail} ga o'zgartirildi",
        ("phone_changed", _) => $"номер аккаунта изменён на {detail}",
        ("password_reset_by_sms", Uz) => "akkauntingiz paroli SMS-kod orqali o'zgartirildi",
        ("password_reset_by_sms", _) => "пароль аккаунта изменён по SMS-коду",
        _ => throw new ArgumentOutOfRangeException(nameof(kind)),
    };

    public static string NormalizeLanguage(string? language) =>
        language?.Trim().ToLowerInvariant() is "uz" or "uz-latn" or "uz_latn" ? Uz : Ru;

    public static string Render(string template, IReadOnlyDictionary<string, string?> values) =>
        Placeholder().Replace(template, m => values.TryGetValue(m.Groups[1].Value, out var v) ? v ?? "" : m.Value);

    /// <summary>Placeholders of a template that the event does not fill.</summary>
    public static IReadOnlyList<string> UnknownVariables(SmsEvent ev, string template)
    {
        var allowed = Events[ev].Variables;
        return Placeholder().Matches(template).Select(m => m.Groups[1].Value).Where(v => !allowed.Contains(v)).Distinct().ToList();
    }

    public static IReadOnlyList<string> UsedVariables(string template) =>
        Placeholder().Matches(template).Select(m => m.Groups[1].Value).Distinct().ToList();

    /// <summary>
    /// Encoding and number of SMS parts the provider bills: GSM-7 160 characters (153 per part when split),
    /// otherwise UCS-2 70 (67 per part). Characters of the GSM extension table (€ [ ] { } and others) count twice.
    /// </summary>
    public static (bool Unicode, int Length, int Parts) Measure(string text)
    {
        var gsmLength = 0;
        foreach (var ch in text)
        {
            if (GsmBasic.Contains(ch)) gsmLength += 1;
            else if (GsmExtended.Contains(ch)) gsmLength += 2;
            else
            {
                var units = text.Length;
                return (true, units, units <= 70 ? 1 : (int)Math.Ceiling(units / 67.0));
            }
        }
        return (false, gsmLength, gsmLength <= 160 ? 1 : (int)Math.Ceiling(gsmLength / 153.0));
    }

    /// <summary>+998901234567 -> +99890*****67, for logs and lists that must not show the full number.</summary>
    public static string MaskPhone(string? phone)
    {
        if (string.IsNullOrEmpty(phone)) return "";
        if (phone.Length <= 7) return new string('*', phone.Length);
        return phone[..6] + new string('*', phone.Length - 8) + phone[^2..];
    }

    /// <summary>Replaces each digit of the code with an asterisk, so the stored text never contains it.</summary>
    public static string MaskCode(string text, string code) => text.Replace(code, new string('*', code.Length));

    public static string Date(DateOnly date) => date.ToString("dd.MM.yyyy", CultureInfo.InvariantCulture);

    public static string Money(decimal amount) =>
        amount.ToString("#,0", new NumberFormatInfo { NumberGroupSeparator = " " });

    [GeneratedRegex(@"\{([A-Za-z]+)\}")]
    private static partial Regex Placeholder();

    private static readonly HashSet<char> GsmBasic =
    [
        .. "@£$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ !\"#¤%&'()*+,-./0123456789:;<=>?¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà",
    ];

    private static readonly HashSet<char> GsmExtended = [.. "^{}\\[~]|€\f"];
}
