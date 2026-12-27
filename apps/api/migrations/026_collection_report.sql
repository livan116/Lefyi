-- Stable, branch-specific reporting labels without exposing login identifiers.
ALTER TABLE branch_access ADD COLUMN report_code uuid NOT NULL DEFAULT gen_random_uuid() UNIQUE;
CREATE INDEX hall_cash_branch_posted ON hall_cash(branch_id,recorded_at);

CREATE FUNCTION collection_report(scope uuid, first_day date, last_day date)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
 WITH authorized AS (
   SELECT b.id,b.organization_id,b.zone FROM public.branch b
   JOIN public.branch_access a ON a.branch_id=b.id AND a.organization_id=b.organization_id
   WHERE b.id=scope AND a.principal=current_setting('app.principal',true)
    AND a.role='owner' AND a.revoked_at IS NULL
    AND last_day-first_day BETWEEN 0 AND 91
 ), entries AS (
   SELECT (c.recorded_at AT TIME ZONE b.zone)::date AS day,
     CASE WHEN c.online_id IS NOT NULL THEN 'Online simulator'
       WHEN a.principal='demo:owner' THEN 'Owner'
       WHEN a.principal='demo:founder' THEN 'Founder'
       WHEN a.principal='demo:staff' THEN 'Staff'
       WHEN a.principal='demo:recruit' THEN 'Recruit'
       ELSE initcap(a.role)||' '||left(a.report_code::text,8) END AS label,
     CASE WHEN c.online_id IS NULL THEN a.report_code END AS code,
     c.amount,c.transfer_id,c.online_id
   FROM authorized b JOIN public.hall_cash c ON c.branch_id=b.id AND c.organization_id=b.organization_id
   LEFT JOIN public.hall_transfer t ON t.id=c.transfer_id AND t.branch_id=c.branch_id
   JOIN public.branch_access a ON a.branch_id=c.branch_id AND a.organization_id=c.organization_id
     AND a.principal=coalesce(t.reporter,c.actor)
   WHERE c.recorded_at>=first_day::timestamp AT TIME ZONE b.zone
     AND c.recorded_at<(last_day+1)::timestamp AT TIME ZONE b.zone
 ), daily AS (
   SELECT day,label,code,count(*) AS entries,
     coalesce(sum(amount) FILTER(WHERE amount>0 AND transfer_id IS NULL AND online_id IS NULL),0) AS "cashPaise",
     coalesce(-sum(amount) FILTER(WHERE amount<0),0) AS "returnedPaise",
     coalesce(sum(amount) FILTER(WHERE transfer_id IS NOT NULL),0) AS "manualPaise",
     coalesce(sum(amount) FILTER(WHERE online_id IS NOT NULL),0) AS "simulatedPaise"
   FROM entries GROUP BY day,label,code
 )
 SELECT jsonb_build_object('zone',zone,'from',first_day,'to',last_day,
   'rows',coalesce((SELECT jsonb_agg(d ORDER BY day DESC,label,code) FROM daily d),'[]'::jsonb))
 FROM authorized
$$;
REVOKE ALL ON FUNCTION collection_report(uuid,date,date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION collection_report(uuid,date,date) TO lefyi_app;
