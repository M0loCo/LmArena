namespace ValeraApi.DTOs
{
    public class ValeraDto
    {
        public int Id { get; set; }
        public string Name { get; set; } = string.Empty;
        public int Health { get; set; }
        public int Mana { get; set; }
        public int Cheerfulness { get; set; }
        public int Fatigue { get; set; }
        public decimal Money { get; set; }
    }
}
