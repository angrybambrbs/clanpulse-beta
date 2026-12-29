-- Security hardening 2026-12-29 (ClanPulse beta DB).
-- Закрывает анонимные RPC/таблицы, которыми можно было положить БД или накрутить данные.
-- Идемпотентно: можно применять повторно.

-- ─────────────────────────────────────────────────────────────────────────────
-- 1) create_data_backup: без токена — только прямым подключением postgres
--    (pg_cron / SQL Editor). Через API (anon / authenticated / service_role)
--    без токена больше не работает. EXECUTE у anon/authenticated/PUBLIC отозван.
-- ─────────────────────────────────────────────────────────────────────────────
create or replace function public.create_data_backup(p_token text default null)
returns bigint
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_expected text;
  v_data jsonb;
  v_id bigint;
begin
  if p_token is null then
    if session_user not in ('postgres', 'supabase_admin') then
      raise exception 'Требуется токен резервной копии';
    end if;
  else
    select decrypted_secret into v_expected from vault.decrypted_secrets where name = 'clanpulse_backup_token';
    if v_expected is null or v_expected <> p_token then
      raise exception 'Неверный токен резервной копии';
    end if;
  end if;

  select jsonb_build_object(
    'profiles', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.profiles t),
    'user_cards', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.user_cards t),
    'clans', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.clans t),
    'clan_members', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.clan_members t),
    'clan_invites', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.clan_invites t),
    'clan_applications', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.clan_applications t),
    'players', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.players t),
    'squads', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.squads t),
    'matches', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.matches t),
    'match_stats', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.match_stats t),
    'clan_events', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.clan_events t),
    'event_rsvps', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.event_rsvps t),
    'clan_messages', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.clan_messages t),
    'direct_messages', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.direct_messages t),
    'notifications', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.notifications t),
    'clan_verifications', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.clan_verifications t),
    'platform_admins', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.platform_admins t),
    'parse_battle_usage', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.parse_battle_usage t),
    'player_totals', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.player_totals t),
    'clan_audit_log', (select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from public.clan_audit_log t)
  ) into v_data;

  insert into public.data_backups (label, data)
  values (case when p_token is null then 'daily' else 'manual' end, v_data)
  returning id into v_id;

  delete from public.data_backups
   where label = 'daily' and created_at < now() - interval '30 days';
  return v_id;
end $function$;

revoke all on function public.create_data_backup(text) from public, anon, authenticated;

-- ─────────────────────────────────────────────────────────────────────────────
-- 2) event_refresh_waitlist: аноним больше не проходит проверку членства,
--    EXECUTE у anon/PUBLIC отозван (нужен только авторизованным участникам события).
-- ─────────────────────────────────────────────────────────────────────────────
create or replace function public.event_refresh_waitlist(p_event uuid)
returns void
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_uid uuid := auth.uid();
  r record;
  v_going integer;
  v_next uuid;
begin
  if v_uid is null or not exists (
    select 1
    from public.clan_events e
    join public.clan_members m on m.clan_id = e.clan_id
    where e.id = p_event and m.user_id = v_uid
  ) then
    return;
  end if;

  for r in select role, capacity from public.event_slots where event_id = p_event loop
    select count(*) into v_going
      from public.event_signups
      where event_id = p_event and role = r.role and status = 'going';

    while v_going < r.capacity loop
      select id into v_next
        from public.event_signups
        where event_id = p_event and role = r.role and status = 'waitlist'
        order by created_at asc
        limit 1;
      exit when v_next is null;
      update public.event_signups
        set status = 'going', updated_at = now()
        where id = v_next;
      v_going := v_going + 1;
      v_next := null;
    end loop;
  end loop;
end;
$function$;

revoke all on function public.event_refresh_waitlist(uuid) from public, anon;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3) Убираем EXECUTE у anon/PUBLIC у внутренних и опасных RPC.
--    record_activity / send_weekly_digest / send_event_reminders / create_data_backup
--    не должны вызываться и авторизованными пользователями (только postgres/service_role).
-- ─────────────────────────────────────────────────────────────────────────────
revoke all on function public.record_activity(uuid, uuid, text, text, numeric, jsonb) from public, anon, authenticated;
revoke all on function public.send_weekly_digest() from public, anon, authenticated;
revoke all on function public.send_event_reminders() from public, anon, authenticated;
revoke all on function public.require_discord_identity() from public, anon, authenticated;

-- Наращивание просмотров: только авторизованные (анонимный накрутчик отсечён).
revoke all on function public.increment_build_view(uuid) from public, anon;

-- Поиск пользователя по нику и статус клана: только авторизованные.
revoke all on function public.find_user_by_nick(text) from public, anon;
revoke all on function public.user_clan_status(uuid) from public, anon;

