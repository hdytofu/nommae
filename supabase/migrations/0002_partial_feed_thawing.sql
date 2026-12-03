-- 0002_partial_feed_thawing.sql — แบ่งป้อนนมจากถุง + รอนมละลายก่อนเริ่มนับเวลาใช้
--
-- 1) แบ่งป้อน: นมที่ละลายแล้วมักป้อนครั้งละ 3–4 oz ไม่หมดถุงในครั้งเดียว
--    แต่ละครั้งที่ป้อนสร้าง "รายการป้อน" (แถว bags ที่ place = 'used' และ parent_id = ถุงเดิม)
--    แล้วลดปริมาณในถุงเดิม — ยอดปั๊มของรอบนั้นจึงยังรวมได้เท่าเดิม และยอดป้อนต่อวันนับถูก
-- 2) รอละลาย: นำออกจากช่องแข็งไปละลายในตู้เย็น ต้องรอให้ละลายหมดก่อน (thawing_hours, ค่าเริ่มต้น 12 ชม.)
--    แล้วจึงเริ่มนับเวลาใช้ thawed_hours (24 ชม.) · thawed_at = เวลาที่ละลายเสร็จจริง (กดยืนยันหรือเริ่มป้อน)
--    ถ้ายังไม่มี thawed_at ให้ถือว่าละลายเสร็จที่ thaw_start_at + thawing_hours
--
-- รันใน Supabase → SQL Editor ต่อจาก 0001 (ดู supabase/README.md)

alter table public.households
  add column thawing_hours numeric not null default 12 check (thawing_hours >= 0 and thawing_hours <= 48);
grant update (thawing_hours) on public.households to authenticated;

alter table public.bags
  add column thaw_start_at timestamptz,
  add column parent_id uuid references public.bags(id) on delete set null,
  add column orig_ml numeric(8, 2) check (orig_ml is null or orig_ml > 0);
create index bags_parent on public.bags (parent_id) where parent_id is not null;

-- ป้อนลูกจากถุง (หมดถุง หรือบางส่วน) ในธุรกรรมเดียว — security invoker: RLS ของ bags บังคับตามปกติ
-- คืนแถวที่เปลี่ยน: หมดถุง = ถุงเดิม 1 แถว · บางส่วน = รายการป้อน + ถุงเดิม
create function public.feed_from_bag(p_bag uuid, p_ml numeric)
returns setof public.bags
language plpgsql set search_path = public as $$
declare
  b bags%rowtype;
  thawed timestamptz;
begin
  select * into b from bags where id = p_bag for update;
  if not found then raise exception 'bag_not_found'; end if;   -- ถุงของครอบครัวอื่นมองไม่เห็น = ไม่พบ
  if not b.active then raise exception 'bag_not_active'; end if;
  if b.place = 'freezer' then raise exception 'bag_frozen'; end if;
  if p_ml is null or p_ml <= 0 or p_ml > b.ml + 0.01 then raise exception 'invalid_amount'; end if;
  -- เริ่มป้อนระหว่างรอละลาย = ละลายเสร็จตอนนี้ · ถ้าครบเวลารอไปแล้ว ละลายเสร็จตั้งแต่ตอนครบเวลา (ไม่ใช่ตอนป้อน)
  thawed := case when b.place = 'thawed' then coalesce(
              b.thawed_at,
              least(now(), b.thaw_start_at + (select h.thawing_hours from households h where h.id = b.household_id) * interval '1 hour'))
            else b.thawed_at end;

  if p_ml >= b.ml - 0.01 then
    return query
      update bags set place = 'used', active = false, done_at = now(), prev_place = b.place, thawed_at = thawed
      where id = b.id returning *;
    return;
  end if;

  return query
    insert into bags (household_id, session_id, pumped_at, ml, side, place, active, direct,
                      thaw_start_at, thawed_at, done_at, prev_place, parent_id)
    values (b.household_id, b.session_id, b.pumped_at, round(p_ml, 2), b.side, 'used', false, false,
            b.thaw_start_at, thawed, now(), b.place, b.id)
    returning *;
  return query
    update bags set ml = round(b.ml - p_ml, 2), orig_ml = coalesce(b.orig_ml, b.ml), thawed_at = thawed
    where id = b.id returning *;
end $$;

-- ยกเลิกรายการแบ่งป้อน: คืนนมเข้าถุงเดิม (ถุงเดิมต้องยังอยู่ในสต็อก) แล้วลบรายการป้อน
create function public.undo_feed(p_feed uuid)
returns setof public.bags
language plpgsql set search_path = public as $$
declare
  c bags%rowtype;
  p bags%rowtype;
  total numeric;
begin
  select * into c from bags where id = p_feed for update;
  if not found or c.parent_id is null then raise exception 'feed_not_found'; end if;
  select * into p from bags where id = c.parent_id for update;
  if not found or not p.active then raise exception 'bag_not_active'; end if;
  total := round(p.ml + c.ml, 2);
  delete from bags where id = c.id;
  return query
    update bags set ml = total,
                    orig_ml = case when p.orig_ml is not null and abs(p.orig_ml - total) < 0.05 then null else p.orig_ml end
    where id = p.id returning *;
end $$;

revoke execute on function public.feed_from_bag(uuid, numeric) from public, anon;
revoke execute on function public.undo_feed(uuid) from public, anon;
grant execute on function public.feed_from_bag(uuid, numeric) to authenticated;
grant execute on function public.undo_feed(uuid) to authenticated;
