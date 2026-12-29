// Supabase Edge Function «public-intake»: единая точка приёма публичных форм
// (обратная связь и отчёты об ошибках сайта) с анти-спамом.
// Секреты (Edge Functions -> Secrets, все необязательные):
//   ALLOWED_ORIGINS        — домены через запятую (по умолчанию GitHub Pages + clanpulse.eu.org)
//   TURNSTILE_SECRET_KEY   — Cloudflare Turnstile secret; если задан, для feedback требуется токен капчи
//   INTAKE_IP_SALT         — соль для хэширования IP (по умолчанию используется часть service-ключа)
//   INTAKE_FEEDBACK_LIMIT  — лимит feedback с одного IP за 10 минут (по умолчанию 4)
//   INTAKE_ERROR_LIMIT     — лимит отчётов об ошибках с одного IP за 10 минут (по умолчанию 30)
// Таблица и RPC: supabase/public_intake.sql. Прямая анонимная запись в site_errors/feedback_reports
// закрывается миграцией supabase/public_intake_close_direct.sql после выката фронтенда.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const ALLOWED_ORIGINS = (Deno.env.get('ALLOWED_ORIGINS') ?? 'https://angrybambrbs.github.io,https://clanpulse.eu.org')
  .split(',').map((s: string) => s.trim()).filter(Boolean);

const corsFor = (origin: string | null) => ({
  'Access-Control-Allow-Origin': origin && ALLOWED_ORIGINS.includes(origin) ? origin : (ALLOWED_ORIGINS[0] ?? ''),
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Vary': 'Origin',
});

const reply = (body: unknown, status = 200, origin: string | null = null, extra: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsFor(origin), 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...extra },
  });

const FEEDBACK_KINDS = new Set(['bug', 'suggestion', 'question', 'other']);
const WINDOW_SECONDS = 600;
const MAX_BODY = 24000;

const str = (v: unknown, max: number): string | null => {
  if (typeof v !== 'string') return null;
  const s = v.trim();
  return s ? s.slice(0, max) : null;
};
const intOrNull = (v: unknown): number | null => {
  const n = Number(v);
  return Number.isFinite(n) ? Math.trunc(n) : null;
};

function clientIp(req: Request): string {
  const cf = req.headers.get('cf-connecting-ip');
  if (cf) return cf.trim();
  const xff = req.headers.get('x-forwarded-for');
  if (xff) return xff.split(',')[0].trim();
  return (req.headers.get('x-real-ip') ?? 'unknown').trim();
}

async function hashIp(ip: string): Promise<string> {
  const salt = Deno.env.get('INTAKE_IP_SALT') ?? (Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? 'clanpulse').slice(-24);
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(salt + '|' + ip));
  return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, '0')).join('');
}