-- RPC, которые и так требуют auth.uid()/права, но не должны быть доступны анониму.
revoke all on function public.apply_to_clan(uuid, text) from public, anon;
revoke all on function public.claim_player_nick(uuid) from public, anon;
revoke all on function public.create_invite(uuid, text) from public, anon;
revoke all on function public.decide_application(uuid, boolean) from public, anon;
revoke all on function public.decide_nick_claim(uuid, boolean) from public, anon;
revoke all on function public.delete_my_account_data() from public, anon;
revoke all on function public.join_clan(text) from public, anon;
revoke all on function public.remove_player_from_roster(uuid) from public, anon;
revoke all on function public.request_nick_claim(uuid, text) from public, anon;
revoke all on function public.request_verification(uuid, text, text, text, text) from public, anon;
revoke all on function public.review_verification(uuid, boolean, text, text) from public, anon;
revoke all on function public.save_tactics_plan(uuid, text, jsonb) from public, anon;
revoke all on function public.save_tactics_plan(uuid, text, jsonb, jsonb) from public, anon;
revoke all on function public.set_member_faction(uuid, text) from public, anon;
revoke all on function public.toggle_build_like(uuid) from public, anon;
revoke all on function public.touch_card() from public, anon;
revoke all on function public.touch_member(uuid) from public, anon;
revoke all on function public.unclaim_player_nick(uuid) from public, anon;
revoke all on function public.update_tactics_meta(uuid, text, text) from public, anon;

-- Триггерные функции (PostgREST их всё равно не вызывает) — гигиена.
do $$
declare
  r record;
begin
  for r in
    select p.proname, pg_get_function_identity_arguments(p.oid) as args
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.prokind = 'f'
      and p.prorettype = 'trigger'::regtype
  loop
    execute format('revoke all on function public.%I(%s) from public, anon, authenticated', r.proname, r.args);
  end loop;
end $$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4) RLS: parse_battle_usage и clan_digests больше не читаются всеми подряд.
-- ─────────────────────────────────────────────────────────────────────────────
drop policy if exists pbu_select on public.parse_battle_usage;
create policy pbu_select on public.parse_battle_usage
  for select to authenticated
  using ((user_id = (select auth.uid())) or is_platform_admin());

drop policy if exists cd_select on public.clan_digests;
create policy cd_select on public.clan_digests
  for select to authenticated
  using (is_clan_member(clan_id));

-- ─────────────────────────────────────────────────────────────────────────────
-- 5) site_errors: лимит + дедупликация + обрезка размера для анонимов,
--    автоочистка старых записей по cron.
-- ─────────────────────────────────────────────────────────────────────────────
create or replace function public.guard_site_error()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_recent integer;
begin
  if new.user_id is null then
    new.stack := left(new.stack, 2000);
    new.source := left(new.source, 200);
  end if;

  -- Одинаковые ошибки (message + page + source) от одного и того же типа
  -- отправителя не пишем чаще раза в 24 часа.
  if exists (
    select 1 from public.site_errors se
    where se.created_at > now() - interval '24 hours'
      and (se.user_id is not distinct from new.user_id)
      and md5(coalesce(se.message, '') || '|' || coalesce(se.page, '') || '|' || coalesce(se.source, ''))
        = md5(coalesce(new.message, '') || '|' || coalesce(new.page, '') || '|' || coalesce(new.source, ''))
  ) then
    return null;
  end if;

  if new.user_id is null then
    select count(*) into v_recent
      from public.site_errors
      where user_id is null and created_at > now() - interval '10 minutes';
    if v_recent >= 15 then
      raise exception 'Слишком много отчётов об ошибках. Попробуй позже.';
    end if;
  else
    select count(*) into v_recent
      from public.site_errors
      where user_id = new.user_id and created_at > now() - interval '10 minutes';
    if v_recent >= 40 then
      raise exception 'Слишком много отчётов об ошибках. Попробуй позже.';
    end if;
  end if;

  return new;
end $function$;

revoke all on function public.guard_site_error() from public, anon, authenticated;

drop trigger if exists site_errors_guard on public.site_errors;
create trigger site_errors_guard
  before insert on public.site_errors
  for each row execute function public.guard_site_error();

do $$
begin
  perform cron.unschedule('clanpulse-site-errors-cleanup');
exception when others then null;
end $$;
select cron.schedule(
  'clanpulse-site-errors-cleanup',
  '25 3 * * *',
  $$delete from public.site_errors where created_at < now() - interval '14 days'$$
);

-- ─────────────────────────────────────────────────────────────────────────────
-- 6) Табличные гранты anon: убираем лишние write/TRUNCATE.
--    Оставляем только то, что реально нужно публичной форме: INSERT в
--    site_errors и feedback_reports (RLS-политики у них остаются).
-- ─────────────────────────────────────────────────────────────────────────────
revoke truncate on all tables in schema public from anon, authenticated;
revoke insert, update, delete on all tables in schema public from anon;
grant insert on public.site_errors to anon;
grant insert on public.feedback_reports to anon;
