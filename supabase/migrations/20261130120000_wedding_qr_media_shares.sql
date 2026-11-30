create schema if not exists app_private;

create table if not exists app_private.wedding_qr_media_shares (
  id uuid primary key default gen_random_uuid(),
  owner_customer_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 120),
  original_filename text not null,
  mime_type text not null,
  file_size_bytes bigint not null check (file_size_bytes > 0 and file_size_bytes <= 40000000000),
  drive_file_id text,
  drive_session_uri text,
  token_hash text not null unique,
  pin_hash text not null,
  upload_status text not null default 'uploading' check (upload_status in ('uploading','uploaded','failed')),
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists wedding_qr_media_shares_owner_created_idx
  on app_private.wedding_qr_media_shares(owner_customer_id, created_at desc);
alter table app_private.wedding_qr_media_shares enable row level security;
revoke all on app_private.wedding_qr_media_shares from public, anon, authenticated;

create table if not exists app_private.wedding_qr_media_pin_attempts (
  token_hash text primary key,
  attempt_count integer not null default 0,
  locked_until timestamptz,
  updated_at timestamptz not null default now()
);
alter table app_private.wedding_qr_media_pin_attempts enable row level security;
revoke all on app_private.wedding_qr_media_pin_attempts from public, anon, authenticated;

create or replace function public.wedding_qr_media_pin_set(
  p_share_id uuid, p_owner_customer_id uuid, p_pin text
) returns boolean
language plpgsql security definer set search_path=''
as $$
begin
  if p_pin is null or p_pin !~ '^\\d{4,8}$' then
    raise exception 'PIN_MUST_BE_4_TO_8_DIGITS';
  end if;
  update app_private.wedding_qr_media_shares
     set pin_hash=extensions.crypt(p_pin, extensions.gen_salt('bf',10)),
         updated_at=now()
   where id=p_share_id and owner_customer_id=p_owner_customer_id and revoked_at is null;
  return found;
end;
$$;
revoke all on function public.wedding_qr_media_pin_set(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.wedding_qr_media_pin_set(uuid,uuid,text) to service_role;

create or replace function public.wedding_qr_media_pin_verify(p_token_hash text,p_pin text)
returns boolean
language plpgsql security definer set search_path=''
as $$
declare v_hash text; v_locked timestamptz; v_count integer; v_next integer;
begin
  select s.pin_hash into v_hash
    from app_private.wedding_qr_media_shares s
   where s.token_hash=p_token_hash and s.upload_status='uploaded'
     and s.revoked_at is null;
  if not found then return false; end if;
  select a.locked_until,a.attempt_count into v_locked,v_count
    from app_private.wedding_qr_media_pin_attempts a
   where a.token_hash=p_token_hash for update;
  if v_locked is not null and v_locked>now() then return false; end if;
  if p_pin ~ '^\\d{4,8}$' and extensions.crypt(p_pin,v_hash)=v_hash then
    delete from app_private.wedding_qr_media_pin_attempts where token_hash=p_token_hash;
    return true;
  end if;
  v_next := case when v_locked is not null and v_locked<=now() then 1 else coalesce(v_count,0)+1 end;
  insert into app_private.wedding_qr_media_pin_attempts(token_hash,attempt_count,locked_until,updated_at)
  values(p_token_hash,v_next,case when v_next>=5 then now()+interval '15 minutes' else null end,now())
  on conflict(token_hash) do update set attempt_count=excluded.attempt_count,
    locked_until=excluded.locked_until,updated_at=now();
  return false;
end;
$$;
revoke all on function public.wedding_qr_media_pin_verify(text,text) from public, anon, authenticated;
grant execute on function public.wedding_qr_media_pin_verify(text,text) to service_role;
