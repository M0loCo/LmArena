using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace ValeraApi.Migrations
{
    public partial class AddValeraName : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "Name",
                table: "Valeras",
                type: "TEXT",
                nullable: false,
                defaultValue: "");
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "Name",
                table: "Valeras");
        }
    }
}
