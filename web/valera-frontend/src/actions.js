export const ACTIONS = [
  {
    key: 'go-to-work',
    label: 'Пойти на работу',
    icon: '💼',
    variant: 'primary',
    effect: '−5 жизнерад., −30 алкоголь, +$100, +70 усталость',
    check: (v) =>
      v.mana >= 50 ? 'Слишком много алкоголя (нужно < 50)'
      : v.fatigue >= 10 ? 'Слишком устал (нужно < 10)'
      : null,
  },
  {
    key: 'contemplate-nature',
    label: 'Созерцать природу',
    icon: '🌳',
    variant: 'success',
    effect: '+1 жизнерад., −10 алкоголь, +10 усталость',
    check: () => null,
  },
  {
    key: 'drink-wine',
    label: 'Пить вино и смотреть сериал',
    icon: '🍷',
    variant: 'danger',
    effect: '−1 жизнерад., +30 алкоголь, +10 усталость, −5 здоровье, −$20',
    check: (v) => (v.money < 20 ? 'Нужно минимум $20' : null),
  },
  {
    key: 'go-to-bar',
    label: 'Сходить в бар',
    icon: '🍺',
    variant: 'warning',
    effect: '+1 жизнерад., +60 алкоголь, +40 усталость, −10 здоровье, −$100',
    check: (v) => (v.money < 100 ? 'Нужно минимум $100' : null),
  },
  {
    key: 'drink-with-marginals',
    label: 'Выпить с маргинальными личностями',
    icon: '🍻',
    variant: 'dark',
    effect: '+5 жизнерад., −80 здоровье, +90 алкоголь, +80 усталость, −$150',
    check: (v) =>
      v.money < 150 ? 'Нужно минимум $150'
      : v.health <= 80 ? 'Здоровья не хватит (нужно > 80)'
      : null,
  },
  {
    key: 'sing-in-metro',
    label: 'Петь в метро',
    icon: '🎤',
    variant: 'info',
    effect: '+1 жизнерад., +10 алкоголь, +$10 (+$50 если алкоголь 41–69), +20 усталость',
    check: () => null,
  },
  {
    key: 'sleep',
    label: 'Спать',
    icon: '😴',
    variant: 'secondary',
    effect: '+90 здоровье (если алкоголь < 30), −3 жизнерад. (если алкоголь > 70), −50 алкоголь, −70 усталость',
    check: () => null,
  },
]
