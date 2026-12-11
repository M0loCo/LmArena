using ValeraApi.DTOs;

namespace ValeraApi.Services
{
    public interface IAuthService
    {
        Task<(bool ok, string? error)> RegisterAsync(RegisterDto dto);
        Task<(AuthResponseDto? response, string? error)> LoginAsync(LoginDto dto);
        Task EnsureAdminSeededAsync();
    }
}
