ALTER TABLE drawer_entry DROP CONSTRAINT drawer_entry_category_check,
 ADD CONSTRAINT drawer_entry_category_check CHECK(category IN
 ('supplies','utilities','maintenance','withdrawal','rent','internet','salaries','other'));

-- Aggregate from the same register entries used to reconcile the drawer.
-- Withdrawals move funds but do not reduce the operating estimate.
CREATE FUNCTION operating_costs(scope uuid,begin_day date,end_day date)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
 WITH access AS (
   SELECT branch_id FROM public.branch_access WHERE branch_id=scope AND role='owner'
   AND principal=current_setting('app.principal',true) AND revoked_at IS NULL
   AND end_day-begin_day BETWEEN 0 AND 91
 ), amounts AS (
   SELECT d.day,d.category,sum(d.amount) AS "amountPaise",count(*) AS entries
   FROM public.drawer_entry d JOIN access a ON a.branch_id=d.branch_id
   WHERE d.day BETWEEN begin_day-(end_day-begin_day+1) AND end_day
   GROUP BY d.day,d.category
 )
 SELECT jsonb_build_object(
   'outgoing',coalesce((SELECT jsonb_agg(m ORDER BY day DESC,category) FROM amounts m WHERE day>=begin_day),'[]'::jsonb),
   'previousExpensePaise',coalesce((SELECT sum("amountPaise") FROM amounts WHERE day<begin_day AND category<>'withdrawal'),0)
 ) FROM access
$$;
REVOKE ALL ON FUNCTION operating_costs(uuid,date,date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION operating_costs(uuid,date,date) TO lefyi_app;
