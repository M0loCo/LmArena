using ValeraApi.DTOs;
using ValeraApi.Models;

namespace ValeraApi.Services
{
    public interface IValeraService
    {
        Task<List<Valera>> GetAllAsync();
        Task<List<Valera>> GetMineAsync(int userId);
        Task<Valera?> GetByIdAsync(int id);
        Task<Valera> CreateAsync(CreateValeraDto dto, int userId);
        Task<Valera?> UpdateAsync(int id, CreateValeraDto dto);
        Task<bool> DeleteAsync(int id);

        Task<(bool success, string message)> GoToWorkAsync(int id);
        Task<bool> ContemplateNatureAsync(int id);
        Task<bool> DrinkWineAndWatchSeriesAsync(int id);
        Task<bool> GoToBarAsync(int id);
        Task<bool> DrinkWithMarginalsAsync(int id);
        Task<bool> SingInMetroAsync(int id);
        Task<bool> SleepAsync(int id);
    }
}
