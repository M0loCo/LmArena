using System.ComponentModel.DataAnnotations;

namespace ValeraApi.DTOs
{
    public class RegisterDto
    {
        [Required, EmailAddress, StringLength(100)]
        public string Email { get; set; } = string.Empty;

        [Required, StringLength(100, MinimumLength = 6)]
        public string Password { get; set; } = string.Empty;

        [Required, StringLength(50, MinimumLength = 1)]
        public string Username { get; set; } = string.Empty;
    }
}
