using Microsoft.AspNetCore.Mvc;
using ValeraApi.DTOs;
using ValeraApi.Models;
using ValeraApi.Services;

namespace ValeraApi.Controllers
{
    /// <summary>
    /// Управление персонажем Валерой — создание, просмотр и выполнение действий
    /// </summary>
    [ApiController]
    [Route("api/[controller]")]
    [Produces("application/json")]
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

        /// <summary>
        /// Получить список всех Валер
        /// </summary>
        /// <remarks>Возвращает всех персонажей, когда-либо созданных в системе</remarks>
        [HttpGet]
        [ProducesResponseType(typeof(IEnumerable<ValeraDto>), 200)]
        public async Task<ActionResult<IEnumerable<ValeraDto>>> GetAll()
        {
            var list = await _service.GetAllAsync();
            return Ok(list.Select(ToDto));
        }

        /// <summary>
        /// Получить состояние конкретного Валеры по ID
        /// </summary>
        /// <param name="id">Идентификатор Валеры</param>
        [HttpGet("{id}")]
        [ProducesResponseType(typeof(ValeraDto), 200)]
        [ProducesResponseType(404)]
        public async Task<ActionResult<ValeraDto>> GetById(int id)
        {
            var valera = await _service.GetByIdAsync(id);
            if (valera == null) return NotFound();
            return Ok(ToDto(valera));
        }

        /// <summary>
        /// Создать нового Валеру
        /// </summary>
        /// <remarks>Имя и начальные значения параметров передаются в теле запроса</remarks>
        [HttpPost]
        [ProducesResponseType(typeof(ValeraDto), 201)]
        [ProducesResponseType(400)]
        public async Task<ActionResult<ValeraDto>> Create([FromBody] CreateValeraDto dto)
        {
            var valera = await _service.CreateAsync(dto);
            return CreatedAtAction(nameof(GetById), new { id = valera.Id }, ToDto(valera));
        }

        /// <summary>
        /// Удалить Валеру по ID
        /// </summary>
        /// <param name="id">Идентификатор Валеры</param>
        [HttpDelete("{id}")]
        [ProducesResponseType(204)]
        [ProducesResponseType(404)]
        public async Task<IActionResult> Delete(int id)
        {
            var result = await _service.DeleteAsync(id);
            if (!result) return NotFound();
            return NoContent();
        }

        /// <summary>
        /// 💼 Пойти на работу
        /// </summary>
        /// <remarks>
        /// Возможно только если алкоголь меньше 50 и усталость меньше 10.
        /// Эффект: -5 жизнерадостность, -30 алкоголь, +100 денег, +70 усталость
        /// </remarks>
        /// <param name="id">Идентификатор Валеры</param>
        [HttpPost("{id}/actions/go-to-work")]
        [ProducesResponseType(200)]
        [ProducesResponseType(400)]
        [ProducesResponseType(404)]
        public async Task<IActionResult> GoToWork(int id)
        {
            var (success, message) = await _service.GoToWorkAsync(id);
            if (message == "Valera not found") return NotFound(message);
            return success ? Ok(message) : BadRequest(message);
        }

        /// <summary>
        /// 🌳 Созерцать природу
        /// </summary>
        /// <remarks>
        /// Эффект: +1 жизнерадостность, -10 алкоголь, +10 усталость
        /// </remarks>
        /// <param name="id">Идентификатор Валеры</param>
        [HttpPost("{id}/actions/contemplate-nature")]
        [ProducesResponseType(200)]
        [ProducesResponseType(404)]
        public async Task<IActionResult> ContemplateNature(int id)
        {
            var result = await _service.ContemplateNatureAsync(id);
            return result ? Ok("Valera contemplated nature") : NotFound();
        }

        /// <summary>
        /// 🍷 Пить вино и смотреть сериал
        /// </summary>
        /// <remarks>
        /// Эффект: -1 жизнерадостность, +30 алкоголь, +10 усталость, -5 здоровье, -20 денег
        /// </remarks>
        /// <param name="id">Идентификатор Валеры</param>
        [HttpPost("{id}/actions/drink-wine")]
        [ProducesResponseType(200)]
        [ProducesResponseType(404)]
        public async Task<IActionResult> DrinkWine(int id)
        {
            var result = await _service.DrinkWineAndWatchSeriesAsync(id);
            return result ? Ok("Valera drank wine and watched series") : NotFound();
        }

        /// <summary>
        /// 🍺 Сходить в бар
        /// </summary>
        /// <remarks>
        /// Эффект: +1 жизнерадостность, +60 алкоголь, +40 усталость, -10 здоровье, -100 денег
        /// </remarks>
        /// <param name="id">Идентификатор Валеры</param>
        [HttpPost("{id}/actions/go-to-bar")]
        [ProducesResponseType(200)]
        [ProducesResponseType(404)]
        public async Task<IActionResult> GoToBar(int id)
        {
            var result = await _service.GoToBarAsync(id);
            return result ? Ok("Valera went to bar") : NotFound();
        }

        /// <summary>
        /// 🍻 Выпить с маргинальными личностями
        /// </summary>
        /// <remarks>
        /// Эффект: +5 жизнерадостность, -80 здоровье, +90 алкоголь, +80 усталость, -150 денег
        /// </remarks>
        /// <param name="id">Идентификатор Валеры</param>
        [HttpPost("{id}/actions/drink-with-marginals")]
        [ProducesResponseType(200)]
        [ProducesResponseType(404)]
        public async Task<IActionResult> DrinkWithMarginals(int id)
        {
            var result = await _service.DrinkWithMarginalsAsync(id);
            return result ? Ok("Valera drank with marginals") : NotFound();
        }

        /// <summary>
        /// 🎤 Петь в метро
        /// </summary>
        /// <remarks>
        /// Эффект: +1 жизнерадостность, +10 алкоголь, +10 денег (+50 бонус если алкоголь был от 40 до 70), +20 усталость
        /// </remarks>
        /// <param name="id">Идентификатор Валеры</param>
        [HttpPost("{id}/actions/sing-in-metro")]
        [ProducesResponseType(200)]
        [ProducesResponseType(404)]
        public async Task<IActionResult> SingInMetro(int id)
        {
            var result = await _service.SingInMetroAsync(id);
            return result ? Ok("Valera sang in metro") : NotFound();
        }

        /// <summary>
        /// 😴 Спать
        /// </summary>
        /// <remarks>
        /// Эффект: +90 здоровье (если алкоголь меньше 30), -3 жизнерадостность (если алкоголь больше 70), -50 алкоголь, -70 усталость
        /// </remarks>
        /// <param name="id">Идентификатор Валеры</param>
        [HttpPost("{id}/actions/sleep")]
        [ProducesResponseType(200)]
        [ProducesResponseType(404)]
        public async Task<IActionResult> Sleep(int id)
        {
            var result = await _service.SleepAsync(id);
            return result ? Ok("Valera slept") : NotFound();
        }
    }
}
