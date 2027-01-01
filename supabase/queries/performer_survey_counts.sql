-- Performer survey: how many people gave each answer, by question.
-- Test rows are always left out.
--
-- Version 1 asked for one answer to channel, trouble and stopper; version 2 lets
-- people pick all that apply. Those three are counted apart, because one pick and
-- several picks don't compare fairly. Every other question adds both together.
--
-- To filter by source tag, put it between the quotes on the next marked line.
--   ''          everyone
--   'instagram' only that tag
--   '(none)'    only people whose link had no tag

with settings as (
  select '' as only_source            -- <<< source tag goes here
),
rows as (
  select r.*
  from public.performer_survey_responses r, settings s
  where not r.is_test
    and (s.only_source = ''
         or lower(coalesce(r.source_tag, '(none)')) = lower(s.only_source))
),
questions (n, question, choices) as (values
  (1,  'handler',   array['Just me','Someone who helps for free','Someone I pay','A manager or agent']),
  (2,  'inquiries', array['None','1 to 5','6 to 15','16 or more']),
  (3,  'channel',   array['Email','Social media DMs','Text','Phone call','Website form','A booking site','In person or by referral']),
  (4,  'trouble',   array['Finding gigs','Answering messages','Agreeing on a price','Contracts','Getting paid','None of these']),
  (5,  'lost',      array['None','1','2','3 to 5','6 or more','I don''t know']),
  (6,  'fee',       array['Under $250','$250 to $499','$500 to $999','$1,000 to $2,499','$2,500 to $4,999','$5,000 or more']),
  (7,  'spend',     array['$0','$1 to $39','$40 to $58','$59 to $148','$149 to $348','$349 or more']),
  (8,  'handoff',   array['Find gigs for me','Answer the first message','Follow up with clients','Quote my set price','Send my contract','Collect the deposit','None of these']),
  (9,  'price',     array['$0','Up to $39','Up to $59','Up to $149','Up to $349','(skipped)']),
  (10, 'stopper',   array['The price','I don''t get enough inquiries','I don''t trust AI with my name','I want to talk to clients myself','I already have something that works','Nothing']),
  (11, 'income',    array['Under $5,000','$5,000 to $9,999','$10,000 to $24,999','$25,000 to $49,999','$50,000 to $99,999','$100,000 or more','Rather not say'])
),
asked as (                            -- one line per question, or per version of it
  select q.*, v.version,
         case v.version when 1 then ' (pick one, version 1)'
                        when 2 then ' (pick all, version 2)' else '' end as note
  from questions q
  cross join lateral (
    select distinct case when q.question in ('channel', 'trouble', 'stopper')
                         then r.survey_version end as version
    from rows r) v
),
given as (
  select survey_version, a.question, unnest(a.answers) as answer
  from rows, lateral (values
    ('handler', array[handler]), ('inquiries', array[inquiries]), ('channel', channel),
    ('trouble', trouble), ('lost', array[lost]), ('fee', array[fee]),
    ('spend', array[spend]), ('handoff', handoff),
    ('price', array[coalesce(price, '(skipped)')]), ('stopper', stopper),
    ('income', array[income])
  ) as a (question, answers)
)
select
  q.n as "#",
  q.question || q.note as question,
  c.answer,
  count(g.answer) as people,
  -- Where people can pick several, the percentages can add up to more than 100.
  round(100.0 * count(g.answer) / nullif((select count(*) from rows r
    where q.version is null or r.survey_version = q.version), 0), 1) as percent_of_surveys
from asked q
cross join lateral unnest(q.choices) with ordinality as c (answer, position)
left join given g on g.question = q.question and g.answer = c.answer
  and (q.version is null or g.survey_version = q.version)
group by q.n, q.question, q.note, q.version, c.answer, c.position
order by q.n, q.version desc nulls last, c.position;
