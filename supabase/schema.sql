-- ============================================================================
-- KromaTV — Supabase Cloud Account & Sync Schema (Email OTP, passwordless)
-- ============================================================================
-- Cómo configurarlo (2 minutos):
-- 1. Crea un proyecto gratuito en https://supabase.com
-- 2. Abre "SQL Editor" -> "New query", pega este archivo entero y pulsa "Run".
-- 3. Ve a Authentication -> Providers -> Email:
--      - Activa "Enable Email provider"
--      - (Opcional) Activa "Confirm email"
-- 4. Ve a Authentication -> Email Templates -> Magic Link:
--      - Cambia el cuerpo para mostrar el código OTP:
--        <h2>Tu código de acceso a KromaTV</h2>
--        <p>Introduce este código de 6 dígitos en la app:</p>
--        <h1>{{ .Token }}</h1>
-- 5. Copia tu Project URL y tu "anon / publishable" key desde Project Settings -> API
--    y pásalos al compilar con:
--      flutter run --dart-define=SUPABASE_URL=https://xxx.supabase.co --dart-define=SUPABASE_ANON_KEY=eyJ...
--    o introdúcelos en "Configurar servidor Supabase" dentro del diálogo de Cuenta en KromaTV.
-- ============================================================================

create table if not exists public.user_account_state (
  user_id uuid primary key references auth.users(id) on delete cascade,
  playlists jsonb not null default '[]'::jsonb,
  favorite_channels jsonb not null default '[]'::jsonb,
  hidden_groups jsonb not null default '[]'::jsonb,
  recent_channels jsonb not null default '[]'::jsonb,
  favorite_vods jsonb not null default '[]'::jsonb,
  vod_progress jsonb not null default '[]'::jsonb,
  sync_epoch text not null default '',
  updated_at timestamptz not null default now()
);

alter table public.user_account_state
  add column if not exists sync_epoch text not null default '';

alter table public.user_account_state enable row level security;

revoke all on public.user_account_state from anon;
grant select, insert, update, delete on public.user_account_state to authenticated;

drop policy if exists "Users can read own sync state" on public.user_account_state;
create policy "Users can read own sync state"
  on public.user_account_state
  for select
  to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists "Users can insert own sync state" on public.user_account_state;
create policy "Users can insert own sync state"
  on public.user_account_state
  for insert
  to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users can update own sync state" on public.user_account_state;
create policy "Users can update own sync state"
  on public.user_account_state
  for update
  to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users can delete own sync state" on public.user_account_state;
create policy "Users can delete own sync state"
  on public.user_account_state
  for delete
  to authenticated
  using ((select auth.uid()) = user_id);
