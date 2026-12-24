-- The performer survey at /survey. One row per finished survey, in a table of its own.
--
-- Anonymous on purpose: no name, email, phone, IP address or device details.
-- Nothing here reads, writes or triggers any other table.
--
-- The page cannot touch the table. It can only call submit_performer_survey(),
-- which adds one row and returns nothing. The checks below hold the exact
-- answer choices, so a changed choice on the page needs a change here too.
--
-- To undo:
--   drop function public.submit_performer_survey;
--   drop table public.performer_survey_responses;

create table public.performer_survey_responses (
  -- Random, made in the browser once per survey. A retry sends the same one.
  submission_id  uuid        primary key,
  submitted_at   timestamptz not null default now(),
  -- From ?src= in the link. Empty when the link had none or it was not a plain tag.
  source_tag     text        check (source_tag ~ '^[A-Za-z0-9-]{1,40}$'),
  survey_version smallint    not null default 1 check (survey_version = 1),
  -- A test row is any row whose source tag is "test" or starts with "test-".
  is_test        boolean     not null generated always as
                               (coalesce(source_tag ~* '^test(-|$)', false)) stored,

  handler   text not null check (handler in (
    'Just me', 'Someone who helps for free', 'Someone I pay', 'A manager or agent')),
  inquiries text not null check (inquiries in (
    'None', '1 to 5', '6 to 15', '16 or more')),
  channel   text not null check (channel in (
    'Email', 'Social media DMs', 'Text', 'Phone call', 'Website form',
    'A booking site', 'In person or by referral')),
  trouble   text not null check (trouble in (
    'Finding gigs', 'Answering messages', 'Agreeing on a price', 'Contracts',
    'Getting paid', 'None of these')),
  lost      text not null check (lost in (
    'None', '1', '2', '3 to 5', '6 or more', 'I don''t know')),
  fee       text not null check (fee in (
    'Under $250', '$250 to $499', '$500 to $999', '$1,000 to $2,499',
    '$2,500 to $4,999', '$5,000 or more')),
  spend     text not null check (spend in (
    '$0', '$1 to $39', '$40 to $58', '$59 to $148', '$149 to $348', '$349 or more')),
  handoff   text[] not null,
  price     text check (price in (
    '$0', 'Up to $39', 'Up to $59', 'Up to $149', 'Up to $349')),
  stopper   text not null check (stopper in (
    'The price', 'I don''t get enough inquiries', 'I don''t trust AI with my name',
    'I want to talk to clients myself', 'I already have something that works', 'Nothing')),
  income    text not null check (income in (
    'Under $5,000', '$5,000 to $9,999', '$10,000 to $24,999', '$25,000 to $49,999',
    '$50,000 to $99,999', '$100,000 or more', 'Rather not say')),

  -- At least one pick, only real choices, none twice (each choice present counts
  -- once, so a repeat makes the list longer than the count).
  constraint handoff_choices check (
    cardinality(handoff) >= 1
    and array_ndims(handoff) = 1
    and handoff <@ array[
      'Find gigs for me', 'Answer the first message', 'Follow up with clients',
      'Quote my set price', 'Send my contract', 'Collect the deposit', 'None of these']
    and cardinality(handoff) =
        ('Find gigs for me'         = any (handoff))::int
      + ('Answer the first message' = any (handoff))::int
      + ('Follow up with clients'   = any (handoff))::int
      + ('Quote my set price'       = any (handoff))::int
      + ('Send my contract'         = any (handoff))::int
      + ('Collect the deposit'      = any (handoff))::int
      + ('None of these'            = any (handoff))::int),
  constraint handoff_none_stands_alone check (
    not ('None of these' = any (handoff)) or cardinality(handoff) = 1),
  -- The price question is skipped exactly when question 8 is "None of these".
  constraint price_skipped_only_after_none check (
    (price is null) = ('None of these' = any (handoff)))
);

create index performer_survey_responses_submitted_at
  on public.performer_survey_responses (submitted_at);

-- Row level security with no policies, and no grants: the public web gets nothing.
alter table public.performer_survey_responses enable row level security;
revoke all on public.performer_survey_responses from public, anon, authenticated;

comment on table public.performer_survey_responses is
  'Anonymous answers from the survey at /survey. Leave out is_test rows when counting.';

-- The only way in. Runs as the owner because the caller has no rights on the table.
create function public.submit_performer_survey(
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
  p_website   text default null   -- honeypot: a person never sees or fills it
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
    submission_id, source_tag, handler, inquiries, channel, trouble, lost,
    fee, spend, handoff, price, stopper, income)
  values (
    p_submission_id,
    case when p_source ~ '^[A-Za-z0-9-]{1,40}$' then p_source end,
    p_handler, p_inquiries, p_channel, p_trouble, p_lost,
    p_fee, p_spend, p_handoff, p_price, p_stopper, p_income)
  on conflict (submission_id) do nothing;
end;
$$;

revoke all on function public.submit_performer_survey from public, authenticated;
grant execute on function public.submit_performer_survey to anon;
