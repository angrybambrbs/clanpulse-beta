-- Закрываем прямой анонимный INSERT в публичные формы (2026-12-29).
-- Применять ПОСЛЕ деплоя Edge Function public-intake и выката фронтенда,
-- который отправляет формы через /functions/v1/public-intake.
--
-- Authenticated-прямая запись оставлена как совместимость для уже открытых
-- вкладок со старым кэшем (лимиты БД-триггеров при этом продолжают работать).
-- Анонимный INSERT закрыт полностью: теперь только через public-intake
-- (rate-limit по IP + при необходимости Turnstile).

revoke insert on table public.site_errors from anon;
revoke insert on table public.feedback_reports from anon;

drop policy if exists site_errors_insert on public.site_errors;
create policy site_errors_insert on public.site_errors
  for insert to authenticated
  with check (true);

drop policy if exists "anyone can submit feedback" on public.feedback_reports;
create policy "anyone can submit feedback" on public.feedback_reports
  for insert to authenticated
  with check ((user_id is null) or (user_id = auth.uid()));
