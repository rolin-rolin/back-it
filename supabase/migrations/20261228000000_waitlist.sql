-- BackIt waitlist. Run once, in a Supabase project used only for BackIt.
-- The public page can only call the three functions below. It can't read anything.

begin;

create table public.waitlist_visits (
  id uuid primary key,
  source text not null check (char_length(source) between 1 and 40),
  created_at timestamptz not null default now()
);

create table public.waitlist_signups (
  id uuid primary key,
  email text not null check (char_length(email) <= 254 and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  source text not null check (char_length(source) between 1 and 40),
  worst_app text check (worst_app in ('TikTok', 'Instagram', 'YouTube', 'Snapchat', 'X', 'Something else')),
  bet text check (bet in ('$5', '$10', '$25', '$50', 'I wouldn''t bet money')),
  created_at timestamptz not null default now()
);

alter table public.waitlist_visits enable row level security;
alter table public.waitlist_signups enable row level security;
revoke all on public.waitlist_visits, public.waitlist_signups from public, anon, authenticated;

create function public.record_visit(p_id uuid, p_source text)
returns void language sql security definer set search_path = '' as $$
  insert into public.waitlist_visits (id, source) values (p_id, p_source)
  on conflict (id) do nothing;
$$;

-- p_id is random and made by the page, so a retry updates the same row.
create function public.join_waitlist(p_id uuid, p_email text, p_source text)
returns void language sql security definer set search_path = '' as $$
  insert into public.waitlist_signups (id, email, source) values (p_id, lower(trim(p_email)), p_source)
  on conflict (id) do update set email = excluded.email;
$$;

create function public.save_answers(p_id uuid, p_worst_app text, p_bet text)
returns void language sql security definer set search_path = '' as $$
  update public.waitlist_signups
  set worst_app = coalesce(p_worst_app, worst_app), bet = coalesce(p_bet, bet)
  where id = p_id;
$$;

revoke all on function public.record_visit(uuid, text), public.join_waitlist(uuid, text, text), public.save_answers(uuid, text, text) from public, anon, authenticated;
grant execute on function public.record_visit(uuid, text), public.join_waitlist(uuid, text, text), public.save_answers(uuid, text, text) to anon;

-- For you, in the dashboard: one row per person, even if they signed up twice.
create view public.waitlist_people with (security_invoker = true) as
  select distinct on (email) email, source, worst_app, bet, created_at
  from public.waitlist_signups
  order by email, (bet is not null) desc, (worst_app is not null) desc, created_at desc;

-- For you, in the dashboard: how each video or link is doing.
create view public.waitlist_results with (security_invoker = true) as
  select coalesce(v.source, p.source) as source,
    coalesce(v.visits, 0) as visits,
    coalesce(p.signups, 0) as signups,
    round(100.0 * p.signups / nullif(v.visits, 0), 1) as signup_percent,
    coalesce(p.answered_bet, 0) as answered_bet,
    coalesce(p.would_bet_10_plus, 0) as would_bet_10_plus,
    coalesce(p.would_not_bet, 0) as would_not_bet
  from (select source, count(*) as visits from public.waitlist_visits group by source) v
  full join (
    select source, count(*) as signups, count(bet) as answered_bet,
      count(*) filter (where bet in ('$10', '$25', '$50')) as would_bet_10_plus,
      count(*) filter (where bet = 'I wouldn''t bet money') as would_not_bet
    from public.waitlist_people group by source
  ) p on p.source = v.source;

revoke all on public.waitlist_people, public.waitlist_results from public, anon, authenticated;

commit;
