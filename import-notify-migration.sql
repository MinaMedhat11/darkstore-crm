-- إشعار مجمع للكول سنتر بعد استيراد الأوردرات (اتطبق على Supabase باسم notify_import_assignees)
create or replace function public.app_notify_import(p_ids text[])
returns int language plpgsql security definer set search_path to 'public' as $$
declare n int;
begin
  if public.app_role() is distinct from 'admin' then return 0; end if;
  insert into push_outbox(user_id,title,body,order_id)
    select o.assigned_to, 'أوردرات جديدة 🔔',
           case when count(*)=1 then 'اتضافلك أوردر جديد' else 'اتضافلك '||count(*)||' أوردر' end,
           case when count(*)=1 then min(o.id) end
      from orders o join users u on u.id=o.assigned_to and u.role='call_center' and u.active
     where o.id = any(p_ids) and o.status in ('assigned','check')
     group by o.assigned_to;
  get diagnostics n = row_count;
  return n;
end $$;
