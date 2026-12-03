-- =====================================================================
--  GUARANTEED CAPITAL AND FUNDING — Supabase setup (run once in SQL Editor)
--  Safe to re-run: tables use IF NOT EXISTS, policies are recreated,
--  and seed rows are only inserted into empty tables.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0) ADMIN ALLOW-LIST  >>> EDIT THE EMAIL BELOW BEFORE RUNNING <<<
--    Only emails listed here can edit content or read leads/analytics,
--    even if someone else manages to create a Supabase Auth account.
-- ---------------------------------------------------------------------
create table if not exists public.admin_users (
  email      text primary key,
  created_at timestamptz not null default now()
);
alter table public.admin_users enable row level security;   -- no policies: not readable via the API

insert into public.admin_users (email) values
  ('jashidulislamhridoy@gmail.com')          -- admin login email
on conflict (email) do nothing;

create or replace function public.is_admin()
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.admin_users a
    where lower(a.email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  );
$$;
grant execute on function public.is_admin() to anon, authenticated;

-- ---------------------------------------------------------------------
-- 1) TABLES
-- ---------------------------------------------------------------------
create table if not exists public.site_settings (
  key        text primary key,
  value      text not null default '',
  updated_at timestamptz not null default now()
);

create table if not exists public.proof_gallery (
  id         bigint generated always as identity primary key,
  sort_order int  not null default 0,
  title      text not null,
  amount     text not null default '',
  category   text not null default 'Business Funding'
             check (category in ('Business Funding','Credit Restoration','Bank Stacking')),
  client     text not null default '',
  image_url  text not null default '',
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

-- Program cards: category set updated (idempotent for existing projects)
alter table public.proof_gallery drop constraint if exists proof_gallery_category_check;
update public.proof_gallery set category = 'Business Funding' where category not in ('Business Funding','Credit Restoration','Bank Stacking');
alter table public.proof_gallery add constraint proof_gallery_category_check
  check (category in ('Business Funding','Credit Restoration','Bank Stacking'));

create table if not exists public.client_reviews (
  id         bigint generated always as identity primary key,
  sort_order int  not null default 0,
  name       text not null,
  business   text not null default '',
  amount     text not null default '',
  stars      int  not null default 5 check (stars between 1 and 5),
  text       text not null,
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

-- Review upgrade (idempotent): client photo, tag pill, date, source badge, verified check
alter table public.client_reviews add column if not exists avatar_url     text    not null default '';
alter table public.client_reviews add column if not exists tag            text    not null default '';
alter table public.client_reviews add column if not exists review_date    text    not null default '';
alter table public.client_reviews add column if not exists verified_badge boolean not null default false;
alter table public.client_reviews add column if not exists source         text    not null default '';

create table if not exists public.faqs (
  id          bigint generated always as identity primary key,
  sort_order  int  not null default 0,
  question    text not null,
  answer_html text not null,
  active      boolean not null default true,
  created_at  timestamptz not null default now()
);

create table if not exists public.leads (
  id            uuid primary key default gen_random_uuid(),
  created_at    timestamptz not null default now(),
  source        text not null check (source in ('prequal','checklist','vault')),
  status        text not null default 'New Lead'
                check (status in ('New Lead','Call Booked','In Review','Approved','Funded')),
  name          text check (char_length(name)     <= 200),
  email         text check (char_length(email)    <= 200),
  phone         text check (char_length(phone)    <= 60),
  business      text check (char_length(business) <= 200),
  program       text check (char_length(program)  <= 120),
  credit_tier   text check (char_length(credit_tier)   <= 40),
  llc_status    text check (char_length(llc_status)    <= 80),
  target_amount text check (char_length(target_amount) <= 40),
  document_path text check (char_length(document_path) <= 400),
  document_name text check (char_length(document_name) <= 260),
  notes         text,
  session_id    text check (char_length(session_id)   <= 80),
  utm_source    text check (char_length(utm_source)   <= 200),
  utm_medium    text check (char_length(utm_medium)   <= 200),
  utm_campaign  text check (char_length(utm_campaign) <= 200),
  utm_content   text check (char_length(utm_content)  <= 200),
  fbclid        text check (char_length(fbclid)       <= 300),
  gclid         text check (char_length(gclid)        <= 300),
  landing_page  text check (char_length(landing_page) <= 400),
  referrer      text check (char_length(referrer)     <= 400)
);
create index if not exists leads_created_idx on public.leads (created_at desc);

create table if not exists public.analytics_events (
  id           bigint generated always as identity primary key,
  created_at   timestamptz not null default now(),
  event_name   text not null
               check (event_name in ('PageView','Lead','SubmitApplication','Schedule','AffiliateClick','Contact','TestEvent')),
  session_id   text check (char_length(session_id)   <= 80),
  page         text check (char_length(page)         <= 400),
  utm_source   text check (char_length(utm_source)   <= 200),
  utm_medium   text check (char_length(utm_medium)   <= 200),
  utm_campaign text check (char_length(utm_campaign) <= 200),
  utm_content  text check (char_length(utm_content)  <= 200),
  fbclid       text check (char_length(fbclid)       <= 300),
  gclid        text check (char_length(gclid)        <= 300),
  metadata     jsonb not null default '{}'::jsonb check (pg_column_size(metadata) <= 4000)
);
create index if not exists analytics_created_idx on public.analytics_events (created_at desc);
create index if not exists analytics_name_idx    on public.analytics_events (event_name, created_at desc);

-- ---------------------------------------------------------------------
-- 2) ROW-LEVEL SECURITY
--    Content tables: anyone can read, only admins can write.
--    leads / analytics_events: anyone can INSERT, only admins can read/edit.
-- ---------------------------------------------------------------------
alter table public.site_settings    enable row level security;
alter table public.proof_gallery    enable row level security;
alter table public.client_reviews   enable row level security;
alter table public.faqs             enable row level security;
alter table public.leads            enable row level security;
alter table public.analytics_events enable row level security;

do $$
declare t text;
begin
  foreach t in array array['site_settings','proof_gallery','client_reviews','faqs'] loop
    execute format('drop policy if exists "public read" on public.%I', t);
    execute format('drop policy if exists "admin write" on public.%I', t);
    execute format('create policy "public read" on public.%I for select to anon, authenticated using (true)', t);
    execute format('create policy "admin write" on public.%I for all to authenticated using (public.is_admin()) with check (public.is_admin())', t);
  end loop;
end $$;

drop policy if exists "public insert lead" on public.leads;
drop policy if exists "admin read leads"   on public.leads;
drop policy if exists "admin update leads" on public.leads;
drop policy if exists "admin delete leads" on public.leads;
create policy "public insert lead" on public.leads for insert to anon, authenticated
  with check (status = 'New Lead' and notes is null);
create policy "admin read leads"   on public.leads for select to authenticated using (public.is_admin());
create policy "admin update leads" on public.leads for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin delete leads" on public.leads for delete to authenticated using (public.is_admin());

drop policy if exists "public insert event"  on public.analytics_events;
drop policy if exists "admin read events"    on public.analytics_events;
drop policy if exists "admin delete events"  on public.analytics_events;
create policy "public insert event" on public.analytics_events for insert to anon, authenticated with check (true);
create policy "admin read events"   on public.analytics_events for select to authenticated using (public.is_admin());
create policy "admin delete events" on public.analytics_events for delete to authenticated using (public.is_admin());

grant select on public.site_settings, public.proof_gallery, public.client_reviews, public.faqs to anon, authenticated;
grant insert on public.leads, public.analytics_events to anon, authenticated;
grant select, insert, update, delete on public.site_settings, public.proof_gallery, public.client_reviews,
      public.faqs, public.leads, public.analytics_events to authenticated;
grant usage, select on all sequences in schema public to anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) STORAGE
--    site-media : PUBLIC bucket for logo, portrait, gallery photos, MP4s.
--    vault-docs : PRIVATE bucket for client credit reports / IDs.
--                 Visitors can upload into uploads/ but nobody can list or
--                 download except admins (via short-lived signed links).
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit)
values ('site-media', 'site-media', true, 52428800)
on conflict (id) do update set public = true;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('vault-docs', 'vault-docs', false, 26214400, array['application/pdf','image/png','image/jpeg'])
on conflict (id) do update set public = false,
  file_size_limit = 26214400,
  allowed_mime_types = array['application/pdf','image/png','image/jpeg'];

