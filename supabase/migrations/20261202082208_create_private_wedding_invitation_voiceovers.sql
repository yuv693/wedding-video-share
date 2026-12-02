insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'wedding-invitation-voiceovers',
  'wedding-invitation-voiceovers',
  false,
  20971520,
  array['audio/mp4','audio/aac','audio/x-m4a','audio/m4a']
)
on conflict (id) do update
set public = false,
    file_size_limit = 20971520,
    allowed_mime_types = array['audio/mp4','audio/aac','audio/x-m4a','audio/m4a'];

drop policy if exists "customers upload their invitation voiceovers" on storage.objects;
create policy "customers upload their invitation voiceovers"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'wedding-invitation-voiceovers'
  and split_part(name, '/', 1) = auth.uid()::text
  and storage.extension(name) = 'm4a'
);

drop policy if exists "customers read their invitation voiceovers" on storage.objects;
create policy "customers read their invitation voiceovers"
on storage.objects for select to authenticated
using (
  bucket_id = 'wedding-invitation-voiceovers'
  and split_part(name, '/', 1) = auth.uid()::text
);

drop policy if exists "customers update their invitation voiceovers" on storage.objects;
create policy "customers update their invitation voiceovers"
on storage.objects for update to authenticated
using (
  bucket_id = 'wedding-invitation-voiceovers'
  and split_part(name, '/', 1) = auth.uid()::text
)
with check (
  bucket_id = 'wedding-invitation-voiceovers'
  and split_part(name, '/', 1) = auth.uid()::text
);

drop policy if exists "customers delete their invitation voiceovers" on storage.objects;
create policy "customers delete their invitation voiceovers"
on storage.objects for delete to authenticated
using (
  bucket_id = 'wedding-invitation-voiceovers'
  and split_part(name, '/', 1) = auth.uid()::text
);
