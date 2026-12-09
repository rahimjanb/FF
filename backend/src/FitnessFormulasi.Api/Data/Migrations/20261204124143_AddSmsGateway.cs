using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FitnessFormulasi.Api.Data.Migrations
{
    /// <inheritdoc />
    public partial class AddSmsGateway : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "RequestIpHash",
                table: "PhoneVerificationCodes",
                type: "character varying(64)",
                maxLength: 64,
                nullable: true);

            migrationBuilder.AddColumn<Guid>(
                name: "SmsMessageId",
                table: "PhoneVerificationCodes",
                type: "uuid",
                nullable: true);

            migrationBuilder.AddColumn<Guid>(
                name: "UserId",
                table: "PhoneVerificationCodes",
                type: "uuid",
                nullable: true);

            migrationBuilder.CreateTable(
                name: "SmsConsents",
                columns: table => new
                {
                    UserId = table.Column<Guid>(type: "uuid", nullable: false),
                    RemindersAllowed = table.Column<bool>(type: "boolean", nullable: false),
                    MarketingAllowed = table.Column<bool>(type: "boolean", nullable: false),
                    MarketingChangedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    Language = table.Column<string>(type: "character varying(2)", maxLength: 2, nullable: false),
                    UpdatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_SmsConsents", x => x.UserId);
                    table.ForeignKey(
                        name: "FK_SmsConsents_Users_UserId",
                        column: x => x.UserId,
                        principalTable: "Users",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "SmsMessages",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    Event = table.Column<string>(type: "character varying(48)", maxLength: 48, nullable: false),
                    Category = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    UserId = table.Column<Guid>(type: "uuid", nullable: true),
                    Phone = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    Language = table.Column<string>(type: "character varying(2)", maxLength: 2, nullable: false),
                    Text = table.Column<string>(type: "character varying(1000)", maxLength: 1000, nullable: false),
                    PayloadCiphertext = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: true),
                    Parts = table.Column<int>(type: "integer", nullable: false),
                    Status = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    Attempts = table.Column<int>(type: "integer", nullable: false),
                    NextAttemptAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    LockedUntil = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    ExpiresAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    IdempotencyKey = table.Column<string>(type: "character varying(160)", maxLength: 160, nullable: true),
                    ProviderRequestId = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: true),
                    ProviderMessageId = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: true),
                    ProviderStatus = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: true),
                    Cost = table.Column<decimal>(type: "numeric(12,2)", precision: 12, scale: 2, nullable: true),
                    ErrorCode = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: true),
                    Error = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    LastAttemptAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    SentAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    DeliveredAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    StatusCheckedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    Reconciliations = table.Column<int>(type: "integer", nullable: false),
                    CreatedByUserId = table.Column<Guid>(type: "uuid", nullable: true),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_SmsMessages", x => x.Id);
                    table.ForeignKey(
                        name: "FK_SmsMessages_Users_UserId",
                        column: x => x.UserId,
                        principalTable: "Users",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.SetNull);
                });

            migrationBuilder.CreateTable(
                name: "SmsSettings",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    IsEnabled = table.Column<bool>(type: "boolean", nullable: false),
                    Email = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: true),
                    SecretKeyCiphertext = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: true),
                    SecretKeySetAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    SenderId = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: true),
                    TokenCiphertext = table.Column<string>(type: "character varying(8192)", maxLength: 8192, nullable: true),
                    TokenObtainedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    CallbackToken = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: true),
                    RegistrationRequiresCode = table.Column<bool>(type: "boolean", nullable: false),
                    LoginByCodeEnabled = table.Column<bool>(type: "boolean", nullable: false),
                    PasswordResetEnabled = table.Column<bool>(type: "boolean", nullable: false),
                    DisabledEventsJson = table.Column<string>(type: "jsonb", nullable: false),
                    ExpiringSoonDays = table.Column<int>(type: "integer", nullable: false),
                    ReminderHour = table.Column<int>(type: "integer", nullable: false),
                    QuietHoursStart = table.Column<int>(type: "integer", nullable: false),
                    QuietHoursEnd = table.Column<int>(type: "integer", nullable: false),
                    DailyLimit = table.Column<int>(type: "integer", nullable: false),
                    PerPhoneDailyLimit = table.Column<int>(type: "integer", nullable: false),
                    PricePerPart = table.Column<decimal>(type: "numeric(12,2)", precision: 12, scale: 2, nullable: true),
                    LowBalanceThreshold = table.Column<decimal>(type: "numeric(14,2)", precision: 14, scale: 2, nullable: true),
                    LastCheckAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    LastCheckOk = table.Column<bool>(type: "boolean", nullable: true),
                    LastCheckMessage = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    Balance = table.Column<decimal>(type: "numeric(14,2)", precision: 14, scale: 2, nullable: true),
                    BalanceCheckedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    LastErrorAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    LastError = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    ConfigChangedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    UpdatedByUserId = table.Column<Guid>(type: "uuid", nullable: true),
                    Version = table.Column<int>(type: "integer", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_SmsSettings", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "SmsTemplates",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    Event = table.Column<string>(type: "character varying(48)", maxLength: 48, nullable: false),
                    Language = table.Column<string>(type: "character varying(2)", maxLength: 2, nullable: false),
                    Text = table.Column<string>(type: "character varying(1000)", maxLength: 1000, nullable: false),
                    IsApproved = table.Column<bool>(type: "boolean", nullable: false),
                    ApprovedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    UpdatedByUserId = table.Column<Guid>(type: "uuid", nullable: true),
                    xmin = table.Column<uint>(type: "xid", rowVersion: true, nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_SmsTemplates", x => x.Id);
                });

            migrationBuilder.CreateIndex(
                name: "IX_PhoneVerificationCodes_CreatedAt",
                table: "PhoneVerificationCodes",
                column: "CreatedAt");

            migrationBuilder.CreateIndex(
                name: "IX_PhoneVerificationCodes_RequestIpHash_CreatedAt",
                table: "PhoneVerificationCodes",
                columns: new[] { "RequestIpHash", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_SmsMessages_CreatedAt",
                table: "SmsMessages",
                column: "CreatedAt");

            migrationBuilder.CreateIndex(
                name: "IX_SmsMessages_Event_CreatedAt",
                table: "SmsMessages",
                columns: new[] { "Event", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_SmsMessages_IdempotencyKey",
                table: "SmsMessages",
                column: "IdempotencyKey",
                unique: true,
                filter: "\"IdempotencyKey\" IS NOT NULL");

            migrationBuilder.CreateIndex(
                name: "IX_SmsMessages_Phone_CreatedAt",
                table: "SmsMessages",
                columns: new[] { "Phone", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_SmsMessages_ProviderRequestId",
                table: "SmsMessages",
                column: "ProviderRequestId");

            migrationBuilder.CreateIndex(
                name: "IX_SmsMessages_Status_NextAttemptAt",
                table: "SmsMessages",
                columns: new[] { "Status", "NextAttemptAt" });

            migrationBuilder.CreateIndex(
                name: "IX_SmsMessages_UserId",
                table: "SmsMessages",
                column: "UserId");

            migrationBuilder.CreateIndex(
                name: "IX_SmsTemplates_Event_Language",
                table: "SmsTemplates",
                columns: new[] { "Event", "Language" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "SmsConsents");

            migrationBuilder.DropTable(
                name: "SmsMessages");

            migrationBuilder.DropTable(
                name: "SmsSettings");

            migrationBuilder.DropTable(
                name: "SmsTemplates");

            migrationBuilder.DropIndex(
                name: "IX_PhoneVerificationCodes_CreatedAt",
                table: "PhoneVerificationCodes");

            migrationBuilder.DropIndex(
                name: "IX_PhoneVerificationCodes_RequestIpHash_CreatedAt",
                table: "PhoneVerificationCodes");

            migrationBuilder.DropColumn(
                name: "RequestIpHash",
                table: "PhoneVerificationCodes");

            migrationBuilder.DropColumn(
                name: "SmsMessageId",
                table: "PhoneVerificationCodes");

            migrationBuilder.DropColumn(
                name: "UserId",
                table: "PhoneVerificationCodes");
        }
    }
}