async function verifyTurnstile(token: string, ip: string): Promise<boolean> {
  const secret = Deno.env.get('TURNSTILE_SECRET_KEY');
  if (!secret) return true;
  if (!token) return false;
  try {
    const body = new URLSearchParams({ secret, response: token, remoteip: ip });
    const r = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
      method: 'POST',
      body,
      signal: AbortSignal.timeout(8000),
    });
    const j = await r.json().catch(() => null);
    return !!(j && j.success === true);
  } catch (e) {
    console.error('[public-intake] turnstile verify failed', (e as Error)?.message);
    return false;
  }
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get('origin');
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsFor(origin) });
  if (req.method !== 'POST') return reply({ error: 'Method not allowed' }, 405, origin);
  if (origin && !ALLOWED_ORIGINS.includes(origin)) return reply({ error: 'Forbidden origin' }, 403, origin);

  try {
    const raw = await req.text();
    if (raw.length > MAX_BODY) return reply({ error: 'Слишком большой запрос' }, 413, origin);
    let body: Record<string, unknown>;
    try { body = JSON.parse(raw || '{}'); } catch { return reply({ error: 'Некорректный JSON' }, 400, origin); }
    if (!body || typeof body !== 'object' || Array.isArray(body)) return reply({ error: 'Некорректный запрос' }, 400, origin);

    const type = body.type;
    if (type !== 'feedback' && type !== 'error') return reply({ error: 'Неизвестный тип запроса' }, 400, origin);

    const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);

    // Пользователь определяется только по проверенному JWT (auth.getUser), не по полям тела.
    let userId: string | null = null;
    const authHeader = req.headers.get('authorization') ?? '';
    const jwt = authHeader.toLowerCase().startsWith('bearer ') ? authHeader.slice(7).trim() : '';
    if (jwt && jwt.split('.').length === 3) {
      try {
        const { data } = await admin.auth.getUser(jwt);
        if (data?.user?.id) userId = data.user.id;
      } catch (_) { /* аноним */ }
    }

    const ip = clientIp(req);
    const ipHash = await hashIp(ip);

    if (type === 'feedback') {
      const kindRaw = String(body.kind ?? 'other');
      const kind = FEEDBACK_KINDS.has(kindRaw) ? kindRaw : 'other';
      const message = str(body.message, 4000);
      if (!message || message.length < 3) return reply({ error: 'Напишите хотя бы несколько слов.' }, 400, origin);
      const contact = str(body.contact, 200);
      const pageUrl = str(body.page_url, 1000);
      const userAgent = str(body.user_agent, 300) ?? str(req.headers.get('user-agent'), 300);

      const turnstileToken = String(body.turnstile_token ?? '').trim();
      if (!(await verifyTurnstile(turnstileToken, ip))) {
        return reply({ error: 'Не пройдена проверка капчи. Обнови страницу и попробуй снова.' }, 403, origin);
      }

      const limit = Math.max(1, Number(Deno.env.get('INTAKE_FEEDBACK_LIMIT') ?? 4));
      const { data: allowed, error: rlErr } = await admin.rpc('public_intake_consume', {
        p_ip_hash: ipHash, p_kind: 'feedback', p_limit: limit, p_window_seconds: WINDOW_SECONDS,
      });
      if (rlErr) {
        console.error('[public-intake] rate-limit rpc failed', rlErr.message);
        return reply({ error: 'Сервис временно недоступен. Попробуй позже.' }, 503, origin);
      }
      if (allowed !== true) {
        return reply({ error: 'Слишком много сообщений. Подожди немного и попробуй снова.' }, 429, origin, { 'Retry-After': '600' });
      }

      const { error } = await admin.from('feedback_reports').insert({
        kind, message, contact, page_url: pageUrl, user_id: userId, user_agent: userAgent,
      });
      if (error) {
        console.error('[public-intake] feedback insert failed', error.code, error.message);
        if (error.code === 'P0001') return reply({ error: error.message }, 429, origin);
        return reply({ error: 'Не удалось отправить сообщение. Попробуй позже.' }, 500, origin);
      }
      return reply({ ok: true }, 200, origin);
    }

    // type === 'error'
    const p = (body.payload && typeof body.payload === 'object' && !Array.isArray(body.payload))
      ? (body.payload as Record<string, unknown>) : {};
    const rawMessage = typeof p.message === 'string' ? p.message.replace(/\s+/g, ' ').trim() : '';
    const message = rawMessage.slice(0, 500);
    if (!message) return reply({ error: 'Пустое сообщение об ошибке' }, 400, origin);
    if (/ResizeObserver loop|^Script error\.?$/i.test(message)) return reply({ ok: true, skipped: true }, 200, origin);
    const stack = str(p.stack, 8000);
    const source = str(p.source, 300)?.replace(/[?#].*$/, '') ?? null;
    const page = str(p.page, 200);
    const build = str(p.build, 40);
    const role = str(p.role, 20);
    const ua = str(p.ua, 300) ?? str(req.headers.get('user-agent'), 300);
    const viewport = str(p.viewport, 20);

    const limit = Math.max(1, Number(Deno.env.get('INTAKE_ERROR_LIMIT') ?? 30));
    const { data: allowed, error: rlErr } = await admin.rpc('public_intake_consume', {
      p_ip_hash: ipHash, p_kind: 'error', p_limit: limit, p_window_seconds: WINDOW_SECONDS,
    });
    if (rlErr) {
      console.error('[public-intake] rate-limit rpc failed', rlErr.message);
      return reply({ error: 'Сервис временно недоступен' }, 503, origin);
    }
    if (allowed !== true) return reply({ error: 'Слишком много отчётов' }, 429, origin, { 'Retry-After': '600' });

    const { error } = await admin.from('site_errors').insert({
      message, stack, source, line: intOrNull(p.line), col: intOrNull(p.col),
      page, build, user_id: userId, role, ua, viewport,
    });
    if (error) {
      console.error('[public-intake] site_errors insert failed', error.code, error.message);
      if (error.code === 'P0001') return reply({ error: error.message }, 429, origin);
      return reply({ error: 'Не удалось сохранить отчёт' }, 500, origin);
    }
    return reply({ ok: true }, 200, origin);
  } catch (e) {
    console.error('[public-intake] unexpected', (e as Error)?.message);
    return reply({ error: 'Внутренняя ошибка' }, 500, origin);
  }
});
