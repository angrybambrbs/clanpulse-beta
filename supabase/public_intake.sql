-- Публичный приём форм через Edge Function «public-intake» (2026-12-29).
-- Rate-limit по хэшу IP хранится в public_intake_hits; доступ только через RPC под service_role.
-- Применять ДО деплоя функции public-intake (функция вызывает public_intake_consume).

create table if not exists public.public_intake_hits (
  id uuid primary key default gen_random_uuid(),
  ip_hash text not null,
  kind text not null check (kind in ('error', 'feedback')),
  created_at timestamptz not null default now()
);

create index if not exists public_intake_hits_lookup_idx
  on public.public_intake_hits (ip_hash, kind, created_at desc);
create index if not exists public_intake_hits_created_idx
  on public.public_intake_hits (created_at);

alter table public.public_intake_hits enable row level security;
revoke all on table public.public_intake_hits from public, anon, authenticated;

create or replace function public.public_intake_consume(
  p_ip_hash text,
  p_kind text,
  p_limit integer,
  p_window_seconds integer
)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_count integer;
begin
  if p_ip_hash is null or length(p_ip_hash) < 32 or length(p_ip_hash) > 128 then
    return false;
  end if;
  if p_kind is null or p_kind not in ('error', 'feedback') then
    return false;
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 1000 then
    return false;
  end if;
  if p_window_seconds is null or p_window_seconds < 60 or p_window_seconds > 3600 then
    return false;
  end if;

  select count(*) into v_count
    from public.public_intake_hits
    where ip_hash = p_ip_hash
      and kind = p_kind
      and created_at > now() - make_interval(secs => p_window_seconds);

  if v_count >= p_limit then
    return false;
  end if;

  insert into public.public_intake_hits (ip_hash, kind) values (p_ip_hash, p_kind);
  return true;
end $function$;

revoke all on function public.public_intake_consume(text, text, integer, integer) from public, anon, authenticated;
grant execute on function public.public_intake_consume(text, text, integer, integer) to service_role;

-- Чистим счётчики старше окна (окно 10 минут, храним час).
do $$
begin
  perform cron.unschedule('clanpulse-public-intake-cleanup');
exception when others then null;
end $$;
select cron.schedule(
  'clanpulse-public-intake-cleanup',
  '*/10 * * * *',
  $$delete from public.public_intake_hits where created_at < now() - interval '1 hour'$$
);
