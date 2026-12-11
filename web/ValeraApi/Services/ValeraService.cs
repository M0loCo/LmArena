using Microsoft.EntityFrameworkCore;
using ValeraApi.Data;
using ValeraApi.DTOs;
using ValeraApi.Models;

namespace ValeraApi.Services
{
    public class ValeraService : IValeraService
    {
        private readonly AppDbContext _context;

        public ValeraService(AppDbContext context)
        {
            _context = context;
        }

        public async Task<List<Valera>> GetAllAsync()
        {
            return await _context.Valeras.ToListAsync();
        }

        public async Task<List<Valera>> GetMineAsync(int userId)
        {
            return await _context.Valeras.Where(v => v.UserId == userId).ToListAsync();
        }

        public async Task<Valera?> GetByIdAsync(int id)
        {
            return await _context.Valeras.FindAsync(id);
        }

        public async Task<Valera> CreateAsync(CreateValeraDto dto, int userId)
        {
            var valera = Valera.Create(
                dto.Name.Trim(),
                dto.Health,
                dto.Mana,
                dto.Cheerfulness,
                dto.Fatigue,
                dto.Money);
            valera.UserId = userId;

            _context.Valeras.Add(valera);
            await _context.SaveChangesAsync();
            return valera;
        }

        public async Task<Valera?> UpdateAsync(int id, CreateValeraDto dto)
        {
            var valera = await _context.Valeras.FindAsync(id);
            if (valera == null) return null;

            valera.Update(
                dto.Name.Trim(),
                dto.Health,
                dto.Mana,
                dto.Cheerfulness,
                dto.Fatigue,
                dto.Money);
            await _context.SaveChangesAsync();
            return valera;
        }

        public async Task<bool> DeleteAsync(int id)
        {
            var valera = await _context.Valeras.FindAsync(id);
            if (valera == null) return false;

            _context.Valeras.Remove(valera);
            await _context.SaveChangesAsync();
            return true;
        }

        public async Task<(bool success, string message)> GoToWorkAsync(int id)
        {
            var valera = await _context.Valeras.FindAsync(id);
            if (valera == null) return (false, "Valera not found");

            bool result = valera.GoToWork();
            await _context.SaveChangesAsync();

            return result
                ? (true, "Valera went to work")
                : (false, "Conditions not met: alcohol must be < 50 and fatigue < 10");
        }

        public async Task<bool> ContemplateNatureAsync(int id)
        {
            var valera = await _context.Valeras.FindAsync(id);
            if (valera == null) return false;

            valera.ContemplateNature();
            await _context.SaveChangesAsync();
            return true;
        }

        public async Task<bool> DrinkWineAndWatchSeriesAsync(int id)
        {
            var valera = await _context.Valeras.FindAsync(id);
            if (valera == null) return false;

            valera.DrinkWineAndWatchSeries();
            await _context.SaveChangesAsync();
            return true;
        }

        public async Task<bool> GoToBarAsync(int id)
        {
            var valera = await _context.Valeras.FindAsync(id);
            if (valera == null) return false;

            valera.GoToBar();
            await _context.SaveChangesAsync();
            return true;
        }

        public async Task<bool> DrinkWithMarginalsAsync(int id)
        {
            var valera = await _context.Valeras.FindAsync(id);
            if (valera == null) return false;

            valera.DrinkWithMarginals();
            await _context.SaveChangesAsync();
            return true;
        }

        public async Task<bool> SingInMetroAsync(int id)
        {
            var valera = await _context.Valeras.FindAsync(id);
            if (valera == null) return false;

            valera.SingInMetro();
            await _context.SaveChangesAsync();
            return true;
        }

        public async Task<bool> SleepAsync(int id)
        {
            var valera = await _context.Valeras.FindAsync(id);
            if (valera == null) return false;

            valera.Sleep();
            await _context.SaveChangesAsync();
            return true;
        }
    }
}
