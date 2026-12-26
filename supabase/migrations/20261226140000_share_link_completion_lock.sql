create table if not exists public.share_link_videos (
  share_link_id uuid not null references public.share_links(id) on delete cascade,
  video_id uuid not null references public.wedding_videos(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (share_link_id, video_id)
);
alter table public.share_link_videos enable row level security;
revoke all on public.share_link_videos from public, anon, authenticated;
grant all on public.share_link_videos to service_role;
create index if not exists share_link_videos_video_idx on public.share_link_videos(video_id);

insert into public.share_link_videos (share_link_id, video_id)
select sl.id, wv.id
from public.share_links sl
join public.wedding_videos wv on wv.order_id = sl.order_id
where sl.is_active = true
  and wv.upload_status = 'uploaded'
  and wv.deleted_at is null
on conflict (share_link_id, video_id) do nothing;

create or replace function app_private.notify_customer_download_completed()
returns trigger
language plpgsql
set search_path to 'pg_catalog', 'public', 'app_private'
as $function$
begin
  if new.status='completed'
     and new.completed_at is not null
     and new.verified_at is not null
     and new.bytes_transferred=new.bytes_expected
     and new.transfer_verified=true
     and (tg_op='INSERT' or old.status is distinct from 'completed') then
    insert into public.customer_notifications
      (customer_id,order_id,source_download_id,notification_type,title,message)
    select o.customer_id,o.id,new.id,
      'receiver_download_completed',
      'Wedding video download completed',
      'The server verified the full video transfer. Your original Google Drive file remains saved. The share link blocks only after every included video is transferred.'
    from public.wedding_orders o
    where o.id=new.order_id
    on conflict (source_download_id) do nothing;
  end if;
  return new;
end;
$function$;
