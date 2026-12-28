-- v22.121: ui_prefs, LFG (поиск тиммейтов), версии тактик и комментарии

-- 1) Пользовательские настройки интерфейса на аккаунте
alter table public.profiles add column if not exists ui_prefs jsonb not null default '{}'::jsonb;

-- 2) LFG — поиск тиммейтов
create table if not exists public.clan_lfg_posts (
  id uuid primary key default gen_random_uuid(),
  clan_id uuid not null references public.clans(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  nick text,
  role text,
  when_text text,
  note text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '6 hours')
);
alter table public.clan_lfg_posts enable row level security;
drop policy if exists "lfg_select" on public.clan_lfg_posts;
create policy "lfg_select" on public.clan_lfg_posts for select using (public.is_clan_member(clan_id));
drop policy if exists "lfg_insert" on public.clan_lfg_posts;
create policy "lfg_insert" on public.clan_lfg_posts for insert with check (public.is_clan_member(clan_id) and user_id = auth.uid());
drop policy if exists "lfg_delete" on public.clan_lfg_posts;
create policy "lfg_delete" on public.clan_lfg_posts for delete using (
  user_id = auth.uid()
  or public.is_platform_admin()
  or exists (select 1 from public.clan_members cm where cm.clan_id = clan_lfg_posts.clan_id and cm.user_id = auth.uid() and cm.role in ('owner','officer'))
);
create index if not exists idx_lfg_clan_expires on public.clan_lfg_posts(clan_id, expires_at desc);

-- 3) Версии тактических планов
create table if not exists public.tactic_plan_versions (
  id uuid primary key default gen_random_uuid(),
  clan_id uuid not null references public.clans(id) on delete cascade,
  map_key text not null,
  marks jsonb not null default '[]'::jsonb,
  comment text,
  created_by uuid default auth.uid(),
  author_nick text,
  created_at timestamptz not null default now()
);
alter table public.tactic_plan_versions enable row level security;
drop policy if exists "tpv_select" on public.tactic_plan_versions;
create policy "tpv_select" on public.tactic_plan_versions for select using (public.is_clan_member(clan_id));
drop policy if exists "tpv_insert" on public.tactic_plan_versions;
create policy "tpv_insert" on public.tactic_plan_versions for insert with check (
  public.is_clan_member(clan_id) and created_by = auth.uid()
);
drop policy if exists "tpv_delete" on public.tactic_plan_versions;
create policy "tpv_delete" on public.tactic_plan_versions for delete using (created_by = auth.uid() or public.is_platform_admin());
create index if not exists idx_tpv_clan_map on public.tactic_plan_versions(clan_id, map_key, created_at desc);

-- 4) Комментарии к тактическим планам
create table if not exists public.tactic_plan_comments (
  id uuid primary key default gen_random_uuid(),
  clan_id uuid not null references public.clans(id) on delete cascade,
  map_key text not null,
  user_id uuid default auth.uid(),
  author_nick text,
  body text not null,
  created_at timestamptz not null default now()
);
alter table public.tactic_plan_comments enable row level security;
drop policy if exists "tpc_select" on public.tactic_plan_comments;
create policy "tpc_select" on public.tactic_plan_comments for select using (public.is_clan_member(clan_id));
drop policy if exists "tpc_insert" on public.tactic_plan_comments;
create policy "tpc_insert" on public.tactic_plan_comments for insert with check (public.is_clan_member(clan_id) and user_id = auth.uid());
drop policy if exists "tpc_delete" on public.tactic_plan_comments;
create policy "tpc_delete" on public.tactic_plan_comments for delete using (
  user_id = auth.uid() or public.is_platform_admin()
  or exists (select 1 from public.clan_members cm where cm.clan_id = tactic_plan_comments.clan_id and cm.user_id = auth.uid() and cm.role in ('owner','officer'))
);
create index if not exists idx_tpc_clan_map on public.tactic_plan_comments(clan_id, map_key, created_at desc);
