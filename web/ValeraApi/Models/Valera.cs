namespace ValeraApi.Models
{
    public class Valera
    {
        public int Id { get; set; }
        public string Name { get; set; } = string.Empty;
        public int Health { get; private set; } = 100;
        public int Mana { get; private set; } = 0;
        public int Cheerfulness { get; private set; } = 0;
        public int Fatigue { get; private set; } = 0;
        public decimal Money { get; private set; } = 0;
        public int UserId { get; set; }

        public static Valera Create(string name, int health, int mana, int cheerfulness, int fatigue, decimal money)
        {
            var v = new Valera
            {
                Name = name,
                Health = health,
                Mana = mana,
                Cheerfulness = cheerfulness,
                Fatigue = fatigue,
                Money = money
            };
            v.Normalize();
            return v;
        }

        public void Update(string name, int health, int mana, int cheerfulness, int fatigue, decimal money)
        {
            Name = name;
            Health = health;
            Mana = mana;
            Cheerfulness = cheerfulness;
            Fatigue = fatigue;
            Money = money;
            Normalize();
        }

        private int Clamp(int value, int min, int max) => Math.Max(min, Math.Min(max, value));

        private void Normalize()
        {
            Health = Clamp(Health, 0, 100);
            Mana = Clamp(Mana, 0, 100);
            Cheerfulness = Clamp(Cheerfulness, -10, 10);
            Fatigue = Clamp(Fatigue, 0, 100);
        }

        public bool GoToWork()
        {
            if (Mana >= 50 || Fatigue >= 10)
                return false;

            Cheerfulness -= 5;
            Mana -= 30;
            Money += 100;
            Fatigue += 70;

            Normalize();
            return true;
        }

        public void ContemplateNature()
        {
            Cheerfulness += 1;
            Mana -= 10;
            Fatigue += 10;
            Normalize();
        }

        public void DrinkWineAndWatchSeries()
        {
            Cheerfulness -= 1;
            Mana += 30;
            Fatigue += 10;
            Health -= 5;
            Money -= 20;
            Normalize();
        }

        public void GoToBar()
        {
            Cheerfulness += 1;
            Mana += 60;
            Fatigue += 40;
            Health -= 10;
            Money -= 100;
            Normalize();
        }

        public void DrinkWithMarginals()
        {
            Cheerfulness += 5;
            Health -= 80;
            Mana += 90;
            Fatigue += 80;
            Money -= 150;
            Normalize();
        }

        public void SingInMetro()
        {
            bool bonus = Mana > 40 && Mana < 70;

            Cheerfulness += 1;
            Mana += 10;
            Money += 10;
            if (bonus)
                Money += 50;
            Fatigue += 20;

            Normalize();
        }

        public void Sleep()
        {
            bool goodHealth = Mana < 30;
            bool badMood = Mana > 70;

            if (goodHealth)
                Health += 90;

            if (badMood)
                Cheerfulness -= 3;

            Mana -= 50;
            Fatigue -= 70;

            Normalize();
        }
    }
}
