-- ═══════════════════════════════════════════════════════════════
--  متابعة المراجعة على الأوردرات (للأدمن بس) — قراءة فقط، مفيش تعديل على أي داتا
--  "مرة اتصال" = ضغطات اتصال/واتساب ورا بعض، ولو بينهم أكتر من p_gap_min دقيقة تتحسب مرة جديدة
--  مرة 1 = أول اتصال، مرة 2+ = مراجعة
-- ═══════════════════════════════════════════════════════════════
create or replace function public.app_review_orders(p_from timestamptz, p_to timestamptz, p_gap_min int default 30)
returns table(order_id text, order_ref text, customer_name text, customer_phone text, status text,
              assigned_to text, agent_name text, created_at timestamptz, status_updated_at timestamptz,
              rounds int, first_at timestamptz, second_at timestamptz, last_at timestamptz, last_by text, detail jsonb)
language sql stable security definer set search_path = public, extensions as $$
  with o as (
    select x.* from public.orders x
     where public.app_role() = 'admin'
       and x.created_at >= p_from and x.created_at < p_to
       and x.parent_order_id is null
  ),
  e as (
    select ev.order_id, ev.created_at, coalesce(ev.user_name, '؟') as user_name,
           case when lag(ev.created_at) over w is null
                  or ev.created_at - lag(ev.created_at) over w > make_interval(mins => p_gap_min) then 1 else 0 end as nr
      from public.order_events ev join o on o.id = ev.order_id
     where ev.type in ('call', 'whatsapp')
    window w as (partition by ev.order_id order by ev.created_at)
  ),
  r as (
    select order_id, created_at, user_name,
           sum(nr) over (partition by order_id order by created_at rows unbounded preceding) as rn
      from e
  ),
  rd as (
    select order_id, rn, min(created_at) as at, (array_agg(user_name order by created_at))[1] as by_
      from r group by order_id, rn
  ),
  agg as (
    select order_id, count(*)::int as rounds, min(at) as first_at,
           min(at) filter (where rn = 2) as second_at, max(at) as last_at,
           (array_agg(by_ order by at desc))[1] as last_by,
           jsonb_agg(jsonb_build_object('n', rn, 'at', at, 'by', by_) order by at) as detail
      from rd group by order_id
  )
  select o.id, o.order_ref, o.customer_name, o.customer_phone, o.status, o.assigned_to, u.name,
         o.created_at, o.status_updated_at,
         coalesce(a.rounds, 0), a.first_at, a.second_at, a.last_at, a.last_by, coalesce(a.detail, '[]'::jsonb)
    from o
    left join agg a on a.order_id = o.id
    left join public.users u on u.id = o.assigned_to
   order by o.created_at desc, o.id
$$;

grant execute on function public.app_review_orders(timestamptz, timestamptz, int) to anon, authenticated;
