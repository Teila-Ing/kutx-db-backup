


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE SCHEMA IF NOT EXISTS "kutx";


ALTER SCHEMA "kutx" OWNER TO "postgres";


CREATE SCHEMA IF NOT EXISTS "migration_staging";


ALTER SCHEMA "migration_staging" OWNER TO "postgres";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE EXTENSION IF NOT EXISTS "hypopg" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "index_advisor" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pg_stat_statements" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pgjwt" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "supabase_vault" WITH SCHEMA "vault";






CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA "extensions";






CREATE TYPE "public"."membership_status" AS ENUM (
    'pending',
    'accepted'
);


ALTER TYPE "public"."membership_status" OWNER TO "postgres";


COMMENT ON TYPE "public"."membership_status" IS 'Project membership: invited (pending) or accepted.';



CREATE TYPE "public"."phase_category" AS ENUM (
    'prog_diag',
    'design',
    'works'
);


ALTER TYPE "public"."phase_category" OWNER TO "postgres";


COMMENT ON TYPE "public"."phase_category" IS 'Group of a phase: programming and diagnosis, design, or works.';



CREATE TYPE "public"."plan_type" AS ENUM (
    'floor',
    'facade',
    'site_plan'
);


ALTER TYPE "public"."plan_type" OWNER TO "postgres";


COMMENT ON TYPE "public"."plan_type" IS 'Kind of building plan: floor, facade or site plan.';



CREATE TYPE "public"."project_role_enum" AS ENUM (
    'project_user',
    'project_admin'
);


ALTER TYPE "public"."project_role_enum" OWNER TO "postgres";


CREATE TYPE "public"."review_state" AS ENUM (
    'to_review',
    'reviewed'
);


ALTER TYPE "public"."review_state" OWNER TO "postgres";


COMMENT ON TYPE "public"."review_state" IS 'Review state of a document (overall) and of one reviewer on it.';



CREATE TYPE "public"."theme_scope" AS ENUM (
    'site',
    'building'
);


ALTER TYPE "public"."theme_scope" OWNER TO "postgres";


CREATE TYPE "public"."zone_shape" AS ENUM (
    'poly'
);


ALTER TYPE "public"."zone_shape" OWNER TO "postgres";


COMMENT ON TYPE "public"."zone_shape" IS 'Shape of a zone drawn on a plan.';



CREATE OR REPLACE FUNCTION "public"."check_snag_lot_project"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  if new.lot_id is not null and not exists (
    select 1
    from public.project_lots l
    join public.v2_records r on r.id = new.record_id
    where l.id = new.lot_id and l.project_id = r.project_id
  ) then
    raise exception 'lot % does not belong to the project of record %', new.lot_id, new.record_id
      using errcode = '23514';
  end if;
  return new;
end;
$$;


ALTER FUNCTION "public"."check_snag_lot_project"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."claim_storage_purge"("p_limit" integer DEFAULT 100) RETURNS SETOF "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  -- Referenced again, or written again since it was queued: not to be purged.
  delete from public.storage_purge_queue q
  where q.path in (select r.name from public.referenced_storage_names() as r(name) where r.name is not null)
     or exists (
       select 1 from storage.objects o
       where o.bucket_id = 'fichiers' and o.name = q.path
         and greatest(o.created_at, o.updated_at) > q.queued_at
     );

  return query
    select q.path from public.storage_purge_queue q
    order by q.queued_at
    limit greatest(p_limit, 1);
end;
$$;