drop policy if exists "site-media public read"   on storage.objects;
drop policy if exists "site-media admin insert"  on storage.objects;
drop policy if exists "site-media admin update"  on storage.objects;
drop policy if exists "site-media admin delete"  on storage.objects;
drop policy if exists "vault public upload"      on storage.objects;
drop policy if exists "vault admin read"         on storage.objects;
drop policy if exists "vault admin delete"       on storage.objects;

create policy "site-media public read"  on storage.objects for select to anon, authenticated
  using (bucket_id = 'site-media');
create policy "site-media admin insert" on storage.objects for insert to authenticated
  with check (bucket_id = 'site-media' and public.is_admin());
create policy "site-media admin update" on storage.objects for update to authenticated
  using (bucket_id = 'site-media' and public.is_admin());
create policy "site-media admin delete" on storage.objects for delete to authenticated
  using (bucket_id = 'site-media' and public.is_admin());

create policy "vault public upload" on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'vault-docs' and (storage.foldername(name))[1] = 'uploads');
create policy "vault admin read"    on storage.objects for select to authenticated
  using (bucket_id = 'vault-docs' and public.is_admin());
create policy "vault admin delete"  on storage.objects for delete to authenticated
  using (bucket_id = 'vault-docs' and public.is_admin());

-- ---------------------------------------------------------------------
-- 4) SEED DATA (current website content)
-- ---------------------------------------------------------------------

