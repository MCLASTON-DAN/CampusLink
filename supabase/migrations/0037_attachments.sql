-- CampusLink 0037: files attached to notices.
--
-- Announcements, office posts (news, notices) and lecturers' course messages
-- can carry up to 5 files of up to 10 MB: PDF, Word, Excel, PowerPoint, CSV,
-- text and photos.
--
-- Files live in a PRIVATE bucket. Opening one needs a short-lived link, and
-- the database gives it only to people who can see the notice itself. The
-- check reuses the notice's own rules, so a lecturer's file reaches only that
-- unit's students and a retracted or hidden post hides its files too.
--
-- Order: post the notice, upload each file to <type>/<notice id>/<file>,
-- then add_attachment() records it. Only the notice's author (or the super
-- admin) can add or remove its files.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('attachments', 'attachments', false, 10485760, array[
  'application/pdf',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.ms-excel',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.ms-powerpoint',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'text/csv', 'text/plain',
  'image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create table if not exists public.attachments (
  id          uuid primary key default gen_random_uuid(),
  owner_type  text not null check (owner_type in ('announcement', 'post', 'course_notice')),
  owner_id    uuid not null,
  path        text not null unique check (char_length(path) <= 300),
  file_name   text not null check (char_length(file_name) between 1 and 120),
  mime        text,
  size_bytes  bigint check (size_bytes is null or size_bytes between 0 and 10485760),
  uploaded_by uuid references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now()
);
create index if not exists attachments_owner_idx on public.attachments (owner_type, owner_id);

-- Is the signed-in person the author of this notice (or the super admin)?
-- Takes text so a badly formed path is simply "no".
create or replace function public.can_attach_to(p_type text, p_id text) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare me uuid := (select auth.uid()); oid uuid;
begin
  if me is null or p_id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then return false; end if;
  oid := p_id::uuid;
  if public.is_super_admin() then
    return case p_type
      when 'announcement' then exists (select 1 from public.announcements where id = oid)
      when 'post' then exists (select 1 from public.posts where id = oid)
      when 'course_notice' then exists (select 1 from public.course_notices where id = oid)
      else false end;
  end if;
  return case p_type
    when 'announcement' then exists (select 1 from public.announcements where id = oid and author_id = me and retracted_at is null)
    when 'post' then exists (select 1 from public.posts where id = oid and author_id = me and retracted_at is null)
    when 'course_notice' then exists (select 1 from public.course_notices where id = oid and lecturer_id = me)
    else false end;
end $$;
revoke execute on function public.can_attach_to(text, text) from public, anon;
grant execute on function public.can_attach_to(text, text) to authenticated;

-- Can the signed-in person see this notice? SECURITY INVOKER on purpose: the
-- notice tables' own read rules decide.
create or replace function public.can_see_notice(p_type text, p_id uuid) returns boolean
language sql stable security invoker set search_path = public as $$
  select case p_type
    when 'announcement' then exists (select 1 from public.announcements where id = p_id)
    when 'post' then exists (select 1 from public.posts where id = p_id)
    when 'course_notice' then exists (select 1 from public.course_notices where id = p_id)
    else false end
$$;
revoke execute on function public.can_see_notice(text, uuid) from public, anon;
grant execute on function public.can_see_notice(text, uuid) to authenticated;

alter table public.attachments enable row level security;
drop policy if exists "see attachments of notices I can see" on public.attachments;
create policy "see attachments of notices I can see" on public.attachments for select to authenticated
  using (public.can_see_notice(owner_type, owner_id));
revoke all on public.attachments from anon, authenticated;
grant select on public.attachments to authenticated;

-- Storage rules for the private bucket.
drop policy if exists "attachments: author uploads" on storage.objects;
create policy "attachments: author uploads" on storage.objects for insert to authenticated
  with check (bucket_id = 'attachments'
              and public.can_attach_to((storage.foldername(name))[1], (storage.foldername(name))[2]));
drop policy if exists "attachments: readers open" on storage.objects;
create policy "attachments: readers open" on storage.objects for select to authenticated
  using (bucket_id = 'attachments' and (
           exists (select 1 from public.attachments a where a.path = name)
           or public.can_attach_to((storage.foldername(name))[1], (storage.foldername(name))[2])));
drop policy if exists "attachments: author deletes" on storage.objects;
create policy "attachments: author deletes" on storage.objects for delete to authenticated
  using (bucket_id = 'attachments'
         and public.can_attach_to((storage.foldername(name))[1], (storage.foldername(name))[2]));

-- Record an uploaded file against its notice. Size and type come from the
-- stored file, not from the phone.
create or replace function public.add_attachment(p_type text, p_id uuid, p_path text, p_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare obj record; new_id uuid;
begin
  if not public.can_attach_to(p_type, p_id::text) then
    raise exception 'Only the author of this notice can add files to it.' using errcode = '42501';
  end if;
  if p_path not like p_type || '/' || p_id::text || '/%' then raise exception 'That file is in the wrong place.'; end if;
  select o.metadata into obj from storage.objects o where o.bucket_id = 'attachments' and o.name = p_path;
  if not found then raise exception 'The file did not finish uploading. Try again.'; end if;
  if (select count(*) from public.attachments where owner_type = p_type and owner_id = p_id) >= 5 then
    raise exception 'A notice can have at most 5 files.';
  end if;
  insert into public.attachments (owner_type, owner_id, path, file_name, mime, size_bytes, uploaded_by)
  values (p_type, p_id, p_path, left(btrim(coalesce(nullif(p_name, ''), 'file')), 120),
          obj.metadata->>'mimetype', nullif(obj.metadata->>'size', '')::bigint, (select auth.uid()))
  on conflict (path) do update set file_name = excluded.file_name
  returning id into new_id;
  return new_id;
end $$;
revoke execute on function public.add_attachment(text, uuid, text, text) from public, anon;
grant execute on function public.add_attachment(text, uuid, text, text) to authenticated;

-- Remove a file record; returns its storage path so the app deletes the file.
create or replace function public.remove_attachment(p_id uuid) returns text
language plpgsql security definer set search_path = public as $$
declare a public.attachments;
begin
  select * into a from public.attachments where id = p_id;
  if not found then raise exception 'That file is already gone.'; end if;
  if not public.can_attach_to(a.owner_type, a.owner_id::text) then
    raise exception 'Only the author of this notice can remove its files.' using errcode = '42501';
  end if;
  delete from public.attachments where id = p_id;
  return a.path;
end $$;
revoke execute on function public.remove_attachment(uuid) from public, anon;
grant execute on function public.remove_attachment(uuid) to authenticated;
