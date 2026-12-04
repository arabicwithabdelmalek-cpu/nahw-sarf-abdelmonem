create function public.copy_next_monthly_course(p_course_id uuid)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_first date;
  v_last date;
  v_start date;
  v_finish date;
  v_shift integer;
  v_count integer;
  v_ready integer;
  v_title text;
  v_course_id uuid;
  v_lessons public.lessons[];
  v_months constant text[] := array[
    'يناير','فبراير','مارس','أبريل','مايو','يونيو',
    'يوليو','أغسطس','سبتمبر','أكتوبر','نوفمبر','ديسمبر'
  ];
begin
  if not exists (select 1 from public.site_admins where user_id = (select auth.uid())) then
    raise exception 'غير مصرح بإنشاء شهر' using errcode = '42501';
  end if;

  -- Share the lock used for manual creation and activation.
  perform pg_catalog.pg_advisory_xact_lock(73420126);
  if not exists (select 1 from public.courses where id = p_course_id and is_active) then
    raise exception 'تغيّر الشهر الحالي. حدّث الصفحة ثم أعد المحاولة.';
  end if;

  select min(lesson_date), max(lesson_date), count(*), array_agg(l),
         count(*) filter (where subject in ('نحو', 'صرف') and start_time is not null)
    into v_first, v_last, v_count, v_lessons, v_ready
    from public.lessons l
   where course_id = p_course_id;
  if v_count <> 8 or v_ready <> 8 then
    raise exception 'أكمل مواد المحاضرات الثماني وأوقاتها في الشهر الحالي أولًا.';
  end if;

  -- Move the first lesson to the first matching weekday after the source ends.
  v_shift := 7 * (1 + (v_last - v_first) / 7);
  v_start := v_first + v_shift;
  v_finish := v_last + v_shift;
  if exists (
    select 1 from public.courses c
    where c.start_date between v_start and v_finish
       or exists (
         select 1 from public.lessons l
         where l.course_id = c.id and l.lesson_date between v_start and v_finish
       )
  ) then
    raise exception 'يوجد شهر مسجل في هذه الفترة. افتحه من قائمة الشهور.';
  end if;

  v_title := pg_catalog.format(
    'شهر %s %s — النحو والصرف',
    v_months[extract(month from v_start)::integer],
    extract(year from v_start)::integer
  );
  insert into public.courses (title, description, start_date)
  values (v_title, '٨ محاضرات — النحو والصرف', v_start)
  returning id into v_course_id;

  insert into public.lessons (course_id, position, lesson_date, subject, start_time)
  select v_course_id, position, lesson_date + v_shift, subject, start_time
    from unnest(v_lessons);

  insert into public.course_finances (course_id, total_fee)
  select v_course_id, coalesce(
    (select total_fee from public.course_finances where course_id = p_course_id),
    8000
  );

  insert into public.enrollments (course_id, student_id, status)
  select v_course_id, student_id, 'نشط'
    from public.enrollments
   where course_id = p_course_id and status = 'نشط' and deleted_at is null;

  return v_course_id;
end;
$$;

revoke all on function public.copy_next_monthly_course(uuid) from public, anon;
grant execute on function public.copy_next_monthly_course(uuid) to authenticated;
