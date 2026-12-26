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
