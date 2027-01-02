-- Новые виды товара: топливный фильтр и шайбы сливной пробки.
alter table public.products drop constraint if exists products_kind_check;
alter table public.products add constraint products_kind_check check (kind in (
  'oil', 'filter', 'fluid', 'gearOil', 'other',
  'oilFilter', 'airFilter', 'cabinFilter', 'antifreeze', 'tosol',
  'distilledWater', 'washerFluid', 'brakeFluid',
  'sparkPlug', 'ignitionCoil', 'ignitionModule',
  'fuelFilter', 'drainWasher'
));