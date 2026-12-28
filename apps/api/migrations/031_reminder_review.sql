-- Students cannot read staff transfer records. Expose only eligibility for
-- their own reminders, including when a payment starts after delivery.
CREATE FUNCTION reminder_actionable(entry uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
 SELECT EXISTS (
  SELECT FROM public.fee_reminder r
  JOIN public.branch_access a ON a.branch_id=r.branch_id AND a.principal=r.recipient
  JOIN public.student_profile p ON p.id=r.student_id AND p.branch_id=r.branch_id
  WHERE r.id=entry AND r.recipient=current_setting('app.principal',true)
    AND a.role='student' AND a.revoked_at IS NULL
    AND p.linked_principal=r.recipient AND NOT p.archived
    AND NOT EXISTS (SELECT FROM public.hall_transfer t
      WHERE t.membership_id=r.membership_id AND t.decision IS NULL)
    AND NOT EXISTS (SELECT FROM public.sandbox_order o
      WHERE o.membership_id=r.membership_id AND o.state IN ('pending','review'))
 )
$$;
REVOKE ALL ON FUNCTION reminder_actionable(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION reminder_actionable(uuid) TO lefyi_app;
CREATE POLICY hide_pending ON fee_reminder AS RESTRICTIVE TO lefyi_app
 USING (reminder_actionable(id));
CREATE INDEX reminder_inbox ON fee_reminder(branch_id,recipient,membership_id,posted_at DESC);
