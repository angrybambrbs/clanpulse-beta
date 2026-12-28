-- Squad leader & deputy (per squad, references players.id within the same clan)
alter table public.squads
  add column if not exists leader_id uuid,
  add column if not exists deputy_id uuid;

-- Best-effort FKs (players.id is uuid in this project)
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'squads_leader_id_fkey') then
    alter table public.squads
      add constraint squads_leader_id_fkey
      foreign key (leader_id) references public.players(id) on delete set null;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'squads_deputy_id_fkey') then
    alter table public.squads
      add constraint squads_deputy_id_fkey
      foreign key (deputy_id) references public.players(id) on delete set null;
  end if;
end $$;

-- Guard: leader/deputy must belong to the same clan and be active players
create or replace function public.validate_squad_officers()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ok boolean;
begin
  if new.leader_id is not null then
    select exists (
      select 1 from public.players p
      where p.id = new.leader_id and p.clan_id = new.clan_id and p.active = true
    ) into v_ok;
    if not v_ok then
      raise exception 'Лидер отряда должен быть активным игроком этого клана';
    end if;
  end if;
  if new.deputy_id is not null then
    select exists (
      select 1 from public.players p
      where p.id = new.deputy_id and p.clan_id = new.clan_id and p.active = true
    ) into v_ok;
    if not v_ok then
      raise exception 'Зам отряда должен быть активным игроком этого клана';
    end if;
  end if;
  if new.leader_id is not null and new.deputy_id is not null and new.leader_id = new.deputy_id then
    raise exception 'Лидер и зам не могут быть одним игроком';
  end if;
  return new;
end $$;

drop trigger if exists trg_validate_squad_officers on public.squads;
create trigger trg_validate_squad_officers
  before insert or update of leader_id, deputy_id, clan_id on public.squads
  for each row execute function public.validate_squad_officers();

-- When a player is removed/deactivated, clear squad officer refs
create or replace function public.clear_squad_officer_on_player_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.active = false or new.clan_id is distinct from old.clan_id then
    update public.squads
       set leader_id = case when leader_id = old.id then null else leader_id end,
           deputy_id = case when deputy_id = old.id then null else deputy_id end
     where clan_id = old.clan_id;
  end if;
  return new;
end $$;

drop trigger if exists trg_clear_squad_officer_on_player_change on public.players;
create trigger trg_clear_squad_officer_on_player_change
  after update of active, clan_id on public.players
  for each row execute function public.clear_squad_officer_on_player_change();
