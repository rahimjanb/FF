using FitnessFormulasi.Api.Common;

namespace FitnessFormulasi.Api.Tests;

public class PhoneNumberTests
{
    [Theory]
    [InlineData("+998 90 123-45-67", "+998901234567")]
    [InlineData("998901234567", "+998901234567")]
    [InlineData("90 123 45 67", "+998901234567")]
    [InlineData("(90) 1234567", "+998901234567")]
    [InlineData("+7 916 123 45 67", "+79161234567")]
    [InlineData(" +998 (90) 123.45.67 ", "+998901234567")]
    [InlineData("+998\u00A090\u00A01234567", "+998901234567")]
    public void Normalizes_valid_numbers(string input, string expected) => Assert.Equal(expected, PhoneNumber.Normalize(input));

    [Theory]
    [InlineData("")]
    [InlineData("abc")]
    [InlineData("12345")]
    [InlineData("+99890123456")]
    [InlineData("+9989012345678")]
    // Letters are not silently dropped, and other scripts' digits never reach the database as a "different" number.
    [InlineData("+998abc901234567")]
    [InlineData("+998 90 123 45 67 ext")]
    [InlineData("+998\u0669\u0660 123 45 67")] // Arabic-Indic ٩٠
    [InlineData("+998\u0969\u0966 123 45 67")] // Devanagari ९०
    [InlineData("+998 ９０ 123 45 67")] // full-width digits
    [InlineData("998+901234567")]
    public void Rejects_invalid_numbers(string input) => Assert.Null(PhoneNumber.Normalize(input));
}