insert into public.site_settings (key, value) values
  ('hero_badge', 'EXCLUSIVE FOR US LLCs & ENTREPRENEURS • 680+ CREDIT SCORE'),
  ('hero_headline_html', 'Unlock <span class="text-gold-gradient">$50,000 – $150,000+</span> in <span class="underline decoration-gold/60 underline-offset-8">0% APR</span> Business Funding'),
  ('hero_subtitle_html', 'Scale your company, acquire luxury assets, or fuel cash flow with <strong class="text-white">representative 12–18 month 0% intro APR</strong>. Zero collateral, zero tax returns, and zero upfront equity required.'),
  ('founder_bio_html', 'Aaron Lee is the Founder &amp; Chief Capital Strategist of <strong class="text-white">Guaranteed Capital and Funding</strong> (<em class="text-gold-light">By Aaron Lee Enterprises</em>). He specializes in helping US entrepreneurs and active LLC owners secure <strong class="text-white">$50,000 – $150,000+ in 0% APR corporate funding</strong> without collateral or tax returns, alongside <strong class="text-white">Credit Restoration</strong> and <strong class="text-white">Credit to Keys</strong> mortgage readiness.'),
  ('contact_phone', '+1 (210) 774-1154'),
  ('contact_email', 'aaronleeenterprises@gmail.com'),
  ('calendly_url', 'https://calendly.com/guaranteedcapitalandcredit'),
  ('myscoreiq_url', 'https://www.myscoreiq.com/get-fico-preferred.aspx?offercode=432142YU'),
  ('founder_photo_url', 'image_7487d3.jpg?v=2'),
  ('founder_video_url', 'aron-about.mp4'),
  ('founder_video_poster_url', ''),
  ('brand_logo_url', 'brand-logo.png'),
  ('social_youtube', 'https://www.youtube.com/@Aaronlee_enterprises/videos'),
  ('social_instagram', 'https://www.instagram.com/guaranteedcap1/reels/'),
  ('social_facebook', 'https://www.facebook.com/guaranteedcapital'),
  ('social_linkedin', 'https://www.linkedin.com/in/aaron-lee-72716719b/'),
  ('social_tiktok', 'https://www.tiktok.com/@guaranteedcapandcred'),
  ('meta_pixel_id', ''),
  ('gtm_id', ''),
  ('ga4_id', ''),
  ('gads_conversion_id', ''),
  ('gads_conversion_label', ''),
  ('tiktok_pixel_id', ''),
  ('custom_head_scripts', '')
on conflict (key) do nothing;

