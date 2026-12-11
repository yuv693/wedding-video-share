alter table public.wedding_qr_media_shares add column if not exists drive_folder_id text;
create or replace function public.wedding_qr_media_pin_set(p_share_id uuid,p_owner_customer_id uuid,p_pin text)
returns boolean language plpgsql security definer set search_path=''
as $$
begin
 if p_pin is null or p_pin !~ '^\d{4,8}$' then raise exception 'PIN_MUST_BE_4_TO_8_DIGITS'; end if;
 update public.wedding_qr_media_shares set pin_hash=extensions.crypt(p_pin,extensions.gen_salt('bf',10)),updated_at=now()
 where id=p_share_id and owner_customer_id=p_owner_customer_id and revoked_at is null;
 return found;
end; $$;
revoke all on function public.wedding_qr_media_pin_set(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.wedding_qr_media_pin_set(uuid,uuid,text) to service_role;