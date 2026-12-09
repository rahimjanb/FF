using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FitnessFormulasi.Api.Data.Migrations
{
    /// <summary>
    /// Codes through Telegram Gateway: the channel of each message and the Telegram settings. Additive only: existing
    /// messages become "Sms", Telegram is off, and the SMS fallback is on.
    /// </summary>
    public partial class AddTelegramGatewayCodes : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<decimal>(
                name: "TelegramBalance",
                table: "SmsSettings",
                type: "numeric(14,4)",
                precision: 14,
                scale: 4,
                nullable: true);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "TelegramBalanceAt",
                table: "SmsSettings",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "TelegramCheckAt",
                table: "SmsSettings",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "TelegramCheckMessage",
                table: "SmsSettings",
                type: "character varying(500)",
                maxLength: 500,
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "TelegramCheckOk",
                table: "SmsSettings",
                type: "boolean",
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "TelegramEnabled",
                table: "SmsSettings",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<string>(
                name: "TelegramError",
                table: "SmsSettings",
                type: "character varying(500)",
                maxLength: 500,
                nullable: true);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "TelegramErrorAt",
                table: "SmsSettings",
                type: "timestamp with time zone",
                nullable: true);

            // Existing settings: a code Telegram cannot take still goes by SMS (as the entity's default).
            migrationBuilder.AddColumn<bool>(
                name: "TelegramSmsFallback",
                table: "SmsSettings",
                type: "boolean",
                nullable: false,
                defaultValue: true);

            migrationBuilder.AddColumn<string>(
                name: "TelegramTokenCiphertext",
                table: "SmsSettings",
                type: "character varying(4096)",
                maxLength: 4096,
                nullable: true);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "TelegramTokenSetAt",
                table: "SmsSettings",
                type: "timestamp with time zone",
                nullable: true);

            // Every message so far was an SMS.
            migrationBuilder.AddColumn<string>(
                name: "Channel",
                table: "SmsMessages",
                type: "character varying(16)",
                maxLength: 16,
                nullable: false,
                defaultValue: "Sms");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "TelegramBalance",
                table: "SmsSettings");

            migrationBuilder.DropColumn(
                name: "TelegramBalanceAt",
                table: "SmsSettings");

            migrationBuilder.DropColumn(
                name: "TelegramCheckAt",
                table: "SmsSettings");

            migrationBuilder.DropColumn(
                name: "TelegramCheckMessage",
                table: "SmsSettings");

            migrationBuilder.DropColumn(
                name: "TelegramCheckOk",
                table: "SmsSettings");

            migrationBuilder.DropColumn(
                name: "TelegramEnabled",
                table: "SmsSettings");

            migrationBuilder.DropColumn(
                name: "TelegramError",
                table: "SmsSettings");

            migrationBuilder.DropColumn(
                name: "TelegramErrorAt",
                table: "SmsSettings");

            migrationBuilder.DropColumn(
                name: "TelegramSmsFallback",
                table: "SmsSettings");

            migrationBuilder.DropColumn(
                name: "TelegramTokenCiphertext",
                table: "SmsSettings");

            migrationBuilder.DropColumn(
                name: "TelegramTokenSetAt",
                table: "SmsSettings");

            migrationBuilder.DropColumn(
                name: "Channel",
                table: "SmsMessages");
        }
    }
}
