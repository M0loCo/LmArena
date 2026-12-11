using ValeraApi.Models;
using Xunit;

namespace ValeraApi.Tests
{
    public class ValeraTests
    {
        [Fact]
        public void GoToWork_ShouldSucceed_WhenConditionsMet()
        {
            var valera = new Valera();
            bool result = valera.GoToWork();

            Assert.True(result);
            Assert.Equal(-5, valera.Cheerfulness);
            Assert.Equal(0, valera.Mana);
            Assert.Equal(100, valera.Money);
            Assert.Equal(70, valera.Fatigue);
        }

        [Fact]
        public void GoToWork_ShouldFail_WhenAlcoholTooHigh()
        {
            var valera = new Valera();
            valera.GoToBar();

            bool result = valera.GoToWork();

            Assert.False(result);
        }

        [Fact]
        public void ContemplateNature_ShouldChangeStatsCorrectly()
        {
            var valera = new Valera();
            valera.ContemplateNature();

            Assert.Equal(1, valera.Cheerfulness);
            Assert.Equal(0, valera.Mana);
            Assert.Equal(10, valera.Fatigue);
        }

        [Fact]
        public void DrinkWineAndWatchSeries_ShouldChangeStatsCorrectly()
        {
            var valera = new Valera();
            valera.DrinkWineAndWatchSeries();

            Assert.Equal(-1, valera.Cheerfulness);
            Assert.Equal(30, valera.Mana);
            Assert.Equal(10, valera.Fatigue);
            Assert.Equal(95, valera.Health);
            Assert.Equal(-20, valera.Money);
        }

        [Fact]
        public void GoToBar_ShouldChangeStatsCorrectly()
        {
            var valera = new Valera();
            valera.GoToBar();

            Assert.Equal(1, valera.Cheerfulness);
            Assert.Equal(60, valera.Mana);
            Assert.Equal(40, valera.Fatigue);
            Assert.Equal(90, valera.Health);
            Assert.Equal(-100, valera.Money);
        }

        [Fact]
        public void DrinkWithMarginals_ShouldChangeStatsCorrectly()
        {
            var valera = new Valera();
            valera.DrinkWithMarginals();

            Assert.Equal(5, valera.Cheerfulness);
            Assert.Equal(20, valera.Health);
            Assert.Equal(90, valera.Mana);
            Assert.Equal(80, valera.Fatigue);
            Assert.Equal(-150, valera.Money);
        }

        [Fact]
        public void SingInMetro_ShouldGiveBonus_WhenAlcoholInRange()
        {
            var valera = new Valera();
            valera.GoToBar();

            valera.SingInMetro();

            Assert.Equal(-40, valera.Money);
        }

        [Fact]
        public void SingInMetro_ShouldNotGiveBonus_WhenAlcoholOutOfRange()
        {
            var valera = new Valera();

            valera.SingInMetro();

            Assert.Equal(10, valera.Money);
        }

        [Fact]
        public void Sleep_ShouldRestoreHealth_WhenAlcoholLow()
        {
            var valera = new Valera();

            valera.Sleep();

            Assert.Equal(100, valera.Health);
            Assert.Equal(0, valera.Mana);
            Assert.Equal(0, valera.Fatigue);
        }

        [Fact]
        public void Sleep_ShouldDecreaseCheerfulness_WhenAlcoholHigh()
        {
            var valera = new Valera();
            valera.DrinkWithMarginals();

            int cheerBefore = valera.Cheerfulness;
            valera.Sleep();

            Assert.Equal(cheerBefore - 3, valera.Cheerfulness);
        }
    }
}

