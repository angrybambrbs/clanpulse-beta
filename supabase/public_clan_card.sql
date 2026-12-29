-- Публичная страница клана: карточка без авторизации (только публичные поля)
create or replace function public.clan_public_card(p_key text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  r jsonb;
  uid uuid;
begin
  begin uid := p_key::uuid; exception when others then uid := null; end;
  select jsonb_build_object(
    'id', c.id, 'name', c.name, 'faction', c.faction, 'tier', c.tier,
    'about', c.about, 'open_slots', c.open_slots, 'needs_mic', c.needs_mic,
    'verified_tier', c.verified_tier, 'verified_at', c.verified_at,
    'avatar_url', c.avatar_url, 'links', c.links, 'contact', c.contact,
    'min_gear_level', c.min_gear_level, 'min_kd', c.min_kd, 'min_ehp', c.min_ehp, 'min_speed', c.min_speed,
    'tournaments_per_week', c.tournaments_per_week, 'brawls_per_week', c.brawls_per_week,
    'goals', c.goals, 'created_at', c.created_at,
    'players', (select count(*) from public.players p where p.clan_id = c.id and p.active = true),
    'matches', (select count(*) from public.matches m where m.clan_id = c.id)
  ) into r
  from public.clans c
  where (uid is not null and c.id = uid) or (uid is null and lower(c.name) = lower(p_key))
  limit 1;
  return r;
end $$;

grant execute on function public.clan_public_card(text) to anon, authenticated;