-- Program cards (replaces the earlier car/mansion demo gallery; removes demo rows by their proof-*.png image)
delete from public.proof_gallery where image_url like 'proof-%.png';
insert into public.proof_gallery (sort_order, title, amount, category, client, image_url)
select * from (values
  (1, 'Small Business Expansion & Working Capital', '$50K – $85K @ 0% APR', 'Business Funding', 'Representative 0% Intro APR Credit Lines', ''),
  (2, 'Trucking & Logistics Fleet Expansion', '$65K – $110K @ 0% APR', 'Business Funding', 'Multiple 0% Business Credit Lines Stacked', ''),
  (3, 'Real Estate Rehab & Contracting Capital', '$75K – $125K Credit Line', 'Bank Stacking', 'Fast Unsecured Working Capital • 10–14 Days', ''),
  (4, 'Credit-to-Keys Homebuyer Readiness', '540 → 715+ FICO Target', 'Credit Restoration', 'Negative Item Dispute & Utilization Optimization', ''),
  (5, 'Chase Ink & Amex Business Card Stack', '$60K – $100K Combined', 'Bank Stacking', 'Tier-1 Corporate Credit • Reports Only to EIN', ''),
  (6, 'Personal Credit Profile Rebuild', '30–90 Day Action Plan', 'Credit Restoration', 'Collections, Late Payments & Inquiry Cleanup', '')
) as v(sort_order, title, amount, category, client, image_url)
where not exists (select 1 from public.proof_gallery where title = v.title);

-- Remove the original demo reviews (matched by name only, so admin-added reviews are never touched)
delete from public.client_reviews
where name in ('Marcus T.','Elena & David R.','Jason K.','Derrick Vance','Sophia Martinez','Brandon Brooks')
  and source = '';

insert into public.client_reviews (sort_order, name, business, tag, amount, stars, review_date, verified_badge, source, avatar_url, text)
select v.sort_order, v.name, '', v.tag, '', 5, v.review_date, v.verified_badge, 'Facebook Verified', v.avatar_url, v.text from (values
  (1, 'Shaye Erika', 'Credit Restoration', '30 September', true, 'assets/reviews/review-shaye.png', 'Highly recommend! We are only 30 days into a 90-day plan, and my credit guy has already done wonders. He has already gotten two negative items completely removed, and my credit score has increased significantly! He is already saving me money, and I cannot wait to see the rest of the results over the next two months. Do not hesitate to work with him!'),
  (2, 'Anez Al Maidah', 'Business Funding', '6 August', false, 'assets/reviews/review-anez.png', 'My wife and I want to really thank Aaron Lee! Thank you very much for helping us to get our business loan! By consulting us on how to move on this the process it was so easy and quick! We were surprised also on how quick the fund hit...with in the hour! I highly recommend!'),
  (3, 'Michele Arredondo', 'Credit to Keys', '29 July', false, 'assets/reviews/review-michele.png', 'Aaron was there for my family and I every step of the way. He helped me build my credit from the bottom up, which would eventually lead to me being able to buy my house. From start to finish he answered any questions I had and when everything was set and done he still insured the after process was easy for me. Truly the best help I could''ve asked for and recommend for anyone who may be struggling with the home owning process.'),
  (4, 'Acey Turner', 'Business Funding', '20 July', false, 'assets/reviews/review-acey.png', 'my guy Arron got me a business loan right when I needed it most ...5 star customer service and keeps in contact every step of the way ...must have!!!'),
  (5, 'Jackelyn G Kelly', 'Credit Restoration', '24 June', true, 'assets/reviews/review-jackelyn.png', 'I had an outstanding experience with this credit service company. From the very beginning, the team was professional, knowledgeable, and genuinely committed to helping me improve my credit profile. They took the time to explain the process, answered all of my questions, and provided regular updates throughout the entire journey. Within a relatively short period of time, I saw significant improvements in my credit report and score. Their attention to detail, excellent customer service, and dedication to achieving results exceeded my expectations. If you’re looking for a trustworthy company that truly cares about helping clients reach their financial goals, I highly recommend their services. They made a stressful process simple and gave me the confidence to move forward with my future financial plans.')
) as v(sort_order, name, tag, review_date, verified_badge, avatar_url, text)
where not exists (select 1 from public.client_reviews where source = 'Facebook Verified');