ALTER FUNCTION "public"."claim_storage_purge"("p_limit" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_record_with_snag"("p_id" "uuid", "p_project_id" "uuid", "p_description" "text", "p_short_id" "text" DEFAULT NULL::"text", "p_building_id" "uuid" DEFAULT NULL::"uuid", "p_plan_id" "uuid" DEFAULT NULL::"uuid", "p_pos_x" double precision DEFAULT NULL::double precision, "p_pos_y" double precision DEFAULT NULL::double precision, "p_phase_code" "text" DEFAULT NULL::"text", "p_author_id" "uuid" DEFAULT NULL::"uuid", "p_details" "jsonb" DEFAULT NULL::"jsonb", "p_created_at" timestamp with time zone DEFAULT NULL::timestamp with time zone, "p_status" "text" DEFAULT NULL::"text", "p_contractor" "text" DEFAULT NULL::"text", "p_due_date" "date" DEFAULT NULL::"date", "p_observed_at" timestamp with time zone DEFAULT NULL::timestamp with time zone, "p_lot_id" "uuid" DEFAULT NULL::"uuid") RETURNS TABLE("scope_number" integer)
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  insert into public.v2_records (
    id, short_id, project_id, target_type, building_id, plan_id, pos_x, pos_y,
    document_id, description, phase_code, author_id, details, created_at, observed_at
  ) values (
    p_id,
    -- Mirrors the short_id column's own default (generate_short_id('r')).
    coalesce(p_short_id, public.generate_short_id('r')),
    p_project_id,
    'building_snag',
    p_building_id,
    p_plan_id,
    p_pos_x,
    p_pos_y,
    null,
    p_description,
    p_phase_code,
    p_author_id,
    p_details,
    coalesce(p_created_at, now()),
    coalesce(p_observed_at, now())
  );

  insert into public.v2_record_snags (record_id, status, contractor, due_date, lot_id)
  values (p_id, coalesce(p_status, 'raised'), p_contractor, p_due_date, p_lot_id);

  return query select v2_records.scope_number from public.v2_records where v2_records.id = p_id;
end;
$$;


ALTER FUNCTION "public"."create_record_with_snag"("p_id" "uuid", "p_project_id" "uuid", "p_description" "text", "p_short_id" "text", "p_building_id" "uuid", "p_plan_id" "uuid", "p_pos_x" double precision, "p_pos_y" double precision, "p_phase_code" "text", "p_author_id" "uuid", "p_details" "jsonb", "p_created_at" timestamp with time zone, "p_status" "text", "p_contractor" "text", "p_due_date" "date", "p_observed_at" timestamp with time zone, "p_lot_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."deactivate_account"("p_user_id" "uuid", "p_anonymised_email" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  update public.profiles
  set email = p_anonymised_email,
      first_name = null,
      last_name = null,
      enterprise = null,
      job_role = null,
      preferences = null,
      kutx_role = 'kutx_user',
      deactivated_at = coalesce(deactivated_at, now()),
      updated_at = now()
  where id = p_user_id;
  if not found then
    raise exception 'No profile for account %', p_user_id using errcode = 'P0002';
  end if;

  delete from public.project_members where user_id = p_user_id;

  delete from public.v2_record_users where user_id = p_user_id;
  delete from public.doc_to_review_state where user_id = p_user_id and state <> 'reviewed';
end;
$$;


ALTER FUNCTION "public"."deactivate_account"("p_user_id" "uuid", "p_anonymised_email" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."default_document_read_only"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  new.read_only := coalesce(new.read_only, false);
  return new;
end;
$$;


ALTER FUNCTION "public"."default_document_read_only"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."default_record_phase_code"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
declare
  v_code text;
begin
  if tg_op = 'UPDATE' and new.phase_code is not distinct from old.phase_code
     and new.phase_code is not null then
    -- The same phase sent back: the record keeps it.
    return new;
  end if;

  -- The phase written, if it is one of the project's phases; otherwise (missing, unknown to the
  -- catalogue, or not the project's) the project's active phase, NULL if it has none.
  select pp.phase_code into v_code
  from public.project_phases pp
  where pp.project_id = new.project_id and pp.phase_code = new.phase_code;
  if v_code is null then
    select p.current_phase_code into v_code from public.projects p where p.id = new.project_id;
  end if;

  new.phase_code := v_code;
  return new;
end;
$$;


ALTER FUNCTION "public"."default_record_phase_code"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."document_has_foreign_contribution"("p_document_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  with doc as (
    select id, uploaded_by, project_id from public.doc_to_review where id = p_document_id
  )
  select case
    when auth.uid() is not null
      and public.get_my_platform_role() is distinct from 'kutx_super_admin'
      and public.get_my_project_role((select project_id from doc)) is null
      then false
    else
      exists (
        select 1 from public.v2_records r, doc
        where r.document_id = doc.id and r.author_id is distinct from doc.uploaded_by
      )
      or exists (
        select 1 from public.v2_photos ph join public.v2_records r on r.id = ph.record_id, doc
        where r.document_id = doc.id and ph.created_by is distinct from doc.uploaded_by
      )
      or exists (
        select 1 from public.v2_comments c join public.v2_records r on r.id = c.record_id, doc
        where r.document_id = doc.id and c.author_id is distinct from doc.uploaded_by
      )
      or exists (
        select 1 from public.doc_to_review_state s, doc
        where s.doc_to_review_id = doc.id
          and s.user_id is distinct from doc.uploaded_by
          and s.state is distinct from 'to_review'
      )
  end;
$$;


ALTER FUNCTION "public"."document_has_foreign_contribution"("p_document_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."enforce_owner_column"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
declare
  v_column text := tg_argv[0];
begin
  if tg_op = 'INSERT' then
    if auth.uid() is not null then
      new := jsonb_populate_record(new, jsonb_build_object(v_column, auth.uid()));
    end if;
  elsif tg_op = 'UPDATE' then
    new := jsonb_populate_record(new, jsonb_build_object(v_column, to_jsonb(old) -> v_column));
  end if;
  return new;
end;
$$;


ALTER FUNCTION "public"."enforce_owner_column"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."enforce_record_references"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if auth.uid() is null then
    return new;
  end if;
  if tg_op = 'UPDATE'
    and new.project_id is not distinct from old.project_id
    and new.building_id is not distinct from old.building_id
    and new.plan_id is not distinct from old.plan_id
    and new.document_id is not distinct from old.document_id
    and new.site_id is not distinct from old.site_id
  then
    return new;
  end if;

  if (new.building_id is not null
        and (select project_id from public.buildings where id = new.building_id)
            is distinct from new.project_id)
    or (new.plan_id is not null
        and (select b.project_id
               from public.building_plans p
               join public.buildings b on b.id = p.building_id
              where p.id = new.plan_id) is distinct from new.project_id)
    or (new.document_id is not null
        and (select project_id from public.doc_to_review where id = new.document_id)
            is distinct from new.project_id)
    or (new.site_id is not null
        and (select project_id from public.sites where id = new.site_id)
            is distinct from new.project_id)
  then
    raise exception 'A record''s building, plan, document and site must belong to its project'
      using errcode = '23514';
  end if;
  return new;
end;
$$;


ALTER FUNCTION "public"."enforce_record_references"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."enforce_record_update_rights"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if auth.uid() is null
    or old.author_id = auth.uid()
    or public.get_my_platform_role() = 'kutx_super_admin'
    or public.get_my_project_role(old.project_id) = 'project_admin'
  then
    return new;
  end if;

  raise exception 'Only the author of this record or a project_admin may change it'
    using errcode = '42501';
end;
$$;


ALTER FUNCTION "public"."enforce_record_update_rights"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."enqueue_unreferenced_storage_objects"("p_min_age" interval DEFAULT '1 day'::interval) RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_count integer;
begin
  insert into public.storage_purge_queue (path, queued_at)
  select name, now() from public.unreferenced_storage_objects(p_min_age)
  on conflict (path) do nothing;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;


ALTER FUNCTION "public"."enqueue_unreferenced_storage_objects"("p_min_age" interval) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."theme_name_key"("p_name" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE STRICT PARALLEL SAFE
    SET "search_path" TO ''
    AS $$
  select btrim(regexp_replace(
    replace(replace(replace(replace(
      translate(lower(normalize(p_name, NFC) collate "C"),
        'àâäáãåçéèêëíìîïñóòôöõúùûüýÿÀÂÄÁÃÅÇÉÈÊËÍÌÎÏÑÓÒÔÖÕÚÙÛÜÝŸ',
        'aaaaaaceeeeiiiinooooouuuuyyaaaaaaceeeeiiiinooooouuuuyy'),
      'œ', 'oe'), 'Œ', 'oe'), 'æ', 'ae'), 'Æ', 'ae'),
    '[^a-z0-9]+', ' ', 'g'));
$$;


ALTER FUNCTION "public"."theme_name_key"("p_name" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."theme_name_key"("p_name" "text") IS 'Comparison key of a theme name: lower case, accents removed, punctuation and spaces folded into one space, trimmed. Twin of themeNameKey in shared-logic.';


SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."project_themes" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "name" "text" NOT NULL,
    "name_key" "text" GENERATED ALWAYS AS ("public"."theme_name_key"("name")) STORED,
    "scopes" "public"."theme_scope"[] DEFAULT '{}'::"public"."theme_scope"[] NOT NULL,
    "archived_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "created_by" "uuid",
    CONSTRAINT "project_themes_name_key_present" CHECK (("name_key" <> ''::"text")),
    CONSTRAINT "project_themes_name_trimmed" CHECK (("name" = "btrim"("name")))
);


ALTER TABLE "public"."project_themes" OWNER TO "postgres";


COMMENT ON TABLE "public"."project_themes" IS 'A project''s themes, one per comparison key. Records carry them through record_themes.';



COMMENT ON COLUMN "public"."project_themes"."scopes" IS 'Tools the theme is offered in (a help for data entry, never a constraint): an empty list means everywhere.';



COMMENT ON COLUMN "public"."project_themes"."archived_at" IS 'Set by a project_admin: no longer offered, kept on its records and in the reports. NULL when active.';



CREATE OR REPLACE FUNCTION "public"."ensure_project_theme"("p_project_id" "uuid", "p_name" "text", "p_scopes" "public"."theme_scope"[] DEFAULT '{}'::"public"."theme_scope"[], "p_id" "uuid" DEFAULT NULL::"uuid") RETURNS "public"."project_themes"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $_$
declare
  -- Every leading and trailing white space (tabs, line feeds), not only spaces; stored precomposed.
  v_name text := normalize(regexp_replace(p_name, '^\s+|\s+$', '', 'g'), NFC);
  v_key text := public.theme_name_key(p_name);
  v_theme public.project_themes;
  v_id uuid := p_id;
begin
  if auth.uid() is not null
     and public.get_my_platform_role() is distinct from 'kutx_super_admin'
     and public.get_my_project_role(p_project_id) is null
  then
    raise exception 'Only a member of this project may add a theme to it' using errcode = '42501';
  end if;
  if v_key is null or v_key = '' then
    raise exception 'Invalid theme name: "%"', p_name using errcode = '23514';
  end if;

  for attempt in 1..2 loop
    select * into v_theme from public.project_themes
    where project_id = p_project_id and name_key = v_key;
    if found then
      if v_theme.archived_at is not null then
        update public.project_themes set archived_at = null
        where id = v_theme.id
        returning * into v_theme;
      end if;
      return v_theme;
    end if;

    -- p_id already taken (by a theme of another key, here or in another project): the name
    -- decides, the theme is created under a new id.
    if v_id is not null and exists (select 1 from public.project_themes where id = v_id) then
      v_id := null;
    end if;

    -- A concurrent creation of the same key: loop once to return the row it made.
    insert into public.project_themes (id, project_id, name, scopes)
    values (coalesce(v_id, gen_random_uuid()), p_project_id, v_name,
            public.normalize_theme_scopes(coalesce(p_scopes, '{}')::text[]))
    on conflict (project_id, name_key) do nothing
    returning * into v_theme;
    if found then
      return v_theme;
    end if;
  end loop;

  raise exception 'Theme "%" could not be created in project %', v_name, p_project_id;
end;
$_$;


ALTER FUNCTION "public"."ensure_project_theme"("p_project_id" "uuid", "p_name" "text", "p_scopes" "public"."theme_scope"[], "p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."forget_storage_purge"("p_paths" "text"[]) RETURNS "void"
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  delete from public.storage_purge_queue where path = any (p_paths);
$$;


ALTER FUNCTION "public"."forget_storage_purge"("p_paths" "text"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."generate_short_id"("prefix" "text") RETURNS "text"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  -- Plain random() is fine here (no need for pgcrypto's gen_random_bytes): this is a short,
  -- human-facing code, not a security credential, and modulo bias is not a concern for a decimal
  -- digit generated straight from a uniform float in [0, 1).
  return prefix || lpad(floor(random() * 10000000)::text, 7, '0');
end;
$$;


ALTER FUNCTION "public"."generate_short_id"("prefix" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_my_platform_role"() RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  SELECT kutx_role FROM public.profiles WHERE id = auth.uid();
$$;


ALTER FUNCTION "public"."get_my_platform_role"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_my_project_role"("p_id" "uuid") RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  SELECT project_role FROM public.project_members
  WHERE project_id = p_id AND user_id = auth.uid() AND status = 'accepted';
$$;


ALTER FUNCTION "public"."get_my_project_role"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."handle_new_project"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  insert into public.project_members (project_id, user_id, invitation_email, status, project_role)
  values (
    new.id,
    coalesce(new.created_by, auth.uid()),
    (select email from auth.users where id = coalesce(new.created_by, auth.uid())),
    'accepted',
    'project_admin'
  );
  return new;
end;
$$;


ALTER FUNCTION "public"."handle_new_project"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."handle_new_user"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
BEGIN
  -- Idempotent profile write (UPSERT). kutx_role is only set when the row is created: afterwards
  -- profiles.kutx_role is the source of truth and auth metadata never overwrites it.
  INSERT INTO public.profiles (id, email, first_name, last_name, enterprise, job_role, kutx_role)
  VALUES (
    NEW.id,
    NEW.email,
    NEW.raw_user_meta_data->>'first_name',
    NEW.raw_user_meta_data->>'last_name',
    NEW.raw_user_meta_data->>'enterprise',
    NEW.raw_user_meta_data->>'job_role',
    COALESCE(NEW.raw_app_meta_data->>'roleUser', 'kutx_user')
  )
  ON CONFLICT (id)
  DO UPDATE SET
    email = COALESCE(EXCLUDED.email, profiles.email),
    first_name = COALESCE(EXCLUDED.first_name, profiles.first_name),
    last_name = COALESCE(EXCLUDED.last_name, profiles.last_name),
    enterprise = COALESCE(EXCLUDED.enterprise, profiles.enterprise),
    job_role = COALESCE(EXCLUDED.job_role, profiles.job_role);

  IF (TG_OP = 'INSERT') THEN
    UPDATE public.project_members
    SET
      user_id = NEW.id,
      status = CASE
        WHEN NEW.confirmed_at IS NOT NULL THEN 'accepted'::public.membership_status
        ELSE 'pending'::public.membership_status
      END
    WHERE invitation_email = NEW.email
      AND user_id IS NULL;
  END IF;

  IF (TG_OP = 'UPDATE' AND OLD.confirmed_at IS NULL AND NEW.confirmed_at IS NOT NULL) THEN
    UPDATE public.project_members
    SET status = 'accepted'
    WHERE invitation_email = NEW.email
      AND user_id = NEW.id
      AND status = 'pending';
  END IF;

  RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."handle_new_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."keep_in_project"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if auth.uid() is null then
    return new;
  end if;

  if tg_op = 'UPDATE' then
    if tg_table_name = 'building_plans' then
      if new.building_id is distinct from old.building_id then
        raise exception 'A plan stays on its building' using errcode = '42501';
      end if;
    elsif new.project_id is distinct from old.project_id then
      raise exception 'A % stays in its project', tg_table_name using errcode = '42501';
    end if;
  end if;

  -- Nested: only a building has a site_id, and PL/pgSQL does not short-circuit a condition on
  -- the record's fields.
  if tg_table_name = 'buildings' then
    if new.site_id is not null
      and (tg_op = 'INSERT' or new.site_id is distinct from old.site_id)
      and (select project_id from public.sites where id = new.site_id) is distinct from new.project_id
    then
      raise exception 'A building''s site must belong to its project' using errcode = '23514';
    end if;
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."keep_in_project"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."merge_project_themes"("p_project_id" "uuid", "p_sources" "uuid"[], "p_target" "uuid", "p_name" "text" DEFAULT NULL::"text") RETURNS "public"."project_themes"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_target public.project_themes;
  v_sources uuid[];
  v_scopes public.theme_scope[];
begin
  if auth.uid() is not null
     and public.get_my_platform_role() is distinct from 'kutx_super_admin'
     and public.get_my_project_role(p_project_id) is distinct from 'project_admin'
  then
    raise exception 'Only a project_admin may merge themes' using errcode = '42501';
  end if;

  select * into v_target from public.project_themes
  where id = p_target and project_id = p_project_id
  for update;
  if not found then
    raise exception 'Theme % is not a theme of project %', p_target, p_project_id
      using errcode = '23503';
  end if;

  select coalesce(array_agg(distinct s), '{}') into v_sources
  from unnest(p_sources) as s
  where s is distinct from p_target;
  if exists (select 1 from unnest(v_sources) s
             where not exists (select 1 from public.project_themes pt
                               where pt.id = s and pt.project_id = p_project_id)) then
    raise exception 'Every theme to merge must be a theme of project %', p_project_id
      using errcode = '23503';
  end if;

  -- Everywhere absorbs the rest: if one of them is offered everywhere, the merged theme is too.
  select case
           when bool_or(cardinality(pt.scopes) = 0) then '{}'::public.theme_scope[]
           else public.normalize_theme_scopes(array_agg(s.v::text))
         end
  into v_scopes
  from public.project_themes pt
  left join lateral unnest(pt.scopes) as s(v) on true
  where pt.id = p_target or pt.id = any (v_sources);

  perform set_config('kutx.themes_not_an_edit', 'on', true);

  insert into public.record_themes (record_id, project_id, theme_id, created_at)
  select rt.record_id, rt.project_id, p_target, min(rt.created_at)
  from public.record_themes rt
  where rt.project_id = p_project_id and rt.theme_id = any (v_sources)
  group by rt.record_id, rt.project_id
  on conflict (record_id, theme_id) do nothing;

  delete from public.record_themes
  where project_id = p_project_id and theme_id = any (v_sources);

  delete from public.project_themes
  where project_id = p_project_id and id = any (v_sources);

  update public.project_themes
  set scopes = v_scopes,
      name = coalesce(nullif(btrim(p_name), ''), name)
  where id = p_target
  returning * into v_target;

  perform set_config('kutx.themes_not_an_edit', 'off', true);
  return v_target;
end;
$$;


ALTER FUNCTION "public"."merge_project_themes"("p_project_id" "uuid", "p_sources" "uuid"[], "p_target" "uuid", "p_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."next_record_scope_number"("p_project_id" "uuid", "p_scope_key" "text") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_next integer;
begin
  insert into public.v2_record_scope_counters as c (project_id, scope_key, last_number)
  values (p_project_id, p_scope_key, 1)
  on conflict (project_id, scope_key) do update set last_number = c.last_number + 1
  returning c.last_number into v_next;

  return v_next;
end;
$$;


ALTER FUNCTION "public"."next_record_scope_number"("p_project_id" "uuid", "p_scope_key" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."normalize_theme_scopes"("p_scopes" "text"[]) RETURNS "public"."theme_scope"[]
    LANGUAGE "sql" STABLE PARALLEL SAFE
    SET "search_path" TO ''
    AS $$
  select coalesce(array_agg(s order by s), '{}')
  from (
    select distinct v::public.theme_scope as s
    from unnest(p_scopes) as v
    where v = any (enum_range(null::public.theme_scope)::text[])
  ) scopes;
$$;


ALTER FUNCTION "public"."normalize_theme_scopes"("p_scopes" "text"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."percent_decode"("p_text" "text") RETURNS "text"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
begin
  if p_text is null or strpos(p_text, '%') = 0 then
    return p_text;
  end if;
  begin
    return convert_from(
      (select string_agg(
                case when m[1] is not null then decode(m[1], 'hex') else convert_to(m[2], 'UTF8') end,
                ''::bytea order by ord)
       from regexp_matches(p_text, '%([0-9A-Fa-f]{2})|([^%]+|%)', 'g') with ordinality as t(m, ord)),
      'UTF8');
  exception when others then
    return p_text;
  end;
end;
$$;


ALTER FUNCTION "public"."percent_decode"("p_text" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."pin_review_state"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  if auth.uid() is not null
    and (new.doc_to_review_id is distinct from old.doc_to_review_id
         or new.user_id is distinct from old.user_id)
  then
    raise exception 'A review state stays on its document and its reviewer'
      using errcode = '42501';
  end if;
  return new;
end;
$$;


ALTER FUNCTION "public"."pin_review_state"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."preserve_record_scope_number"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_old_scope text;
  v_new_scope text;
begin
  v_old_scope := public.record_scope_key(old.target_type, old.document_id);
  v_new_scope := public.record_scope_key(new.target_type, new.document_id);

  if new.project_id is distinct from old.project_id or v_new_scope is distinct from v_old_scope then
    -- The record moved to a different numbering scope (target_type or document_id changed) -
    -- release the old number as a permanent gap in the old scope and draw a fresh one in the new.
    if new.project_id is null then
      new.scope_number := null;
    else
      new.scope_number := public.next_record_scope_number(new.project_id, v_new_scope);
    end if;
  elsif old.scope_number is not null then
    -- Scope unchanged and already numbered: immutable, regardless of what the UPDATE's SET clause
    -- said (a plain "send every column" update that echoes the same value back, or an explicit
    -- attempt to overwrite it).
    new.scope_number := old.scope_number;
  end if;
  -- else: scope unchanged and OLD.scope_number was NULL (never assigned - e.g. a row loaded by a
  -- process that bypassed the INSERT trigger, later backfilled by an explicit UPDATE) - nothing to
  -- preserve, so the UPDATE's own value is left as-is.

  return new;
end;
$$;


ALTER FUNCTION "public"."preserve_record_scope_number"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."protect_foreign_contribution_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  if auth.uid() is null or current_setting('kutx.stamping_contribution', true) = 'on' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.foreign_contribution_at := null;
  else
    new.foreign_contribution_at := old.foreign_contribution_at;
  end if;
  return new;
end;
$$;


ALTER FUNCTION "public"."protect_foreign_contribution_at"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."queue_storage_purge"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_old text;
  v_new text;
begin
  if tg_argv[0] = 'screenshot' then
    v_old := old.metadata ->> 'screenshot_url';
    if tg_op = 'UPDATE' then
      v_new := new.metadata ->> 'screenshot_url';
    end if;
  else
    v_old := to_jsonb(old) ->> tg_argv[0];
    if tg_op = 'UPDATE' then
      v_new := to_jsonb(new) ->> tg_argv[0];
    end if;
  end if;

  v_old := public.storage_object_name(v_old);
  if v_old is not null and (tg_op = 'DELETE' or v_old is distinct from public.storage_object_name(v_new)) then
    insert into public.storage_purge_queue (path) values (v_old)
    on conflict (path) do update set queued_at = now();
  end if;
  return null;
end;
$$;


ALTER FUNCTION "public"."queue_storage_purge"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."record_has_foreign_contribution"("p_record_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select case
    when auth.uid() is not null
      and public.get_my_platform_role() is distinct from 'kutx_super_admin'
      and public.get_my_project_role(
            (select project_id from public.v2_records where id = p_record_id)) is null
      then false
    else
      exists (
        select 1
        from public.v2_photos ph
        join public.v2_records r on r.id = ph.record_id
        where ph.record_id = p_record_id and ph.created_by is distinct from r.author_id
      )
      or exists (
        select 1
        from public.v2_comments c
        join public.v2_records r on r.id = c.record_id
        where c.record_id = p_record_id and c.author_id is distinct from r.author_id
      )
  end;
$$;


ALTER FUNCTION "public"."record_has_foreign_contribution"("p_record_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."record_scope_key"("p_target_type" "text", "p_document_id" "uuid") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
  select case
    when p_target_type = 'document' and p_document_id is not null
      then 'doc:' || p_document_id::text
    else p_target_type
  end;
$$;


ALTER FUNCTION "public"."record_scope_key"("p_target_type" "text", "p_document_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."referenced_storage_names"() RETURNS SETOF "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select public.storage_object_name(url) from public.v2_photos
  union select public.storage_object_name(image_url) from public.building_plans
  union select public.storage_object_name(doc_link) from public.doc_to_review
  union select public.storage_object_name(metadata ->> 'screenshot_url') from public.v2_records
    where metadata ? 'screenshot_url';
$$;


ALTER FUNCTION "public"."referenced_storage_names"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."require_accepted_member"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_project uuid;
begin
  if auth.uid() is null then
    return new;
  end if;

  if tg_table_name = 'doc_to_review_state' then
    select project_id into v_project from public.doc_to_review where id = new.doc_to_review_id;
  elsif tg_table_name = 'v2_record_users' then
    if tg_op = 'UPDATE' and new.user_id is not distinct from old.user_id then
      return new;
    end if;
    select project_id into v_project from public.v2_records where id = new.record_id;
  else
    raise exception 'require_accepted_member does not handle table %', tg_table_name;
  end if;

  if v_project is null then
    return new;
  end if;

  if not exists (
    select 1
    from public.project_members pm
    where pm.project_id = v_project
      and pm.user_id = new.user_id
      and pm.status = 'accepted'
  ) then
    raise exception 'Only an accepted member of the project can be designated on its documents and records'
      using errcode = '23514';
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."require_accepted_member"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."reset_document_review_state"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  update public.doc_to_review
  set review_state = 'to_review'
  where id in (
      case when tg_op in ('INSERT', 'UPDATE') then new.document_id end,
      case when tg_op in ('UPDATE', 'DELETE') then old.document_id end
    )
    and review_state is distinct from 'to_review'
    and read_only = false;
  return null;
end;
$$;


ALTER FUNCTION "public"."reset_document_review_state"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."reset_document_review_state_on_record_themes"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if coalesce(current_setting('kutx.themes_not_an_edit', true), '') = 'on' then
    return null;
  end if;
  update public.doc_to_review
  set review_state = 'to_review'
  where id = (select r.document_id from public.v2_records r
              where r.id = case when tg_op = 'DELETE' then old.record_id else new.record_id end)
    and review_state is distinct from 'to_review'
    and read_only = false;
  return null;
end;
$$;


ALTER FUNCTION "public"."reset_document_review_state_on_record_themes"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."rls_auto_enable"() RETURNS "event_trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog'
    AS $$
DECLARE
  cmd record;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        EXECUTE format('alter table if exists %s enable row level security', cmd.object_identity);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;


ALTER FUNCTION "public"."rls_auto_enable"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_project_phase_code"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  -- Always the code of phase_id, whatever was sent.
  select ph.code into new.phase_code from public.phases ph where ph.id = new.phase_id;
  return new;
end;
$$;


ALTER FUNCTION "public"."set_project_phase_code"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_record_scope_number"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if new.project_id is null then
    new.scope_number := null;
    return new;
  end if;

  new.scope_number := public.next_record_scope_number(
    new.project_id,
    public.record_scope_key(new.target_type, new.document_id)
  );
  return new;
end;
$$;


ALTER FUNCTION "public"."set_record_scope_number"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_record_themes"("p_record_id" "uuid", "p_themes" "jsonb") RETURNS SETOF "public"."project_themes"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_project_id uuid;
  v_author_id uuid;
  v_element jsonb;
  v_id uuid;
  v_theme public.project_themes;
  v_ids uuid[] := '{}';
  v_current uuid[];
begin
  -- The record's row lock serialises two calls on one record (two devices replaying, or an old
  -- front's theme_name write racing this call): otherwise each would keep its own new themes.
  select r.project_id, r.author_id into v_project_id, v_author_id
  from public.v2_records r where r.id = p_record_id
  for no key update;
  if v_project_id is null
     or (auth.uid() is not null
         and public.get_my_platform_role() is distinct from 'kutx_super_admin'
         and public.get_my_project_role(v_project_id) is null)
  then
    raise exception 'Record % not found', p_record_id using errcode = 'P0002';
  end if;
  if jsonb_typeof(coalesce(p_themes, '[]'::jsonb)) <> 'array' then
    raise exception 'p_themes must be a JSON array' using errcode = '22023';
  end if;

  for v_element in select value from jsonb_array_elements(coalesce(p_themes, '[]'::jsonb)) loop
    v_id := nullif(v_element ->> 'id', '')::uuid;
    v_theme := null;
    if v_id is not null then
      select * into v_theme from public.project_themes
      where id = v_id and project_id = v_project_id;
    end if;
    if v_theme.id is null then
      if coalesce(public.theme_name_key(v_element ->> 'name'), '') = '' then
        raise exception 'Theme % is not a theme of this project, and has no name to create it from', v_id
          using errcode = '23503';
      end if;
      v_theme := public.ensure_project_theme(
        v_project_id,
        v_element ->> 'name',
        public.normalize_theme_scopes(array(
          select jsonb_array_elements_text(
            case when jsonb_typeof(v_element -> 'scopes') = 'array' then v_element -> 'scopes'
                 else '[]'::jsonb end))),
        v_id);
    end if;
    v_ids := v_ids || v_theme.id;
  end loop;

  select coalesce(array_agg(distinct t order by t), '{}') into v_ids from unnest(v_ids) as t;
  select coalesce(array_agg(theme_id order by theme_id), '{}') into v_current
  from public.record_themes where record_id = p_record_id;

  if v_current is distinct from v_ids then
    if auth.uid() is not null
       and public.get_my_platform_role() is distinct from 'kutx_super_admin'
       and public.get_my_project_role(v_project_id) is distinct from 'project_admin'
       and v_author_id is distinct from auth.uid()
    then
      raise exception 'Only the author of this record or a project_admin may change its themes'
        using errcode = '42501';
    end if;

    delete from public.record_themes
    where record_id = p_record_id and theme_id <> all (v_ids);
    insert into public.record_themes (record_id, project_id, theme_id)
    select p_record_id, v_project_id, t from unnest(v_ids) as t
    on conflict (record_id, theme_id) do nothing;
  end if;

  return query
    select pt.* from public.project_themes pt
    join public.record_themes rt on rt.theme_id = pt.id
    where rt.record_id = p_record_id
    order by pt.name, pt.id;
end;
$$;


ALTER FUNCTION "public"."set_record_themes"("p_record_id" "uuid", "p_themes" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_updated_by"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
  new.updated_by := auth.uid();
  return new;
end;
$$;


ALTER FUNCTION "public"."set_updated_by"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."stamp_document_contribution"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if tg_table_name = 'doc_to_review_state' then
    if new.state is distinct from 'to_review' then
      perform public.stamp_foreign_contribution(new.doc_to_review_id, new.user_id);
    end if;
  elsif tg_table_name = 'v2_records' then
    perform public.stamp_foreign_contribution(new.document_id, new.author_id);
  elsif tg_table_name = 'v2_comments' then
    perform public.stamp_foreign_contribution(
      (select document_id from public.v2_records where id = new.record_id), new.author_id);
  elsif tg_table_name = 'v2_photos' then
    perform public.stamp_foreign_contribution(
      (select document_id from public.v2_records where id = new.record_id), new.created_by);
  end if;
  return null;
end;
$$;


ALTER FUNCTION "public"."stamp_document_contribution"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."stamp_foreign_contribution"("p_document_id" "uuid", "p_contributor" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if p_document_id is null then
    return;
  end if;
  perform set_config('kutx.stamping_contribution', 'on', true);
  update public.doc_to_review
  set foreign_contribution_at = now()
  where id = p_document_id
    and foreign_contribution_at is null
    and uploaded_by is distinct from p_contributor;
  perform set_config('kutx.stamping_contribution', 'off', true);
end;
$$;


ALTER FUNCTION "public"."stamp_foreign_contribution"("p_document_id" "uuid", "p_contributor" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."storage_object_name"("p_ref" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
  select case
    when p_ref is null or btrim(p_ref) = '' then null
    when p_ref ~* '^https?://' then
      case when p_ref ~ '/storage/v1/object/(public/|sign/|authenticated/)?fichiers/'
        then public.percent_decode(split_part(
          regexp_replace(p_ref, '^.*/storage/v1/object/(public/|sign/|authenticated/)?fichiers/', ''),
          '?', 1))
      end
    else regexp_replace(p_ref, '^/?(fichiers/)?', '')
  end;
$$;


ALTER FUNCTION "public"."storage_object_name"("p_ref" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."storage_object_project_id"("p_name" "text") RETURNS "uuid"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $_$
  select case
    when (storage.foldername(p_name))[2] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then ((storage.foldername(p_name))[2])::uuid
  end;
$_$;


ALTER FUNCTION "public"."storage_object_project_id"("p_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."unreferenced_storage_objects"("p_min_age" interval DEFAULT '1 day'::interval) RETURNS TABLE("name" "text", "created_at" timestamp with time zone, "size" bigint)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select o.name, o.created_at, nullif(o.metadata ->> 'size', '')::bigint
  from storage.objects o
  where o.bucket_id = 'fichiers'
    and greatest(o.created_at, o.updated_at) < now() - p_min_age
    and o.name not in (select r.name from public.referenced_storage_names() as r(name) where r.name is not null)
    and not exists (select 1 from public.storage_purge_queue q where q.path = o.name);
$$;


ALTER FUNCTION "public"."unreferenced_storage_objects"("p_min_age" interval) OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."batiments" (
    "id" "uuid",
    "site_id" "uuid",
    "nom" "text",
    "usage_actuel" "text",
    "historique" "text",
    "project_id" "uuid",
    "created_at" timestamp with time zone,
    "created_by" "uuid",
    "updated_by" "uuid"
);


ALTER TABLE "migration_staging"."batiments" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."doc_to_review" (
    "id" "uuid",
    "created_at" timestamp with time zone,
    "uploaded_by" "uuid",
    "doc_name" "text",
    "doc_link" "text",
    "phase_name" "text",
    "project_id" "uuid",
    "assigned_users" "text"[],
    "review_state" "text",
    "read_only" boolean,
    "is_external_upload" boolean,
    "deadline" "date"
);


ALTER TABLE "migration_staging"."doc_to_review" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."doc_to_review_state" (
    "id" "uuid",
    "doc_to_review_id" "uuid",
    "user_id" "uuid",
    "state" "text",
    "updated_at" timestamp without time zone
);


ALTER TABLE "migration_staging"."doc_to_review_state" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."information_photos" (
    "id" "uuid",
    "informations_site_id" "uuid",
    "informations_batiment_id" "uuid",
    "url" "text",
    "legende" "text",
    "created_by" "uuid",
    "updated_by" "uuid",
    "path" "text"
);


ALTER TABLE "migration_staging"."information_photos" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."informations_batiment" (
    "id" "uuid",
    "batiment_id" "uuid",
    "auteur" "uuid",
    "date" timestamp without time zone,
    "description" "text",
    "theme_id" "uuid",
    "impact" integer,
    "plan_id" "uuid",
    "pos_x" double precision,
    "pos_y" double precision,
    "created_by" "uuid",
    "updated_by" "uuid",
    "ref_num" integer
);


ALTER TABLE "migration_staging"."informations_batiment" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."informations_site" (
    "id" "uuid",
    "site_id" "uuid",
    "auteur" "uuid",
    "date" timestamp without time zone,
    "description" "text",
    "theme_id" "uuid",
    "impact" integer,
    "latitude" double precision,
    "longitude" double precision,
    "created_by" "uuid",
    "updated_by" "uuid",
    "ref_num" integer
);


ALTER TABLE "migration_staging"."informations_site" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."legacy_auth_identities" (
    "provider_id" "text",
    "user_id" "uuid",
    "identity_data" "jsonb",
    "provider" "text",
    "last_sign_in_at" timestamp with time zone,
    "created_at" timestamp with time zone,
    "updated_at" timestamp with time zone,
    "email" "text",
    "id" "uuid"
);


ALTER TABLE "migration_staging"."legacy_auth_identities" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."legacy_auth_users" (
    "instance_id" "uuid",
    "id" "uuid",
    "aud" character varying(255),
    "role" character varying(255),
    "email" character varying(255),
    "encrypted_password" character varying(255),
    "email_confirmed_at" timestamp with time zone,
    "invited_at" timestamp with time zone,
    "confirmation_token" character varying(255),
    "confirmation_sent_at" timestamp with time zone,
    "recovery_token" character varying(255),
    "recovery_sent_at" timestamp with time zone,
    "email_change_token_new" character varying(255),
    "email_change" character varying(255),
    "email_change_sent_at" timestamp with time zone,
    "last_sign_in_at" timestamp with time zone,
    "raw_app_meta_data" "jsonb",
    "raw_user_meta_data" "jsonb",
    "is_super_admin" boolean,
    "created_at" timestamp with time zone,
    "updated_at" timestamp with time zone,
    "phone" "text",
    "phone_confirmed_at" timestamp with time zone,
    "phone_change" "text",
    "phone_change_token" character varying(255),
    "phone_change_sent_at" timestamp with time zone,
    "confirmed_at" timestamp with time zone,
    "email_change_token_current" character varying(255),
    "email_change_confirm_status" smallint,
    "banned_until" timestamp with time zone,
    "reauthentication_token" character varying(255),
    "reauthentication_sent_at" timestamp with time zone,
    "is_sso_user" boolean,
    "deleted_at" timestamp with time zone,
    "is_anonymous" boolean
);


ALTER TABLE "migration_staging"."legacy_auth_users" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."plans_batiment" (
    "id" "uuid",
    "batiment_id" "uuid",
    "nom" "text",
    "image_url" "text",
    "created_by" "uuid",
    "updated_by" "uuid",
    "type" "text",
    "ordre" bigint,
    "image_plan_path" "text"
);


ALTER TABLE "migration_staging"."plans_batiment" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."project_members" (
    "id" "uuid",
    "project_id" "uuid",
    "user_id" "uuid",
    "invitation_email" "text",
    "status" "text",
    "role" "text",
    "project_role" "public"."project_role_enum"
);


ALTER TABLE "migration_staging"."project_members" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."project_themes_batiments" (
    "project_id" "uuid",
    "theme_id" "uuid"
);


ALTER TABLE "migration_staging"."project_themes_batiments" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."project_themes_sites" (
    "project_id" "uuid",
    "theme_id" "uuid"
);


ALTER TABLE "migration_staging"."project_themes_sites" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."projects" (
    "id" "uuid",
    "nom" "text",
    "adresse" "text",
    "annee_construction" "text",
    "description" "text",
    "date_creation" timestamp with time zone,
    "created_by" "uuid",
    "updated_by" "uuid",
    "active" boolean,
    "current_phase_name" "text",
    "latitude" double precision,
    "longitude" double precision
);


ALTER TABLE "migration_staging"."projects" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."releve_field_config" (
    "id" "uuid",
    "project_id" "uuid",
    "key" "text",
    "label" "text",
    "type" "text",
    "options" "jsonb",
    "required" boolean,
    "sort_order" integer,
    "created_at" timestamp with time zone,
    "updated_at" timestamp with time zone
);


ALTER TABLE "migration_staging"."releve_field_config" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."run_ledger" (
    "scope" "text" NOT NULL,
    "table_name" "text" NOT NULL,
    "rows_seen" integer DEFAULT 0 NOT NULL,
    "rows_inserted" integer DEFAULT 0 NOT NULL,
    "rows_skipped" integer DEFAULT 0 NOT NULL,
    "started_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "finished_at" timestamp with time zone
);


ALTER TABLE "migration_staging"."run_ledger" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."sites" (
    "id" "uuid",
    "nom" "text",
    "project_id" "uuid",
    "created_at" timestamp with time zone,
    "created_by" "uuid",
    "updated_by" "uuid"
);


ALTER TABLE "migration_staging"."sites" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."target_before_ids" (
    "scope" "text" NOT NULL,
    "table_name" "text" NOT NULL,
    "id" "uuid" NOT NULL
);


ALTER TABLE "migration_staging"."target_before_ids" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."target_before_keys" (
    "scope" "text" NOT NULL,
    "table_name" "text" NOT NULL,
    "key_json" "jsonb" NOT NULL
);


ALTER TABLE "migration_staging"."target_before_keys" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."themes_batiment" (
    "id" "uuid",
    "nom" "text",
    "is_global" boolean
);


ALTER TABLE "migration_staging"."themes_batiment" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."themes_site" (
    "id" "uuid",
    "nom" "text",
    "is_global" boolean
);


ALTER TABLE "migration_staging"."themes_site" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."user_id_map" (
    "legacy_id" "uuid" NOT NULL,
    "target_id" "uuid" NOT NULL,
    "reason" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "user_id_map_reason_check" CHECK (("reason" = ANY (ARRAY['carried'::"text", 'email_collision'::"text"])))
);


ALTER TABLE "migration_staging"."user_id_map" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."v2_commentaires" (
    "id" "uuid",
    "releve_id" "uuid",
    "texte" "text",
    "auteur_id" "uuid",
    "created_at" timestamp with time zone,
    "updated_at" timestamp with time zone
);


ALTER TABLE "migration_staging"."v2_commentaires" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."v2_photos" (
    "id" "uuid",
    "releve_id" "uuid",
    "url" "text",
    "legende" "text",
    "created_by" "uuid",
    "created_at" timestamp with time zone
);


ALTER TABLE "migration_staging"."v2_photos" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."v2_project_themes" (
    "project_id" "uuid",
    "theme_id" "uuid",
    "cible" "text"
);


ALTER TABLE "migration_staging"."v2_project_themes" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."v2_releves" (
    "id" "uuid",
    "cible_type" "text",
    "project_id" "uuid",
    "site_id" "uuid",
    "batiment_id" "uuid",
    "plan_id" "uuid",
    "auteur_id" "uuid",
    "pos_x" double precision,
    "pos_y" double precision,
    "impact" integer,
    "description" "text",
    "theme_name" "text",
    "created_at" timestamp with time zone,
    "updated_at" timestamp with time zone,
    "document_id" "uuid",
    "metadata" "jsonb",
    "phase_name" "text",
    "details" "jsonb"
);


ALTER TABLE "migration_staging"."v2_releves" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."v2_themes" (
    "id" "uuid",
    "nom" "text",
    "applicable_a" "text",
    "project_id" "uuid"
);


ALTER TABLE "migration_staging"."v2_themes" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."v2_utilisateurs_releves" (
    "releve_id" "uuid",
    "user_id" "uuid",
    "created_at" timestamp with time zone
);


ALTER TABLE "migration_staging"."v2_utilisateurs_releves" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "migration_staging"."zones_plan" (
    "type" "text",
    "titre" "text",
    "points" "jsonb",
    "plan_id" "uuid",
    "created_at" timestamp with time zone,
    "created_by" "uuid",
    "id" "uuid"
);


ALTER TABLE "migration_staging"."zones_plan" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."building_plans" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "building_id" "uuid" NOT NULL,
    "name" "text",
    "image_url" "text",
    "created_by" "uuid",
    "updated_by" "uuid",
    "type" "public"."plan_type",
    "sort_order" bigint,
    "tool" "text" NOT NULL,
    CONSTRAINT "building_plans_tool_check" CHECK (("tool" = ANY (ARRAY['diag'::"text", 'recept'::"text"])))
);


ALTER TABLE "public"."building_plans" OWNER TO "postgres";


COMMENT ON TABLE "public"."building_plans" IS 'Plans des bâtiments';



COMMENT ON COLUMN "public"."building_plans"."id" IS 'Identifiant unique du plan';



COMMENT ON COLUMN "public"."building_plans"."building_id" IS 'Identifiant du bâtiment auquel le plan appartient';



COMMENT ON COLUMN "public"."building_plans"."name" IS 'Nom du plan';



COMMENT ON COLUMN "public"."building_plans"."image_url" IS 'URL de l''image du plan';



CREATE TABLE IF NOT EXISTS "public"."buildings" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "site_id" "uuid",
    "name" "text" NOT NULL,
    "current_use" "text",
    "history" "text",
    "project_id" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"(),
    "created_by" "uuid",
    "updated_by" "uuid",
    CONSTRAINT "buildings_site_needs_project" CHECK ((("site_id" IS NULL) OR ("project_id" IS NOT NULL)))
);


ALTER TABLE "public"."buildings" OWNER TO "postgres";


COMMENT ON TABLE "public"."buildings" IS 'Bâtiment et ses informations';



COMMENT ON COLUMN "public"."buildings"."id" IS 'identifiant unique du bâtiment';



COMMENT ON COLUMN "public"."buildings"."site_id" IS 'identifiant du site auquel appartient le bâtiment';



COMMENT ON COLUMN "public"."buildings"."name" IS 'Nom du bâtiment';



COMMENT ON COLUMN "public"."buildings"."current_use" IS 'Usage actuel du bâtiment';



COMMENT ON COLUMN "public"."buildings"."history" IS 'Historique du bâtiment';



COMMENT ON COLUMN "public"."buildings"."project_id" IS 'Projet auquel appartient le bâtiment';



COMMENT ON COLUMN "public"."buildings"."created_at" IS 'Date de création de l''info en BD';



COMMENT ON COLUMN "public"."buildings"."created_by" IS 'Utilisateur créateur';



COMMENT ON COLUMN "public"."buildings"."updated_by" IS 'Utilisateur modificateur';



CREATE TABLE IF NOT EXISTS "public"."doc_to_review" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "uploaded_by" "uuid" NOT NULL,
    "doc_name" "text" NOT NULL,
    "doc_link" "text" NOT NULL,
    "project_id" "uuid" NOT NULL,
    "review_state" "public"."review_state" DEFAULT 'to_review'::"public"."review_state" NOT NULL,
    "read_only" boolean DEFAULT false NOT NULL,
    "is_external_upload" boolean DEFAULT false,
    "deadline" "date",
    "foreign_contribution_at" timestamp with time zone,
    "phase_code" "text"
);


ALTER TABLE "public"."doc_to_review" OWNER TO "postgres";


COMMENT ON COLUMN "public"."doc_to_review"."foreign_contribution_at" IS 'When someone other than the owner first contributed (review, annotation, comment or photo on an annotation). Set by triggers only; the owner may not delete the document once set.';



COMMENT ON COLUMN "public"."doc_to_review"."phase_code" IS 'Phase of the document: one of its project''s phases (project_phases.phase_code), NULL for none.';



CREATE TABLE IF NOT EXISTS "public"."doc_to_review_state" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "doc_to_review_id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "state" "public"."review_state" NOT NULL,
    "updated_at" timestamp without time zone NOT NULL
);


ALTER TABLE "public"."doc_to_review_state" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."phases" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text",
    "sort_order" real,
    "code" "text" NOT NULL,
    "category" "public"."phase_category",
    CONSTRAINT "phases_code_not_blank" CHECK (("btrim"("code") <> ''::"text"))
);


ALTER TABLE "public"."phases" OWNER TO "postgres";


COMMENT ON COLUMN "public"."phases"."code" IS 'Key of the phase, referenced by records, documents, projects and project phases. Never changes: it is also in storage paths.';



COMMENT ON COLUMN "public"."phases"."category" IS 'Group of the phase in the project form; NULL for NO_PHASE. Replaces the French label in phases.type.';



CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "email" "text" NOT NULL,
    "updated_at" timestamp with time zone,
    "enterprise" "text",
    "first_name" "text",
    "job_role" "text",
    "last_name" "text",
    "kutx_role" "text" DEFAULT 'kutx_user'::"text",
    "preferences" "jsonb" DEFAULT '{}'::"jsonb",
    "deactivated_at" timestamp with time zone,
    CONSTRAINT "check_valid_kutx_role" CHECK (("kutx_role" = ANY (ARRAY['kutx_user'::"text", 'kutx_creator'::"text", 'kutx_super_admin'::"text"])))
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


COMMENT ON COLUMN "public"."profiles"."deactivated_at" IS 'Set by deactivate-account: the account is banned and anonymised; its work stays, shown as "Compte supprimé".';



CREATE TABLE IF NOT EXISTS "public"."project_contractors" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "name" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "project_contractors_name_check" CHECK (("btrim"("name") <> ''::"text"))
);


ALTER TABLE "public"."project_contractors" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."project_lots" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "number" integer NOT NULL,
    "label" "text",
    "contractor_id" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "project_lots_number_check" CHECK (("number" > 0))
);


ALTER TABLE "public"."project_lots" OWNER TO "postgres";


COMMENT ON COLUMN "public"."project_lots"."number" IS 'The N of "Lot N". Assigned by the client as max(number)+1 per project; gaps left by a deletion are kept.';



COMMENT ON COLUMN "public"."project_lots"."label" IS 'Free title of the lot (e.g. "Gros oeuvre"), shown after the number when filled in.';



COMMENT ON COLUMN "public"."project_lots"."contractor_id" IS 'The contractor in charge of the lot, if any. A lot has at most one contractor.';



CREATE TABLE IF NOT EXISTS "public"."project_members" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "user_id" "uuid",
    "invitation_email" "text" NOT NULL,
    "status" "public"."membership_status" DEFAULT 'pending'::"public"."membership_status" NOT NULL,
    "project_role" "public"."project_role_enum" DEFAULT 'project_user'::"public"."project_role_enum",
    "invitation_token_hash" "text",
    "invitation_expires_at" timestamp with time zone,
    "job_title" "text"
);


ALTER TABLE "public"."project_members" OWNER TO "postgres";


COMMENT ON COLUMN "public"."project_members"."job_title" IS 'The member''s job title on this project ("Architecte", "BET Fluides"…), free text, for display only: it carries no privilege (project_role does).';



CREATE TABLE IF NOT EXISTS "public"."project_phases" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "sort_order" integer DEFAULT 0 NOT NULL,
    "phase_id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "phase_code" "text" NOT NULL
);


ALTER TABLE "public"."project_phases" OWNER TO "postgres";


COMMENT ON COLUMN "public"."project_phases"."phase_code" IS 'Code of phase_id (phases.code), set by a trigger: the key the project''s records, documents and active phase reference.';



CREATE TABLE IF NOT EXISTS "public"."projects" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "address" "text",
    "construction_year" "text",
    "description" "text",
    "created_at" timestamp with time zone DEFAULT "now"(),
    "created_by" "uuid",
    "updated_by" "uuid",
    "active" boolean DEFAULT true NOT NULL,
    "latitude" double precision,
    "longitude" double precision,
    "short_id" "text" DEFAULT "public"."generate_short_id"('p'::"text") NOT NULL,
    "current_phase_code" "text",
    CONSTRAINT "projects_short_id_format_check" CHECK (("short_id" ~ '^p[0-9]{7}$'::"text"))
);


ALTER TABLE "public"."projects" OWNER TO "postgres";


COMMENT ON TABLE "public"."projects" IS 'Les projets';



COMMENT ON COLUMN "public"."projects"."id" IS 'Identifiant unique du projet';



COMMENT ON COLUMN "public"."projects"."name" IS 'Nom du projet';



COMMENT ON COLUMN "public"."projects"."address" IS 'Adresse du projet';



COMMENT ON COLUMN "public"."projects"."construction_year" IS 'Année de construction du projet';



COMMENT ON COLUMN "public"."projects"."description" IS 'Description du projet';



COMMENT ON COLUMN "public"."projects"."created_at" IS 'Date de création du projet';



COMMENT ON COLUMN "public"."projects"."current_phase_code" IS 'Active phase of the project: one of its phases (project_phases.phase_code), NULL for none.';



CREATE TABLE IF NOT EXISTS "public"."record_field_config" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "key" "text" NOT NULL,
    "label" "text" NOT NULL,
    "type" "text" NOT NULL,
    "options" "jsonb",
    "required" boolean DEFAULT false NOT NULL,
    "sort_order" integer DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    "tool" "text",
    "superseded" boolean DEFAULT false NOT NULL,
    "default_value" "jsonb",
    CONSTRAINT "record_field_config_default_value_check" CHECK ((("default_value" IS NULL) OR
CASE "type"
    WHEN 'number'::"text" THEN ("jsonb_typeof"("default_value") = 'number'::"text")
    WHEN 'boolean'::"text" THEN ("jsonb_typeof"("default_value") = 'boolean'::"text")
    WHEN 'date'::"text" THEN (("jsonb_typeof"("default_value") = 'string'::"text") AND (("default_value" #>> '{}'::"text"[]) ~ '^\d{4}-\d{2}-\d{2}$'::"text"))
    ELSE ("jsonb_typeof"("default_value") = 'string'::"text")
END)),
    CONSTRAINT "record_field_config_tool_check" CHECK ((("tool" IS NULL) OR ("tool" = ANY (ARRAY['diag'::"text", 'recept'::"text", 'doc'::"text"])))),
    CONSTRAINT "record_field_config_type_check" CHECK (("type" = ANY (ARRAY['text'::"text", 'number'::"text", 'boolean'::"text", 'select'::"text", 'date'::"text"])))
);


ALTER TABLE "public"."record_field_config" OWNER TO "postgres";


COMMENT ON COLUMN "public"."record_field_config"."superseded" IS 'True for a legacy field replaced by a typed column (the snag lifecycle in v2_record_snags). Kept so the values already saved in v2_records.details stay identifiable, but never offered as a field.';



COMMENT ON COLUMN "public"."record_field_config"."default_value" IS 'Value prefilled in v2_records.details[key] when a record is created; NULL = no default. JSON type follows `type` (number, boolean, string; date as YYYY-MM-DD). A select default being one of `options` is checked by the admin screen, not here.';



CREATE TABLE IF NOT EXISTS "public"."record_themes" (
    "record_id" "uuid" NOT NULL,
    "project_id" "uuid" NOT NULL,
    "theme_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."record_themes" OWNER TO "postgres";


COMMENT ON TABLE "public"."record_themes" IS 'Themes of a record: zero, one or several of its project''s themes (project_themes).';



CREATE TABLE IF NOT EXISTS "public"."sites" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "project_id" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"(),
    "created_by" "uuid",
    "updated_by" "uuid"
);


ALTER TABLE "public"."sites" OWNER TO "postgres";


COMMENT ON TABLE "public"."sites" IS 'Les adresses où se situent les bâtiments';



COMMENT ON COLUMN "public"."sites"."id" IS 'Identifiant du site';



COMMENT ON COLUMN "public"."sites"."name" IS 'Nom du site';



COMMENT ON COLUMN "public"."sites"."project_id" IS 'Identifiant du projet rataché au site';



CREATE TABLE IF NOT EXISTS "public"."storage_purge_queue" (
    "path" "text" NOT NULL,
    "queued_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."storage_purge_queue" OWNER TO "postgres";


COMMENT ON TABLE "public"."storage_purge_queue" IS 'Paths of bucket fichiers left behind by a deleted row; purged by the Edge Function purge-storage.';



CREATE TABLE IF NOT EXISTS "public"."theme_templates" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "name_key" "text" GENERATED ALWAYS AS ("public"."theme_name_key"("name")) STORED,
    "scopes" "public"."theme_scope"[] DEFAULT '{}'::"public"."theme_scope"[] NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "theme_templates_name_key_present" CHECK (("name_key" <> ''::"text")),
    CONSTRAINT "theme_templates_name_trimmed" CHECK (("name" = "btrim"("name")))
);


ALTER TABLE "public"."theme_templates" OWNER TO "postgres";


COMMENT ON TABLE "public"."theme_templates" IS 'KutX theme templates, copied into a project (project_themes) with no link back. Written by super admins.';



COMMENT ON COLUMN "public"."theme_templates"."scopes" IS 'Where a copy is offered by default: an empty list means everywhere.';



CREATE TABLE IF NOT EXISTS "public"."v2_comments" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "record_id" "uuid" NOT NULL,
    "text" "text" NOT NULL,
    "author_id" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"()
);


ALTER TABLE "public"."v2_comments" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."v2_photos" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "record_id" "uuid" NOT NULL,
    "url" "text" NOT NULL,
    "caption" "text",
    "created_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"()
);


ALTER TABLE "public"."v2_photos" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."v2_record_scope_counters" (
    "project_id" "uuid" NOT NULL,
    "scope_key" "text" NOT NULL,
    "last_number" integer DEFAULT 0 NOT NULL
);


ALTER TABLE "public"."v2_record_scope_counters" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."v2_record_snags" (
    "record_id" "uuid" NOT NULL,
    "status" "text" DEFAULT 'raised'::"text" NOT NULL,
    "contractor" "text",
    "due_date" "date",
    "lifted_at" timestamp with time zone,
    "validated_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "target_type" "text" DEFAULT 'building_snag'::"text" NOT NULL,
    "lot_id" "uuid",
    CONSTRAINT "v2_record_snags_status_check" CHECK (("status" = ANY (ARRAY['raised'::"text", 'declared_lifted'::"text", 'lifted'::"text", 'rejected'::"text"]))),
    CONSTRAINT "v2_record_snags_target_type_check" CHECK (("target_type" = 'building_snag'::"text"))
);


ALTER TABLE "public"."v2_record_snags" OWNER TO "postgres";


COMMENT ON TABLE "public"."v2_record_snags" IS 'Reception ("réserve") lifecycle for a v2_records row with target_type = ''building_snag''. One row per snag, cascade-deleted with its parent record.';



COMMENT ON COLUMN "public"."v2_record_snags"."status" IS 'raised: newly raised, not yet addressed. declared_lifted: the contractor declares it lifted. lifted: lifting confirmed by the maîtrise d''œuvre (or, before this migration, the maîtrise d''ouvrage - the source data distinguished the two but this column does not, see this migration''s header). rejected: lifting declared but rejected - not observed in the backfilled data, available for new snags.';



COMMENT ON COLUMN "public"."v2_record_snags"."contractor" IS 'Free-text responsible contractor, kept for projects without lots (project_lots) and for snags without a lot. Backfilled from details->>''lot_entreprise''. When lot_id is set, the lot''s contractor takes precedence.';



COMMENT ON COLUMN "public"."v2_record_snags"."lot_id" IS 'The lot of the snag; its contractor is the lot''s current one. When set, the free-text contractor column is no longer written.';



CREATE TABLE IF NOT EXISTS "public"."v2_record_users" (
    "record_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"()
);


ALTER TABLE "public"."v2_record_users" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."v2_records" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "target_type" "text" NOT NULL,
    "project_id" "uuid",
    "site_id" "uuid",
    "building_id" "uuid",
    "plan_id" "uuid",
    "author_id" "uuid",
    "pos_x" double precision,
    "pos_y" double precision,
    "impact" integer,
    "description" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    "document_id" "uuid",
    "metadata" "jsonb" DEFAULT '{}'::"jsonb",
    "details" "jsonb" DEFAULT '{}'::"jsonb",
    "short_id" "text" DEFAULT "public"."generate_short_id"('r'::"text") NOT NULL,
    "scope_number" integer,
    "observed_at" timestamp with time zone DEFAULT "now"(),
    "phase_code" "text",
    CONSTRAINT "v2_records_plan_needs_building" CHECK ((("plan_id" IS NULL) OR ("building_id" IS NOT NULL))),
    CONSTRAINT "v2_records_project_id_present" CHECK (("project_id" IS NOT NULL)),
    CONSTRAINT "v2_records_scope_number_positive_check" CHECK ((("scope_number" IS NULL) OR ("scope_number" > 0))),
    CONSTRAINT "v2_records_short_id_format_check" CHECK (("short_id" ~ '^r[0-9]{7}$'::"text")),
    CONSTRAINT "v2_records_target_type_check" CHECK (("target_type" = ANY (ARRAY['site'::"text", 'building'::"text", 'document'::"text", 'building_snag'::"text"])))
);


ALTER TABLE "public"."v2_records" OWNER TO "postgres";


COMMENT ON COLUMN "public"."v2_records"."observed_at" IS 'When the point was observed on site, set by the device at capture time and editable (day only) for reception on desktop. created_at stays the technical date. Tools that do not set it get now() from the default.';



COMMENT ON COLUMN "public"."v2_records"."phase_code" IS 'Phase the record was captured in: one of its project''s phases (project_phases.phase_code), NULL if unknown.';



CREATE TABLE IF NOT EXISTS "public"."zones_plan" (
    "type" "public"."zone_shape" DEFAULT 'poly'::"public"."zone_shape" NOT NULL,
    "title" "text" NOT NULL,
    "points" "jsonb" NOT NULL,
    "plan_id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "created_by" "uuid",
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL
);


ALTER TABLE "public"."zones_plan" OWNER TO "postgres";


COMMENT ON TABLE "public"."zones_plan" IS 'Liste des zones des plans';



ALTER TABLE ONLY "migration_staging"."run_ledger"
    ADD CONSTRAINT "run_ledger_pkey" PRIMARY KEY ("scope", "table_name");



ALTER TABLE ONLY "migration_staging"."target_before_ids"
    ADD CONSTRAINT "target_before_ids_pkey" PRIMARY KEY ("scope", "table_name", "id");



ALTER TABLE ONLY "migration_staging"."target_before_keys"
    ADD CONSTRAINT "target_before_keys_pkey" PRIMARY KEY ("scope", "table_name", "key_json");



ALTER TABLE ONLY "migration_staging"."user_id_map"
    ADD CONSTRAINT "user_id_map_pkey" PRIMARY KEY ("legacy_id");



ALTER TABLE ONLY "public"."building_plans"
    ADD CONSTRAINT "building_plans_id_building_id_key" UNIQUE ("id", "building_id");



ALTER TABLE ONLY "public"."building_plans"
    ADD CONSTRAINT "building_plans_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."buildings"
    ADD CONSTRAINT "buildings_id_project_id_key" UNIQUE ("id", "project_id");



ALTER TABLE ONLY "public"."buildings"
    ADD CONSTRAINT "buildings_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doc_to_review"
    ADD CONSTRAINT "doc_to_review_id_project_id_key" UNIQUE ("id", "project_id");



ALTER TABLE ONLY "public"."doc_to_review"
    ADD CONSTRAINT "doc_to_review_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."doc_to_review_state"
    ADD CONSTRAINT "doc_to_review_state_document_user_key" UNIQUE ("doc_to_review_id", "user_id");



ALTER TABLE ONLY "public"."doc_to_review_state"
    ADD CONSTRAINT "doc_to_review_state_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."phases"
    ADD CONSTRAINT "phases_code_key" UNIQUE ("code");



ALTER TABLE ONLY "public"."phases"
    ADD CONSTRAINT "phases_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."project_contractors"
    ADD CONSTRAINT "project_contractors_id_project_id_key" UNIQUE ("id", "project_id");



ALTER TABLE ONLY "public"."project_contractors"
    ADD CONSTRAINT "project_contractors_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."project_contractors"
    ADD CONSTRAINT "project_contractors_project_id_name_key" UNIQUE ("project_id", "name");



ALTER TABLE ONLY "public"."project_lots"
    ADD CONSTRAINT "project_lots_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."project_lots"
    ADD CONSTRAINT "project_lots_project_id_number_key" UNIQUE ("project_id", "number");



ALTER TABLE ONLY "public"."project_members"
    ADD CONSTRAINT "project_members_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."project_phases"
    ADD CONSTRAINT "project_phases_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."project_phases"
    ADD CONSTRAINT "project_phases_project_id_phase_code_key" UNIQUE ("project_id", "phase_code");



ALTER TABLE ONLY "public"."project_phases"
    ADD CONSTRAINT "project_phases_project_id_phase_id_key" UNIQUE ("project_id", "phase_id");



ALTER TABLE ONLY "public"."project_phases"
    ADD CONSTRAINT "project_phases_project_id_sort_order_key" UNIQUE ("project_id", "sort_order");



ALTER TABLE ONLY "public"."project_themes"
    ADD CONSTRAINT "project_themes_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."project_themes"
    ADD CONSTRAINT "project_themes_project_id_id_key" UNIQUE ("project_id", "id");



ALTER TABLE ONLY "public"."project_themes"
    ADD CONSTRAINT "project_themes_project_id_name_key_key" UNIQUE ("project_id", "name_key");



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_short_id_key" UNIQUE ("short_id");



ALTER TABLE ONLY "public"."record_field_config"
    ADD CONSTRAINT "record_field_config_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."record_field_config"
    ADD CONSTRAINT "record_field_config_project_id_key_key" UNIQUE ("project_id", "key");



ALTER TABLE ONLY "public"."record_themes"
    ADD CONSTRAINT "record_themes_pkey" PRIMARY KEY ("record_id", "theme_id");



ALTER TABLE ONLY "public"."sites"
    ADD CONSTRAINT "sites_id_project_id_key" UNIQUE ("id", "project_id");



ALTER TABLE ONLY "public"."sites"
    ADD CONSTRAINT "sites_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."storage_purge_queue"
    ADD CONSTRAINT "storage_purge_queue_pkey" PRIMARY KEY ("path");



ALTER TABLE ONLY "public"."theme_templates"
    ADD CONSTRAINT "theme_templates_name_key_key" UNIQUE ("name_key");



ALTER TABLE ONLY "public"."theme_templates"
    ADD CONSTRAINT "theme_templates_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."project_members"
    ADD CONSTRAINT "unique_invitation_per_project" UNIQUE ("project_id", "invitation_email");



ALTER TABLE ONLY "public"."project_members"
    ADD CONSTRAINT "unique_project_user" UNIQUE ("project_id", "user_id");



ALTER TABLE ONLY "public"."v2_comments"
    ADD CONSTRAINT "v2_comments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."v2_photos"
    ADD CONSTRAINT "v2_photos_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."v2_record_scope_counters"
    ADD CONSTRAINT "v2_record_scope_counters_pkey" PRIMARY KEY ("project_id", "scope_key");



ALTER TABLE ONLY "public"."v2_record_snags"
    ADD CONSTRAINT "v2_record_snags_pkey" PRIMARY KEY ("record_id");



ALTER TABLE ONLY "public"."v2_record_users"
    ADD CONSTRAINT "v2_record_users_pkey" PRIMARY KEY ("record_id", "user_id");



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_id_project_id_key" UNIQUE ("id", "project_id");



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_id_target_type_key" UNIQUE ("id", "target_type");



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_short_id_key" UNIQUE ("short_id");



ALTER TABLE ONLY "public"."zones_plan"
    ADD CONSTRAINT "zones_plan_pkey" PRIMARY KEY ("id");



CREATE INDEX "doc_to_review_project_id_phase_code_idx" ON "public"."doc_to_review" USING "btree" ("project_id", "phase_code");



CREATE INDEX "idx_phases_project" ON "public"."project_phases" USING "btree" ("project_id", "sort_order");



CREATE INDEX "idx_project_members_email" ON "public"."project_members" USING "btree" ("invitation_email");



CREATE INDEX "idx_project_members_user_id" ON "public"."project_members" USING "btree" ("user_id");



CREATE INDEX "idx_v2_records_project_id" ON "public"."v2_records" USING "btree" ("project_id");



CREATE INDEX "project_lots_contractor_id_idx" ON "public"."project_lots" USING "btree" ("contractor_id");



CREATE UNIQUE INDEX "project_members_invitation_token_hash_key" ON "public"."project_members" USING "btree" ("invitation_token_hash") WHERE ("invitation_token_hash" IS NOT NULL);



CREATE INDEX "project_phases_project_id_idx" ON "public"."project_phases" USING "btree" ("project_id");



CREATE INDEX "record_themes_project_id_theme_id_idx" ON "public"."record_themes" USING "btree" ("project_id", "theme_id");



CREATE INDEX "v2_record_snags_lot_id_idx" ON "public"."v2_record_snags" USING "btree" ("lot_id");



CREATE INDEX "v2_records_project_id_phase_code_idx" ON "public"."v2_records" USING "btree" ("project_id", "phase_code");



CREATE UNIQUE INDEX "v2_records_scope_number_key" ON "public"."v2_records" USING "btree" ("project_id", "public"."record_scope_key"("target_type", "document_id"), "scope_number");



CREATE INDEX "v2_releves_projet_id_idx" ON "public"."v2_records" USING "btree" ("project_id");



CREATE OR REPLACE TRIGGER "default_document_read_only" BEFORE INSERT OR UPDATE ON "public"."doc_to_review" FOR EACH ROW EXECUTE FUNCTION "public"."default_document_read_only"();



CREATE OR REPLACE TRIGGER "default_record_phase_code" BEFORE INSERT OR UPDATE OF "phase_code" ON "public"."v2_records" FOR EACH ROW EXECUTE FUNCTION "public"."default_record_phase_code"();



CREATE OR REPLACE TRIGGER "enforce_owner_building_plans" BEFORE INSERT OR UPDATE ON "public"."building_plans" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_owner_column"('created_by');



CREATE OR REPLACE TRIGGER "enforce_owner_buildings" BEFORE INSERT OR UPDATE ON "public"."buildings" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_owner_column"('created_by');



CREATE OR REPLACE TRIGGER "enforce_owner_doc_to_review" BEFORE INSERT OR UPDATE ON "public"."doc_to_review" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_owner_column"('uploaded_by');



CREATE OR REPLACE TRIGGER "enforce_owner_project_themes" BEFORE INSERT ON "public"."project_themes" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_owner_column"('created_by');



CREATE OR REPLACE TRIGGER "enforce_owner_projects" BEFORE INSERT OR UPDATE ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_owner_column"('created_by');



CREATE OR REPLACE TRIGGER "enforce_owner_sites" BEFORE INSERT OR UPDATE ON "public"."sites" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_owner_column"('created_by');



CREATE OR REPLACE TRIGGER "enforce_owner_v2_comments" BEFORE INSERT OR UPDATE ON "public"."v2_comments" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_owner_column"('author_id');



CREATE OR REPLACE TRIGGER "enforce_owner_v2_photos" BEFORE INSERT OR UPDATE ON "public"."v2_photos" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_owner_column"('created_by');



CREATE OR REPLACE TRIGGER "enforce_owner_v2_records" BEFORE INSERT OR UPDATE ON "public"."v2_records" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_owner_column"('author_id');



CREATE OR REPLACE TRIGGER "enforce_owner_zones_plan" BEFORE INSERT OR UPDATE ON "public"."zones_plan" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_owner_column"('created_by');



CREATE OR REPLACE TRIGGER "enforce_record_references" BEFORE INSERT OR UPDATE ON "public"."v2_records" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_record_references"();



CREATE OR REPLACE TRIGGER "enforce_record_update_rights" BEFORE UPDATE ON "public"."v2_records" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_record_update_rights"();



CREATE OR REPLACE TRIGGER "keep_in_project" BEFORE UPDATE ON "public"."building_plans" FOR EACH ROW EXECUTE FUNCTION "public"."keep_in_project"();



CREATE OR REPLACE TRIGGER "keep_in_project" BEFORE INSERT OR UPDATE ON "public"."buildings" FOR EACH ROW EXECUTE FUNCTION "public"."keep_in_project"();



CREATE OR REPLACE TRIGGER "keep_in_project" BEFORE UPDATE ON "public"."doc_to_review" FOR EACH ROW EXECUTE FUNCTION "public"."keep_in_project"();



CREATE OR REPLACE TRIGGER "keep_in_project" BEFORE UPDATE ON "public"."sites" FOR EACH ROW EXECUTE FUNCTION "public"."keep_in_project"();



CREATE OR REPLACE TRIGGER "on_project_created" AFTER INSERT ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "public"."handle_new_project"();



CREATE OR REPLACE TRIGGER "pin_review_state" BEFORE UPDATE ON "public"."doc_to_review_state" FOR EACH ROW EXECUTE FUNCTION "public"."pin_review_state"();



CREATE OR REPLACE TRIGGER "protect_foreign_contribution_at" BEFORE INSERT OR UPDATE ON "public"."doc_to_review" FOR EACH ROW EXECUTE FUNCTION "public"."protect_foreign_contribution_at"();



CREATE OR REPLACE TRIGGER "queue_storage_purge" AFTER DELETE OR UPDATE OF "image_url" ON "public"."building_plans" FOR EACH ROW EXECUTE FUNCTION "public"."queue_storage_purge"('image_url');



CREATE OR REPLACE TRIGGER "queue_storage_purge" AFTER DELETE OR UPDATE OF "doc_link" ON "public"."doc_to_review" FOR EACH ROW EXECUTE FUNCTION "public"."queue_storage_purge"('doc_link');



CREATE OR REPLACE TRIGGER "queue_storage_purge" AFTER DELETE OR UPDATE OF "url" ON "public"."v2_photos" FOR EACH ROW EXECUTE FUNCTION "public"."queue_storage_purge"('url');



CREATE OR REPLACE TRIGGER "queue_storage_purge" AFTER DELETE OR UPDATE OF "metadata" ON "public"."v2_records" FOR EACH ROW EXECUTE FUNCTION "public"."queue_storage_purge"('screenshot');



CREATE OR REPLACE TRIGGER "require_accepted_member" BEFORE INSERT ON "public"."doc_to_review_state" FOR EACH ROW EXECUTE FUNCTION "public"."require_accepted_member"();



CREATE OR REPLACE TRIGGER "require_accepted_member" BEFORE INSERT OR UPDATE OF "user_id" ON "public"."v2_record_users" FOR EACH ROW EXECUTE FUNCTION "public"."require_accepted_member"();



CREATE OR REPLACE TRIGGER "reset_document_review_state" AFTER INSERT OR DELETE ON "public"."record_themes" FOR EACH ROW EXECUTE FUNCTION "public"."reset_document_review_state_on_record_themes"();



CREATE OR REPLACE TRIGGER "reset_document_review_state_on_insert_or_delete" AFTER INSERT OR DELETE ON "public"."v2_records" FOR EACH ROW EXECUTE FUNCTION "public"."reset_document_review_state"();



CREATE OR REPLACE TRIGGER "reset_document_review_state_on_update" AFTER UPDATE ON "public"."v2_records" FOR EACH ROW WHEN (("old".* IS DISTINCT FROM "new".*)) EXECUTE FUNCTION "public"."reset_document_review_state"();



CREATE OR REPLACE TRIGGER "set_project_phase_code" BEFORE INSERT OR UPDATE OF "phase_id", "phase_code" ON "public"."project_phases" FOR EACH ROW EXECUTE FUNCTION "public"."set_project_phase_code"();



CREATE OR REPLACE TRIGGER "set_updated_by_building_plans" BEFORE UPDATE ON "public"."building_plans" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_by"();



CREATE OR REPLACE TRIGGER "set_updated_by_buildings" BEFORE UPDATE ON "public"."buildings" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_by"();



CREATE OR REPLACE TRIGGER "set_updated_by_projects" BEFORE UPDATE ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_by"();



CREATE OR REPLACE TRIGGER "set_updated_by_sites" BEFORE UPDATE ON "public"."sites" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_by"();



CREATE OR REPLACE TRIGGER "stamp_document_contribution" AFTER INSERT OR UPDATE OF "state" ON "public"."doc_to_review_state" FOR EACH ROW EXECUTE FUNCTION "public"."stamp_document_contribution"();



CREATE OR REPLACE TRIGGER "stamp_document_contribution" AFTER INSERT ON "public"."v2_comments" FOR EACH ROW EXECUTE FUNCTION "public"."stamp_document_contribution"();



CREATE OR REPLACE TRIGGER "stamp_document_contribution" AFTER INSERT ON "public"."v2_photos" FOR EACH ROW EXECUTE FUNCTION "public"."stamp_document_contribution"();



CREATE OR REPLACE TRIGGER "stamp_document_contribution" AFTER INSERT ON "public"."v2_records" FOR EACH ROW WHEN (("new"."document_id" IS NOT NULL)) EXECUTE FUNCTION "public"."stamp_document_contribution"();



CREATE OR REPLACE TRIGGER "trigger_preserve_record_scope_number" BEFORE UPDATE ON "public"."v2_records" FOR EACH ROW EXECUTE FUNCTION "public"."preserve_record_scope_number"();



CREATE OR REPLACE TRIGGER "trigger_set_record_scope_number" BEFORE INSERT ON "public"."v2_records" FOR EACH ROW EXECUTE FUNCTION "public"."set_record_scope_number"();



CREATE OR REPLACE TRIGGER "v2_record_snags_check_lot_project" BEFORE INSERT OR UPDATE OF "lot_id" ON "public"."v2_record_snags" FOR EACH ROW EXECUTE FUNCTION "public"."check_snag_lot_project"();



ALTER TABLE ONLY "public"."building_plans"
    ADD CONSTRAINT "building_plans_building_id_fkey" FOREIGN KEY ("building_id") REFERENCES "public"."buildings"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."buildings"
    ADD CONSTRAINT "buildings_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."buildings"
    ADD CONSTRAINT "buildings_site_in_project_fkey" FOREIGN KEY ("site_id", "project_id") REFERENCES "public"."sites"("id", "project_id") ON DELETE CASCADE DEFERRABLE;



ALTER TABLE ONLY "public"."doc_to_review"
    ADD CONSTRAINT "doc_to_review_phase_code_fkey" FOREIGN KEY ("phase_code") REFERENCES "public"."phases"("code") ON UPDATE RESTRICT ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."doc_to_review"
    ADD CONSTRAINT "doc_to_review_phase_in_project_fkey" FOREIGN KEY ("project_id", "phase_code") REFERENCES "public"."project_phases"("project_id", "phase_code");



ALTER TABLE ONLY "public"."doc_to_review"
    ADD CONSTRAINT "doc_to_review_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doc_to_review_state"
    ADD CONSTRAINT "doc_to_review_state_doc_to_review_id_fkey" FOREIGN KEY ("doc_to_review_id") REFERENCES "public"."doc_to_review"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doc_to_review_state"
    ADD CONSTRAINT "doc_to_review_state_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."doc_to_review"
    ADD CONSTRAINT "doc_to_review_uploaded_by_fkey" FOREIGN KEY ("uploaded_by") REFERENCES "auth"."users"("id") ON UPDATE CASCADE ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."project_contractors"
    ADD CONSTRAINT "project_contractors_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."project_lots"
    ADD CONSTRAINT "project_lots_contractor_fk" FOREIGN KEY ("contractor_id", "project_id") REFERENCES "public"."project_contractors"("id", "project_id") ON DELETE SET NULL ("contractor_id");



ALTER TABLE ONLY "public"."project_lots"
    ADD CONSTRAINT "project_lots_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."project_members"
    ADD CONSTRAINT "project_members_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."project_members"
    ADD CONSTRAINT "project_members_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."project_phases"
    ADD CONSTRAINT "project_phases_phase_code_fkey" FOREIGN KEY ("phase_code") REFERENCES "public"."phases"("code") ON UPDATE RESTRICT ON DELETE CASCADE;



ALTER TABLE ONLY "public"."project_phases"
    ADD CONSTRAINT "project_phases_phase_id_fkey" FOREIGN KEY ("phase_id") REFERENCES "public"."phases"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."project_phases"
    ADD CONSTRAINT "project_phases_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."project_themes"
    ADD CONSTRAINT "project_themes_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."project_themes"
    ADD CONSTRAINT "project_themes_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON UPDATE CASCADE ON DELETE SET NULL;



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_current_phase_code_fkey" FOREIGN KEY ("current_phase_code") REFERENCES "public"."phases"("code") ON UPDATE RESTRICT ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_current_phase_in_project_fkey" FOREIGN KEY ("id", "current_phase_code") REFERENCES "public"."project_phases"("project_id", "phase_code") ON DELETE SET NULL ("current_phase_code");



ALTER TABLE ONLY "public"."record_field_config"
    ADD CONSTRAINT "record_field_config_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."record_themes"
    ADD CONSTRAINT "record_themes_record_in_project_fkey" FOREIGN KEY ("record_id", "project_id") REFERENCES "public"."v2_records"("id", "project_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."record_themes"
    ADD CONSTRAINT "record_themes_theme_in_project_fkey" FOREIGN KEY ("project_id", "theme_id") REFERENCES "public"."project_themes"("project_id", "id");



ALTER TABLE ONLY "public"."sites"
    ADD CONSTRAINT "sites_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."v2_comments"
    ADD CONSTRAINT "v2_comments_author_id_fkey" FOREIGN KEY ("author_id") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "public"."v2_comments"
    ADD CONSTRAINT "v2_comments_record_id_fkey" FOREIGN KEY ("record_id") REFERENCES "public"."v2_records"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."v2_photos"
    ADD CONSTRAINT "v2_photos_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "public"."v2_photos"
    ADD CONSTRAINT "v2_photos_record_id_fkey" FOREIGN KEY ("record_id") REFERENCES "public"."v2_records"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."v2_record_scope_counters"
    ADD CONSTRAINT "v2_record_scope_counters_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."v2_record_snags"
    ADD CONSTRAINT "v2_record_snags_lot_id_fkey" FOREIGN KEY ("lot_id") REFERENCES "public"."project_lots"("id");



ALTER TABLE ONLY "public"."v2_record_snags"
    ADD CONSTRAINT "v2_record_snags_record_fk" FOREIGN KEY ("record_id", "target_type") REFERENCES "public"."v2_records"("id", "target_type") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."v2_record_snags"
    ADD CONSTRAINT "v2_record_snags_validated_by_fkey" FOREIGN KEY ("validated_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."v2_record_users"
    ADD CONSTRAINT "v2_record_users_record_id_fkey" FOREIGN KEY ("record_id") REFERENCES "public"."v2_records"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."v2_record_users"
    ADD CONSTRAINT "v2_record_users_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_author_id_fkey" FOREIGN KEY ("author_id") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_building_in_project_fkey" FOREIGN KEY ("building_id", "project_id") REFERENCES "public"."buildings"("id", "project_id") ON DELETE CASCADE DEFERRABLE;



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_document_in_project_fkey" FOREIGN KEY ("document_id", "project_id") REFERENCES "public"."doc_to_review"("id", "project_id") ON DELETE CASCADE DEFERRABLE;



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_phase_code_fkey" FOREIGN KEY ("phase_code") REFERENCES "public"."phases"("code") ON UPDATE RESTRICT ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_phase_in_project_fkey" FOREIGN KEY ("project_id", "phase_code") REFERENCES "public"."project_phases"("project_id", "phase_code");



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_plan_on_building_fkey" FOREIGN KEY ("plan_id", "building_id") REFERENCES "public"."building_plans"("id", "building_id") ON DELETE CASCADE DEFERRABLE;



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."v2_records"
    ADD CONSTRAINT "v2_records_site_in_project_fkey" FOREIGN KEY ("site_id", "project_id") REFERENCES "public"."sites"("id", "project_id") ON DELETE CASCADE DEFERRABLE;



ALTER TABLE ONLY "public"."zones_plan"
    ADD CONSTRAINT "zones_plans_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."zones_plan"
    ADD CONSTRAINT "zones_plans_plan_id_fkey" FOREIGN KEY ("plan_id") REFERENCES "public"."building_plans"("id") ON UPDATE CASCADE ON DELETE CASCADE;



CREATE POLICY "Buildings - Create by project_admin or kutx_super_admin" ON "public"."buildings" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("buildings"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Buildings - Delete by project_admin or kutx_super_admin" ON "public"."buildings" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("buildings"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Buildings - Read by project members or kutx_super_admin" ON "public"."buildings" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("buildings"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Buildings - Update by project_admin, owner or kutx_super_admin" ON "public"."buildings" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("buildings"."project_id") AS "get_my_project_role") = 'project_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"("buildings"."project_id") AS "get_my_project_role") IS NOT NULL)))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("buildings"."project_id") AS "get_my_project_role") = 'project_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"("buildings"."project_id") AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Comments - Create by project members or kutx_super_admin" ON "public"."v2_comments" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_comments"."record_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Comments - Delete by author or kutx_super_admin" ON "public"."v2_comments" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (("author_id" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_comments"."record_id"))) AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Comments - Read by project members or kutx_super_admin" ON "public"."v2_comments" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_comments"."record_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Comments - Update by author or kutx_super_admin" ON "public"."v2_comments" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (("author_id" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_comments"."record_id"))) AS "get_my_project_role") IS NOT NULL)))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (("author_id" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_comments"."record_id"))) AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Documents - Create by project members or kutx_super_admin" ON "public"."doc_to_review" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("doc_to_review"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Documents - Delete by project_admin, uncontributed owner or kut" ON "public"."doc_to_review" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("doc_to_review"."project_id") AS "get_my_project_role") = 'project_admin'::"text") OR (("uploaded_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"("doc_to_review"."project_id") AS "get_my_project_role") IS NOT NULL) AND ("foreign_contribution_at" IS NULL) AND (NOT "public"."document_has_foreign_contribution"("id")))));



CREATE POLICY "Documents - Read by project members or kutx_super_admin" ON "public"."doc_to_review" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("doc_to_review"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Documents - Update by owner, project_admin or kutx_super_admin" ON "public"."doc_to_review" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (("read_only" = false) AND ((( SELECT "public"."get_my_project_role"("doc_to_review"."project_id") AS "get_my_project_role") = 'project_admin'::"text") OR (("uploaded_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"("doc_to_review"."project_id") AS "get_my_project_role") IS NOT NULL)))))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("doc_to_review"."project_id") AS "get_my_project_role") = 'project_admin'::"text") OR (("uploaded_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"("doc_to_review"."project_id") AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Enable read access for all users" ON "public"."phases" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "Field config - Read by project members or kutx_super_admin" ON "public"."record_field_config" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("record_field_config"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Field config - Write by project_admin or kutx_super_admin" ON "public"."record_field_config" TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("record_field_config"."project_id") AS "get_my_project_role") = 'project_admin'::"text"))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("record_field_config"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Members - Read members of my project" ON "public"."project_members" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_members"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Members - management by project_admin or kutx_super_admin" ON "public"."project_members" TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_members"."project_id") AS "get_my_project_role") = 'project_admin'::"text"))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_members"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Persons concerned - Create by record owner, project_admin or ku" ON "public"."v2_record_users" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_users"."record_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR ((( SELECT "v2_records"."author_id"
   FROM "public"."v2_records"
  WHERE ("v2_records"."id" = "v2_record_users"."record_id")) = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_users"."record_id"))) AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Persons concerned - Delete by record owner, project_admin or ku" ON "public"."v2_record_users" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_users"."record_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR ((( SELECT "v2_records"."author_id"
   FROM "public"."v2_records"
  WHERE ("v2_records"."id" = "v2_record_users"."record_id")) = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_users"."record_id"))) AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Persons concerned - Read by project members or kutx_super_admin" ON "public"."v2_record_users" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_users"."record_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Persons concerned - Update by record owner, project_admin or ku" ON "public"."v2_record_users" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_users"."record_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR ((( SELECT "v2_records"."author_id"
   FROM "public"."v2_records"
  WHERE ("v2_records"."id" = "v2_record_users"."record_id")) = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_users"."record_id"))) AS "get_my_project_role") IS NOT NULL)))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_users"."record_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR ((( SELECT "v2_records"."author_id"
   FROM "public"."v2_records"
  WHERE ("v2_records"."id" = "v2_record_users"."record_id")) = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_users"."record_id"))) AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Photos - Create by project members or kutx_super_admin" ON "public"."v2_photos" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_photos"."record_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Photos - Delete by owner, project_admin or kutx_super_admin" ON "public"."v2_photos" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_photos"."record_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_photos"."record_id"))) AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Photos - Read by project members or kutx_super_admin" ON "public"."v2_photos" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_photos"."record_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Photos - Update by owner or kutx_super_admin" ON "public"."v2_photos" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_photos"."record_id"))) AS "get_my_project_role") IS NOT NULL)))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_photos"."record_id"))) AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Plans - Create by project_admin or kutx_super_admin" ON "public"."building_plans" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "buildings"."project_id"
           FROM "public"."buildings"
          WHERE ("buildings"."id" = "building_plans"."building_id"))) AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Plans - Delete by project_admin or kutx_super_admin" ON "public"."building_plans" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "buildings"."project_id"
           FROM "public"."buildings"
          WHERE ("buildings"."id" = "building_plans"."building_id"))) AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Plans - Read by project members or kutx_super_admin" ON "public"."building_plans" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "buildings"."project_id"
           FROM "public"."buildings"
          WHERE ("buildings"."id" = "building_plans"."building_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Plans - Update by project_admin, owner or kutx_super_admin" ON "public"."building_plans" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "buildings"."project_id"
           FROM "public"."buildings"
          WHERE ("buildings"."id" = "building_plans"."building_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "buildings"."project_id"
           FROM "public"."buildings"
          WHERE ("buildings"."id" = "building_plans"."building_id"))) AS "get_my_project_role") IS NOT NULL)))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "buildings"."project_id"
           FROM "public"."buildings"
          WHERE ("buildings"."id" = "building_plans"."building_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "buildings"."project_id"
           FROM "public"."buildings"
          WHERE ("buildings"."id" = "building_plans"."building_id"))) AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Profiles - deactivated accounts are read by everyone signed in" ON "public"."profiles" FOR SELECT TO "authenticated" USING (("deactivated_at" IS NOT NULL));



