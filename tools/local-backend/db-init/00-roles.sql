-- Supabase-compatible roles + auth helper functions, created at first DB init
-- (before GoTrue/PostgREST connect). Dev-only; passwords are 'pw'.

create extension if not exists "uuid-ossp";
create extension if not exists pgcrypto;

-- PostgREST roles
create role anon nologin noinherit;
create role authenticated nologin noinherit;
create role service_role nologin noinherit bypassrls;
create role authenticator login password 'pw' noinherit;
grant anon, authenticated, service_role to authenticator;

-- GoTrue admin role owns the auth schema. search_path=auth so GoTrue creates
-- its tables (incl. schema_migrations) in auth, which it owns; public is kept
-- on the path so extension functions (uuid_generate_v4) resolve.
create role supabase_auth_admin login password 'pw' createrole noinherit;
create schema if not exists auth authorization supabase_auth_admin;
alter role supabase_auth_admin set search_path = auth, public;
grant create on schema public to supabase_auth_admin;
grant usage on schema auth to anon, authenticated, service_role, authenticator;

-- NOTE: auth.uid()/auth.role() are created by GoTrue's own migrations (it must
-- own them). We use PostgREST legacy GUCs (request.jwt.claim.sub) so GoTrue's
-- definitions work as-is. is_store_member (SECURITY DEFINER) calls auth.uid().

-- Public schema: grant table privileges (RLS still governs which ROWS are visible).
grant usage on schema public to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