insert into public.faqs (sort_order, question, answer_html)
select * from (values
  (1, 'What are the exact requirements to qualify for $50K–$150K+ at 0% APR?', 'To qualify, you need a <strong class="text-white">680+ personal credit score</strong> across Experian, Equifax, and TransUnion, low personal credit utilization (ideally under 30%), and an <strong class="text-white">active US LLC</strong> (or Corporation) in good standing. No tax returns, bank statements, or collateral are required.
<span class="block mt-3 pt-3 border-t border-white/5">Don''t have a 680+ score yet? If your business generates at least <strong class="text-gold-light">$10,000/month in revenue</strong>, ask about our <strong class="text-white">No Minimum Credit Score</strong> revenue-based funding options during your strategy call.</span>'),
  (2, 'How does 0% APR corporate credit stacking work?', 'Instead of applying to one bank and getting a small limit, we strategically sequence multiple Tier-1 business credit card and line-of-credit applications across different credit bureaus within a precise window. Each approved account carries a <strong class="text-white">0% introductory APR for 12 to 18 months</strong>, stacking together to reach $50,000 to $150,000+.'),
  (3, 'Will checking my eligibility hurt my personal credit score?', 'No. Our initial pre-qualification and strategy review uses a <strong class="text-white">soft credit pull</strong> which has zero impact on your FICO score. Furthermore, once funded, these corporate accounts report strictly to your business credit profile—keeping your personal utilization clean.'),
  (4, 'What can I use the 0% APR business funding for?', 'There are <strong class="text-white">zero restrictions</strong> on how you deploy your capital. Clients routinely use their 0% APR funds for inventory, digital marketing, real estate renovations, Turo/exotic rental fleet vehicles, equipment, or payroll expansion. We also show you how to liquidate lines into cash if needed.'),
  (5, 'What if my credit score is below 680 or I am preparing to buy a home?', 'If your personal score is currently below 680, our <strong class="text-white">Credit Restoration Program</strong> performs structured tri-bureau dispute auditing and inquiry/late-payment optimization to push your score into the 680–700+ funding zone. If you are purchasing property, our <strong class="text-white">Credit to Keys Program</strong> aligns your credit profile directly with mortgage underwriting guidelines. You can pull your 3-bureau report anytime via <a href="https://www.myscoreiq.com/get-fico-preferred.aspx?offercode=432142YU" target="_blank" rel="noopener noreferrer" class="text-gold underline">MyScoreIQ</a>.')
) as v(sort_order, question, answer_html)
where not exists (select 1 from public.faqs);


-- Done. Next: Authentication > Users > Add user (same email as admin_users), and turn OFF 'Allow new users to sign up'.

-- =====================================================================
-- 5) v2 UPGRADE — Meta CAPI, lead tiers, ad spend & ROI  (idempotent)
-- =====================================================================

-- Admin-only key/value store for SECRETS (Meta CAPI token, test code, fee %).
-- Never put secrets in site_settings: that table is publicly readable.
create table if not exists public.private_settings (
  key        text primary key,
  value      text not null default '',
  updated_at timestamptz not null default now()
);
alter table public.private_settings enable row level security;
drop policy if exists "admin only" on public.private_settings;
create policy "admin only" on public.private_settings for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.private_settings to authenticated;
insert into public.private_settings (key, value) values
  ('meta_capi_token', ''), ('meta_test_event_code', ''), ('fee_percent', '')
on conflict (key) do nothing;

-- Ad spend log (admin only)
create table if not exists public.ad_spend_logs (
  id           bigint generated always as identity primary key,
  spend_date   date not null default current_date,
  platform     text not null default 'Facebook',
  amount_spent numeric(12,2) not null check (amount_spent >= 0),
  notes        text,
  created_at   timestamptz not null default now()
);
create index if not exists ad_spend_date_idx on public.ad_spend_logs (spend_date desc);
alter table public.ad_spend_logs enable row level security;
drop policy if exists "admin only" on public.ad_spend_logs;
create policy "admin only" on public.ad_spend_logs for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.ad_spend_logs to authenticated;
grant usage, select on all sequences in schema public to authenticated;

-- Leads: funded amount + automatic qualification tier
alter table public.leads add column if not exists funded_amount numeric(14,2) check (funded_amount >= 0);
alter table public.leads add column if not exists lead_tier text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'leads_lead_tier_check') then
    alter table public.leads add constraint leads_lead_tier_check
      check (lead_tier in ('Tier-1 Priority','Credit Restoration / Keys Track','LLC Setup Needed','Checklist Opt-in'));
  end if;
end $$;

-- Visitors may submit leads but can never set status, notes or funded amounts
drop policy if exists "public insert lead" on public.leads;
create policy "public insert lead" on public.leads for insert to anon, authenticated
  with check (status = 'New Lead' and notes is null and funded_amount is null);

