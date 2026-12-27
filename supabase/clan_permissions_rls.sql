-- Server-side enforcement of the 6 clan roles and the role permissions panel.
-- Applied to the live Supabase project jzfaggufycangmgwuuks.

alter table public.clan_invites add column if not exists rank text;

-- Any editorial permission grants can_edit_clan (used by legacy RLS policies).
create or replace function public.can_edit_clan(cid uuid)
returns boolean language sql stable security definer set search_path = 'public'
as $$
  select exists (select 1 from public.clan_members cm
    where cm.clan_id = cid and cm.user_id = auth.uid()
      and (public.has_clan_perm(cid,'match') or public.has_clan_perm(cid,'roster')
        or public.has_clan_perm(cid,'events') or public.has_clan_perm(cid,'apps')
        or public.has_clan_perm(cid,'treasury') or public.has_clan_perm(cid,'tactics')
        or public.has_clan_perm(cid,'settings') or public.has_clan_perm(cid,'members')
        or public.has_clan_perm(cid,'polls') or public.has_clan_perm(cid,'audit')
        or public.has_clan_perm(cid,'chat')));
$$;
grant execute on function public.can_edit_clan(uuid) to authenticated;

-- Member management follows the 'members' permission; never touch the owner row.
drop policy if exists members_update on public.clan_members;
create policy members_update on public.clan_members for update to authenticated
  using (public.has_clan_perm(clan_id, 'members') and role <> 'owner')
  with check (public.has_clan_perm(clan_id, 'members') and (public.is_clan_owner(clan_id) or role in ('officer','viewer')));

drop policy if exists members_delete on public.clan_members;
create policy members_delete on public.clan_members for delete to authenticated
  using (public.has_clan_perm(clan_id, 'members') and role <> 'owner');

-- Invites follow the 'invites' permission.
drop policy if exists invites_select on public.clan_invites;
create policy invites_select on public.clan_invites for select to authenticated
  using (public.has_clan_perm(clan_id, 'invites'));

drop policy if exists invites_delete on public.clan_invites;
create policy invites_delete on public.clan_invites for delete to authenticated
  using (public.has_clan_perm(clan_id, 'invites'));

-- Invites can be created with any of the 6 field roles; rank is stored alongside the DB role.
create or replace function public.create_invite(cid uuid, r text default 'officer')
returns text language plpgsql security definer set search_path = 'public'
as $function$
declare c text; v_role text; v_rank text;
begin
  if not public.has_clan_perm(cid, 'invites') then
    raise exception 'Недостаточно прав для создания приглашений';
  end if;
  v_role := case lower(r)
    when 'leader' then 'owner'
    when 'colonel' then 'officer'
    when 'officer' then 'officer'
    when 'sergeant' then 'viewer'
    when 'fighter' then 'viewer'
    when 'private' then 'viewer'
    when 'viewer' then 'viewer'
    when 'owner' then 'owner'
    else null end;
  if v_role is null then raise exception 'Неверная роль'; end if;
  if v_role = 'owner' and not public.is_clan_owner(cid) then
    raise exception 'Лидера может приглашать только владелец клана';
  end if;
  v_rank := case lower(r)
    when 'leader' then 'LEADER'
    when 'colonel' then 'COLONEL'
    when 'officer' then 'OFFICER'
    when 'sergeant' then 'SERGEANT'
    when 'fighter' then 'FIGHTER'
    when 'private' then 'PRIVATE'
    else null end;
  c := substr(replace(gen_random_uuid()::text, '-', ''), 1, 12);
  insert into clan_invites (code, clan_id, role, rank, created_by) values (c, cid, v_role, v_rank, auth.uid());
  return c;
end;
$function$;

-- Joining applies the invited rank.
create or replace function public.join_clan(p_code text)
returns uuid language plpgsql security definer set search_path = 'public'
as $function$
declare inv clan_invites%rowtype;
begin
  perform public.require_discord_identity();
  select * into inv from clan_invites where code = p_code and expires_at > now();
  if not found then raise exception 'Приглашение недействительно или просрочено'; end if;
  insert into clan_members (clan_id, user_id, role, rank, display_name)
  values (inv.clan_id, auth.uid(), inv.role, inv.rank,
          coalesce(auth.jwt() -> 'user_metadata' ->> 'full_name', auth.jwt() -> 'user_metadata' ->> 'name'))
  on conflict (clan_id, user_id) do nothing;
  return inv.clan_id;
end;
$function$;

-- Clan settings follow the 'settings' permission, but owner_id cannot be hijacked.
create or replace function public.prevent_clan_owner_hijack()
returns trigger language plpgsql security definer set search_path = 'public'
as $$
begin
  if new.owner_id <> old.owner_id and old.owner_id <> auth.uid() then
    raise exception 'Сменить владельца клана может только владелец';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_prevent_clan_owner_hijack on public.clans;
create trigger trg_prevent_clan_owner_hijack before update on public.clans
  for each row execute function public.prevent_clan_owner_hijack();

drop policy if exists clans_update on public.clans;
create policy clans_update on public.clans for update to authenticated
  using (public.has_clan_perm(id, 'settings'))
  with check (public.has_clan_perm(id, 'settings') or owner_id = auth.uid());
