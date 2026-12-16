-- =========================================================================
-- EPL 전자동의서 · Supabase 스키마 (RLS + 관리자 RPC)
--   학부모(anon): consent_submissions INSERT만, consent_config SELECT만
--   관리자: consent_admin_* RPC (비밀번호 → 세션 토큰) 로만 조회·수정
--   ※ 비밀번호는 아래 __ADMIN_PASSWORD__ 자리에 넣고 실행 (저장소에는 평문 금지)
-- =========================================================================
create extension if not exists pgcrypto with schema extensions;

-- ---------- 테이블 ----------
create table if not exists public.consent_submissions (
  id            uuid primary key default gen_random_uuid(),
  created_at    timestamptz not null default now(),
  student_name  text not null check (char_length(student_name) between 1 and 50),
  parent_name   text not null check (char_length(parent_name)  between 1 and 50),
  parent_phone  text not null check (char_length(parent_phone) between 1 and 30),
  payload       jsonb not null default '{}'::jsonb check (pg_column_size(payload) < 200000),
  signature     text check (signature is null or (signature like 'data:image/png;base64,%' and char_length(signature) < 1500000))
);
create index if not exists consent_submissions_created_at_idx on public.consent_submissions (created_at desc);

create table if not exists public.consent_config (
  id          int primary key default 1 check (id = 1),
  updated_at  timestamptz not null default now(),
  config      jsonb not null default '{}'::jsonb
);
insert into public.consent_config (id, config) values (1, '{}'::jsonb) on conflict (id) do nothing;

-- ---------- RLS ----------
alter table public.consent_submissions enable row level security;
alter table public.consent_config      enable row level security;

drop policy if exists "consent_submissions_insert_anyone" on public.consent_submissions;
create policy "consent_submissions_insert_anyone" on public.consent_submissions
  for insert to anon, authenticated with check (true);
-- SELECT/UPDATE/DELETE 정책 없음 → 학부모 화면에서 조회 불가

drop policy if exists "consent_config_select_anyone" on public.consent_config;
create policy "consent_config_select_anyone" on public.consent_config
  for select to anon, authenticated using (true);
-- INSERT/UPDATE 정책 없음 → 관리자 RPC로만 수정

revoke all on public.consent_submissions from anon, authenticated;
grant insert on public.consent_submissions to anon, authenticated;
revoke all on public.consent_config from anon, authenticated;
grant select on public.consent_config to anon, authenticated;

-- ---------- 관리자 비밀 (API 비노출 스키마) ----------
create schema if not exists consent_private;
revoke all on schema consent_private from public, anon, authenticated;

create table if not exists consent_private.admin_secret (
  id        int primary key default 1 check (id = 1),
  pw_hash   text not null
);
create table if not exists consent_private.admin_sessions (
  token       text primary key,
  expires_at  timestamptz not null
);
create table if not exists consent_private.login_failures (
  at  timestamptz not null default now()
);

insert into consent_private.admin_secret (id, pw_hash)
values (1, extensions.crypt('__ADMIN_PASSWORD__', extensions.gen_salt('bf', 10)))
on conflict (id) do update set pw_hash = excluded.pw_hash;

-- ---------- 관리자 RPC ----------
create or replace function public.consent_admin_login(p_password text)
returns text language plpgsql security definer set search_path = '' as $$
declare v_hash text; v_token text;
begin
  -- 무차별 대입 방지: 최근 10분 실패 20회 넘으면 잠금
  if (select count(*) from consent_private.login_failures where at > now() - interval '10 minutes') >= 20 then
    raise exception 'locked' using errcode = '42501';
  end if;
  select pw_hash into v_hash from consent_private.admin_secret where id = 1;
  if v_hash is null or extensions.crypt(coalesce(p_password, ''), v_hash) <> v_hash then
    -- 예외를 던지면 실패 기록이 롤백되므로 null 반환
    insert into consent_private.login_failures default values;
    perform pg_sleep(0.8);
    return null;
  end if;
  delete from consent_private.admin_sessions where expires_at < now();
  delete from consent_private.login_failures where at < now() - interval '1 day';
  v_token := encode(extensions.gen_random_bytes(32), 'hex');
  insert into consent_private.admin_sessions (token, expires_at) values (v_token, now() + interval '12 hours');
  return v_token;
end $$;

