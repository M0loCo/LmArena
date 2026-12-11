using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using ValeraApi.DTOs;
using ValeraApi.Models;
using ValeraApi.Services;

namespace ValeraApi.Controllers
{
    [ApiController]
    [Route("api/[controller]")]
    [Authorize]
    public class ValeraController : ControllerBase
    {
        private readonly IValeraService _service;

        public ValeraController(IValeraService service)
        {
            _service = service;
        }

        private static ValeraDto ToDto(Valera v) => new ValeraDto
        {
            Id = v.Id,
            Name = v.Name,
            Health = v.Health,
            Mana = v.Mana,
            Cheerfulness = v.Cheerfulness,
            Fatigue = v.Fatigue,
            Money = v.Money
        };

        private int? CurrentUserId
        {
            get
            {
                var value = User.FindFirst(ClaimTypes.NameIdentifier)?.Value;
                return int.TryParse(value, out var id) ? id : null;
            }
        }

        private bool CanAccess(Valera valera) =>
            User.IsInRole("Admin") ||
            (CurrentUserId.HasValue && valera.UserId == CurrentUserId.Value);

        private async Task<IActionResult?> CheckAccess(int id)
        {
            var valera = await _service.GetByIdAsync(id);
            if (valera == null) return NotFound();
            if (!CanAccess(valera)) return Forbid();
            return null;
        }

        [HttpGet]
        [Authorize(Roles = "Admin")]
        public async Task<ActionResult<IEnumerable<ValeraDto>>> GetAll()
        {
            var list = await _service.GetAllAsync();
            return Ok(list.Select(ToDto));
        }

        [HttpGet("my")]
        public async Task<ActionResult<IEnumerable<ValeraDto>>> GetMine()
        {
            var userId = CurrentUserId;
            if (userId == null) return Unauthorized();
            var list = await _service.GetMineAsync(userId.Value);
            return Ok(list.Select(ToDto));
        }

        [HttpGet("{id}")]
        public async Task<ActionResult<ValeraDto>> GetById(int id)
        {
            var valera = await _service.GetByIdAsync(id);
            if (valera == null) return NotFound();
            if (!CanAccess(valera)) return Forbid();
            return Ok(ToDto(valera));
        }

        [HttpPost]
        public async Task<ActionResult<ValeraDto>> Create([FromBody] CreateValeraDto dto)
        {
            var userId = CurrentUserId;
            if (userId == null) return Unauthorized();
            var valera = await _service.CreateAsync(dto, userId.Value);
            return CreatedAtAction(nameof(GetById), new { id = valera.Id }, ToDto(valera));
        }

        [HttpPut("{id}")]
        public async Task<ActionResult<ValeraDto>> Update(int id, [FromBody] CreateValeraDto dto)
        {
            var denied = await CheckAccess(id);
            if (denied != null) return denied;
            var valera = await _service.UpdateAsync(id, dto);
            if (valera == null) return NotFound();
            return Ok(ToDto(valera));
        }

        [HttpDelete("{id}")]
        public async Task<IActionResult> Delete(int id)
        {
            var denied = await CheckAccess(id);
            if (denied != null) return denied;
            await _service.DeleteAsync(id);
            return NoContent();
        }

        [HttpPost("{id}/actions/go-to-work")]
        public async Task<IActionResult> GoToWork(int id)
        {
            var denied = await CheckAccess(id);
            if (denied != null) return denied;
            var (success, message) = await _service.GoToWorkAsync(id);
            return success ? Ok() : BadRequest(message);
        }

        [HttpPost("{id}/actions/contemplate-nature")]
        public async Task<IActionResult> ContemplateNature(int id)
        {
            var denied = await CheckAccess(id);
            if (denied != null) return denied;
            var result = await _service.ContemplateNatureAsync(id);
            return result ? Ok() : NotFound();
        }

        [HttpPost("{id}/actions/drink-wine")]
        public async Task<IActionResult> DrinkWine(int id)
        {
            var denied = await CheckAccess(id);
            if (denied != null) return denied;
            var result = await _service.DrinkWineAndWatchSeriesAsync(id);
            return result ? Ok() : NotFound();
        }

        [HttpPost("{id}/actions/go-to-bar")]
        public async Task<IActionResult> GoToBar(int id)
        {
            var denied = await CheckAccess(id);
            if (denied != null) return denied;
            var result = await _service.GoToBarAsync(id);
            return result ? Ok() : NotFound();
        }

        [HttpPost("{id}/actions/drink-with-marginals")]
        public async Task<IActionResult> DrinkWithMarginals(int id)
        {
            var denied = await CheckAccess(id);
            if (denied != null) return denied;
            var result = await _service.DrinkWithMarginalsAsync(id);
            return result ? Ok() : NotFound();
        }

        [HttpPost("{id}/actions/sing-in-metro")]
        public async Task<IActionResult> SingInMetro(int id)
        {
            var denied = await CheckAccess(id);
            if (denied != null) return denied;
            var result = await _service.SingInMetroAsync(id);
            return result ? Ok() : NotFound();
        }

        [HttpPost("{id}/actions/sleep")]
        public async Task<IActionResult> Sleep(int id)
        {
            var denied = await CheckAccess(id);
            if (denied != null) return denied;
            var result = await _service.SleepAsync(id);
            return result ? Ok() : NotFound();
        }
    }
}
