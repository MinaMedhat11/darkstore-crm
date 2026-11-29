-- ═══════════════════════════════════════════════════════════════
--  حالة "تشييك" (check) — أوردرات المرتجع اللي الكول سنتر بيكلّمها تاني
--  • الأدمن بس اللي يقدر يحوّل أوردر لـ "تشييك"
--  • أي أوردر كان تشييك يفضل متعلّم is_check = true (عشان يفضل في صفحة التشييكات)
--  • لما يتأكد: يتكتب في آخر اسم العميل " (تشييك)" تلقائي
--  • التوزيع على موظف مش بيشيل حالة "تشييك"
--  • أوردرات التشييك مش بتتحسب "مكرر"
--  • سبب عدم الاستلام (nr_reason / nr_note) مطلوب لما الكول سنتر تأكّد أوردر تشييك
--  آمن لو اتشغّل أكتر من مرة.
-- ═══════════════════════════════════════════════════════════════
begin;

alter table public.orders add column if not exists is_check boolean not null default false;
create index if not exists orders_is_check_idx on public.orders (status) where is_check;
alter table public.orders add column if not exists nr_reason text;   -- courier_no_contact | not_available | wrong_size | late | other
alter table public.orders add column if not exists nr_note   text;   -- نص "سبب آخر"

create or replace function public.orders_check_rules() returns trigger
language plpgsql as $$
declare rl text := public.app_role();
begin
  -- الدخول لحالة تشييك: للأدمن بس (أو من الداتابيز مباشرة)
  if new.status = 'check' and (tg_op = 'INSERT' or old.status is distinct from 'check') then
    if rl is not null and rl <> 'admin' then
      raise exception 'only_admin_can_set_check';
    end if;
  end if;

  if tg_op = 'UPDATE' then
    -- العلامة متتشالش غير من الأدمن
    if old.is_check and not new.is_check and rl is not null and rl <> 'admin' then
      new.is_check := true;
    end if;
    -- التوزيع على موظف (status = assigned) مش بيلغي التشييك
    if old.status = 'check' and new.status = 'assigned' then
      new.status := 'check';
      new.status_updated_at := old.status_updated_at;
    end if;
  end if;

  if new.status = 'check' then
    new.is_check := true;
  end if;

  -- الكول سنتر لازم تختار سبب عدم الاستلام وهي بتأكّد أوردر تشييك
  if new.is_check and new.status = 'confirmed' and rl = 'call_center'
     and (tg_op = 'INSERT' or old.status is distinct from 'confirmed')
     and (new.nr_reason is null or (new.nr_reason = 'other' and coalesce(btrim(new.nr_note), '') = '')) then
    raise exception 'nr_reason_required';
  end if;

  -- اتأكد وهو تشييك: " (تشييك)" في آخر الاسم
  if new.is_check and new.status = 'confirmed'
     and (tg_op = 'INSERT' or old.status is distinct from 'confirmed')
     and coalesce(new.customer_name, '') not like '%(تشييك)' then
    new.customer_name := btrim(coalesce(new.customer_name, '')) || ' (تشييك)';
  end if;

  return new;
end $$;

drop trigger if exists orders_check_trg on public.orders;
create trigger orders_check_trg before insert or update on public.orders
  for each row execute function public.orders_check_rules();

-- المكرر: أوردرات التشييك مش بتدخل في المقارنة
create or replace function public.app_duplicates()
returns table(
  order_id text, other_id text, other_ref text, other_created timestamptz, other_status text,
  match_name boolean, match_phone boolean, match_address boolean, is_earlier boolean)
language sql stable security definer set search_path = public, extensions as $$
  with n as (
    select o.id, o.order_ref, o.created_at, o.status, o.assigned_to,
           nullif(lower(btrim(regexp_replace(coalesce(o.customer_name, ''), '\s+', ' ', 'g'))), '') as nm,
           case when length(d.digits) >= 8 then right(d.digits, 10) end as ph,
           nullif(lower(btrim(regexp_replace(coalesce(o.customer_address, ''), '\s+', ' ', 'g'))), '') as ad
      from orders o
      cross join lateral (
        select regexp_replace(translate(coalesce(o.customer_phone, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g') as digits
      ) d
     where o.parent_order_id is null and not o.is_check
  ),
  pairs as (
    select a.id as aid, b.id as bid from n a join n b on a.nm = b.nm and a.id <> b.id
    union
    select a.id, b.id from n a join n b on a.ph = b.ph and a.id <> b.id
    union
    select a.id, b.id from n a join n b on a.ad = b.ad and a.id <> b.id
  )
  select a.id, b.id, b.order_ref, b.created_at, b.status,
         coalesce(a.nm = b.nm, false), coalesce(a.ph = b.ph, false), coalesce(a.ad = b.ad, false),
         (b.created_at < a.created_at or (b.created_at = a.created_at and b.id < a.id))
    from pairs p
    join n a on a.id = p.aid
    join n b on b.id = p.bid
   where public.app_uid() is not null
     and (   public.app_role() = 'admin'
          or (public.app_role() = 'call_center' and a.assigned_to = public.app_uid())
          or (public.app_role() = 'shipping' and a.status in ('confirmed','shipped','delivered','not_delivered')))
   order by a.id, b.id
$$;

commit;
