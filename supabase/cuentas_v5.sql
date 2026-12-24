-- =====================================================================
-- Cuentas Dark · supabase/cuentas_v5.sql
-- Otras cuentas donde se guarda dinero aparte de Banca (Comida…) y sus movimientos.
-- Pégalo en SQL Editor > RUN. Idempotente. Solo crea tablas nuevas; no toca las de TPVDark.
-- =====================================================================
create table if not exists public.cuentas_bolsas (
    id text primary key, nombre text, orden integer, updated_at bigint, deleted integer default 0
);
create table if not exists public.cuentas_bolsas_mov (
    id text primary key, fecha text, bolsa text, tipo text, importe double precision,
    de_banca integer, concepto text, creado bigint, updated_at bigint, deleted integer default 0
);
do $$
declare t text;
begin
    foreach t in array array['cuentas_bolsas','cuentas_bolsas_mov'] loop
        execute format('alter table public.%I enable row level security;', t);
        execute format('drop policy if exists tpv_autenticado on public.%I;', t);
        execute format('create policy tpv_autenticado on public.%I for all to authenticated using (true) with check (true);', t);
        execute format('create index if not exists ix_%s_upd on public.%I (updated_at);', t, t);
    end loop;
end $$;
grant select, insert, update, delete on public.cuentas_bolsas, public.cuentas_bolsas_mov to authenticated;
