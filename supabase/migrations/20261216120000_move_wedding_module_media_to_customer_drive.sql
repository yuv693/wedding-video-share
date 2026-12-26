-- Keep invitation and AI couple-swap media in each customer's own Google Drive.
-- This migration is additive: legacy Storage references remain readable during transition.
alter table public.wedding_ai_couple_swap_jobs
  add column if not exists editor_project_id uuid references public.wedding_editor_projects(id) on delete set null,
  add column if not exists template_drive_file_id text,
  add column if not exists bride_drive_file_id text,
  add column if not exists groom_drive_file_id text,
  add column if not exists result_drive_file_id text;

alter table public.wedding_ai_couple_swap_jobs
  alter column template_video_path drop not null,
  alter column bride_image_path drop not null,
  alter column groom_image_path drop not null;

comment on column public.wedding_ai_couple_swap_jobs.template_drive_file_id is
  'Google Drive file ID owned by the customer; no media bytes are stored in Supabase.';
comment on column public.wedding_ai_couple_swap_jobs.result_drive_file_id is
  'Google Drive file ID for the completed result in the customer's own Drive.';

-- New invitation drafts store Drive file IDs, not Storage paths or public bucket URLs.
comment on column public.digital_wedding_invitations.event_details is
  'Invitation metadata. photo_drive_file_id and voiceover_drive_file_id reference files in the owner customer Google Drive.';
