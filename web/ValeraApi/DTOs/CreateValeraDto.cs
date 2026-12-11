using System.ComponentModel.DataAnnotations;

namespace ValeraApi.DTOs
{
    public class CreateValeraDto
    {
        [Required, StringLength(50, MinimumLength = 1)]
        public string Name { get; set; } = string.Empty;

        [Range(0, 100)] public int Health { get; set; } = 100;
        [Range(0, 100)] public int Mana { get; set; } = 0;
        [Range(-10, 10)] public int Cheerfulness { get; set; } = 0;
        [Range(0, 100)] public int Fatigue { get; set; } = 0;
        public decimal Money { get; set; } = 0;
    }
}
