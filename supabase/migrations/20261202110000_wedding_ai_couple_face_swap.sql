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


-- Media bytes are stored in the customer's own Google Drive via wedding-editor-media.
-- No Supabase Storage bucket or object policies are created by this migration.
