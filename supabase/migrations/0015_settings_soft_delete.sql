-- Settings need tombstones so undoing a newly-created setting reaches every device.
alter table public.settings
  add column if not exists deleted_at bigint;