CREATE POLICY "Profiles - update by itself or kutx_super_admin" ON "public"."profiles" FOR UPDATE TO "authenticated" USING ((("auth"."uid"() = "id") OR (( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text")));



CREATE POLICY "Project contractors - Read by project members or kutx_super_adm" ON "public"."project_contractors" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_contractors"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Project contractors - Write by project_admin or kutx_super_admi" ON "public"."project_contractors" TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_contractors"."project_id") AS "get_my_project_role") = 'project_admin'::"text"))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_contractors"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Project lots - Read by project members or kutx_super_admin" ON "public"."project_lots" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_lots"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Project lots - Write by project_admin or kutx_super_admin" ON "public"."project_lots" TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_lots"."project_id") AS "get_my_project_role") = 'project_admin'::"text"))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_lots"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Project phases - Create by project_admin or kutx_super_admin" ON "public"."project_phases" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_phases"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Project phases - Delete by project_admin or kutx_super_admin" ON "public"."project_phases" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_phases"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Project phases - Read by project members or kutx_super_admin" ON "public"."project_phases" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_phases"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Project phases - Update by project_admin or kutx_super_admin" ON "public"."project_phases" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_phases"."project_id") AS "get_my_project_role") = 'project_admin'::"text"))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_phases"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Project themes - Create by project members or kutx_super_admin" ON "public"."project_themes" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_themes"."project_id") AS "get_my_project_role") = 'project_admin'::"text") OR (("archived_at" IS NULL) AND (( SELECT "public"."get_my_project_role"("project_themes"."project_id") AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Project themes - Delete by project_admin or kutx_super_admin" ON "public"."project_themes" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_themes"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Project themes - Read by project members or kutx_super_admin" ON "public"."project_themes" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_themes"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Project themes - Update by project_admin or kutx_super_admin" ON "public"."project_themes" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_themes"."project_id") AS "get_my_project_role") = 'project_admin'::"text"))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("project_themes"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Projects - Create for kutx_creator or kutx_super_admin" ON "public"."projects" FOR INSERT TO "authenticated" WITH CHECK ((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = ANY (ARRAY['kutx_creator'::"text", 'kutx_super_admin'::"text"])));



CREATE POLICY "Projects - Delete by kutx_super_admin" ON "public"."projects" FOR DELETE TO "authenticated" USING ((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text"));



CREATE POLICY "Projects - Read my projects or kutx_super_admin" ON "public"."projects" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("projects"."id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Projects - Update by project_admin or kutx_super_admin" ON "public"."projects" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("projects"."id") AS "get_my_project_role") = 'project_admin'::"text"))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("projects"."id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Record themes - Create by record owner or project_admin" ON "public"."record_themes" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("record_themes"."project_id") AS "get_my_project_role") = 'project_admin'::"text") OR ((( SELECT "v2_records"."author_id"
   FROM "public"."v2_records"
  WHERE ("v2_records"."id" = "record_themes"."record_id")) = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"("record_themes"."project_id") AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Record themes - Delete by record owner or project_admin" ON "public"."record_themes" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("record_themes"."project_id") AS "get_my_project_role") = 'project_admin'::"text") OR ((( SELECT "v2_records"."author_id"
   FROM "public"."v2_records"
  WHERE ("v2_records"."id" = "record_themes"."record_id")) = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"("record_themes"."project_id") AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Record themes - Read by project members or kutx_super_admin" ON "public"."record_themes" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("record_themes"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Records - Create by project members or kutx_super_admin" ON "public"."v2_records" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("v2_records"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Records - Delete by project_admin, uncontributed owner or kutx_" ON "public"."v2_records" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("v2_records"."project_id") AS "get_my_project_role") = 'project_admin'::"text") OR (("author_id" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"("v2_records"."project_id") AS "get_my_project_role") IS NOT NULL) AND (NOT "public"."record_has_foreign_contribution"("id")))));



CREATE POLICY "Records - Read by project members or kutx_super_admin" ON "public"."v2_records" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("v2_records"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Records - Update by project members or kutx_super_admin" ON "public"."v2_records" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("v2_records"."project_id") AS "get_my_project_role") IS NOT NULL))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("v2_records"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Review states - Assign by document owner, project_admin or kutx" ON "public"."doc_to_review_state" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (((( SELECT "public"."get_my_project_role"(( SELECT "doc_to_review"."project_id"
           FROM "public"."doc_to_review"
          WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR ((( SELECT "doc_to_review"."uploaded_by"
   FROM "public"."doc_to_review"
  WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id")) = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "doc_to_review"."project_id"
           FROM "public"."doc_to_review"
          WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id"))) AS "get_my_project_role") IS NOT NULL))) AND (("state" = 'to_review'::"public"."review_state") OR ("user_id" = ( SELECT "auth"."uid"() AS "uid"))))));



CREATE POLICY "Review states - Read by project members or kutx_super_admin" ON "public"."doc_to_review_state" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "doc_to_review"."project_id"
           FROM "public"."doc_to_review"
          WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Review states - Remove by document owner, project_admin or kutx" ON "public"."doc_to_review_state" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "doc_to_review"."project_id"
           FROM "public"."doc_to_review"
          WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR ((( SELECT "doc_to_review"."uploaded_by"
   FROM "public"."doc_to_review"
  WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id")) = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "doc_to_review"."project_id"
           FROM "public"."doc_to_review"
          WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id"))) AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Review states - Update by document owner, project_admin, own re" ON "public"."doc_to_review_state" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "doc_to_review"."project_id"
           FROM "public"."doc_to_review"
          WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR (((( SELECT "doc_to_review"."uploaded_by"
   FROM "public"."doc_to_review"
  WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id")) = ( SELECT "auth"."uid"() AS "uid")) OR ("user_id" = ( SELECT "auth"."uid"() AS "uid"))) AND (( SELECT "public"."get_my_project_role"(( SELECT "doc_to_review"."project_id"
           FROM "public"."doc_to_review"
          WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id"))) AS "get_my_project_role") IS NOT NULL)))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "doc_to_review"."project_id"
           FROM "public"."doc_to_review"
          WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR ((( SELECT "doc_to_review"."uploaded_by"
   FROM "public"."doc_to_review"
  WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id")) = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "doc_to_review"."project_id"
           FROM "public"."doc_to_review"
          WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id"))) AS "get_my_project_role") IS NOT NULL)) OR (("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("state" = 'reviewed'::"public"."review_state") AND (( SELECT "public"."get_my_project_role"(( SELECT "doc_to_review"."project_id"
           FROM "public"."doc_to_review"
          WHERE ("doc_to_review"."id" = "doc_to_review_state"."doc_to_review_id"))) AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Sites - Create by project_admin or kutx_super_admin" ON "public"."sites" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("sites"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Sites - Delete by project_admin or kutx_super_admin" ON "public"."sites" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("sites"."project_id") AS "get_my_project_role") = 'project_admin'::"text")));



CREATE POLICY "Sites - Read by project members or kutx_super_admin" ON "public"."sites" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("sites"."project_id") AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Sites - Update by project_admin, owner or kutx_super_admin" ON "public"."sites" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("sites"."project_id") AS "get_my_project_role") = 'project_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"("sites"."project_id") AS "get_my_project_role") IS NOT NULL)))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"("sites"."project_id") AS "get_my_project_role") = 'project_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"("sites"."project_id") AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Snags - Create by project members or kutx_super_admin" ON "public"."v2_record_snags" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_snags"."record_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Snags - Delete by project members or kutx_super_admin" ON "public"."v2_record_snags" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_snags"."record_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Snags - Read by project members or kutx_super_admin" ON "public"."v2_record_snags" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_snags"."record_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Snags - Update by project members or kutx_super_admin" ON "public"."v2_record_snags" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_snags"."record_id"))) AS "get_my_project_role") IS NOT NULL))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "v2_records"."project_id"
           FROM "public"."v2_records"
          WHERE ("v2_records"."id" = "v2_record_snags"."record_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Theme templates - Create by kutx_super_admin" ON "public"."theme_templates" FOR INSERT TO "authenticated" WITH CHECK ((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text"));



CREATE POLICY "Theme templates - Delete by kutx_super_admin" ON "public"."theme_templates" FOR DELETE TO "authenticated" USING ((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text"));



CREATE POLICY "Theme templates - Read by every signed-in user" ON "public"."theme_templates" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") IS NOT NULL));



CREATE POLICY "Theme templates - Update by kutx_super_admin" ON "public"."theme_templates" FOR UPDATE TO "authenticated" USING ((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text")) WITH CHECK ((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text"));



CREATE POLICY "Users can update their own profile" ON "public"."profiles" FOR UPDATE TO "authenticated" USING (("auth"."uid"() = "id")) WITH CHECK (("auth"."uid"() = "id"));



CREATE POLICY "Users can view their own profile" ON "public"."profiles" FOR SELECT TO "authenticated" USING (("auth"."uid"() = "id"));



CREATE POLICY "Voir les collaborateurs de mes projets" ON "public"."profiles" FOR SELECT TO "authenticated" USING (("id" IN ( SELECT "project_members"."user_id"
   FROM "public"."project_members"
  WHERE ("project_members"."project_id" IN ( SELECT "project_members_1"."project_id"
           FROM "public"."project_members" "project_members_1"
          WHERE ("project_members_1"."user_id" = "auth"."uid"()))))));



CREATE POLICY "Zones - Create by project members or kutx_super_admin" ON "public"."zones_plan" FOR INSERT TO "authenticated" WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "b"."project_id"
           FROM ("public"."building_plans" "p"
             JOIN "public"."buildings" "b" ON (("b"."id" = "p"."building_id")))
          WHERE ("p"."id" = "zones_plan"."plan_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Zones - Delete by project_admin, owner or kutx_super_admin" ON "public"."zones_plan" FOR DELETE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "b"."project_id"
           FROM ("public"."building_plans" "p"
             JOIN "public"."buildings" "b" ON (("b"."id" = "p"."building_id")))
          WHERE ("p"."id" = "zones_plan"."plan_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "b"."project_id"
           FROM ("public"."building_plans" "p"
             JOIN "public"."buildings" "b" ON (("b"."id" = "p"."building_id")))
          WHERE ("p"."id" = "zones_plan"."plan_id"))) AS "get_my_project_role") IS NOT NULL))));



CREATE POLICY "Zones - Read by project members or kutx_super_admin" ON "public"."zones_plan" FOR SELECT TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "b"."project_id"
           FROM ("public"."building_plans" "p"
             JOIN "public"."buildings" "b" ON (("b"."id" = "p"."building_id")))
          WHERE ("p"."id" = "zones_plan"."plan_id"))) AS "get_my_project_role") IS NOT NULL)));



CREATE POLICY "Zones - Update by project_admin, owner or kutx_super_admin" ON "public"."zones_plan" FOR UPDATE TO "authenticated" USING (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "b"."project_id"
           FROM ("public"."building_plans" "p"
             JOIN "public"."buildings" "b" ON (("b"."id" = "p"."building_id")))
          WHERE ("p"."id" = "zones_plan"."plan_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "b"."project_id"
           FROM ("public"."building_plans" "p"
             JOIN "public"."buildings" "b" ON (("b"."id" = "p"."building_id")))
          WHERE ("p"."id" = "zones_plan"."plan_id"))) AS "get_my_project_role") IS NOT NULL)))) WITH CHECK (((( SELECT "public"."get_my_platform_role"() AS "get_my_platform_role") = 'kutx_super_admin'::"text") OR (( SELECT "public"."get_my_project_role"(( SELECT "b"."project_id"
           FROM ("public"."building_plans" "p"
             JOIN "public"."buildings" "b" ON (("b"."id" = "p"."building_id")))
          WHERE ("p"."id" = "zones_plan"."plan_id"))) AS "get_my_project_role") = 'project_admin'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND (( SELECT "public"."get_my_project_role"(( SELECT "b"."project_id"
           FROM ("public"."building_plans" "p"
             JOIN "public"."buildings" "b" ON (("b"."id" = "p"."building_id")))
          WHERE ("p"."id" = "zones_plan"."plan_id"))) AS "get_my_project_role") IS NOT NULL))));



ALTER TABLE "public"."building_plans" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."buildings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."doc_to_review" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."doc_to_review_state" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."phases" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."project_contractors" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."project_lots" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."project_members" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."project_phases" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."project_themes" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."projects" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."record_field_config" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."record_themes" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."sites" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."storage_purge_queue" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."theme_templates" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."v2_comments" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."v2_photos" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."v2_record_scope_counters" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."v2_record_snags" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."v2_record_users" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."v2_records" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."zones_plan" ENABLE ROW LEVEL SECURITY;




ALTER PUBLICATION "supabase_realtime" OWNER TO "postgres";


GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";












































































































































































































REVOKE ALL ON FUNCTION "public"."check_snag_lot_project"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."check_snag_lot_project"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."claim_storage_purge"("p_limit" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."claim_storage_purge"("p_limit" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_record_with_snag"("p_id" "uuid", "p_project_id" "uuid", "p_description" "text", "p_short_id" "text", "p_building_id" "uuid", "p_plan_id" "uuid", "p_pos_x" double precision, "p_pos_y" double precision, "p_phase_code" "text", "p_author_id" "uuid", "p_details" "jsonb", "p_created_at" timestamp with time zone, "p_status" "text", "p_contractor" "text", "p_due_date" "date", "p_observed_at" timestamp with time zone, "p_lot_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_record_with_snag"("p_id" "uuid", "p_project_id" "uuid", "p_description" "text", "p_short_id" "text", "p_building_id" "uuid", "p_plan_id" "uuid", "p_pos_x" double precision, "p_pos_y" double precision, "p_phase_code" "text", "p_author_id" "uuid", "p_details" "jsonb", "p_created_at" timestamp with time zone, "p_status" "text", "p_contractor" "text", "p_due_date" "date", "p_observed_at" timestamp with time zone, "p_lot_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."create_record_with_snag"("p_id" "uuid", "p_project_id" "uuid", "p_description" "text", "p_short_id" "text", "p_building_id" "uuid", "p_plan_id" "uuid", "p_pos_x" double precision, "p_pos_y" double precision, "p_phase_code" "text", "p_author_id" "uuid", "p_details" "jsonb", "p_created_at" timestamp with time zone, "p_status" "text", "p_contractor" "text", "p_due_date" "date", "p_observed_at" timestamp with time zone, "p_lot_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."deactivate_account"("p_user_id" "uuid", "p_anonymised_email" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."deactivate_account"("p_user_id" "uuid", "p_anonymised_email" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."default_document_read_only"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."default_document_read_only"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."default_record_phase_code"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."default_record_phase_code"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."document_has_foreign_contribution"("p_document_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."document_has_foreign_contribution"("p_document_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."document_has_foreign_contribution"("p_document_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."enforce_owner_column"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."enforce_owner_column"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."enforce_record_references"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."enforce_record_references"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."enforce_record_update_rights"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."enforce_record_update_rights"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."enqueue_unreferenced_storage_objects"("p_min_age" interval) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."enqueue_unreferenced_storage_objects"("p_min_age" interval) TO "service_role";



REVOKE ALL ON FUNCTION "public"."theme_name_key"("p_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."theme_name_key"("p_name" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."theme_name_key"("p_name" "text") TO "authenticated";



GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."project_themes" TO "service_role";
GRANT SELECT,INSERT,DELETE ON TABLE "public"."project_themes" TO "authenticated";



GRANT UPDATE("name") ON TABLE "public"."project_themes" TO "authenticated";



GRANT UPDATE("scopes") ON TABLE "public"."project_themes" TO "authenticated";



GRANT UPDATE("archived_at") ON TABLE "public"."project_themes" TO "authenticated";



REVOKE ALL ON FUNCTION "public"."ensure_project_theme"("p_project_id" "uuid", "p_name" "text", "p_scopes" "public"."theme_scope"[], "p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."ensure_project_theme"("p_project_id" "uuid", "p_name" "text", "p_scopes" "public"."theme_scope"[], "p_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."ensure_project_theme"("p_project_id" "uuid", "p_name" "text", "p_scopes" "public"."theme_scope"[], "p_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."forget_storage_purge"("p_paths" "text"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."forget_storage_purge"("p_paths" "text"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."generate_short_id"("prefix" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."generate_short_id"("prefix" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."generate_short_id"("prefix" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_my_platform_role"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_my_platform_role"() TO "service_role";
GRANT ALL ON FUNCTION "public"."get_my_platform_role"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_my_project_role"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_my_project_role"("p_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_my_project_role"("p_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."handle_new_project"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."handle_new_project"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."handle_new_user"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."keep_in_project"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."keep_in_project"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."merge_project_themes"("p_project_id" "uuid", "p_sources" "uuid"[], "p_target" "uuid", "p_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."merge_project_themes"("p_project_id" "uuid", "p_sources" "uuid"[], "p_target" "uuid", "p_name" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."merge_project_themes"("p_project_id" "uuid", "p_sources" "uuid"[], "p_target" "uuid", "p_name" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."next_record_scope_number"("p_project_id" "uuid", "p_scope_key" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."next_record_scope_number"("p_project_id" "uuid", "p_scope_key" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."normalize_theme_scopes"("p_scopes" "text"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."normalize_theme_scopes"("p_scopes" "text"[]) TO "service_role";



REVOKE ALL ON FUNCTION "public"."percent_decode"("p_text" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."percent_decode"("p_text" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."pin_review_state"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."pin_review_state"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."preserve_record_scope_number"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."preserve_record_scope_number"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."protect_foreign_contribution_at"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."protect_foreign_contribution_at"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."queue_storage_purge"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."queue_storage_purge"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."record_has_foreign_contribution"("p_record_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."record_has_foreign_contribution"("p_record_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."record_has_foreign_contribution"("p_record_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."record_scope_key"("p_target_type" "text", "p_document_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."record_scope_key"("p_target_type" "text", "p_document_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."record_scope_key"("p_target_type" "text", "p_document_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."referenced_storage_names"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."referenced_storage_names"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."require_accepted_member"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."require_accepted_member"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."reset_document_review_state"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."reset_document_review_state"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."reset_document_review_state_on_record_themes"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."reset_document_review_state_on_record_themes"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."rls_auto_enable"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."rls_auto_enable"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."set_project_phase_code"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_project_phase_code"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."set_record_scope_number"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_record_scope_number"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."set_record_themes"("p_record_id" "uuid", "p_themes" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_record_themes"("p_record_id" "uuid", "p_themes" "jsonb") TO "service_role";
GRANT ALL ON FUNCTION "public"."set_record_themes"("p_record_id" "uuid", "p_themes" "jsonb") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."set_updated_by"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_updated_by"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."stamp_document_contribution"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."stamp_document_contribution"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."stamp_foreign_contribution"("p_document_id" "uuid", "p_contributor" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."stamp_foreign_contribution"("p_document_id" "uuid", "p_contributor" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."storage_object_name"("p_ref" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."storage_object_name"("p_ref" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."storage_object_project_id"("p_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."storage_object_project_id"("p_name" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."storage_object_project_id"("p_name" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."unreferenced_storage_objects"("p_min_age" interval) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."unreferenced_storage_objects"("p_min_age" interval) TO "service_role";
























GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."building_plans" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."building_plans" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."buildings" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."buildings" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."doc_to_review" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."doc_to_review" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."doc_to_review_state" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."doc_to_review_state" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."phases" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."phases" TO "service_role";



GRANT SELECT,DELETE ON TABLE "public"."profiles" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."profiles" TO "service_role";



GRANT UPDATE("enterprise") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("first_name") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("job_role") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("last_name") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("preferences") ON TABLE "public"."profiles" TO "authenticated";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."project_contractors" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."project_contractors" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."project_lots" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."project_lots" TO "service_role";



GRANT SELECT,DELETE ON TABLE "public"."project_members" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."project_members" TO "service_role";



GRANT UPDATE("project_role") ON TABLE "public"."project_members" TO "authenticated";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."project_phases" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."project_phases" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."projects" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."projects" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."record_field_config" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."record_field_config" TO "service_role";



GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."record_themes" TO "service_role";
GRANT SELECT,INSERT,DELETE ON TABLE "public"."record_themes" TO "authenticated";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."sites" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."sites" TO "service_role";



GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."storage_purge_queue" TO "service_role";



GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."theme_templates" TO "service_role";
GRANT SELECT,INSERT,DELETE ON TABLE "public"."theme_templates" TO "authenticated";



GRANT UPDATE("name") ON TABLE "public"."theme_templates" TO "authenticated";



GRANT UPDATE("scopes") ON TABLE "public"."theme_templates" TO "authenticated";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."v2_comments" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."v2_comments" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."v2_photos" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."v2_photos" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE ON TABLE "public"."v2_record_scope_counters" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."v2_record_snags" TO "authenticated";
GRANT REFERENCES,TRIGGER,TRUNCATE ON TABLE "public"."v2_record_snags" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."v2_record_users" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."v2_record_users" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."v2_records" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."v2_records" TO "service_role";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."zones_plan" TO "authenticated";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLE "public"."zones_plan" TO "service_role";









ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT UPDATE ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,UPDATE ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE ON TABLES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" REVOKE ALL ON FUNCTIONS FROM PUBLIC;
































