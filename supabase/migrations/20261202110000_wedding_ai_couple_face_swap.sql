-- Consent-based AI couple face replacement jobs.
create table if not exists public.wedding_ai_couple_swap_jobs (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.wedding_projects(id) on delete cascade,
  owner_customer_id uuid not null references auth.users(id) on delete cascade,
  template_video_path text not null,
  bride_image_path text not null,
  groom_image_path text not null,
  bride_consent boolean not null default false,
  groom_consent boolean not null default false,
  provider text not null default 'vidmage',
  provider_task_id text,
  status text not null default 'queued'
    check (status in ('queued','uploading','processing','needs_face_selection','ready','failed','cancelled')),
  result_storage_path text,
  error_code text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.wedding_ai_couple_swap_jobs enable row level security;
revoke all on public.wedding_ai_couple_swap_jobs from anon, authenticated;
grant select on public.wedding_ai_couple_swap_jobs to authenticated;
drop policy if exists "customers view own couple swap jobs" on public.wedding_ai_couple_swap_jobs;
create policy "customers view own couple swap jobs"
on public.wedding_ai_couple_swap_jobs for select to authenticated
using (owner_customer_id = auth.uid() and app_private.owns_wedding_project(project_id));

insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('wedding-ai-couple-swap','wedding-ai-couple-swap',false,209715200,
  array['video/mp4','video/quicktime','image/jpeg','image/png','image/webp'])
on conflict (id) do update set public=false,file_size_limit=209715200,
  allowed_mime_types=excluded.allowed_mime_types;

drop policy if exists "customers upload own couple swap media" on storage.objects;
create policy "customers upload own couple swap media"
on storage.objects for insert to authenticated
with check (bucket_id='wedding-ai-couple-swap' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "customers read own couple swap media" on storage.objects;
create policy "customers read own couple swap media"
on storage.objects for select to authenticated
using (bucket_id='wedding-ai-couple-swap' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "customers delete own couple swap media" on storage.objects;
create policy "customers delete own couple swap media"
on storage.objects for delete to authenticated
using (bucket_id='wedding-ai-couple-swap' and (storage.foldername(name))[1]=auth.uid()::text);
