export const ACTIONS = [
  {
    key: 'go-to-work',
    label: 'Пойти на работу',
    check: (v) =>
      v.mana >= 50 ? 'Алкоголь должен быть меньше 50'
      : v.fatigue >= 10 ? 'Усталость должна быть меньше 10'
      : null,
  },
  { key: 'contemplate-nature', label: 'Созерцать природу' },
  { key: 'drink-wine', label: 'Пить вино и смотреть сериал' },
  { key: 'go-to-bar', label: 'Сходить в бар' },
  { key: 'drink-with-marginals', label: 'Выпить с маргинальными личностями' },
  { key: 'sing-in-metro', label: 'Петь в метро' },
  { key: 'sleep', label: 'Спать' },
]
