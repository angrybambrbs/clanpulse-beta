-- Fix v22.121 permissions: use has_clan_perm instead of hard-coded roles; harden public_clan_card search_path;
-- bind inserted rows to auth.uid() (created_by / user_id) so nobody can attribute rows to another user.
-- Idempotent: safe to re-run on a live project.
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

-- tactic_plan_versions
drop policy if exists "tpv_insert" on public.tactic_plan_versions;
drop policy if exists "tpv_delete" on public.tactic_plan_versions;
create policy "tpv_insert" on public.tactic_plan_versions
  for insert to authenticated
  with check (
    public.is_clan_member(clan_id)
    and (public.has_clan_perm(clan_id, 'tactics') or public.is_platform_admin())
    and created_by = auth.uid()
  );
create policy "tpv_delete" on public.tactic_plan_versions
  for delete to authenticated
  using (
    public.is_clan_member(clan_id)
    and (created_by = auth.uid() or public.has_clan_perm(clan_id, 'tactics') or public.is_platform_admin())
  );

-- tactic_plan_comments
drop policy if exists "tpc_insert" on public.tactic_plan_comments;
drop policy if exists "tpc_delete" on public.tactic_plan_comments;
create policy "tpc_insert" on public.tactic_plan_comments
  for insert to authenticated
  with check (
    public.is_clan_member(clan_id)
    and user_id = auth.uid()
  );
create policy "tpc_delete" on public.tactic_plan_comments
  for delete to authenticated
  using (
    public.is_clan_member(clan_id)
    and (user_id = auth.uid() or public.has_clan_perm(clan_id, 'tactics') or public.is_platform_admin())
  );

-- clan_lfg_posts
drop policy if exists "lfg_insert" on public.clan_lfg_posts;
drop policy if exists "lfg_delete" on public.clan_lfg_posts;
create policy "lfg_insert" on public.clan_lfg_posts
  for insert to authenticated
  with check (
    public.is_clan_member(clan_id)
    and user_id = auth.uid()
  );
create policy "lfg_delete" on public.clan_lfg_posts
  for delete to authenticated
  using (
    public.is_clan_member(clan_id)
    and (user_id = auth.uid() or public.has_clan_perm(clan_id, 'members') or public.is_platform_admin())
  );
