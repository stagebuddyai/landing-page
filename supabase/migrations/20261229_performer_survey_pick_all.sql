-- Performer survey, version 2: channel, trouble and stopper become "pick all that
-- apply". A performer said one answer each was too limiting.
--
-- Every answer already given is kept, as a list of one, and stays version 1.
-- The version 1 page keeps saving through submit_performer_survey() until the new
-- page is live, so this can run before the page changes.
--
-- Run it as one transaction (the SQL editor does).

alter table public.performer_survey_responses
  drop constraint performer_survey_responses_channel_check,
  drop constraint performer_survey_responses_trouble_check,
  drop constraint performer_survey_responses_stopper_check,
  drop constraint performer_survey_responses_survey_version_check;

alter table public.performer_survey_responses
  alter column channel type text[] using array[channel],
  alter column trouble type text[] using array[trouble],
  alter column stopper type text[] using array[stopper];

-- As handoff_choices: at least one pick, only real choices, none twice.
alter table public.performer_survey_responses
  add constraint performer_survey_responses_survey_version_check
    check (survey_version in (1, 2)),
  add constraint channel_choices check (
    cardinality(channel) >= 1
    and array_ndims(channel) = 1
    and channel <@ array[
      'Email', 'Social media DMs', 'Text', 'Phone call', 'Website form',
      'A booking site', 'In person or by referral']
    and cardinality(channel) =
        ('Email'                    = any (channel))::int
      + ('Social media DMs'         = any (channel))::int
      + ('Text'                     = any (channel))::int
      + ('Phone call'               = any (channel))::int
      + ('Website form'             = any (channel))::int
      + ('A booking site'           = any (channel))::int
      + ('In person or by referral' = any (channel))::int),
  add constraint trouble_choices check (
    cardinality(trouble) >= 1
    and array_ndims(trouble) = 1
    and trouble <@ array[
      'Finding gigs', 'Answering messages', 'Agreeing on a price', 'Contracts',
      'Getting paid', 'None of these']
    and cardinality(trouble) =
        ('Finding gigs'        = any (trouble))::int
      + ('Answering messages'  = any (trouble))::int
      + ('Agreeing on a price' = any (trouble))::int
      + ('Contracts'           = any (trouble))::int
      + ('Getting paid'        = any (trouble))::int
      + ('None of these'       = any (trouble))::int),
  add constraint trouble_none_stands_alone check (
    not ('None of these' = any (trouble)) or cardinality(trouble) = 1),
  add constraint stopper_choices check (
    cardinality(stopper) >= 1
    and array_ndims(stopper) = 1
    and stopper <@ array[
      'The price', 'I don''t get enough inquiries', 'I don''t trust AI with my name',
      'I want to talk to clients myself', 'I already have something that works', 'Nothing']
    and cardinality(stopper) =
        ('The price'                           = any (stopper))::int
      + ('I don''t get enough inquiries'       = any (stopper))::int
      + ('I don''t trust AI with my name'      = any (stopper))::int
      + ('I want to talk to clients myself'    = any (stopper))::int
      + ('I already have something that works' = any (stopper))::int
      + ('Nothing'                             = any (stopper))::int),
  add constraint stopper_nothing_stands_alone check (
    not ('Nothing' = any (stopper)) or cardinality(stopper) = 1),
  -- Version 1 asked for one answer each.
  add constraint version_1_picks_one check (
    survey_version <> 1
    or (cardinality(channel) = 1 and cardinality(trouble) = 1 and cardinality(stopper) = 1));

-- Version 2's way in. The same rules as version 1's, with lists for the three.
create function public.submit_performer_survey_v2(
  p_submission_id uuid,
  p_handler   text,
  p_inquiries text,
  p_channel   text[],
  p_trouble   text[],
  p_lost      text,
  p_fee       text,
  p_spend     text,
  p_handoff   text[],
  p_stopper   text[],
  p_income    text,
  p_price     text default null,
  p_source    text default null,
  p_website   text default null,   -- honeypot: a person never sees or fills it
  p_version   smallint default 2   -- 1 only when version 1's function passes it on
) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(p_website, '') <> '' then
    raise sqlstate 'PT400' using message = 'Not accepted.';
  end if;

  -- A retry of a survey that did get saved: already done, say so.
  if exists (select 1 from public.performer_survey_responses
             where submission_id = p_submission_id) then
    return;
  end if;

  -- A ceiling for the whole survey, so no address needs to be kept to slow a script down.
  if (select count(*) from public.performer_survey_responses
      where submitted_at > now() - interval '1 minute') >= 30
     or (select count(*) from public.performer_survey_responses
      where submitted_at > now() - interval '1 hour') >= 300 then
    raise sqlstate 'PT429' using message = 'Too many answers at once. Try again shortly.';
  end if;

  insert into public.performer_survey_responses (
    submission_id, source_tag, survey_version, handler, inquiries, channel, trouble,
    lost, fee, spend, handoff, price, stopper, income)
  values (
    p_submission_id,
    case when p_source ~ '^[A-Za-z0-9-]{1,40}$' then p_source end,
    p_version, p_handler, p_inquiries, p_channel, p_trouble,
    p_lost, p_fee, p_spend, p_handoff, p_price, p_stopper, p_income)
  on conflict (submission_id) do nothing;
end;
$$;

revoke all on function public.submit_performer_survey_v2 from public, authenticated;
grant execute on function public.submit_performer_survey_v2 to anon;

-- Version 1's page still calls this. It passes its single answers on as lists of one.
create or replace function public.submit_performer_survey(
  p_submission_id uuid,
  p_handler   text,
  p_inquiries text,
  p_channel   text,
  p_trouble   text,
  p_lost      text,
  p_fee       text,
  p_spend     text,
  p_handoff   text[],
  p_stopper   text,
  p_income    text,
  p_price     text default null,
  p_source    text default null,
  p_website   text default null
) returns void
language sql
security definer
set search_path = ''
as $$
  select public.submit_performer_survey_v2(
    p_submission_id, p_handler, p_inquiries, array[p_channel], array[p_trouble], p_lost,
    p_fee, p_spend, p_handoff, array[p_stopper], p_income, p_price, p_source, p_website,
    1::smallint);
$$;