-- SEO / AEO settings (idempotent: never overwrites values the admin already changed)
insert into public.site_settings (key, value) values
  ('canonical_domain', ''),
  ('og_image_url', ''),
  ('seo_title', 'Guaranteed Capital and Funding | $50K–$150K+ at 0% APR | By Aaron Lee Enterprises'),
  ('seo_description', 'Unlock $50,000 – $150,000+ in 0% APR Business Funding for 12–18 months with no collateral or tax returns. Founded by Aaron Lee (Aaron Lee Enterprises).')
on conflict (key) do nothing;

-- =====================================================================
-- 6) apply.html — Meta Ads landing page leads  (idempotent)
--    Allows leads.source = 'ad_landing_page'. Until this runs, apply.html
--    saves its leads with source = 'prequal' (landing_page = /apply.html).
-- =====================================================================
alter table public.leads drop constraint if exists leads_source_check;
alter table public.leads add constraint leads_source_check
  check (source in ('prequal','checklist','vault','ad_landing_page'));

-- =====================================================================
-- 7) apply.html v2 — quiz answers, funding track & Meta ad IDs  (idempotent)
--    ad_meta = { funding_track, capital_target, goal, credit, llc_status,
--                campaign_id, adset_id, ad_id, medium_id, content_id, utm_term, utm_id }
--    Until this runs, apply.html saves leads without ad_meta (nothing is lost).
-- =====================================================================
alter table public.leads add column if not exists ad_meta jsonb;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'leads_ad_meta_size_check') then
    alter table public.leads add constraint leads_ad_meta_size_check
      check (ad_meta is null or (jsonb_typeof(ad_meta) = 'object' and pg_column_size(ad_meta) <= 4000));
  end if;
end $$;
notify pgrst, 'reload schema';

-- =====================================================================
-- 8) Brand rename to "Guaranteed Capital and Funding" + 2 new reviews (idempotent)
--    Updates CMS copies of the old brand name (matched by pattern) that
--    override the HTML defaults, then adds the Fred Neal and Rosalie Ann
--    Valadez Facebook reviews in positions 4–5 (apply.html shows the first 5).
-- =====================================================================
update public.site_settings
   set value = regexp_replace(regexp_replace(regexp_replace(value,
         'GR[A]NTED CAPITAL FUNDING', 'GUARANTEED CAPITAL AND FUNDING', 'g'),
         'Gr[a]nted Capital Funding', 'Guaranteed Capital and Funding', 'g'),
         'Gr[a]nted Capital', 'Guaranteed Capital', 'g'),
       updated_at = now()
 where value ~* 'gr[a]nted capital';
update public.faqs
   set question    = regexp_replace(regexp_replace(question,    'Gr[a]nted Capital Funding', 'Guaranteed Capital and Funding', 'g'), 'Gr[a]nted Capital', 'Guaranteed Capital', 'g'),
       answer_html = regexp_replace(regexp_replace(answer_html, 'Gr[a]nted Capital Funding', 'Guaranteed Capital and Funding', 'g'), 'Gr[a]nted Capital', 'Guaranteed Capital', 'g')
 where question ~* 'gr[a]nted capital' or answer_html ~* 'gr[a]nted capital';
update public.proof_gallery
   set title  = regexp_replace(title,  'Gr[a]nted Capital', 'Guaranteed Capital', 'g'),
       client = regexp_replace(client, 'Gr[a]nted Capital', 'Guaranteed Capital', 'g')
 where title ~* 'gr[a]nted capital' or client ~* 'gr[a]nted capital';

do $$ begin
  if not exists (select 1 from public.client_reviews where name = 'Fred Neal') then
    update public.client_reviews set sort_order = sort_order + 2 where sort_order >= 4;
    insert into public.client_reviews (sort_order, name, tag, stars, source, verified_badge, text) values
      (4, 'Fred Neal', 'Credit to Keys', 5, 'Facebook Verified', false,
       'I started working on my credit to buy a house and already saw real results on my credit report—my score went up 115 points in just weeks. After trying several other credit companies with no results, I tried Aaron and everything changed.');
  end if;
  if not exists (select 1 from public.client_reviews where name = 'Rosalie Ann Valadez') then
    insert into public.client_reviews (sort_order, name, tag, stars, source, verified_badge, text) values
      (5, 'Rosalie Ann Valadez', 'Credit Restoration', 5, 'Facebook Verified', false,
       'Aaron had a lot of patience with my husband and I. He explained everything along the way and was very knowledgeable. Highly recommended!!');
  end if;
end $$;
