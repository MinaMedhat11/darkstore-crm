-- تبديل يدوي لأوردرات "لم يرد" بين اتنين كول سنتر ليوم معيّن (اتطبق على Supabase باسم manual_no_answer_swap)
-- نفس منطق التبديل الأوتوماتيك: الأوردر يظهر جديد للتانية، ويتسجل في handovers فمايتنقلش أوتوماتيك تاني.
create or replace function public.swap_no_answer_core(p_day date, p_a text, p_b text, p_dry boolean)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare o record; other text; n_a int := 0; n_b int := 0;
begin
  if p_day is null or p_a is null or p_b is null or p_a = p_b
     or (select count(*) from users where id in (p_a,p_b) and role='call_center' and active) <> 2 then
    raise exception 'bad_swap_args';
  end if;

  for o in select id, assigned_to from orders
            where status in ('no_answer_1','no_answer_2') and assigned_to in (p_a,p_b)
              and (created_at at time zone 'Africa/Cairo')::date = p_day
            order by created_at for update
  loop
    if o.assigned_to = p_a then other := p_b; n_a := n_a + 1;
    else other := p_a; n_b := n_b + 1; end if;
    continue when p_dry;
    insert into handovers(order_id,from_user,to_user) values (o.id,o.assigned_to,other)
      on conflict (order_id) do update set from_user=excluded.from_user, to_user=excluded.to_user, at=now();
    update orders set assigned_to=other, status='assigned', handed_at=now(), updated_at=now(), status_updated_at=now() where id=o.id;
    insert into auto_assignments(order_id,user_id,kind) values (o.id,other,'handover')
      on conflict (order_id) do update set user_id=excluded.user_id, kind='handover', assigned_at=now(), reminded_at=null;
  end loop;

  if not p_dry then
    insert into push_outbox(user_id,title,body)
      select g.uid, 'أوردرات جديدة 🔔', 'اتضافلك '||g.n||' أوردر'
        from (values (p_b,n_a),(p_a,n_b)) g(uid,n) where g.n > 0;
  end if;

  return jsonb_build_object('from_a',n_a,'from_b',n_b);
end $$;
revoke all on function public.swap_no_answer_core(date,text,text,boolean) from public, anon, authenticated;

create or replace function public.app_swap_no_answer(p_day date, p_a text, p_b text, p_dry boolean default true)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $$
begin
  if public.app_role() is distinct from 'admin' then raise exception 'only_admin'; end if;
  return public.swap_no_answer_core(p_day,p_a,p_b,p_dry);
end $$;
grant execute on function public.app_swap_no_answer(date,text,text,boolean) to anon, authenticated;