create or replace function consent_private.require_admin(p_token text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_token is null or not exists (
    select 1 from consent_private.admin_sessions where token = p_token and expires_at > now()
  ) then
    raise exception 'unauthorized' using errcode = '42501';
  end if;
end $$;

create or replace function public.consent_admin_list(p_token text)
returns table (id uuid, created_at timestamptz, student_name text, parent_name text,
               parent_phone text, portrait text, doc_no text, has_signature boolean)
language plpgsql security definer set search_path = '' as $$
begin
  perform consent_private.require_admin(p_token);
  return query
    select s.id, s.created_at, s.student_name, s.parent_name, s.parent_phone,
           s.payload->>'portrait', s.payload->>'docNo',
           (s.signature is not null and s.signature <> '')
    from public.consent_submissions s
    order by s.created_at desc;
end $$;

create or replace function public.consent_admin_get(p_token text, p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb;
begin
  perform consent_private.require_admin(p_token);
  select s.payload || jsonb_build_object(
           'id', s.id, 'submittedAt', s.created_at,
           'studentName', s.student_name, 'parentName', s.parent_name,
           'parentPhone', s.parent_phone, 'signature', coalesce(s.signature, ''))
    into v
  from public.consent_submissions s where s.id = p_id;
  if v is null then raise exception 'not found'; end if;
  return v;
end $$;

create or replace function public.consent_admin_save_config(p_token text, p_config jsonb)
returns timestamptz language plpgsql security definer set search_path = '' as $$
declare v_at timestamptz;
begin
  perform consent_private.require_admin(p_token);
  if jsonb_typeof(p_config) <> 'object' then raise exception 'bad config'; end if;
  insert into public.consent_config (id, config, updated_at) values (1, p_config, now())
  on conflict (id) do update set config = excluded.config, updated_at = now()
  returning updated_at into v_at;
  return v_at;
end $$;

create or replace function public.consent_admin_logout(p_token text)
returns void language sql security definer set search_path = '' as $$
  delete from consent_private.admin_sessions where token = p_token;
$$;

revoke all on function consent_private.require_admin(text) from public, anon, authenticated;
revoke all on function public.consent_admin_login(text)                from public;
revoke all on function public.consent_admin_list(text)                 from public;
revoke all on function public.consent_admin_get(text, uuid)            from public;
revoke all on function public.consent_admin_save_config(text, jsonb)   from public;
revoke all on function public.consent_admin_logout(text)               from public;
grant execute on function public.consent_admin_login(text)              to anon, authenticated;
grant execute on function public.consent_admin_list(text)               to anon, authenticated;
grant execute on function public.consent_admin_get(text, uuid)          to anon, authenticated;
grant execute on function public.consent_admin_save_config(text, jsonb) to anon, authenticated;
grant execute on function public.consent_admin_logout(text)             to anon, authenticated;

-- ---------- 관리자 비밀번호 변경 (2026-12-16 추가) ----------
-- 현재 비밀번호 확인 → 새 비밀번호 bcrypt 저장 → 지금 세션만 남기고 다른 관리자 세션 모두 로그아웃
create or replace function public.consent_admin_change_password(p_token text, p_current text, p_new text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_hash text;
begin
  perform consent_private.require_admin(p_token);
  select pw_hash into v_hash from consent_private.admin_secret where id = 1;
  if v_hash is null or extensions.crypt(coalesce(p_current, ''), v_hash) <> v_hash then
    perform pg_sleep(0.8);
    return false;
  end if;
  if p_new is null or char_length(p_new) < 8 or char_length(p_new) > 72 then
    raise exception 'weak password' using errcode = '22023';
  end if;
  update consent_private.admin_secret
     set pw_hash = extensions.crypt(p_new, extensions.gen_salt('bf', 10))
   where id = 1;
  delete from consent_private.admin_sessions where token <> p_token;
  return true;
end $$;

revoke all on function public.consent_admin_change_password(text, text, text) from public;
grant execute on function public.consent_admin_change_password(text, text, text) to anon, authenticated;

-- ---------- 관리자 제출 내역 삭제 (2026-12-16 추가) ----------
create or replace function public.consent_admin_delete(p_token text, p_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform consent_private.require_admin(p_token);
  delete from public.consent_submissions where id = p_id;
  return found;
end $$;

revoke all on function public.consent_admin_delete(text, uuid) from public;
grant execute on function public.consent_admin_delete(text, uuid) to anon, authenticated;
