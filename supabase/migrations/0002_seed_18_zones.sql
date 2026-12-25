-- ShamOrder v3.2 — Seed all 18 Damascus & Rif Dimashq zones + default delivery_fee_rules
-- Exact coordinates preserved from lib/data/damascus_data.dart
--
-- IMPORTANT LIMITATION:
-- The `boundary` column uses circular ST_Buffer approximations around each zone
-- center. These circles are NOT exact official administrative boundaries of
-- Damascus / Rif Dimashq neighborhoods and should be replaced with verified
-- GeoJSON polygons before full commercial rollout.

insert into public.zones (id, name_ar, center, radius_meters, boundary, color_hex)
values
  ('damascus', 'مركز دمشق', ST_SetSRID(ST_MakePoint(36.2920, 33.5130), 4326)::geography, 1800, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2920, 33.5130), 4326)::geography, 1800), '#FF5A1F'),
  ('mezzeh', 'المزة', ST_SetSRID(ST_MakePoint(36.2550, 33.5018), 4326)::geography, 1600, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2550, 33.5018), 4326)::geography, 1600), '#F97316'),
  ('dummar', 'ضاحية دمر', ST_SetSRID(ST_MakePoint(36.2436, 33.53148), 4326)::geography, 1500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2436, 33.53148), 4326)::geography, 1500), '#EA580C'),
  ('jaramana', 'جرمانا', ST_SetSRID(ST_MakePoint(36.3500, 33.4833), 4326)::geography, 1700, ST_Buffer(ST_SetSRID(ST_MakePoint(36.3500, 33.4833), 4326)::geography, 1700), '#EF4444'),
  ('sahnaya', 'صحنايا', ST_SetSRID(ST_MakePoint(36.2224, 33.42937), 4326)::geography, 1800, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2224, 33.42937), 4326)::geography, 1800), '#DB2777'),
  ('qudsaya', 'قدسيا', ST_SetSRID(ST_MakePoint(36.2167, 33.5333), 4326)::geography, 1500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2167, 33.5333), 4326)::geography, 1500), '#8B5CF6'),
  ('douma', 'دوما', ST_SetSRID(ST_MakePoint(36.4027, 33.57175), 4326)::geography, 2000, ST_Buffer(ST_SetSRID(ST_MakePoint(36.4027, 33.57175), 4326)::geography, 2000), '#0EA5E9'),
  ('altall', 'التل', ST_SetSRID(ST_MakePoint(36.3107, 33.6103), 4326)::geography, 1800, ST_Buffer(ST_SetSRID(ST_MakePoint(36.3107, 33.6103), 4326)::geography, 1800), '#10B981'),
  ('darayya', 'داريا', ST_SetSRID(ST_MakePoint(36.2500, 33.4667), 4326)::geography, 1700, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2500, 33.4667), 4326)::geography, 1700), '#F59E0B'),
  ('szaynab', 'السيدة زينب', ST_SetSRID(ST_MakePoint(36.3363, 33.4465), 4326)::geography, 1800, ST_Buffer(ST_SetSRID(ST_MakePoint(36.3363, 33.4465), 4326)::geography, 1800), '#06B6D4'),
  ('kiswah', 'الكسوة', ST_SetSRID(ST_MakePoint(36.2522, 33.3584), 4326)::geography, 2000, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2522, 33.3584), 4326)::geography, 2000), '#14B8A6'),
  ('qatana', 'قطنا', ST_SetSRID(ST_MakePoint(36.0667, 33.4333), 4326)::geography, 2200, ST_Buffer(ST_SetSRID(ST_MakePoint(36.0667, 33.4333), 4326)::geography, 2200), '#6366F1'),
  ('zabadani', 'الزبداني', ST_SetSRID(ST_MakePoint(36.1042, 33.7258), 4326)::geography, 2400, ST_Buffer(ST_SetSRID(ST_MakePoint(36.1042, 33.7258), 4326)::geography, 2400), '#0284C7'),
  ('qutayfah', 'القطيفة', ST_SetSRID(ST_MakePoint(36.5959, 33.7394), 4326)::geography, 2500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.5959, 33.7394), 4326)::geography, 2500), '#A855F7'),
  ('dumayr', 'الضمير', ST_SetSRID(ST_MakePoint(36.7000, 33.6500), 4326)::geography, 2500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.7000, 33.6500), 4326)::geography, 2500), '#EC4899'),
  ('jayrud', 'جيرود', ST_SetSRID(ST_MakePoint(36.7333, 33.8167), 4326)::geography, 2500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.7333, 33.8167), 4326)::geography, 2500), '#84CC16'),
  ('nabk', 'النبك', ST_SetSRID(ST_MakePoint(36.7333, 34.0333), 4326)::geography, 2600, ST_Buffer(ST_SetSRID(ST_MakePoint(36.7333, 34.0333), 4326)::geography, 2600), '#E11D48'),
  ('yabroud', 'يبرود', ST_SetSRID(ST_MakePoint(36.6667, 33.9667), 4326)::geography, 2500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.6667, 33.9667), 4326)::geography, 2500), '#0D9488')
on conflict (id) do nothing;

-- Default active delivery fee rule per zone
insert into public.delivery_fee_rules (zone_id, base_fee_syp, per_km_fee_syp, min_fee_syp, road_factor)
select id, 5000, 2500, 5000, 1.25
from public.zones
on conflict do nothing;

insert into public.app_settings (key, value)
values (
  'sham_cash',
  jsonb_build_object(
    'holder_name', 'CONFIGURE_IN_ADMIN_PANEL',
    'account_code', 'CONFIGURE_IN_ADMIN_PANEL'
  )
)
on conflict (key) do nothing;
